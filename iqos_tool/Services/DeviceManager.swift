import Combine
import Foundation

/// Owns every connected device, the usage ledger, the deferred action queue and the
/// log the settings screen shows.
///
/// Two rules shape this class:
/// - **One work chain per device.** CoreBluetooth has no request correlation beyond
///   the register echo, so a second command on the same connection steals the first
///   reply. Reads and writes for a device therefore run strictly in order.
/// - **Nothing is lost when a device cannot be reached.** The IQOS refuses
///   connections while a stick is in it, and iOS suspends the app, so a failed
///   change becomes a queued action that runs on the next successful connection.
@MainActor
final class DeviceManager: ObservableObject {
    // MARK: - Published state

    @Published private(set) var knownDevices: [KnownDevice] = []
    @Published private(set) var statuses: [String: DeviceStatus] = [:]
    @Published private(set) var discoveredDevices: [IQOSDiscoveredDevice] = []
    @Published private(set) var ledger: UsageLedger = .empty
    @Published private(set) var pendingActions: [QueuedAction] = []
    @Published private(set) var log: [LogEntry] = []
    @Published private(set) var isScanning = false
    @Published var settings: AppSettings {
        didSet { settingsStore.save(settings) }
    }

    /// Everything the app knows about one device, for the UI.
    struct DeviceStatus: Equatable, Sendable {
        var battery: Int?
        var brightnessPercent: Int?
        var autoStart: Bool?
        var flexPuff: Bool?
        var isLocked: Bool?
        var serialNumber: String?
        var internalSerial: String?
        var productNumber: String?
        var firmware: String?
        var temperature: Double?
        var healthLockRemaining: TimeInterval?
        var lastRead: Date?
        var lastError: String?
        var isBusy = false
        var isReachable = false

        static let unknown = DeviceStatus()
    }

    struct LogEntry: Identifiable, Equatable, Sendable {
        enum Kind: String, Sendable {
            case info, success, warning, failure
        }

        let id = UUID()
        let date: Date
        let kind: Kind
        let deviceID: String?
        let message: String
    }

    /// One instance for the app: the background handler registered at launch and
    /// the SwiftUI environment must be the same object.
    static let shared = DeviceManager()

    // MARK: - Dependencies

    private let client = CoreBluetoothIQOSClient()
    private let deviceStore: KnownDeviceStore
    private let settingsStore: SettingsStore
    private let pendingStore: PendingActionStore
    private let healthLockStore: HealthLockStore

    private var liveDevices: [String: IQOSDevice] = [:]
    private var workChains: [String: Task<Void, Never>] = [:]
    private var scanTask: Task<Void, Never>?
    /// Serialises ledger writes so a background refresh cannot interleave with a
    /// foreground one and drop a delta.
    private var isPersisting = false

    init(
        deviceStore: KnownDeviceStore = KnownDeviceStore(),
        settingsStore: SettingsStore = SettingsStore(),
        pendingStore: PendingActionStore = PendingActionStore(),
        healthLockStore: HealthLockStore = HealthLockStore()
    ) {
        self.deviceStore = deviceStore
        self.settingsStore = settingsStore
        self.pendingStore = pendingStore
        self.healthLockStore = healthLockStore
        self.settings = settingsStore.load()
        self.knownDevices = deviceStore.all()
        self.pendingActions = pendingStore.all()
        self.ledger = UsageStore.load()
        migrateLegacyHistoryIfNeeded()
        refreshStatusCache()
    }

    // MARK: - Pairing

    func startScan(duration: TimeInterval = 12) {
        guard scanTask == nil else { return }
        isScanning = true
        discoveredDevices = []
        let client = self.client
        scanTask = Task { [weak self] in
            for await device in client.scan(timeout: duration) {
                guard let self else { return }
                if self.discoveredDevices.contains(where: { $0.id == device.id }) { continue }
                self.discoveredDevices.append(device)
            }
            client.stopScan()
            self?.isScanning = false
            self?.scanTask = nil
        }
        log(.info, "Scanning for devices", deviceID: nil)
    }

    func stopScan() {
        client.stopScan()
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
    }

    /// Pair a discovered device: connect once to learn its serial and model, then
    /// keep it in the known list.
    func add(_ discovered: IQOSDiscoveredDevice) async {
        do {
            let device = try await client.connect(to: discovered, timeout: 20)
            let info = await device.connectedDevice
            var known = KnownDevice(
                id: discovered.id.uuidString,
                name: discovered.name ?? info.localName ?? info.model.rawValue,
                model: info.model,
                serialNumber: info.deviceInfo.serialNumber
            )
            known.internalSerial = try? await device.readInternalSerial()
            known.lastSeen = Date()
            knownDevices = deviceStore.upsert(known)
            liveDevices[known.id] = device
            log(.success, "Paired \(known.name)", deviceID: known.id)
            await refresh(known.id)
        } catch {
            log(.failure, "Pairing failed: \(error)", deviceID: discovered.id.uuidString)
        }
    }

    func remove(id: String) {
        liveDevices[id] = nil
        workChains[id]?.cancel()
        workChains[id] = nil
        statuses[id] = nil
        pendingActions = pendingStore.removeAll(for: id)
        healthLockStore.remove(deviceID: id)
        knownDevices = deviceStore.remove(id: id)
        if settings.statisticsDeviceID == id {
            settings.statisticsDeviceID = nil
        }
        log(.info, "Removed device", deviceID: nil)
    }

    func setAutoRefresh(_ enabled: Bool, for id: String) {
        guard let index = knownDevices.firstIndex(where: { $0.id == id }) else { return }
        knownDevices[index].isAutoRefreshEnabled = enabled
        deviceStore.save(knownDevices)
    }

    // MARK: - Reading

    func refreshAll() {
        for device in knownDevices where device.isAutoRefreshEnabled {
            refresh(device.id)
        }
    }

    /// Queue a read cycle for one device. Repeated calls coalesce: the chain runs
    /// them in order, and a device that is busy simply reads twice.
    func refresh(_ id: String) {
        enqueueWork(for: id) { [weak self] in
            await self?.performRefresh(id)
        }
    }

    private func performRefresh(_ id: String) async {
        guard let known = knownDevices.first(where: { $0.id == id }) else { return }
        updateStatus(id) { $0.isBusy = true; $0.lastError = nil }

        do {
            let device: IQOSDevice = try await connection(for: known)
            var status: DeviceStatus = statuses[id] ?? .unknown

            if let battery = try? await device.readBatteryLevel() {
                status.battery = Int(battery)
            }
            status.isReachable = true

            // Settings are capability gated: asking a model that refuses the
            // register would only produce an error to throw away.
            if known.model.supports(.brightness) {
                status.brightnessPercent = (try? await device.readBrightnessPercentage()).map(Int.init)
            }
            if known.model.supports(.autoStart) {
                status.autoStart = try? await device.readAutoStartEnabled()
            }
            if known.model.supports(.flexPuff) {
                status.flexPuff = try? await device.readFlexPuffEnabled()
            }
            if let serial = try? await device.readInternalSerial(), !serial.isEmpty {
                status.internalSerial = serial
            }
            if let deviceStatus = try? await device.readDeviceStatus() {
                status.productNumber = deviceStatus.productNumber
                status.firmware = deviceStatus.stickFirmware.description
            }
            if let info = known.serialNumber.map({ $0 }) {
                status.serialNumber = info
            } else {
                status.serialNumber = await device.connectedDevice.deviceInfo.serialNumber
            }
            status.temperature = nil

            // Counters last: the delta is what everything else keys off.
            if let diagnosis = try? await device.readDiagnosis() {
                status.temperature = diagnosis.temperature.map(Double.init)
                await recordCounters(diagnosis, for: known)
            }

            await enforceHealthLock(for: known, device: device)
            await drainPendingActions(for: known, device: device)

            status.lastRead = Date()
            status.isBusy = false
            status.lastError = nil
            if let lock = healthLockStore.state(for: id), !lock.isExpired {
                status.healthLockRemaining = lock.remaining()
            } else {
                status.healthLockRemaining = nil
            }
            statuses[id] = status

            if let index = knownDevices.firstIndex(where: { $0.id == id }) {
                knownDevices[index].lastSeen = Date()
                if let serial = status.internalSerial {
                    knownDevices[index].internalSerial = serial
                }
                deviceStore.save(knownDevices)
            }
            writeWidgetSnapshot()
        } catch {
            liveDevices[id] = nil
            updateStatus(id) {
                $0.isBusy = false
                $0.isReachable = false
                $0.lastError = Self.describe(error)
            }
            log(.warning, "Unreachable: \(Self.describe(error))", deviceID: id)
        }
    }

    private func recordCounters(_ diagnosis: IQOSDiagnosticData, for known: KnownDevice) async {
        guard let sticks = diagnosis.totalSticks,
              let puffs = diagnosis.totalPuffs,
              let seconds = diagnosis.usageSeconds else { return }

        let counters = LifetimeCounters(
            sticks: Int(sticks),
            puffs: Int(puffs),
            heatingSeconds: Int(seconds)
        )
        let outcome = ledger.record(
            counters: counters,
            id: known.id,
            name: known.name,
            model: known.model,
            serialNumber: (statuses[known.id]?.internalSerial) ?? known.internalSerial,
            pricePerStick: settings.isPriced ? settings.perStickPrice : nil
        )
        UsageStore.save(ledger)

        if outcome.counterWentBackwards {
            log(.warning, "Counters went backwards; rebaselined", deviceID: known.id)
        }
        if outcome.delta.sticks > 0 || outcome.delta.puffs > 0 {
            log(
                .success,
                "Recorded \(outcome.delta.sticks) sticks / \(outcome.delta.puffs) puffs",
                deviceID: known.id
            )
            scheduleHealthLockIfNeeded(for: known, newSticks: outcome.delta.sticks)
        }
    }

    // MARK: - Writes

    func setBrightness(_ percent: Int, for id: String) {
        apply(.brightness(UInt8(clamping: percent)), to: id)
    }

    func setAutoStart(_ enabled: Bool, for id: String) {
        apply(.autoStart(enabled), to: id)
    }

    func setFlexPuff(_ enabled: Bool, for id: String) {
        apply(.flexPuff(enabled), to: id)
    }

    func setLocked(_ locked: Bool, for id: String) {
        apply(locked ? .lock : .unlock, to: id)
    }

    /// Run a change now if the device is reachable, otherwise queue it.
    func apply(_ action: DeviceAction, to id: String) {
        enqueueWork(for: id) { [weak self] in
            guard let self else { return }
            guard let known = self.knownDevices.first(where: { $0.id == id }) else { return }
            do {
                let device = try await self.connection(for: known)
                try await self.perform(action, on: device)
                self.log(.success, "\(action.localizedSummary) applied", deviceID: id)
                self.pendingActions = self.pendingStore.removeAll(for: id)
                self.updateStatus(id) { status in
                    switch action {
                    case let .brightness(percent): status.brightnessPercent = Int(percent)
                    case let .autoStart(enabled): status.autoStart = enabled
                    case let .flexPuff(enabled): status.flexPuff = enabled
                    case .lock: status.isLocked = true
                    case .unlock: status.isLocked = false
                    }
                }
            } catch {
                let queued = self.pendingStore.enqueue(action, for: id)
                self.pendingActions = queued
                self.log(
                    .warning,
                    "Queued \(action.localizedSummary): \(Self.describe(error))",
                    deviceID: id
                )
            }
        }
    }

    private func perform(_ action: DeviceAction, on device: IQOSDevice) async throws {
        switch action {
        case let .brightness(percent):
            try await device.setBrightness(percentage: percent)
        case let .autoStart(enabled):
            try await device.setAutoStartEnabled(enabled)
        case let .flexPuff(enabled):
            try await device.setFlexPuffEnabled(enabled)
        case .lock:
            try await device.lock()
        case .unlock:
            try await device.unlock()
        }
    }

    private func drainPendingActions(for known: KnownDevice, device: IQOSDevice) async {
        let actions = pendingStore.all().filter { $0.deviceID == known.id }
        guard !actions.isEmpty else { return }
        var applied: Set<UUID> = []
        for action in actions {
            do {
                try await perform(action.action, on: device)
                applied.insert(action.id)
                log(.success, "Deferred \(action.action.localizedSummary) applied", deviceID: known.id)
            } catch {
                pendingActions = pendingStore.recordFailure(
                    id: action.id,
                    message: Self.describe(error)
                )
            }
        }
        if !applied.isEmpty {
            pendingActions = pendingStore.remove(ids: applied)
        }
    }

    /// Retry everything queued, used when the app comes back to the foreground.
    func drainAllPending() {
        for id in Set(pendingStore.all().map(\.deviceID)) {
            refresh(id)
        }
    }

    // MARK: - Health lock

    private func scheduleHealthLockIfNeeded(for known: KnownDevice, newSticks: Int) {
        guard settings.healthLockEnabled, newSticks > 0 else { return }
        let deadline = HealthLockPolicy.deadline(
            lockedAt: Date(),
            minutes: settings.healthLockMinutes,
            maximumMinutes: settings.healthLockMaximumMinutes
        )
        healthLockStore.upsert(
            HealthLockState(
                deviceID: known.id,
                lockedAt: Date(),
                unlocksAt: deadline,
                isApplied: false
            )
        )
        updateStatus(known.id) { $0.healthLockRemaining = deadline.timeIntervalSinceNow }
        log(.info, "Health lock until \(deadline.formatted(date: .omitted, time: .shortened))", deviceID: known.id)
        #if os(iOS)
        HealthLockNotifier.schedule(deviceID: known.id, deviceName: known.name, deadline: deadline)
        #endif
        // Applied on this same connection, before the next read pass.
        enqueueWork(for: known.id) { [weak self] in
            await self?.enforceHealthLockNow(known.id)
        }
    }

    private func enforceHealthLock(for known: KnownDevice, device: IQOSDevice) async {
        guard let state = healthLockStore.state(for: known.id) else { return }
        do {
            if state.isExpired {
                try await device.unlock()
                healthLockStore.remove(deviceID: known.id)
                #if os(iOS)
                HealthLockNotifier.cancel(deviceID: known.id)
                #endif
                updateStatus(known.id) { $0.healthLockRemaining = nil; $0.isLocked = false }
                log(.success, "Health lock expired; unlocked", deviceID: known.id)
            } else if !state.isApplied {
                try await device.lock()
                healthLockStore.upsert(
                    HealthLockState(
                        deviceID: state.deviceID,
                        lockedAt: state.lockedAt,
                        unlocksAt: state.unlocksAt,
                        isApplied: true
                    )
                )
                updateStatus(known.id) {
                    $0.isLocked = true
                    $0.healthLockRemaining = state.remaining()
                }
                log(.success, "Health lock applied", deviceID: known.id)
            }
        } catch {
            log(.warning, "Health lock: \(Self.describe(error))", deviceID: known.id)
        }
    }

    private func enforceHealthLockNow(_ id: String) async {
        guard let known = knownDevices.first(where: { $0.id == id }) else { return }
        guard let device = try? await connection(for: known) else { return }
        await enforceHealthLock(for: known, device: device)
    }

    // MARK: - Background

    /// Called when the app goes to the background: arm one pending connection per
    /// known device so iOS can wake the app when a device becomes reachable, and ask
    /// for an opportunistic refresh.
    func enterBackground() {
        guard settings.backgroundRefreshEnabled else { return }
        armPendingConnections()
        #if os(iOS)
        BackgroundRefresh.schedule(earliestAfter: TimeInterval(settings.autoRefreshInterval))
        #endif
        log(.info, "Background watching \(knownDevices.count) device(s)", deviceID: nil)
    }

    /// Called when the app returns: retry everything that was deferred.
    func enterForeground() {
        drainAllPending()
        refreshAll()
    }

    /// Arm the pending connects that let iOS resume the app on a device event.
    func armPendingConnections() {
        for device in knownDevices where device.isAutoRefreshEnabled {
            guard liveDevices[device.id] == nil, let uuid = device.uuid else { continue }
            client.armPendingConnection(identifier: uuid, localName: device.name)
        }
    }

    /// The `BGAppRefreshTask` body: read what is reachable, then apply anything that
    /// could not be delivered before.
    func backgroundPass() async {
        log(.info, "Background pass started", deviceID: nil)
        for device in knownDevices where device.isAutoRefreshEnabled {
            await performRefresh(device.id)
        }
        armPendingConnections()
        log(.info, "Background pass finished", deviceID: nil)
    }

    // MARK: - Settings

    func applyPriceChange() {
        guard settings.isPriced else { return }
        if settings.hasOfferedBackfill, ledger.devices.contains(where: { device in
            device.days.values.contains { $0.totals.sticks > 0 && !$0.totals.isPriced }
        }) {
            ledger.reprice(perStick: settings.perStickPrice)
            UsageStore.save(ledger)
        }
    }

    func repriceHistory() {
        guard settings.isPriced else { return }
        ledger.reprice(perStick: settings.perStickPrice)
        UsageStore.save(ledger)
        settings.hasOfferedBackfill = true
        log(.success, "History re-priced", deviceID: nil)
    }

    func declineBackfill() {
        settings.hasOfferedBackfill = true
    }

    var hasUnpricedHistory: Bool {
        ledger.devices.contains { device in
            device.days.values.contains { $0.totals.sticks > 0 && !$0.totals.isPriced }
        }
    }

    // MARK: - Queries used by the UI

    func totals(interval: DateInterval, deviceID: String?) -> UsageTotals {
        UsageQuery.totals(in: interval, deviceID: deviceID, ledger: ledger)
    }

    func buckets(
        _ dimension: UsageDimension,
        interval: DateInterval,
        deviceID: String?
    ) -> [UsageBucket] {
        UsageQuery.buckets(dimension, in: interval, deviceID: deviceID, ledger: ledger)
    }

    func insights(interval: DateInterval, deviceID: String?) -> UsageQuery.Insights {
        UsageQuery.insights(in: interval, deviceID: deviceID, ledger: ledger)
    }

    var anyDeviceReachable: Bool {
        statuses.values.contains { $0.isReachable }
    }

    // MARK: - Internals

    private func connection(for known: KnownDevice) async throws -> IQOSDevice {
        if let live = liveDevices[known.id] { return live }
        guard let uuid = known.uuid else {
            throw IQOSError.deviceNotFound
        }
        let device = try await client.connectToKnownDevice(
            identifier: uuid,
            localName: known.name,
            timeout: 20
        )
        liveDevices[known.id] = device
        return device
    }

    /// Per-device serial queue.
    private func enqueueWork(for id: String, _ work: @escaping @MainActor () async -> Void) {
        let previous = workChains[id]
        workChains[id] = Task { [weak self] in
            _ = await previous?.value
            await work()
            guard let self else { return }
            // Clear the chain when this was the last piece of work for the device.
            if self.workChains[id]?.isCancelled == false {
                self.workChains[id] = nil
            }
        }
    }

    private func updateStatus(_ id: String, _ transform: (inout DeviceStatus) -> Void) {
        var status = statuses[id] ?? .unknown
        transform(&status)
        statuses[id] = status
    }

    private func refreshStatusCache() {
        for device in knownDevices where statuses[device.id] == nil {
            statuses[device.id] = .unknown
        }
    }

    private func migrateLegacyHistoryIfNeeded() {
        let legacyKey = "usage.history.v1"
        guard let data = UserDefaults.standard.data(forKey: legacyKey) else { return }
        // The old store is decoded structurally so this file does not depend on the
        // legacy types, which are going away.
        struct LegacyState: Decodable {
            struct Entry: Decodable {
                let dayIdentifier: String
                let count: Int
                let spent: Double?
            }
            let entries: [Entry]
        }
        guard let state = try? JSONDecoder().decode(LegacyState.self, from: data) else { return }
        let migrated = UsageMigration.migrate(
            state.entries.map {
                UsageMigration.LegacyDay(dayIdentifier: $0.dayIdentifier, count: $0.count, spent: $0.spent)
            },
            into: &ledger
        )
        if migrated {
            UsageStore.save(ledger)
            log(.success, "Imported history from the previous version", deviceID: nil)
        }
    }

    private func writeWidgetSnapshot() {
        let now = Date()
        let calendar = Calendar.current
        let dayInterval = calendar.dateInterval(of: .day, for: now)
        let weekInterval = calendar.dateInterval(of: .weekOfYear, for: now)
        let monthInterval = calendar.dateInterval(of: .month, for: now)

        let snapshot = WidgetSnapshot(
            generatedAt: now,
            today: dayInterval.map { totals(interval: $0, deviceID: nil) } ?? .zero,
            week: weekInterval.map { totals(interval: $0, deviceID: nil) } ?? .zero,
            month: monthInterval.map { totals(interval: $0, deviceID: nil) } ?? .zero,
            streakDays: dayInterval.map {
                insights(interval: $0, deviceID: nil).streakDays
            } ?? 0,
            isPriced: settings.isPriced,
            devices: knownDevices.map { device in
                WidgetSnapshot.DeviceLine(
                    id: device.id,
                    name: device.name,
                    battery: statuses[device.id]?.battery,
                    isReachable: statuses[device.id]?.isReachable ?? false
                )
            }
        )
        WidgetBridge.write(snapshot)
    }

    func log(_ kind: LogEntry.Kind, _ message: String, deviceID: String?) {
        log.insert(LogEntry(date: Date(), kind: kind, deviceID: deviceID, message: message), at: 0)
        if log.count > 300 {
            log.removeLast(log.count - 300)
        }
        print("[IQOS] \(kind.rawValue.uppercased()) \(deviceID.map { "(\($0.prefix(8))) " } ?? "")\(message)")
    }

    static func describe(_ error: Error) -> String {
        if let error = error as? IQOSError {
            return String(describing: error)
        }
        return error.localizedDescription
    }
}
