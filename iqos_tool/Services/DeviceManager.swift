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
        didSet {
            settingsStore.save(settings)
            if oldValue.autoRefreshInterval != settings.autoRefreshInterval {
                startRefreshLoop()
            }
        }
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
        /// When the health lock lifts.
        ///
        /// An absolute date, not a "seconds left" number: a countdown kept as a
        /// snapshot only moves when something else happens to update it, which on this
        /// screen meant it jumped once per page switch instead of ticking.
        var healthLockDeadline: Date?
        var lastRead: Date?
        var lastError: String?
        var isBusy = false
        var isReachable = false

        static let unknown = DeviceStatus()
    }

    /// What a pass is allowed to read.
    ///
    /// A wake-up from a pending connection gives the app seconds before iOS suspends it
    /// again, while a full pass - counters, battery, brightness, gesture flags, serial,
    /// firmware - spent 6 to 26 seconds on a device that answered only some of it. The
    /// settings can wait for the app to be on screen; the counters cannot, because a
    /// stick smoked while the link slept only shows up in the totals.
    enum PassMode: Equatable {
        case full
        case counters
    }

    typealias LogEntry = IQOSLogEntry

    /// One instance for the app: the background handler registered at launch and
    /// the SwiftUI environment must be the same object.
    static let shared = DeviceManager()

    // MARK: - Dependencies

    private let client = CoreBluetoothIQOSClient()
    private let deviceStore: KnownDeviceStore
    private let settingsStore: SettingsStore
    private let pendingStore: PendingActionStore
    private let healthLockStore: HealthLockStore
    private let logStore: LogStore

    private var liveDevices: [String: IQOSDevice] = [:]
    private var workChains: [String: Task<Void, Never>] = [:]
    /// Set when a pass is requested while one is already running, so it runs once more
    /// afterwards instead of vanishing. A queued full pass outranks a counters one: the
    /// device is awake once, and only the full pass reads the settings.
    private var needsRefresh: [String: PassMode] = [:]
    /// Devices with a pass queued or already running, keyed by that pass's token.
    ///
    /// Separate from `isBusy` because that only turns true once the pass starts
    /// executing, and passes are queued behind a per-device chain: a sighting arriving
    /// in the gap enqueued a second full connect instead of merging into the first. The
    /// advertisement rate is what made that a storm - a device that is awake but
    /// unconnectable stacked one attempt per broadcast.
    ///
    /// The value is the token rather than a bool so a pass that was reaped can only
    /// clear its own entry: it finishes after the next one has already taken the gate,
    /// and clearing blindly would open a second concurrent pass on the same device.
    private var passesInFlight: [String: UUID] = [:]
    /// Consecutive failures per device, used only to space out the scheduled poll.
    private var retry: [String: RetrySchedule] = [:]
    /// When the scheduled poll may try this device again. Only the pull-to-refresh reads
    /// it; `nextSighting` is what paces the advertisement path.
    private var nextAttempt: [String: Date] = [:]
    /// When a device that advertised may be read again after a failed attempt.
    ///
    /// Kept apart from `nextAttempt` because the two are told different things: the poll
    /// fires blind, while an advertisement is proof the device is awake. Sharing one
    /// number meant either the poll retried a sleeping device every ten seconds or a
    /// puff that landed during the cooldown went unrecorded for five minutes.
    private var nextSighting: [String: Date] = [:]
    /// When the current read started, so a stuck one can be spotted and dropped.
    private var refreshStarted: [String: Date] = [:]
    /// When this device last had its lock flag written. The device tears the link
    /// down within seconds of committing that flag, and it stays unreachable for a
    /// few minutes afterwards, so an immediately-following failure is expected
    /// rather than a reason to back off.
    private var lastLockWrite: [String: Date] = [:]
    #if os(iOS)
    /// Last known state of each device's lock reminder, for the diagnostics export.
    /// A notification that never got scheduled looks exactly like one that fired into
    /// silence, and that difference is the whole question when a lock ends quietly.
    private var notificationNotes: [String: String] = [:]
    /// Whether the permission outcome was already reported, so a foreground trip does
    /// not add the same line every time.
    private var lastNotificationPermissionLogged: Bool?
    #endif
    private var scanTask: Task<Void, Never>?
    /// The foreground refresh loop. Without it the app read once when a screen
    /// appeared and then sat on a connection doing nothing, which is why the counts
    /// only moved after a relaunch.
    private var refreshLoop: Task<Void, Never>?
    /// Serialises ledger writes so a background refresh cannot interleave with a
    /// foreground one and drop a delta.
    private var isPersisting = false

    init(
        deviceStore: KnownDeviceStore = KnownDeviceStore(),
        settingsStore: SettingsStore = SettingsStore(),
        pendingStore: PendingActionStore = PendingActionStore(),
        healthLockStore: HealthLockStore = HealthLockStore(),
        logStore: LogStore = LogStore()
    ) {
        self.deviceStore = deviceStore
        self.settingsStore = settingsStore
        self.pendingStore = pendingStore
        self.healthLockStore = healthLockStore
        self.logStore = logStore
        self.settings = settingsStore.load()
        self.knownDevices = deviceStore.all()
        self.log = logStore.load()
        self.pendingActions = pendingStore.all()
        self.ledger = UsageStore.load()
        migrateLegacyHistoryIfNeeded()
        // Any disconnect — ours or not — kills the cached transport, so the client
        // has to tell us rather than let every later read time out.
        client.onDisconnect = { [weak self] identifier, reason, wasIntentional in
            Task { @MainActor [weak self] in
                self?.handleDisconnect(identifier, reason: reason, wasIntentional: wasIntentional)
            }
        }
        // The device only advertises while it is awake, so an advertisement is the one
        // signal that a connection is possible right now.
        client.onSighting = { [weak self] identifier in
            Task { @MainActor [weak self] in
                self?.handleSighting(identifier)
            }
        }
        // iOS waking the app for a pending connect used to end in a log line and
        // nothing else: the app was handed a live device and went back to sleep
        // without reading it. This is the whole point of the background mode.
        client.onConnect = { [weak self] identifier in
            Task { @MainActor [weak self] in
                self?.handleConnect(identifier)
            }
        }
        // A device that stops completing encryption needs the four-second power
        // button, and nothing this app does will change that. Say it on the device row
        // instead of leaving it looking unreachable.
        client.onNeedsRestart = { [weak self] identifier in
            Task { @MainActor [weak self] in
                let id = identifier.uuidString
                self?.updateStatus(id) {
                    $0.isReachable = false
                    $0.lastError = "needs a restart: hold the power button for 4s"
                }
                self?.log(.warning, "The device stopped pairing; restart it", deviceID: id)
                self?.registerFailure(id)
            }
        }
        client.onLog = { [weak self] message in
            Task { @MainActor [weak self] in
                self?.log(.info, "BLE: \(message)", deviceID: nil)
            }
        }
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
            log(.success, "Paired \(known.displayName)", deviceID: known.id)
            await refresh(known.id)
        } catch {
            log(.failure, "Pairing failed: \(error)", deviceID: discovered.id.uuidString)
        }
    }

    func remove(id: String) {
        // A removed device keeps no link: nothing would ever read it again, and an
        // abandoned link is what leaves a device unreachable until it is restarted.
        if let uuid = UUID(uuidString: id) {
            Task { [weak self] in
                await self?.client.disconnectAndWait(uuid)
            }
        }
        liveDevices[id] = nil
        workChains[id]?.cancel()
        workChains[id] = nil
        statuses[id] = nil
        pendingActions = pendingStore.removeAll(for: id)
        healthLockStore.remove(deviceID: id)
        endHealthLockActivityIfUnlocked()
        knownDevices = deviceStore.remove(id: id)
        if settings.statisticsDeviceIDs.contains(id) {
            settings.statisticsDeviceIDs.removeAll { $0 == id }
        }
        log(.info, "Removed device", deviceID: nil)
    }

    func setAutoRefresh(_ enabled: Bool, for id: String) {
        guard let index = knownDevices.firstIndex(where: { $0.id == id }) else { return }
        knownDevices[index].isAutoRefreshEnabled = enabled
        deviceStore.save(knownDevices)
    }

    // MARK: - Reading

    /// Read every auto-refreshing device now.
    ///
    /// The one caller is a pull-to-refresh, which passes `force` because a person asking
    /// outranks a cooldown the app set for itself. Nothing else uses this: the automatic
    /// path is the advertisement, via `handleSighting`, and the refresh loop only re-reads
    /// devices that already have a link. Background wake-ups never come through here - they
    /// are driven by the pending connection iOS holds.
    func refreshAll(force: Bool = false) {
        let now = Date()
        for device in knownDevices where device.isAutoRefreshEnabled {
            if !force, let next = nextAttempt[device.id], next > now { continue }
            refresh(device.id)
        }
    }

    /// Queue a read cycle for one device.
    ///
    /// One pass per device at a time, enforced from the moment it is queued rather than
    /// from the moment it starts. A call that arrives while one is queued or running is
    /// remembered instead of dropped: the wake-up read is the one that matters, and
    /// throwing it away because a slow read happened to be in flight is how an afternoon
    /// of sticks went unrecorded.
    func refresh(_ id: String, mode: PassMode = .full) {
        guard passesInFlight[id] == nil else {
            needsRefresh[id] = needsRefresh[id] == .full || mode == .full ? .full : .counters
            return
        }
        let token = UUID()
        passesInFlight[id] = token
        enqueueWork(for: id) { [weak self] in
            await self?.performRefresh(id, mode: mode, token: token)
        }
    }

    private func performRefresh(_ id: String, mode: PassMode = .full, token: UUID) async {
        // Released before the queue drains `needsRefresh`, so a pass requested while this
        // one ran is allowed to enqueue when the chain empties. Only its own entry: a
        // reaped pass finishes long after its replacement took the gate.
        defer { if passesInFlight[id] == token { passesInFlight[id] = nil } }

        guard let known = knownDevices.first(where: { $0.id == id }) else { return }
        let started = Date()
        updateStatus(id) { $0.isBusy = true; $0.lastError = nil }
        refreshStarted[id] = started

        do {
            let device: IQOSDevice = try await connection(for: known)
            var status: DeviceStatus = statuses[id] ?? .unknown
            status.isReachable = true

            // The lock that has expired is a write, and a write needs no counters: doing it
            // here is what makes it survive a pass whose counter read fails. It used to sit
            // with the rest of the lock handling at the end, behind the throw below, so a
            // link that died mid-read left the device locked past its deadline until some
            // later pass happened to reach it.
            let unlocked = await unlockExpiredHealthLock(for: known, device: device)
            // A written flag ends the link, so nothing below it can answer. Skip straight to
            // the bookkeeping that marks this pass as done instead of spending the rest of
            // the window on timeouts against a device that is rebuilding its radio.
            if !unlocked {
                // Counters first, and the only reading that gets a second try.
                //
                // The IQOS turns its radio off while you smoke and only comes back for a
                // moment, so the pass has a short window. Everything below this is
                // cosmetic and will be there next time; this frame is the only one that
                // cannot be recovered, and when it was read last a missed reply silently
                // pushed the delta onto a much later read - stamped with that later time.
                if let diagnosis = await readCounters(device, id: id) {
                    status.temperature = diagnosis.temperature.map(Double.init)
                    await recordCounters(diagnosis, for: known)
                } else {
                    log(.warning, "Counters unreadable; sticks wait for the next read", deviceID: id)
                    // The link usually dies mid-read. Spending five more timeouts on
                    // settings nobody is waiting for just keeps the radio busy while the
                    // device is trying to sleep.
                    if let identifier = known.uuid, !client.isConnected(identifier) {
                        throw IQOSError.disconnected
                    }
                }
            }

            // The display-only readings wait for a pass that happens while the app is on
            // screen. A wake-up has seconds, and none of this can be missed: it is all
            // there next time the device is awake.
            if mode == .full, !unlocked {
                if let battery = try? await device.readBatteryLevel() {
                    status.battery = Int(battery)
                }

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
                // Serial, product code and firmware never change for a device. Re-reading
                // them every minute only spent the awake window on registers that could
                // each cost a timeout.
                if status.internalSerial == nil,
                   let serial = try? await device.readInternalSerial(), !serial.isEmpty {
                    status.internalSerial = serial
                }
                if status.productNumber == nil || status.firmware == nil,
                   let deviceStatus = try? await device.readDeviceStatus() {
                    status.productNumber = deviceStatus.productNumber
                    status.firmware = deviceStatus.stickFirmware.description
                }
                if let info = known.serialNumber.map({ $0 }) {
                    status.serialNumber = info
                } else {
                    status.serialNumber = await device.connectedDevice.deviceInfo.serialNumber
                }

                // The device is the authority on its own lock, and nothing was asking it.
                // Without this the row only ever learned the lock state from a write the
                // app had just made, so a health lock applied on a previous launch read as
                // "unlocked" for as long as the flag was in force.
                if known.model.supports(.deviceLock),
                   let locked = try? await device.readLockState() {
                    updateStatus(id) { $0.isLocked = locked }
                }
            }

            // Queued writes go first: applying the lock flag ends the link, so anything
            // still queued after it would fail for no reason. Both run in either mode -
            // a stick smoked while the app was away is exactly what the wake-up is for,
            // and the lock it triggers has to be applied before the link goes.
            if !unlocked {
                await drainPendingActions(for: known, device: device)
                await enforceHealthLock(for: known, device: device)
            }

            // Merge into the live status rather than writing this snapshot back over it.
            // The snapshot was taken before the connection, and the lock this pass applied,
            // the queued action it delivered and the lock flag it just read all updated the
            // published value meanwhile - writing the snapshot back silently undid them,
            // which is why the device row never showed itself as locked.
            updateStatus(id) { live in
                live.battery = status.battery
                live.brightnessPercent = status.brightnessPercent
                live.autoStart = status.autoStart
                live.flexPuff = status.flexPuff
                live.serialNumber = status.serialNumber
                live.internalSerial = status.internalSerial
                live.productNumber = status.productNumber
                live.firmware = status.firmware
                live.temperature = status.temperature
                live.isReachable = true
                live.lastRead = Date()
                live.isBusy = false
                live.lastError = nil
                live.healthLockDeadline = healthLockStore.state(for: id)
                    .flatMap { $0.isExpired() ? nil : $0.unlocksAt }
            }
            let elapsed = String(format: "%.1fs", Date().timeIntervalSince(started))
            if mode == .counters {
                log(.info, "Wake-up read in \(elapsed)", deviceID: id)
            } else {
                log(
                    .info,
                    "Read in \(elapsed): battery \(status.battery.map { "\($0)%" } ?? "?"), "
                        + "brightness \(status.brightnessPercent.map { "\($0)%" } ?? "?"), "
                        + "firmware \(status.firmware ?? "?")",
                    deviceID: id
                )
            }

            registerSuccess(id)

            if let index = knownDevices.firstIndex(where: { $0.id == id }) {
                knownDevices[index].lastSeen = Date()
                if let serial = status.internalSerial {
                    knownDevices[index].internalSerial = serial
                }
                deviceStore.save(knownDevices)
            }
            await endPass(id)
        } catch {
            liveDevices[id] = nil
            // The device tears the link down seconds after committing a lock flag and
            // then refuses connections for minutes. Treating that as a failure is what
            // drove the retry schedule into a storm it could never win.
            if let wrote = lastLockWrite[id], LinkPolicy.isRebuilding(afterLockWrite: wrote) {
                updateStatus(id) {
                    $0.isBusy = false
                    $0.isReachable = true
                    $0.lastError = nil
                }
                nextAttempt[id] = Date().addingTimeInterval(LinkPolicy.rebuildDelay)
                // A lock write is the one case where advertising does not mean "connect
                // now": the device is rebuilding its link and refuses everything for
                // minutes, so the sighting path has to wait that out too.
                nextSighting[id] = Date().addingTimeInterval(LinkPolicy.rebuildDelay)
                log(
                    .info,
                    "Lock written \(Int(Date().timeIntervalSince(wrote)))s ago; the device rebuilds"
                        + " its link, next attempt in \(Int(LinkPolicy.rebuildDelay / 60))m",
                    deviceID: id
                )
            } else {
                updateStatus(id) {
                    $0.isBusy = false
                    $0.isReachable = false
                    $0.lastError = Self.describe(error)
                }
                let elapsed = String(format: "%.1fs", Date().timeIntervalSince(started))
                log(.warning, "Unreachable after \(elapsed): \(Self.describe(error))", deviceID: id)
                registerFailure(id)
            }
            // A failed pass must not leave its half-open link behind either: that is
            // precisely the state the device cannot recover from on its own.
            await releaseLink(id)
        }
    }

    /// The counters frame, with one retry: the device answered a moment ago, so a
    /// single missing reply is worth asking again before writing the pass off.
    private func readCounters(_ device: IQOSDevice, id: String) async -> IQOSDiagnosticData? {
        for attempt in 1...2 {
            if let diagnosis = try? await device.readDiagnosis() {
                return diagnosis
            }
            if attempt == 1 {
                log(.info, "Counters read failed; asking again", deviceID: id)
            }
        }
        return nil
    }

    private func registerSuccess(_ id: String) {
        if let uuid = UUID(uuidString: id) {
            client.resetBackoff(uuid)
        }
        refreshStarted[id] = nil
        nextAttempt[id] = nil
        nextSighting[id] = nil
        guard retry[id]?.isHealthy != true else { return }
        retry[id] = RetrySchedule()
    }

    private func registerFailure(_ id: String) {
        refreshStarted[id] = nil
        var schedule = retry[id] ?? RetrySchedule()
        let delay = schedule.registerFailure()
        retry[id] = schedule
        nextAttempt[id] = Date().addingTimeInterval(delay)
        nextSighting[id] = Date().addingTimeInterval(
            RetrySchedule.sightingDelay(afterFailures: schedule.failures)
        )
        // Only the transition is interesting; a line per attempt would bury the log.
        if schedule.failures == 1 {
            log(.info, "Backing off \(Int(delay))s after a failed read", deviceID: id)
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
            name: known.displayName,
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

    /// Release the lock by hand, and with it the reminder about it.
    func releaseHealthLock(for id: String) {
        let state = healthLockStore.state(for: id)
        healthLockStore.remove(deviceID: id)
        if let state, !state.isExpired() {
            let releasedEarlyBy = state.unlocksAt.timeIntervalSinceNow
            if let known = knownDevices.first(where: { $0.id == id }) {
                ledger.recordEarlyUnlock(
                    id: id,
                    name: known.displayName,
                    model: known.model,
                    releasedEarlyBy: releasedEarlyBy
                )
                UsageStore.save(ledger)
            }
            log(.info, "Lock released \(Int(releasedEarlyBy / 60))m early", deviceID: id)
        }
        // The device keeps whatever flag it holds: the caller writes the unlock, and until
        // that read comes back the row must not claim the device is open.
        updateStatus(id) { $0.healthLockDeadline = nil }
        #if os(iOS)
        HealthLockNotifier.cancel(deviceID: id)
        // One activity carries every lock, so a release redraws it with what is left - and
        // when nothing is left it has to be ended here: `sync` deliberately never ends one.
        if healthLockStore.all().contains(where: { !$0.isExpired() }) {
            syncHealthLockActivity()
        } else {
            HealthLockActivities.end()
        }
        #endif
    }

    /// Redraw the island from what the store holds.
    ///
    /// Called after every change to a lock, never on a timer: the countdown itself is the
    /// system's, and the activity only needs the deadlines. An empty store draws nothing and
    /// ends nothing - see `HealthLockActivities.sync` for why that distinction is load-bearing.
    private func syncHealthLockActivity() {
        #if os(iOS)
        let locks = healthLockStore.all()
            .filter { !$0.isExpired() }
            .map { state in
                HealthLockAttributes.Lock(
                    deviceID: state.deviceID,
                    deviceName: knownDevices.first { $0.id == state.deviceID }?.displayName
                        ?? String(state.deviceID.prefix(8)),
                    deadline: state.unlocksAt,
                    // The same index `DevicesView` and the charts colour by.
                    colorIndex: knownDevices.firstIndex { $0.id == state.deviceID } ?? 0
                )
            }
        HealthLockActivities.sync(locks)
        #endif
    }

    /// The island goes when the last lock does, not when a read happens to see none.
    private func endHealthLockActivityIfUnlocked() {
        #if os(iOS)
        guard !healthLockStore.all().contains(where: { !$0.isExpired() }) else { return }
        HealthLockActivities.end()
        #endif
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
                if action == .lock || action == .unlock {
                    self.lastLockWrite[id] = Date()
                }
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
            await self.endPass(id)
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
        updateStatus(known.id) { $0.healthLockDeadline = deadline }
        syncHealthLockActivity()
        log(.info, "Health lock until \(deadline.formatted(date: .omitted, time: .shortened))", deviceID: known.id)
        #if os(iOS)
        Task { [weak self] in
            await HealthLockNotifier.announceLockStarted(deviceID: known.id, deviceName: known.displayName, deadline: deadline)
            await HealthLockNotifier.schedule(deviceID: known.id, deviceName: known.displayName, deadline: deadline)
            await self?.refreshNotificationNote(for: known.id)
        }
        #endif
        // Applied on this same connection, before the next read pass.
        enqueueWork(for: known.id) { [weak self] in
            await self?.enforceHealthLockNow(known.id)
        }
    }

    #if os(iOS)
    /// Record what is armed, so the export can answer "why did nothing arrive".
    private func refreshNotificationNote(for id: String) async {
        let note = await HealthLockNotifier.pending(deviceID: id)
        notificationNotes[id] = note
    }

    /// Ask for notification permission the first time the app runs with the health
    /// lock already on, for installs that turned it on before the ask moved - and then
    /// re-arm any reminder that is missing.
    ///
    /// A lock can outlive its reminder: it was armed while permission was still
    /// `.notDetermined` (the 00:15 lock in the diagnostics), or the app died between
    /// storing the lock and scheduling the notification. The lock is the durable thing,
    /// so the reminder is derived from it rather than trusted.
    private func askForNotificationsIfNeeded() {
        guard settings.healthLockEnabled else { return }
        Task { [weak self] in
            let allowed = await HealthLockNotifier.requestAuthorization()
            guard let self else { return }
            if allowed {
                if self.lastNotificationPermissionLogged != true {
                    self.log(.info, "Notifications allowed for the health lock", deviceID: nil)
                }
            } else {
                self.log(.warning, "Notifications refused; a lock will end silently", deviceID: nil)
            }
            self.lastNotificationPermissionLogged = allowed

            for device in self.knownDevices {
                await self.rearmReminderIfNeeded(for: device, allowed: allowed)
                await self.refreshNotificationNote(for: device.id)
            }
        }
    }

    /// Put back a deadline reminder that should exist and does not.
    private func rearmReminderIfNeeded(for device: KnownDevice, allowed: Bool) async {
        guard allowed,
              let state = healthLockStore.state(for: device.id),
              state.unlocksAt > Date() else { return }
        guard await !HealthLockNotifier.hasScheduledReminder(deviceID: device.id) else { return }
        log(.info, "Re-arming the lock reminder for \(device.displayName)", deviceID: device.id)
        await HealthLockNotifier.schedule(
            deviceID: device.id,
            deviceName: device.displayName,
            deadline: state.unlocksAt
        )
    }
    #endif

    /// Unlock a device whose health lock has expired.
    ///
    /// Split out of [`enforceHealthLock`] because it runs before the counter read: it is a
    /// write, the wake-up pass has seconds, and a counter read that fails must not cost the
    /// user another day of a lock that was due to lift.
    /// - Returns: whether the flag was written, in which case the link is already gone and
    ///   the rest of the pass has nothing left to talk to.
    @discardableResult
    private func unlockExpiredHealthLock(for known: KnownDevice, device: IQOSDevice) async -> Bool {
        guard let state = healthLockStore.state(for: known.id), state.isExpired() else { return false }
        do {
            try await device.unlock()
        } catch {
            log(.warning, "Health lock: \(Self.describe(error))", deviceID: known.id)
            return false
        }
        healthLockStore.remove(deviceID: known.id)
        // Deliberately not cancelling the deadline reminder here: this is the deadline,
        // so it is the one that has to be delivered.
        updateStatus(known.id) { $0.healthLockDeadline = nil; $0.isLocked = false }
        log(.success, "Health lock expired; unlocked", deviceID: known.id)
        #if os(iOS)
        // The reminder said when the lock lifts; this says it has. The device is only
        // unlocked by a pass that reaches it, which can be hours later.
        Task {
            await HealthLockNotifier.announceUnlocked(
                deviceID: known.id,
                deviceName: known.displayName
            )
        }
        #endif
        lastLockWrite[known.id] = Date()
        // The device rebuilds its link the moment the flag commits, so the rest of this
        // pass can only fail. Close the link ourselves instead of spending the pass on
        // timeouts it can no longer answer.
        await releaseLink(known.id)
        return true
    }

    /// Apply a health lock that is due: the device was used past its allowance.
    private func enforceHealthLock(for known: KnownDevice, device: IQOSDevice) async {
        guard let state = healthLockStore.state(for: known.id),
              !state.isExpired(), !state.isApplied else { return }
        do {
            try await device.lock()
        } catch {
            log(.warning, "Health lock: \(Self.describe(error))", deviceID: known.id)
            return
        }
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
            $0.healthLockDeadline = state.unlocksAt
        }
        log(.success, "Health lock applied", deviceID: known.id)
        lastLockWrite[known.id] = Date()
        // The device rebuilds its link the moment the flag commits, so the rest of this
        // pass can only fail. Close the link ourselves instead of spending the pass on
        // timeouts it can no longer answer.
        await releaseLink(known.id)
    }

    private func enforceHealthLockNow(_ id: String) async {
        guard let known = knownDevices.first(where: { $0.id == id }) else { return }
        guard let device = try? await connection(for: known) else {
            await releaseLink(id)
            return
        }
        // Both halves of the lock handling, in the order the pass runs them.
        if await unlockExpiredHealthLock(for: known, device: device) == false {
            await enforceHealthLock(for: known, device: device)
        }
        await endPass(id)
    }

    /// End a pass: hand the link back if the app is going away, keep it if it is on
    /// screen.
    ///
    /// Closing the link after every read is what made the app unusable in the
    /// foreground. Opening one costs 2 to 20 seconds against a device that only wakes
    /// when it is picked up, so every settings change - which needs a connection of its
    /// own - either waited that long or timed out into a queued action, while a pass
    /// every few seconds kept the device row busy and its controls disabled. A link is
    /// only a liability once the app is suspended, and `enterBackground` closes every
    /// one of them on the way out.
    private func endPass(_ id: String) async {
        guard isBackground else { return }
        await releaseLink(id)
    }

    /// Hand the link back now, whatever the app is doing.
    ///
    /// A link nobody services is the failure this app produces on its own: iOS suspends
    /// with the connection still open, stops answering the device, and the device is
    /// left holding a peer that never returns - which is the state it needs a power
    /// cycle to leave. Called on the way to the background, at the end of a background
    /// pass, and whenever a pass fails with a link in an unknown state.
    private func releaseLink(_ id: String) async {
        guard let uuid = UUID(uuidString: id) else { return }
        let wasOpen = client.isConnected(uuid)
        liveDevices[id] = nil
        await client.disconnectAndWait(uuid)
        if wasOpen {
            log(.info, "Link closed; the device is free for the next pass", deviceID: id)
        }
        rearmIfBackgrounded(uuid)
    }

    // MARK: - Background

    /// Called when the app goes to the background: close every live link, arm one
    /// pending connection per known device so iOS can wake the app when a device
    /// becomes reachable, and ask for an opportunistic refresh.
    ///
    /// The close is the point. Leaving the links up is what the device answers with a
    /// supervision timeout once iOS stops servicing them, and a device that timed out
    /// on a peer which never came back stays unreachable for tens of minutes - the
    /// restart the user has to do by hand.
    func enterBackground() {
        stopRefreshLoop()
        // Scanning is a foreground privilege and the wake-up path is a pending connect, so
        // the two never run together.
        client.stopWatching()
        // Every known device, not just the ones this object is holding a transport for: a
        // pass that was in flight when the app went away can leave a peripheral connected
        // with nothing cached behind it, and the one thing that must not survive this call
        // is an open link.
        let devices = Set(knownDevices.map(\.id)).union(liveDevices.keys)
        let armAfterwards = settings.backgroundRefreshEnabled
        Task { [weak self] in
            guard let self else { return }
            for id in devices {
                await self.releaseLink(id)
            }
            if armAfterwards {
                self.armPendingConnections()
            }
        }
        guard armAfterwards else { return }
        #if os(iOS)
        if let failure = BackgroundRefresh.schedule(earliestAfter: TimeInterval(settings.autoRefreshInterval)) {
            log(.warning, "Background refresh refused by iOS: \(failure)", deviceID: nil)
        } else {
            log(.info, "Background refresh requested", deviceID: nil)
        }
        #endif
        log(.info, "Background watching \(knownDevices.count) device(s)", deviceID: nil)
    }

    /// Called when the app returns: listen for the devices, retry what was deferred, and
    /// refresh whatever is still linked.
    func enterForeground() {
        // A lock armed before the app was killed is still on screen when it comes back.
        refreshStatusCache()
        // And so is its island, which the system may have dropped while the app was gone.
        syncHealthLockActivity()
        #if os(iOS)
        askForNotificationsIfNeeded()
        #endif
        // The loop is what tells a pass the app is on screen; one started before it
        // exists would read only the counters, the way a background wake-up does.
        startRefreshLoop()
        startWatching()
        drainAllPending()
        refreshConnected()
    }

    /// Listen for the known devices while the app is in front.
    ///
    /// A sleeping IQOS refuses connections outright - it does not advertise, so a connect
    /// simply times out - which makes a timer useless: it fired every minute into a device
    /// that was asleep, spent twenty seconds on the attempt, and backed off. The
    /// advertisement is the only signal that a link is possible, and reacting to it is
    /// what turns "the device was awake for two seconds" into a recorded stick.
    private func startWatching() {
        let identifiers = Set(knownDevices.filter(\.isAutoRefreshEnabled).compactMap(\.uuid))
        client.watch(identifiers: identifiers)
    }

    /// A known device is awake. Read it now, while it still is.
    ///
    /// This is the only path that opens a link on its own and the only signal that says a
    /// whole connection is possible - a sleeping IQOS does not advertise, so its window is
    /// exactly this. It was also the one path that ignored every backoff: a device that
    /// advertises while it refuses connections was attempted every ten seconds
    /// indefinitely, and each attempt counted as another failure.
    private func handleSighting(_ identifier: UUID) {
        let id = identifier.uuidString
        guard knownDevices.contains(where: { $0.id == id }) else { return }
        guard !client.isConnected(identifier) else { return }
        if let next = nextSighting[id], next > Date() { return }
        log(.info, "In range; reading it", deviceID: id)
        refresh(id, mode: .full)
    }

    /// Read the devices that already have a link.
    ///
    /// A link the device has not torn down yet is what the timer is still good for: a
    /// read costs nothing there, while a *connection* has to wait for an advertisement.
    private func refreshConnected() {
        for device in knownDevices where device.isAutoRefreshEnabled {
            guard let uuid = device.uuid, client.isConnected(uuid) else { continue }
            refresh(device.id)
        }
    }

    /// Poll the devices that are already linked. Opening a link is not this loop's job.
    func startRefreshLoop() {
        stopRefreshLoop()
        let interval = TimeInterval(max(settings.autoRefreshInterval, 30))
        refreshLoop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                self.reapStuckReads()
                self.refreshConnected()
            }
        }
        log(.info, "Refreshing linked devices every \(Int(interval))s while open", deviceID: nil)
    }

    /// Drop a read that has been running for far longer than any real pass.
    ///
    /// A continuation that never resumes never fails either, so its `performRefresh`
    /// stays in flight forever and the per-device chain queues everything behind it -
    /// which used to mean the device silently stopped being read for the rest of the
    /// session. The transport now ends its own continuations, and this is the backstop
    /// that guarantees the chain moves again.
    private func reapStuckReads() {
        let now = Date()
        for (id, started) in refreshStarted {
            let elapsed = now.timeIntervalSince(started)
            guard elapsed > 90, statuses[id]?.isBusy == true else { continue }
            log(.warning, "A read has been stuck for \(Int(elapsed))s; dropping it", deviceID: id)
            // The chain is being cut loose below, so the gate has to go with it: left
            // set, the device would never be allowed another pass.
            passesInFlight[id] = nil
            workChains[id]?.cancel()
            workChains[id] = nil
            refreshStarted[id] = nil
            updateStatus(id) {
                $0.isBusy = false
                $0.isReachable = false
                $0.lastError = "read timed out"
            }
            registerFailure(id)
            // The chain was cancelled, so it never reaches its own close: the link it
            // left half-open is released here instead.
            let stuck = id
            Task { [weak self] in
                await self?.releaseLink(stuck)
            }
        }
    }

    func stopRefreshLoop() {
        refreshLoop?.cancel()
        refreshLoop = nil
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
    ///
    /// Queued through `refresh` rather than called directly, so a foreground pass already
    /// holding that device's gate is not joined by a second one: the two would fight over
    /// the single connection slot the device has. Waiting on the chain keeps this body
    /// sequential, which is what a suspended app's few seconds want.
    func backgroundPass() async {
        log(.info, "Background pass started", deviceID: nil)
        for device in knownDevices where device.isAutoRefreshEnabled {
            refresh(device.id, mode: .counters)
            await workChains[device.id]?.value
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

    // MARK: - Multi-device queries for the statistics screen

    func totals(in interval: DateInterval, deviceIDs: Set<String>) -> UsageTotals {
        UsageQuery.totals(in: interval, deviceIDs: deviceIDs, ledger: ledger)
    }

    func stacked(
        _ dimension: UsageDimension,
        in interval: DateInterval,
        deviceIDs: Set<String>
    ) -> [StackedBucket] {
        UsageQuery.stackedBuckets(dimension, in: interval, deviceIDs: deviceIDs, ledger: ledger)
    }

    func insights(in interval: DateInterval, deviceIDs: Set<String>) -> UsageQuery.Insights {
        UsageQuery.insights(
            in: interval,
            deviceIDs: deviceIDs,
            ledger: ledger
        )
    }

    func reads(in interval: DateInterval, deviceIDs: Set<String>) -> [UsageQuery.ReadRow] {
        UsageQuery.reads(in: interval, deviceIDs: deviceIDs, ledger: ledger)
    }

    func statsRange(period: StatsPeriod, anchor: Date, customRange: DateInterval?) -> StatsRange? {
        StatsRange.make(period: period, anchor: anchor, customRange: customRange, ledger: ledger)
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

    /// The one place a transport is created, and therefore the one place that can
    /// notice a cached one is dead.
    ///
    /// A device that sleeps or drops the link leaves the transport intact but
    /// useless: writes to a disconnected peripheral do nothing, so every command
    /// times out and the device looks broken even after the phone reconnected it.
    /// Checking the connection first is what makes the second attempt work.
    private func connection(for known: KnownDevice) async throws -> IQOSDevice {
        guard let uuid = known.uuid else { throw IQOSError.deviceNotFound }

        if let live = liveDevices[known.id] {
            if client.isConnected(uuid) {
                return live
            }
            liveDevices[known.id] = nil
            log(.info, "Dropped a stale connection", deviceID: known.id)
        }

        let device = try await client.connectToKnownDevice(
            identifier: uuid,
            localName: known.name,
            timeout: 20
        )
        liveDevices[known.id] = device
        return device
    }

    /// A connection completed. If it was iOS waking us for a pending connect, the app
    /// is only awake for seconds: read the device now, before it is suspended again.
    private func handleConnect(_ identifier: UUID) {
        let id = identifier.uuidString
        guard knownDevices.contains(where: { $0.id == id }) else {
            // Nothing will ever read this link, and a link nobody closes is what leaves
            // the device believing its one connection slot is taken.
            client.disconnect(identifier)
            return
        }
        log(.info, "Connected\(liveDevices[id] == nil ? " in the background" : "")", deviceID: id)
        updateStatus(id) { $0.isReachable = true; $0.lastError = nil }
        // Deliberately no re-arm here. The read this schedules closes the link when it
        // is done and arms then, and arming now would cancel the connection the
        // wake-up was for.
        refresh(id, mode: isBackground ? .counters : .full)
    }

    private func handleDisconnect(_ identifier: UUID, reason: String?, wasIntentional: Bool) {
        let id = identifier.uuidString
        guard knownDevices.contains(where: { $0.id == id }) else { return }
        liveDevices[id] = nil
        // Closing the link ourselves is the normal end of a read now, so it must not
        // reach the device row as "unreachable": the app would look broken after every
        // successful pass.
        if !wasIntentional {
            updateStatus(id) {
                $0.isReachable = false
                $0.isBusy = false
                $0.lastError = reason.map { "disconnected: \($0)" } ?? "disconnected"
            }
            log(.info, "Connection lost", deviceID: id)
        }
        rearmIfBackgrounded(identifier)
    }

    /// Whether the app is away from the screen.
    ///
    /// `scenePhase` is not visible here, so the refresh loop decides it: it is cancelled
    /// on the way to the background and restarted on the way back.
    private var isBackground: Bool { refreshLoop == nil }

    /// Hand a device back to the system as a pending connect, but only while the app
    /// is in the background. In the foreground the refresh loop is the better poll,
    /// and an armed attempt would make every read adopt a connect it never issued.
    private func rearmIfBackgrounded(_ identifier: UUID) {
        guard LinkPolicy.shouldArmAfterPass(
            backgroundRefreshEnabled: settings.backgroundRefreshEnabled,
            autoRefreshEnabled: knownDevices.first(where: { $0.id == identifier.uuidString })?.isAutoRefreshEnabled == true,
            isBackground: isBackground
        ) else { return }
        client.armPendingConnection(identifier: identifier, localName: nil)
    }

    /// Set or clear the user's name for a device. The advertised name stays as it is:
    /// the scan fallback matches on it.
    func rename(_ id: String, to name: String?) {
        guard let index = knownDevices.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        knownDevices[index].customName = (trimmed?.isEmpty ?? true) ? nil : trimmed
        deviceStore.save(knownDevices)
        ledger.rename(id: id, to: knownDevices[index].displayName)
        UsageStore.save(ledger)
        log(.success, "Renamed to \(knownDevices[index].displayName)", deviceID: id)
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
            // A read requested while this one ran: run it now that the chain is empty.
            if let queued = self.needsRefresh.removeValue(forKey: id) {
                self.refresh(id, mode: queued)
            }
        }
    }

    private func updateStatus(_ id: String, _ transform: (inout DeviceStatus) -> Void) {
        var status = statuses[id] ?? .unknown
        transform(&status)
        statuses[id] = status
    }

    /// Seed the status rows, including the health lock.
    ///
    /// The lock lives in its own store and used to reach the screen only through a
    /// successful read, so after a relaunch the countdown stayed invisible until the
    /// device was reachable again - which is the one moment the app cannot create it.
    /// Reading the store here means a lock is on screen from the first frame, whether
    /// or not Bluetooth has anything to say.
    private func refreshStatusCache() {
        for device in knownDevices {
            var status = statuses[device.id] ?? .unknown
            if let lock = healthLockStore.state(for: device.id) {
                status.healthLockDeadline = lock.unlocksAt
                // A lock this app applied is still on the device, so the row has to say so
                // before the first read rather than after it.
                if lock.isApplied, !lock.isExpired() {
                    status.isLocked = true
                }
            }
            statuses[device.id] = status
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

    func log(_ kind: LogEntry.Kind, _ message: String, deviceID: String?) {
        // Console always; the buffer only for what stays useful later. Problems and
        // outcomes survive a relaunch, narration needs debug logging — so a user who
        // never turned it on still has evidence when something breaks.
        let entry = IQOSLogEntry(kind: kind, deviceID: deviceID, message: message)
        if kind.isAlwaysKept || settings.debugLoggingEnabled {
            log.insert(entry, at: 0)
            if log.count > LogStore.capacity {
                log.removeLast(log.count - LogStore.capacity)
            }
            logStore.append(entry)
        }
        print("[IQOS] \(kind.rawValue.uppercased()) \(deviceID.map { "(\($0.prefix(8))) " } ?? "")\(message)")
    }

    func clearLog() {
        logStore.clear()
        log = []
    }

    // MARK: - Backup

    /// One file with everything, for a new phone or before a reinstall.
    func makeBackupData() -> Data {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let payload = BackupPayload(
            appVersion: "\(version) (\(build))",
            ledger: ledger,
            devices: knownDevices,
            settings: settings,
            pendingActions: pendingActions
        )
        return payload.encoded()
    }

    /// Read a backup and either merge it into this install or replace it.
    ///
    /// Merge is the safe default after a reinstall: it never counts a day twice, and
    /// the other direction — throwing away what this phone recorded — needs the user
    /// to say so.
    func importBackup(from data: Data, replacing: Bool) throws -> BackupImportSummary {
        let payload = try BackupPayload.decode(data)
        var newLedger = replacing ? .empty : ledger
        var newDevices = replacing ? [] : knownDevices
        var newSettings = settings
        let summary = replacing
            ? payload.replacing(ledger: &newLedger, devices: &newDevices, settings: &newSettings)
            : payload.merged(into: &newLedger, devices: &newDevices)

        ledger = newLedger
        UsageStore.save(ledger)
        knownDevices = deviceStore.save(newDevices) ? newDevices.sorted { $0.addedAt < $1.addedAt } : knownDevices
        if replacing {
            settings = newSettings
            pendingActions = pendingStore.replaceAll(with: payload.pendingActions)
            healthLockStore.removeAll()
        }
        refreshStatusCache()
        log(.success, "Imported backup: \(summary.description)", deviceID: nil)
        return summary
    }

    /// Everything that would help someone else reproduce a problem, as plain text.
    ///
    /// One readable file rather than a zip: a serial number is easy to spot and strip
    /// before sending it.
    func exportDiagnostics() -> String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        func stamp(_ date: Date?) -> String {
            date?.formatted(date: .numeric, time: .standard) ?? "never"
        }
        var lines: [String] = [
            "IQ Tool diagnostics",
            "generated: \(stamp(Date()))",
            "app: \(version) (\(build))",
            "iOS: \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "",
            "settings",
            "  pack price: \(settings.packPrice) -> \(settings.perStickPrice) per stick",
            "  backfill answered: \(settings.hasOfferedBackfill)",
            "  background refresh: \(settings.backgroundRefreshEnabled), interval \(settings.autoRefreshInterval)s",
            "  health lock: \(settings.healthLockEnabled), \(settings.healthLockMinutes)m, max \(settings.healthLockMaximumMinutes)m",
            "  debug logging: \(settings.debugLoggingEnabled)",
            "",
            "devices (\(knownDevices.count))"
        ]
        for device in knownDevices {
            let status = statuses[device.id] ?? .unknown
            lines.append("  - \(device.displayName)")
            lines.append("    id: \(device.id)")
            lines.append("    advertised name: \(device.name)")
            lines.append("    model: \(device.model.rawValue)")
            lines.append("    serial: \(device.displaySerial ?? "not reported")")
            lines.append("    internal serial: \(device.internalSerial ?? "not reported")")
            lines.append("    product: \(status.productNumber ?? "not reported")")
            lines.append("    firmware: \(status.firmware ?? "not reported")")
            lines.append("    battery: \(status.battery.map(String.init) ?? "?")%, temperature: \(status.temperature.map { String(format: "%.1f", $0) } ?? "?")")
            lines.append("    reachable: \(status.isReachable), busy: \(status.isBusy)")
            lines.append("    last read: \(stamp(status.lastRead))")
            lines.append("    last error: \(status.lastError ?? "none")")
            lines.append("    auto refresh: \(device.isAutoRefreshEnabled), last seen: \(stamp(device.lastSeen))")
            // Whether a link is open right now decides everything else in this file,
            // and it was the one fact the export did not state.
            let linkState = device.uuid.map { client.isConnected($0) } == true ? "connected" : "closed"
            lines.append("    link: \(linkState)")
            if let wrote = lastLockWrite[device.id] {
                lines.append("    lock last written: \(stamp(wrote))")
            }
            if let schedule = retry[device.id], !schedule.isHealthy {
                lines.append("    retry: \(schedule.failures) failure(s), next attempt \(stamp(nextAttempt[device.id]))")
            }
            // The cooldown that actually decides whether an advertisement is acted on.
            // Without it, "the device was awake and nothing happened" had no explanation.
            if let next = nextSighting[device.id], next > Date() {
                lines.append("    sighting cooldown: \(Int(next.timeIntervalSinceNow))s left")
            }
            let lockLeft = status.healthLockDeadline.map {
                String(format: "%.0fs left, until %@", $0.timeIntervalSinceNow,
                       $0.formatted(date: .omitted, time: .shortened))
            } ?? "none"
            lines.append("    health lock: \(lockLeft)")
            #if os(iOS)
            lines.append("    lock reminder: \(notificationNotes[device.id] ?? "not checked yet")")
            #endif
        }
        lines.append("")
        lines.append("ledger")
        for device in ledger.devices {
            lines.append("  - \(device.name) (\(device.id))")
            lines.append("    lifetime: sticks \(device.lastCounters?.sticks ?? 0), puffs \(device.lastCounters?.puffs ?? 0), heating \(device.lastCounters?.heatingSeconds ?? 0)s")
            lines.append("    recorded: sticks \(device.totals.sticks), puffs \(device.totals.puffs), days \(device.days.count)")
            lines.append("    counters last read: \(stamp(device.lastReadAt))")
        }
        lines.append("")
        lines.append("pending actions (\(pendingActions.count))")
        for action in pendingActions {
            lines.append("  - \(action.deviceID): \(action.action.localizedSummary), \(action.attempts) attempt(s), last error: \(action.lastFailure ?? "none")")
        }
        lines.append("")
        lines.append("log (\(log.count) entries)")
        if !settings.debugLoggingEnabled {
            lines.append("  debug logging is off, so only earlier entries are listed")
        }
        for entry in log {
            let prefix = entry.deviceID.map { "(\($0.prefix(8))) " } ?? ""
            lines.append("  \(entry.date.formatted(date: .omitted, time: .standard)) [\(entry.kind.rawValue)] \(prefix)\(entry.message)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func describe(_ error: Error) -> String {
        if let described = (error as? LocalizedError)?.errorDescription {
            return described
        }
        return error.localizedDescription
    }
}
