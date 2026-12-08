#if canImport(CoreBluetooth)
import CoreBluetooth
import Foundation

public final class CoreBluetoothIQOSClient: NSObject, @unchecked Sendable {
    public private(set) var discoveredDevices: [IQOSDiscoveredDevice] = []

    /// A restore identifier is what lets iOS hand back the peripherals it was holding
    /// for us. Without it a system-terminated app comes back with no pending
    /// connections at all and silently stops noticing the device.
    static let restoreIdentifier = "iqos-tool.central"

    /// Built on first use, and thrown away and rebuilt by `resetCentral`.
    ///
    /// The comment on `stuckSince` used to promise that dropping this object's cache was
    /// "the part of restarting the app that actually fixed this". It is not: CoreBluetooth
    /// caches peripherals per manager, so `retrievePeripherals` handed the same wedged
    /// object straight back and only killing the process ever cleared it. The manager
    /// itself is the cache, so the manager is what has to be replaceable.
    private var centralStorage: CBCentralManager?
    private var centralManager: CBCentralManager {
        if let centralStorage { return centralStorage }
        let created = Self.makeCentral(delegate: self)
        centralStorage = created
        return created
    }
    private var scanContinuation: AsyncStream<IQOSDiscoveredDevice>.Continuation?
    private var scanSessionID: UUID?
    private var scanTimeoutTask: Task<Void, Never>?
    /// One outstanding connect per peripheral. A single slot made two devices
    /// mutually exclusive: the second one failed with "another connection is already
    /// in progress" and never recovered.
    private struct ConnectAttempt {
        let continuation: CheckedContinuation<Void, Error>
        let timeoutTask: Task<Void, Never>
    }

    private var connects: [UUID: ConnectAttempt] = [:]
    /// Called for every disconnect, including connections this object did not make,
    /// so the owner can drop its cached transport instead of timing out on it. The
    /// flag says the drop was asked for, which the owner must not report as a fault.
    public var onDisconnect: (@Sendable (UUID, String?, Bool) -> Void)?
    /// Every transport-level line, forwarded so it survives the app being killed.
    public var onLog: (@Sendable (String) -> Void)?
    /// Called when a connection completes, including the ones iOS made for us while
    /// the app was suspended.
    public var onConnect: (@Sendable (UUID) -> Void)?
    /// A known device just advertised, so it is awake and connectable right now.
    public var onSighting: (@Sendable (UUID) -> Void)?

    /// Log to the console and to whoever is listening.
    func note(_ message: String) {
        print("[IQOS BLE] \(message)")
        onLog?(message)
    }

    /// `state=1` answers nothing when the log is read a day later. The names are what
    /// make a run diagnosable: "connecting" that never becomes "connected" is the
    /// whole failure this client has to avoid getting stuck in.
    static func stateName(_ state: CBPeripheralState) -> String {
        switch state {
        case .disconnected: return "disconnected"
        case .connecting: return "connecting"
        case .connected: return "connected"
        case .disconnecting: return "disconnecting"
        @unknown default: return "unknown(\(state.rawValue))"
        }
    }

    /// The first block of a UUID, which is what the device list and the log both use.
    static func short(_ identifier: UUID) -> String {
        String(identifier.uuidString.prefix(8))
    }

    /// `state=5` is `.poweredOn`, and nothing else in the log said so.
    static func centralStateName(_ state: CBManagerState) -> String {
        switch state {
        case .poweredOn: return "powered on"
        case .poweredOff: return "powered off"
        case .unauthorized: return "unauthorized"
        case .unsupported: return "unsupported"
        case .resetting: return "resetting"
        case .unknown: return "unknown"
        @unknown default: return "unknown(\(state.rawValue))"
        }
    }
    private var peripherals: [UUID: CBPeripheral] = [:]
    /// Throttles the advertisement flood the duplicate-reporting scan produces.
    private var throttle = AdvertisementThrottle()
    /// Devices the app is listening for while it is on screen.
    private var watched: Set<UUID> = []
    /// When each watched device was last announced. One awake device advertises several
    /// times a second, and a pass per advertisement would be a connection storm.
    private var lastSighting: [UUID: Date] = [:]
    /// Long enough for a pass to finish, short enough to catch the next puff.
    static let sightingInterval: TimeInterval = 10
    /// One transport per peripheral, so a dropped link can fail the reads it left
    /// waiting. `CBPeripheralDelegate` never hears about disconnects - they arrive on
    /// the central - so this is the only path that can end a read that never answers.
    private var transports: [UUID: CoreBluetoothIQOSTransport] = [:]
    /// Peripherals whose pending connect is already held, so the per-pass re-arm
    /// stays quiet in the log while the attempt itself is never touched.
    private var armed: Set<UUID> = []
    /// When each peripheral last dropped, and how many times in a row. A connect
    /// issued straight back into a link the device just tore down is what leaves an
    /// IQOS unable to finish pairing until it is power-cycled.
    private var lastDisconnect: [UUID: Date] = [:]
    private var disconnectCount: [UUID: Int] = [:]
    /// Links this object tore down on purpose. A disconnect we asked for is not a
    /// device fault, so it must not start the re-arm cooldown or reach the device row
    /// as an error.
    private var intentional: Set<UUID> = []
    /// Peripherals to hand back to the system as a pending connect once our own
    /// cancel lands. iOS ignores a connect issued while the link is still tearing
    /// down, so the re-arm has to wait for the disconnect callback.
    private var armAfterDisconnect: Set<UUID> = []
    /// When each armed attempt was issued. An armed connect is left pending on purpose,
    /// but one whose callback never came is adopted by every later foreground pass,
    /// which waits out the full timeout on it and then finds it still armed - so that
    /// device is never actually reconnected until the app is restarted.
    private var armedAt: [UUID: Date] = [:]
    /// How long an armed attempt is still trusted to deliver its callback.
    static let armedLifetime: TimeInterval = 120
    /// When the cancel on a still-`.disconnecting` peripheral was last asked again.
    ///
    /// A `cancelPeripheralConnection` whose `didDisconnectPeripheral` never arrives leaves
    /// the peripheral in that state, and asking again buys nothing here: the diagnostics
    /// of 2026-12-08 show one device re-cancelled and then stuck for nineteen minutes while
    /// it advertised the whole time. Only `resetCentral` clears it.
    private var stuckSince: [UUID: Date] = [:]
    /// Long enough for a cancel that is going to land anyway, short enough to retry
    /// before the pass that is waiting on it gives up.
    static let disconnectGracePeriod: TimeInterval = 3
    /// When a central reset for a peripheral failed to clear it.
    ///
    /// The reset costs every other link in the app, so one that did not help must not be
    /// repeated: past this window the stack is wedged somewhere a new manager cannot
    /// reach, and reconnecting only tears down the devices that still work.
    private var resetVain: [UUID: Date] = [:]
    static let resetVainWindow: TimeInterval = 300
    /// Devices that answered a connect but never completed encryption. In practice
    /// they stay that way: retrying is what keeps them there.
    private var encryptionBlocked: Set<UUID> = []
    /// Told when a device cannot pair any more, so the UI can say so instead of
    /// leaving it looking merely unreachable.
    public var onNeedsRestart: (@Sendable (UUID) -> Void)?

    public override init() {
        super.init()
    }

    public func scan(timeout: TimeInterval = 8) -> AsyncStream<IQOSDiscoveredDevice> {
        AsyncStream { continuation in
            self.stopScan()

            let sessionID = UUID()
            self.scanSessionID = sessionID
            self.scanContinuation = continuation
            self.throttle.reset()

            continuation.onTermination = { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.finishScan(sessionID: sessionID, reason: "terminated")
                }
            }

            self.scanTimeoutTask = Task { [weak self] in
                guard let self else { return }
                do {
                    try await self.waitUntilPoweredOn()
                } catch {
                    note("Scan skipped: \(error)")
                    self.finishScan(sessionID: sessionID, reason: "unavailable")
                    return
                }

                guard self.scanSessionID == sessionID else { return }
                note("Scan started")
                self.centralManager.scanForPeripherals(
                    withServices: [CBUUID(string: IQOSProtocol.coreServiceUUID)],
                    options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
                )
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self.finishScan(sessionID: sessionID, reason: "timeout")
            }
        }
    }

    public func stopScan() {
        finishScan(sessionID: scanSessionID, reason: "caller")
    }

    /// Listen for these devices while the app is in front.
    ///
    /// A sleeping IQOS cannot be connected at all - the connect simply times out - so a
    /// timer is the wrong instrument: the only moment a link is possible is while the
    /// device advertises, which it does when it is picked up, puffed, or the power button
    /// is pressed. Scanning is allowed in the foreground only, and this is where that
    /// allowance is spent.
    public func watch(identifiers: Set<UUID>) {
        watched = identifiers
        lastSighting = [:]
        startWatchScan()
    }

    public func stopWatching() {
        watched = []
        lastSighting = [:]
        // The pairing screen runs its own scan; leave that one alone.
        guard scanSessionID == nil else { return }
        centralManager.stopScan()
    }

    private func startWatchScan() {
        guard !watched.isEmpty, scanSessionID == nil else { return }
        centralManager.scanForPeripherals(
            withServices: [CBUUID(string: IQOSProtocol.coreServiceUUID)],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
    }

    private func announceSighting(_ identifier: UUID) {
        let now = Date()
        if let last = lastSighting[identifier], now.timeIntervalSince(last) < Self.sightingInterval {
            return
        }
        lastSighting[identifier] = now
        onSighting?(identifier)
    }

    private func finishScan(sessionID: UUID?, reason: String) {
        guard let activeSessionID = scanSessionID, activeSessionID == sessionID else { return }
        scanTimeoutTask?.cancel()
        scanTimeoutTask = nil
        centralManager.stopScan()
        scanContinuation?.finish()
        scanContinuation = nil
        scanSessionID = nil
        // The pairing scan owns the radio while it runs; the watcher takes it back.
        startWatchScan()
        note("Scan stopped (\(reason))")
    }

    public func connect(to discoveredDevice: IQOSDiscoveredDevice, timeout: TimeInterval = 12) async throws -> IQOSDevice {
        try await waitUntilPoweredOn()
        note("Connect requested: \(Self.short(discoveredDevice.id))")

        guard let peripheral = peripherals[discoveredDevice.id] else {
            note("Connect failed: peripheral not found")
            throw IQOSError.deviceNotFound
        }

        let connected = try await connectPeripheral(peripheral, timeout: timeout)

        let transport = try await CoreBluetoothIQOSTransport(
            peripheral: connected,
            advertisedName: discoveredDevice.name,
            logSink: onLog
        )
        transports[connected.identifier] = transport
        note("Transport ready: \(Self.short(connected.identifier))")
        return IQOSDevice(transport: transport, identifier: connected.identifier, localName: connected.name)
    }

    /// Arm a connection attempt the system keeps pending.
    ///
    /// With the `bluetooth-central` background mode, iOS holds a pending connect
    /// while the app is suspended and wakes it when the peripheral appears. The
    /// IQOS only advertises while it is awake (a puff, a charger, a button), so
    /// arming one of these per known device is what turns "the app was closed" into
    /// "the app noticed the next time you used the device".
    @discardableResult
    public func armPendingConnection(identifier: UUID, localName: String?) -> Bool {
        let serviceUUID = CBUUID(string: IQOSProtocol.coreServiceUUID)
        let peripheral = peripherals[identifier]
            ?? centralManager.retrievePeripherals(withIdentifiers: [identifier]).first
            ?? centralManager.retrieveConnectedPeripherals(withServices: [serviceUUID])
                .first(where: { $0.identifier == identifier })

        guard let peripheral else {
            note("Cannot arm \(Self.short(identifier)): the system does not know this peripheral")
            return false
        }

        if encryptionBlocked.contains(identifier) {
            return false
        }
        if let last = lastDisconnect[identifier] {
            let cooldown = RetrySchedule.reconnectCooldown(
                afterDisconnects: disconnectCount[identifier] ?? 1
            )
            let waited = Date().timeIntervalSince(last)
            guard waited >= cooldown else {
                note("Not re-arming \(Self.short(identifier)): link dropped \(Int(waited))s of \(Int(cooldown))s ago")
                return false
            }
        }

        peripherals[identifier] = peripheral
        // Arming means "give this device back to the system and wake us when it
        // appears", and only an *established* link has to be given back: an idle one
        // left open is what the device answers with a supervision timeout.
        switch peripheral.state {
        case .connected:
            note("Handing \(Self.short(identifier)) back before arming: an idle link is what times the device out")
            // A connect issued now is dropped while the link tears down, so the re-arm
            // rides the disconnect callback instead.
            armAfterDisconnect.insert(identifier)
            disconnect(identifier)
        case .connecting:
            // An attempt is already in flight - this one, or a pass reading the device
            // right now. Cancelling it to re-arm starts the hand-back over, and the
            // disconnect that follows arms again: the two callbacks feed each other and
            // put 250 connect/cancel pairs into ten seconds of the diagnostics, which
            // is what leaves the device refusing connections until it is restarted.
            note("Not re-arming \(Self.short(identifier)): a connect is already in flight")
        case .disconnecting:
            // The cancel is landing; the callback re-arms when it arrives. If that
            // callback is the one that never arrives, `disconnect` is what asks again
            // after the grace period - arming alone would wait for it forever.
            armAfterDisconnect.insert(identifier)
            disconnect(identifier)
        default:
            centralManager.connect(peripheral, options: nil)
            if armed.insert(identifier).inserted {
                armedAt[identifier] = Date()
                note("Armed pending connect: \(Self.short(identifier)) (\(localName ?? "-"))")
            }
        }
        return true
    }

    /// Tear the link down on purpose.
    ///
    /// The app used to never disconnect: a link it opened stayed up until the device
    /// tore it down or iOS gave up on it, and it survived the app being killed. Those
    /// abandoned links are what leave an IQOS unreachable for tens of minutes - the
    /// device still believes it is connected, so its single connection slot is taken.
    /// Every path that finishes with a device must end here.
    public func disconnect(_ identifier: UUID) {
        let peripheral = peripherals[identifier]
            ?? centralManager.retrievePeripherals(withIdentifiers: [identifier]).first
        guard let peripheral else { return }

        if peripheral.state == .disconnected {
            finishDisconnect(identifier)
            return
        }

        intentional.insert(identifier)
        disarmed(identifier)

        // A cancel that is already landing needs nothing more: cancelling twice only
        // produces another callback for a link that is going away anyway. Asking again
        // after the grace period is the last cheap attempt; if that does not land either,
        // the next connect's `reclaim` replaces the manager instead.
        if peripheral.state == .disconnecting {
            let since = stuckSince[identifier] ?? Date()
            stuckSince[identifier] = since
            guard Date().timeIntervalSince(since) >= Self.disconnectGracePeriod else { return }
            note("Re-cancelling \(Self.short(identifier)): its disconnect never landed")
            centralManager.cancelPeripheralConnection(peripheral)
            return
        }

        // Read before the cancel: `state` turns `.disconnecting` the instant it is issued,
        // so sampling it afterwards stamped every line here "was disconnecting" about a
        // link that was up - the exact distinction this app has to be able to read back.
        let was = Self.stateName(peripheral.state)
        centralManager.cancelPeripheralConnection(peripheral)
        note("Disconnecting \(Self.short(identifier)) on purpose, was \(was)")
    }

    /// Close the link and wait for the system to confirm it, so the caller carries on
    /// with a device whose connection slot is genuinely free.
    public func disconnectAndWait(_ identifier: UUID) async {
        let peripheral = peripherals[identifier]
            ?? centralManager.retrievePeripherals(withIdentifiers: [identifier]).first
        guard let peripheral, peripheral.state != .disconnected else {
            finishDisconnect(identifier)
            return
        }
        disconnect(identifier)
        // Polled rather than awaited on a continuation: a cancel whose callback never
        // arrives would leave a continuation suspended for the life of the process,
        // and this runs on a device's serial work chain.
        if await waitUntilIdle(peripheral, timeout: 3) == false {
            note("The link to \(Self.short(identifier)) did not go idle in 3s; the next connect reclaims it")
        }
    }

    public func connectToKnownDevice(identifier: UUID, localName: String?, timeout: TimeInterval = 12) async throws -> IQOSDevice {
        try await waitUntilPoweredOn()
        note("Known device connect requested: \(Self.short(identifier))")

        let serviceUUID = CBUUID(string: IQOSProtocol.coreServiceUUID)
        var effectiveLocalName = localName
        var peripheral = peripherals[identifier]
            ?? centralManager.retrievePeripherals(withIdentifiers: [identifier]).first
            ?? centralManager.retrieveConnectedPeripherals(withServices: [serviceUUID]).first(where: { $0.identifier == identifier })

        if peripheral == nil,
           let discovered = await scanForKnownDevice(identifier: identifier, localName: localName, timeout: min(timeout, 5)) {
            effectiveLocalName = discovered.name ?? localName
            peripheral = peripherals[discovered.id]
        }

        guard let peripheral else {
            note("Known device connect failed: no peripheral for \(Self.short(identifier)) and the scan found none")
            throw IQOSError.deviceNotFound
        }

        peripherals[identifier] = peripheral

        let connected = peripheral.state == .connected ? peripheral : try await connectPeripheral(peripheral, timeout: timeout)

        let transport = try await CoreBluetoothIQOSTransport(
            peripheral: connected,
            advertisedName: effectiveLocalName,
            logSink: onLog
        )
        transports[connected.identifier] = transport
        note("Known device transport ready: \(Self.short(connected.identifier))")
        return IQOSDevice(transport: transport, identifier: connected.identifier, localName: connected.name ?? effectiveLocalName)
    }

    private func scanForKnownDevice(identifier: UUID, localName: String?, timeout: TimeInterval) async -> IQOSDiscoveredDevice? {
        note("Known device scan fallback started: \(identifier.uuidString)")
        for await discovered in scan(timeout: timeout) {
            if discovered.id == identifier {
                note("Known device found by identifier during scan fallback")
                stopScan()
                return discovered
            }

            guard let localName else { continue }
            let discoveredName = discovered.name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let savedName = localName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !savedName.isEmpty, discoveredName == savedName {
                note("Known device found by local name during scan fallback")
                stopScan()
                return discovered
            }
        }

        note("Known device scan fallback finished without match")
        return nil
    }

    private func waitUntilPoweredOn() async throws {
        // Bounded: a central stuck in `.unknown` — permission not granted yet, or a
        // Bluetooth stack that never resolves — used to hold the caller forever, and
        // with it that device's whole work chain. Failing lets the pass end and the
        // next one retry.
        let deadline = Date().addingTimeInterval(10)
        while centralManager.state == .unknown || centralManager.state == .resetting {
            guard Date() < deadline else {
                note("Bluetooth stayed unresolved for 10s; giving up this attempt")
                throw IQOSError.bluetoothUnavailable
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        guard centralManager.state == .poweredOn else {
            note("Bluetooth unavailable: \(Self.centralStateName(centralManager.state))")
            throw IQOSError.bluetoothUnavailable
        }
    }

    private func connectPeripheral(_ peripheral: CBPeripheral, timeout: TimeInterval) async throws -> CBPeripheral {
        if peripheral.state == .connected { return peripheral }

        // `.disconnecting` used to end the attempt here. A cancel whose callback never
        // arrives parks a peripheral in that state for the life of the process, so the
        // throw repeated on every pass and only restarting the app ever cleared it.
        var candidate = peripheral
        if candidate.state == .disconnecting {
            candidate = try await reclaim(candidate, because: "its last disconnect never landed")
        }
        // A `.connecting` peripheral with no attempt on record is a connect slot
        // nobody is watching. CoreBluetooth ignores a second `connect` for one, and
        // no callback ever arrives for the first: the caller waits out a full timeout
        // for nothing, which is most of the "cannot connect" time in the diagnostics.
        //
        // An armed attempt is the exception - that one is the background wake-up and
        // it is fine to wait on. Ours is not: clear it and issue a real connect.
        if candidate.state == .connecting,
           connects[candidate.identifier] == nil,
           !isLiveArmed(candidate.identifier) {
            note("Clearing a stale connect on \(Self.short(candidate.identifier)): nothing is waiting on it")
            candidate = try await reclaim(candidate, because: "a connect nothing is waiting on")
        }

        // A reset hands back the system's own handle, and the link may already be up on it:
        // `connect` on a connected peripheral is a callback nobody is waiting for.
        if candidate.state == .connected { return candidate }

        let identifier = candidate.identifier
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            guard connects[identifier] == nil else {
                continuation.resume(throwing: IQOSError.transport("already connecting to this device"))
                return
            }

            // Already pending, so the connect below would be ignored: register the
            // wait against the attempt that is in flight instead.
            let adopted = candidate.state == .connecting
            note("Central connect started: \(Self.short(identifier)), state=\(Self.stateName(candidate.state))")
            let timeoutTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                guard let self, !Task.isCancelled,
                      let attempt = self.connects.removeValue(forKey: identifier) else { return }
                // An armed pending connect is the wake-up iOS uses while the app is
                // suspended, so it is left alone. One this object issued for a
                // foreground pass is not: leaving it pending is exactly what made
                // every later attempt a silent no-op.
                if self.isLiveArmed(identifier) {
                    self.note("Connect timed out after \(Int(timeout))s: \(Self.short(identifier)); the armed attempt is kept")
                } else {
                    self.note("Connect timed out after \(Int(timeout))s: \(Self.short(identifier)); attempt cancelled")
                    self.intentional.insert(identifier)
                    self.centralManager.cancelPeripheralConnection(candidate)
                }
                attempt.continuation.resume(throwing: IQOSError.timeout)
            }
            connects[identifier] = ConnectAttempt(continuation: continuation, timeoutTask: timeoutTask)
            if !adopted {
                centralManager.connect(candidate)
            }
        }
        return candidate
    }

    /// Take a peripheral out of a link state nothing is going to end.
    ///
    /// A `cancelPeripheralConnection` whose `didDisconnectPeripheral` never arrives
    /// parks the object in `.disconnecting` forever, and a connect issued into that
    /// state is dropped by the system rather than queued. Re-cancelling does not land the
    /// missing callback - that was the old assumption, and 2026-12-08 is the diagnostics
    /// that disprove it: one device re-cancelled, then unreachable for nineteen minutes
    /// while it advertised every second. The object is cached by the manager that handed
    /// it out, so the object cannot be replaced on its own; `resetCentral` replaces the
    /// manager. That is the part of restarting the app that used to fix this.
    private func reclaim(_ peripheral: CBPeripheral, because reason: String) async throws -> CBPeripheral {
        let identifier = peripheral.identifier
        note("Reclaiming \(Self.short(identifier)), state=\(Self.stateName(peripheral.state)): \(reason)")
        intentional.insert(identifier)
        centralManager.cancelPeripheralConnection(peripheral)

        if await waitUntilIdle(peripheral) {
            stuckSince[identifier] = nil
            return peripheral
        }

        // A reset that already failed to clear this device is not worth repeating: it
        // drops every other link in the app, and the wedge it failed to clear is one no
        // new manager can reach either.
        if let vain = resetVain[identifier], Date().timeIntervalSince(vain) < Self.resetVainWindow {
            throw IQOSError.transport(Self.wedgedLinkDetail)
        }

        finishDisconnect(identifier)
        resetCentral(reason: "the link to \(Self.short(identifier)) never finished disconnecting")
        try await waitUntilPoweredOn()
        guard let fresh = systemPeripheral(for: identifier) else {
            throw IQOSError.deviceNotFound
        }
        peripherals[identifier] = fresh
        guard fresh.state != .disconnecting else {
            note("The new central manager still reports \(Self.short(identifier)) as \(Self.stateName(fresh.state))")
            resetVain[identifier] = Date()
            throw IQOSError.transport(Self.wedgedLinkDetail)
        }
        note("Reclaimed \(Self.short(identifier)): \(Self.stateName(fresh.state)) on a new central manager")
        return fresh
    }

    /// What a link still stuck after every in-process attempt says.
    ///
    /// The old text blamed the device ("restart the device"), and the diagnostics show the
    /// device advertising throughout, so users were sent to power-cycle hardware that was
    /// never at fault. This is the phone's Bluetooth stack, and by this point the only cure
    /// left is the one thing the app cannot do for them.
    static let wedgedLinkDetail =
        "this phone's Bluetooth stack is stuck on this device; turn Bluetooth off and on"

    /// Replace the central manager, which is what drops peripherals wedged in `.disconnecting`.
    ///
    /// CoreBluetooth caches a `CBPeripheral` per manager, so within one manager every
    /// `retrievePeripherals` call answers with the same object and the same wedged state.
    /// A new manager gets the system's own view again, which is why killing the app used
    /// to help. Everything the old manager owned dies with it, so its links and pending
    /// attempts are failed here instead of being left to time out.
    private func resetCentral(reason: String) {
        note("Resetting the central manager: \(reason)")
        finishScan(sessionID: scanSessionID, reason: "central reset")
        centralStorage?.delegate = nil
        centralStorage?.stopScan()
        // Released before the replacement is built, so the restore identifier is never
        // held by two managers at once.
        centralStorage = nil
        dropEveryLink(reason: "the central manager was reset")
        centralStorage = Self.makeCentral(delegate: self)
    }

    private static func makeCentral(delegate: CBCentralManagerDelegate) -> CBCentralManager {
        CBCentralManager(
            delegate: delegate,
            queue: nil,
            options: [CBCentralManagerOptionRestoreIdentifierKey: restoreIdentifier]
        )
    }

    /// The system's own handle for a peripheral.
    ///
    /// Only a different answer after `resetCentral`: within one manager this is the cached
    /// object, wedged or not.
    private func systemPeripheral(for identifier: UUID) -> CBPeripheral? {
        centralManager.retrievePeripherals(withIdentifiers: [identifier]).first
            ?? centralManager.retrieveConnectedPeripherals(
                withServices: [CBUUID(string: IQOSProtocol.coreServiceUUID)]
            ).first(where: { $0.identifier == identifier })
    }

    /// Wait for a cancellation to land, so the next `connect` is not the one iOS
    /// throws away while the old link is still tearing down.
    private func waitUntilIdle(_ peripheral: CBPeripheral, timeout: TimeInterval = 2) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while peripheral.state == .connecting || peripheral.state == .disconnecting {
            guard Date() < deadline else { return false }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return true
    }

    /// Whether an armed attempt is still young enough to deliver its connect callback.
    ///
    /// Past `armedLifetime` the entry is dropped on sight: an armed connect whose
    /// callback never came would otherwise be adopted by every foreground pass, which
    /// waits out the full timeout and leaves the entry in place - the device is then
    /// never actually reconnected, and nothing in the log says why.
    private func isLiveArmed(_ identifier: UUID) -> Bool {
        guard armed.contains(identifier) else { return false }
        guard let armedWhen = armedAt[identifier] else { return false }
        guard Date().timeIntervalSince(armedWhen) < Self.armedLifetime else {
            note("Forgetting an armed connect on \(Self.short(identifier)): it never delivered")
            disarmed(identifier)
            return false
        }
        return true
    }

    /// Clear the armed mark and the stamp that dates it together: one without the other
    /// either trusts an attempt forever or expires one that is still worth waiting on.
    private func disarmed(_ identifier: UUID) {
        armed.remove(identifier)
        armedAt[identifier] = nil
    }

    private func disarmedAll() {
        armed.removeAll()
        armedAt.removeAll()
    }

    /// Whether CoreBluetooth still holds a live connection to this peripheral.
    ///
    /// The owner of a cached transport has to ask: writing to a disconnected
    /// peripheral does nothing at all, which is indistinguishable from "the device
    /// ignored us" until every single command has timed out.
    public func isConnected(_ identifier: UUID) -> Bool {
        let known = peripherals[identifier]
            ?? centralManager.retrievePeripherals(withIdentifiers: [identifier]).first
        return known?.state == .connected
    }
}

extension CoreBluetoothIQOSClient: CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        note("Central state: \(Self.centralStateName(central.state))")
        // A scan does not survive the stack going away, and the device is only reachable
        // while it advertises: without this the app went quiet for good after Bluetooth
        // was toggled.
        if central.state == .poweredOn { startWatchScan() }
        // Nothing kept per peripheral survives a stack reset: those objects belong to a
        // manager that no longer exists, and their last state is exactly what wedges
        // them. An attempt still waiting on one is worse - no callback can arrive for it
        // any more, so its device's work chain would sit there for the session.
        switch central.state {
        case .poweredOff, .resetting, .unauthorized, .unsupported:
            dropEveryLink(reason: Self.centralStateName(central.state))
        default:
            break
        }
    }

    private func dropEveryLink(reason: String) {
        let pending = connects
        connects.removeAll()
        for (identifier, attempt) in pending {
            attempt.timeoutTask.cancel()
            attempt.continuation.resume(throwing: IQOSError.bluetoothUnavailable)
            note("Dropped the attempt on \(Self.short(identifier)): \(reason)")
        }
        // The owner keeps a cached device per link, and those transports are dead with the
        // manager that made them: leaving them in place costs one pass of timeouts on every
        // other device before `connection(for:)` notices and rebuilds it.
        let linked = Array(transports)
        transports.removeAll()
        for (identifier, transport) in linked {
            transport.invalidate(IQOSError.bluetoothUnavailable)
            onDisconnect?(identifier, reason, true)
        }
        peripherals.removeAll()
        disarmedAll()
        armAfterDisconnect.removeAll()
        intentional.removeAll()
        stuckSince.removeAll()
        lastSighting = [:]
    }

    public func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let name = peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String
        guard (name ?? "").uppercased().contains("IQOS") else { return }

        peripherals[peripheral.identifier] = peripheral
        let device = IQOSDiscoveredDevice(
            id: peripheral.identifier,
            name: name,
            model: IQOSDeviceModel(localName: name),
            rssi: RSSI.intValue
        )

        // Keep the stored list fresh from every advertisement, and react to one only when
        // it is a device the app is waiting for: an awake IQOS is only connectable for as
        // long as it keeps advertising.
        if let index = discoveredDevices.firstIndex(where: { $0.id == device.id }) {
            discoveredDevices[index] = device
        } else {
            discoveredDevices.append(device)
        }
        if watched.contains(device.id) {
            announceSighting(device.id)
        }

        // `CBCentralManagerScanOptionAllowDuplicatesKey` reports the same peripheral on
        // every advertisement, roughly every 50-100 ms. Only publish news: a new device,
        // or an RSSI that moved after a settling delay. Logging each one buried the 600
        // lines the diagnostics export keeps, which is how a whole morning of evidence
        // disappeared behind advertisements.
        guard throttle.shouldPublish(id: device.id, rssi: device.rssi, at: Date()) else { return }
        note("Discovered \(Self.short(device.id)): \(name ?? "no name"), rssi \(device.rssi)")
        scanContinuation?.yield(device)
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        let identifier = peripheral.identifier
        // The attempt is no longer pending, whichever path set it up.
        disarmed(identifier)
        if let attempt = connects.removeValue(forKey: identifier) {
            note("Central connected: \(Self.short(identifier))")
            attempt.timeoutTask.cancel()
            attempt.continuation.resume()
            // The pass that asked for this connect reads the device itself. Announcing
            // it as a wake-up scheduled a second pass on top of the first, and that pass
            // announced another: the app held a link and never stopped reading, which is
            // what the device row showed as permanently busy.
            return
        }
        // A connection this object did not ask for: the pending connect iOS held for us
        // while the app was suspended. Nobody is awaiting it, so announce it.
        note("Central connected (armed while the app was away): \(Self.short(identifier))")
        onConnect?(identifier)
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let identifier = peripheral.identifier
        note("Central failed to connect: \(Self.short(identifier)), \(Self.logDescription(error))")
        lastDisconnect[identifier] = Date()
        disconnectCount[identifier, default: 0] += 1
        // The link came up but the device never finished pairing. It stays that way
        // until it is restarted, and retrying is what keeps it stuck: stop, and say so.
        if (error as? CBError)?.code == .encryptionTimedOut {
            encryptionBlocked.insert(identifier)
            note("Device needs a restart: \(Self.short(identifier)) would not complete encryption")
            onNeedsRestart?(identifier)
        }
        guard let attempt = connects.removeValue(forKey: identifier) else { return }
        attempt.timeoutTask.cancel()
        attempt.continuation.resume(throwing: error ?? IQOSError.transport("failed to connect"))
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let identifier = peripheral.identifier
        note("Central disconnected: \(Self.short(identifier)), \(Self.logDescription(error))")
        disarmed(identifier)
        // The link ended, so nothing about it is stuck any more: the next reconnect gets a
        // full grace period instead of starting out already expired, and a wedged state that
        // a reset could not clear is worth trying again now that the link is gone.
        stuckSince[identifier] = nil
        resetVain[identifier] = nil
        let wasIntentional = intentional.remove(identifier) != nil
        // A drop we asked for says nothing about the device: counting it would drive
        // the re-arm cooldown up (15s doubling to 300s) for links that never failed.
        if !wasIntentional {
            lastDisconnect[identifier] = Date()
            disconnectCount[identifier, default: 0] += 1
        }
        if let attempt = connects.removeValue(forKey: identifier) {
            attempt.timeoutTask.cancel()
            attempt.continuation.resume(throwing: error ?? IQOSError.transport("disconnected while connecting"))
        }
        // End every read this link left waiting before telling anyone the link is
        // gone. A continuation that outlives its connection never resumes: the read
        // above it blocks that device's serial work chain for the rest of the
        // session, and every later attempt is dropped without a log line.
        transports.removeValue(forKey: identifier)?
            .invalidate(error ?? IQOSError.transport("the device disconnected"))
        // An established connection also ends here, and the owner has to hear about
        // it: its cached transport is dead and every later command would time out.
        onDisconnect?(identifier, Self.logDescription(error), wasIntentional)
        if armAfterDisconnect.remove(identifier) != nil {
            reissuePendingConnect(identifier)
        }
    }

    /// Hand a peripheral back to the system as a pending connect after our own
    /// cancel landed, which is the only moment iOS accepts one.
    private func reissuePendingConnect(_ identifier: UUID) {
        guard !encryptionBlocked.contains(identifier) else { return }
        guard let peripheral = peripherals[identifier]
            ?? centralManager.retrievePeripherals(withIdentifiers: [identifier]).first else { return }
        centralManager.connect(peripheral, options: nil)
        if armed.insert(identifier).inserted {
            armedAt[identifier] = Date()
            note("Armed pending connect: \(Self.short(identifier)) (after our own disconnect)")
        }
    }

    /// Drop everything kept for one peripheral.
    ///
    /// Called when the system confirms the link is gone, and when the cached object has
    /// to be thrown away because its disconnect never landed. Either way none of this
    /// state may outlive the link: a stale `peripherals` entry is what made a single
    /// lost callback unrecoverable without restarting the app, and a pending attempt
    /// left behind stalls that device's whole work chain.
    private func finishDisconnect(_ identifier: UUID) {
        disarmed(identifier)
        armAfterDisconnect.remove(identifier)
        intentional.remove(identifier)
        stuckSince[identifier] = nil
        peripherals.removeValue(forKey: identifier)
        transports.removeValue(forKey: identifier)?
            .invalidate(IQOSError.transport("the device is not connected"))
        guard let attempt = connects.removeValue(forKey: identifier) else { return }
        attempt.timeoutTask.cancel()
        attempt.continuation.resume(throwing: IQOSError.transport("the link was torn down"))
    }

    /// iOS handing back the peripherals it kept for us after terminating the app.
    public func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        let restored = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? []
        for peripheral in restored {
            peripherals[peripheral.identifier] = peripheral
            note("Restored peripheral: \(Self.short(peripheral.identifier)), state=\(Self.stateName(peripheral.state))")
            if peripheral.state == .connected {
                // Woken with a live link: read it now, the app has seconds.
                onConnect?(peripheral.identifier)
            }
        }
    }

    /// Forget the drop and encryption history. A read that worked is proof the device
    /// is healthy again, whatever its last link did.
    public func resetBackoff(_ identifier: UUID) {
        lastDisconnect[identifier] = nil
        disconnectCount[identifier] = nil
        encryptionBlocked.remove(identifier)
        resetVain[identifier] = nil
    }

    /// Stable ASCII for a CoreBluetooth error.
    ///
    /// `localizedDescription` follows the phone's language, so the same failure read
    /// as Chinese in one export and Russian in the next, and neither could be matched
    /// against anything. The codes are what matter here.
    static func logDescription(_ error: Error?) -> String {
        guard let error else { return "none" }
        let nsError = error as NSError
        guard nsError.domain == CBErrorDomain, let code = CBError.Code(rawValue: nsError.code) else {
            return nsError.localizedDescription
        }
        switch code {
        case .connectionTimeout: return "connection timed out (Code=6)"
        case .peripheralDisconnected: return "device disconnected (Code=7)"
        case .encryptionTimedOut: return "encryption timed out (Code=15)"
        case .operationCancelled: return "cancelled (Code=5)"
        case .connectionFailed: return "connection failed (Code=10)"
        case .peerRemovedPairingInformation: return "pairing removed (Code=14)"
        default: return "bluetooth error \(nsError.code)"
        }
    }
}

public final class CoreBluetoothIQOSTransport: NSObject, IQOSTransport, @unchecked Sendable {
    public private(set) var model: IQOSDeviceModel = .unknown
    public private(set) var deviceInfo = IQOSDeviceInfo()

    private let peripheral: CBPeripheral
    private let advertisedName: String?
    private let logSink: (@Sendable (String) -> Void)?
    private var batteryCharacteristic: CBCharacteristic?
    private var scpControlCharacteristic: CBCharacteristic?
    /// Reads in flight, keyed by characteristic, each tagged with its own attempt.
    ///
    /// The tag is not decoration. A timeout task that is cancelled still runs: `Task.sleep`
    /// throws at once, `try?` swallows it, and the body carries on to whatever is stored
    /// now. Untagged, the timer of a read that already answered removed and failed the
    /// continuation of the *next* read of the same characteristic.
    private var readContinuations: [CBUUID: (id: UUID, continuation: CheckedContinuation<[UInt8], Error>)] = [:]
    private var pendingReply: PendingReply?
    /// The write in flight, with the same attempt tag and for the same reason.
    private var writeContinuation: (id: UUID, continuation: CheckedContinuation<Void, Error>)?
    /// Notifications are fragments: a block reply is longer than the ATT payload and
    /// the device splits it, so the pieces are joined here before anything parses.
    private var fragments = IQOSFragmentBuffer()

    /// A command awaiting the notification carrying its register reply.
    ///
    /// A read waits for a frame and fails on timeout. A write waits for the
    /// device's verdict and treats silence as acceptance, because the firmware
    /// only speaks up when it refuses.
    private struct PendingReply {
        /// Which attempt this is. See `readContinuations`.
        let id: UUID
        let register: UInt16
        let continuation: CheckedContinuation<IQOSFrame?, Error>
        let timeoutTask: Task<Void, Never>
        let timeoutIsReply: Bool
    }
    private var writeTimeoutTask: Task<Void, Never>?
    private var discoveryContinuation: CheckedContinuation<Void, Error>?

    public init(
        peripheral: CBPeripheral,
        advertisedName: String? = nil,
        logSink: (@Sendable (String) -> Void)? = nil
    ) async throws {
        self.peripheral = peripheral
        self.advertisedName = advertisedName
        self.logSink = logSink
        super.init()
        peripheral.delegate = self
        try await discover()
    }

    public func readBatteryLevel() async throws -> UInt8 {
        guard let characteristic = batteryCharacteristic else {
            throw IQOSError.characteristicNotFound(IQOSProtocol.batteryCharacteristicUUID)
        }
        let frame = try await read(characteristic)
        guard frame.count >= 3 else {
            throw IQOSError.protocolDecode("battery characteristic frame too short to extract level")
        }
        return frame[2]
    }

    public func request(
        _ command: [UInt8],
        register: Register,
        timeout: TimeInterval = 5
    ) async throws -> IQOSFrame {
        guard let frame = try await exchange(
            command,
            register: register,
            timeout: timeout,
            timeoutIsReply: false
        ) else {
            throw IQOSError.timeout
        }
        return frame
    }

    /// Send a write and wait for the device's verdict on the same register.
    public func write(
        _ command: [UInt8],
        register: Register,
        timeout: TimeInterval = 1.5
    ) async throws {
        guard let verdict = try await exchange(
            command,
            register: register,
            timeout: timeout,
            timeoutIsReply: true
        ) else {
            return
        }
        try Self.throwIfRefused(verdict, command: command)
    }

    static func throwIfRefused(_ frame: IQOSFrame, command: [UInt8]) throws {
        guard let code = frame.rejectionCode else { return }
        let register = String(format: "0x%02X", frame.register)
        throw IQOSError.unsupported(
            String(
                format: "the device refused %@ (0x%02X) on register %@",
                command.map { String(format: "%02X", $0) }.joined(separator: " "),
                code,
                register
            )
        )
    }

    private func exchange(
        _ command: [UInt8],
        register: Register,
        timeout: TimeInterval,
        timeoutIsReply: Bool
    ) async throws -> IQOSFrame? {
        let address = register.address
        return try await withCheckedThrowingContinuation { continuation in
            if pendingReply != nil {
                continuation.resume(throwing: IQOSError.transport("another request is already waiting for a response"))
                return
            }

            let id = UUID()
            let timeoutTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                guard let self, let pending = self.pendingReply, pending.id == id else { return }
                self.pendingReply = nil
                if timeoutIsReply {
                    // Nothing came back: the device did not object to the write.
                    pending.continuation.resume(returning: nil)
                } else {
                    pending.continuation.resume(throwing: IQOSError.timeout)
                }
            }
            pendingReply = PendingReply(
                id: id,
                register: address,
                continuation: continuation,
                timeoutTask: timeoutTask,
                timeoutIsReply: timeoutIsReply
            )

            Task {
                do {
                    try await self.send(command)
                } catch {
                    self.failPendingReply(error, id: id)
                }
            }
        }
    }

    /// Fail this attempt's reply, and only this one.
    ///
    /// Untagged, a write that failed late closed the reply of the request that had already
    /// replaced it: the pass above reported a timeout for a command the device was still
    /// going to answer, and its frame then arrived with nothing to hand it to.
    private func failPendingReply(_ error: Error, id: UUID) {
        guard let pending = pendingReply, pending.id == id else { return }
        pendingReply = nil
        pending.timeoutTask.cancel()
        pending.continuation.resume(throwing: error)
    }

    public func send(_ command: [UInt8]) async throws {
        guard let characteristic = scpControlCharacteristic else {
            throw IQOSError.characteristicNotFound(IQOSProtocol.scpControlCharacteristicUUID)
        }
        try requireConnected()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            if writeContinuation != nil {
                continuation.resume(throwing: IQOSError.transport("another write is already in progress"))
                return
            }

            let id = UUID()
            writeContinuation = (id, continuation)
            writeTimeoutTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, let write = self.writeContinuation, write.id == id else { return }
                self.writeContinuation = nil
                self.writeTimeoutTask = nil
                write.continuation.resume(throwing: IQOSError.timeout)
            }
            // A new command starts a new reply. Anything still buffered belongs to the
            // request that timed out, and appending to it would corrupt this one.
            self.fragments.reset()
            peripheral.writeValue(Data(command), for: characteristic, type: .withResponse)
        }
    }

    /// Everything on this transport is dead once the connection is gone, so say so
    /// immediately instead of letting each command time out on its own.
    private func requireConnected() throws {
        guard peripheral.state == .connected else {
            throw IQOSError.transport("device not connected")
        }
    }

    private func discover() async throws {
        try requireConnected()
        try await withCheckedThrowingContinuation { continuation in
            discoveryContinuation = continuation
            // A peripheral that accepts the connect but never answers the service
            // query would otherwise hold this continuation, and the device's whole
            // work chain behind it, forever.
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard let self, let pending = self.discoveryContinuation else { return }
                self.discoveryContinuation = nil
                pending.resume(throwing: IQOSError.timeout)
            }
            peripheral.discoverServices([
                CBUUID(string: IQOSProtocol.deviceInfoServiceUUID),
                CBUUID(string: IQOSProtocol.coreServiceUUID)
            ])
        }
        model = IQOSDeviceModel(localName: peripheral.name ?? advertisedName)
    }

    private func read(_ characteristic: CBCharacteristic, timeout: TimeInterval = 5) async throws -> [UInt8] {
        try requireConnected()
        let uuid = characteristic.uuid
        return try await withCheckedThrowingContinuation { continuation in
            let id = UUID()
            readContinuations[uuid] = (id, continuation)
            // `readValue` has no answer guarantee: a device that sleeps mid-read
            // simply never replies. Without this the continuation had no ending at
            // all, since nothing else can reach it.
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                guard let self, let pending = self.readContinuations[uuid], pending.id == id else { return }
                self.readContinuations[uuid] = nil
                pending.continuation.resume(throwing: IQOSError.timeout)
            }
            peripheral.readValue(for: characteristic)
        }
    }

    /// Fail everything this transport is waiting for.
    ///
    /// The central calls this the moment the link drops. Every continuation stored
    /// here belongs to a caller that would otherwise wait forever: reads, the write
    /// verdict, the register reply and the service discovery. One of those left
    /// pending is enough to stall that device for the rest of the session.
    func invalidate(_ error: Error) {
        if let pending = pendingReply {
            pendingReply = nil
            pending.timeoutTask.cancel()
            pending.continuation.resume(throwing: error)
        }
        let reads = readContinuations
        readContinuations.removeAll()
        fragments.reset()
        for (_, read) in reads {
            read.continuation.resume(throwing: error)
        }
        if let write = writeContinuation {
            writeContinuation = nil
            writeTimeoutTask?.cancel()
            writeTimeoutTask = nil
            write.continuation.resume(throwing: error)
        }
        if let continuation = discoveryContinuation {
            discoveryContinuation = nil
            continuation.resume(throwing: error)
        }
        note("Transport invalidated: \(error)")
    }
}

extension CoreBluetoothIQOSTransport: CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error {
            discoveryContinuation?.resume(throwing: error)
            discoveryContinuation = nil
            return
        }

        for service in peripheral.services ?? [] {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if let error {
            discoveryContinuation?.resume(throwing: error)
            discoveryContinuation = nil
            return
        }

        for characteristic in service.characteristics ?? [] {
            switch characteristic.uuid {
            case CBUUID(string: IQOSProtocol.batteryCharacteristicUUID):
                batteryCharacteristic = characteristic
            case CBUUID(string: IQOSProtocol.scpControlCharacteristicUUID):
                scpControlCharacteristic = characteristic
                peripheral.setNotifyValue(true, for: characteristic)
            case CBUUID(string: IQOSProtocol.modelNumberCharacteristicUUID),
                CBUUID(string: IQOSProtocol.serialNumberCharacteristicUUID),
                CBUUID(string: IQOSProtocol.softwareRevisionCharacteristicUUID),
                CBUUID(string: IQOSProtocol.manufacturerNameCharacteristicUUID):
                peripheral.readValue(for: characteristic)
            default:
                break
            }
        }

        if batteryCharacteristic != nil, scpControlCharacteristic != nil {
            discoveryContinuation?.resume()
            discoveryContinuation = nil
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if let read = readContinuations.removeValue(forKey: characteristic.uuid) {
            if let error {
                read.continuation.resume(throwing: error)
            } else {
                read.continuation.resume(returning: [UInt8](characteristic.value ?? Data()))
            }
            return
        }

        if characteristic.uuid == CBUUID(string: IQOSProtocol.scpControlCharacteristicUUID) {
            handleNotification([UInt8](characteristic.value ?? Data()))
            return
        }
        guard let value = characteristic.value.flatMap({ String(data: $0, encoding: .utf8) }) else {
            return
        }
        let trimmed = value.trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
        switch characteristic.uuid {
        case CBUUID(string: IQOSProtocol.modelNumberCharacteristicUUID):
            deviceInfo.modelNumber = trimmed
        case CBUUID(string: IQOSProtocol.serialNumberCharacteristicUUID):
            deviceInfo.serialNumber = trimmed
        case CBUUID(string: IQOSProtocol.softwareRevisionCharacteristicUUID):
            deviceInfo.softwareRevision = trimmed
        case CBUUID(string: IQOSProtocol.manufacturerNameCharacteristicUUID):
            deviceInfo.manufacturerName = trimmed
        default:
            break
        }
    }

    /// Resolve a notification against the outstanding request.
    ///
    /// The SCP channel also carries asynchronous status frames, so a reply only
    /// completes a request when its echoed register matches; every other frame is
    /// dropped without disturbing the pending request. A notification is not
    /// necessarily a whole frame: see [`IQOSFragmentBuffer`](IQOSFragmentBuffer).
    private func handleNotification(_ raw: [UInt8]) {
        let frame: IQOSFrame
        switch fragments.accept(raw) {
        case let .frame(complete):
            frame = complete
        case .waiting:
            return
        case let .undecodable(buffered):
            // Say what was outstanding: this is the only place a reply we could not
            // read shows up, and without the register it waits for, the hex cannot be
            // matched against anything.
            let waiting = pendingReply.map { Self.hex($0.register) } ?? "-"
            note("Dropped undecodable frame (waiting for \(waiting)): \(Self.hex(buffered))")
            return
        }
        guard let pending = pendingReply else {
            note("Dropped unsolicited frame for register \(Self.hex(frame.register))")
            return
        }
        guard pending.register == frame.register else {
            note(
                "Dropped frame for register \(Self.hex(frame.register)), "
                    + "waiting for \(Self.hex(pending.register))"
            )
            return
        }

        pendingReply = nil
        pending.timeoutTask.cancel()
        pending.continuation.resume(returning: frame)
    }

    private static func hex(_ value: UInt16) -> String {
        String(format: "0x%02X", value)
    }

    private static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined(separator: " ")
    }

    func note(_ message: String) {
        print("[IQOS BLE] \(message)")
        logSink?(message)
    }

    public func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == CBUUID(string: IQOSProtocol.scpControlCharacteristicUUID),
              let write = writeContinuation else {
            return
        }

        writeTimeoutTask?.cancel()
        writeTimeoutTask = nil
        writeContinuation = nil
        if let error {
            write.continuation.resume(throwing: error)
        } else {
            write.continuation.resume()
        }
    }
}
#endif
