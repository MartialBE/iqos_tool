import Foundation

public protocol IQOSTransport: Sendable {
    var model: IQOSDeviceModel { get }
    var deviceInfo: IQOSDeviceInfo { get }

    func readBatteryLevel() async throws -> UInt8
    /// Send a read command and return the reply belonging to `register`.
    func request(_ command: [UInt8], register: Register, timeout: TimeInterval) async throws -> IQOSFrame
    /// Send a write and wait for the device's own verdict on that register.
    ///
    /// A GATT write acknowledgement only means the frame arrived. The device
    /// answers a write with a type 0 frame when it accepts the setting and a
    /// type 9 frame with a rejection code when it does not, so a settings write
    /// that returns without checking this reports success for a refused change.
    func write(_ command: [UInt8], register: Register, timeout: TimeInterval) async throws
    /// Fire and forget; use only for commands whose reply carries no meaning.
    func send(_ command: [UInt8]) async throws
}

public extension IQOSTransport {
    func request(_ command: [UInt8], register: Register) async throws -> IQOSFrame {
        try await request(command, register: register, timeout: 5)
    }

    func write(_ command: [UInt8], register: Register) async throws {
        try await write(command, register: register, timeout: 1.5)
    }

    /// Fallback for transports without a notification channel: the best they can
    /// do is hand the frame to the device.
    func write(_ command: [UInt8], register: Register, timeout: TimeInterval) async throws {
        try await send(command)
    }
}

public actor IQOSDevice {
    public let connectedDevice: IQOSConnectedDevice
    private let transport: any IQOSTransport

    public init(transport: any IQOSTransport, identifier: UUID, localName: String?) {
        self.transport = transport
        self.connectedDevice = IQOSConnectedDevice(
            identifier: identifier,
            localName: localName,
            model: transport.model,
            deviceInfo: transport.deviceInfo
        )
    }

    public func readBatteryLevel() async throws -> UInt8 {
        try await transport.readBatteryLevel()
    }

    // MARK: - Settings

    /// Registers for this device family; a one-piece device answers on `0xC0`
    /// where a holder-based one answers on `0xC9`.
    private var registers: IQOSProtocol.FamilyRegisters {
        IQOSProtocol.FamilyRegisters.registers(for: transport.model)
    }

    public func readBrightness() async throws -> IQOSBrightnessLevel {
        try require(.brightness)
        let frame = try await request(registers.brightness)
        return try IQOSProtocolParser.brightness(
            from: frame,
            isPercent: registers.brightnessIsPercent
        )
    }

    /// Apply the brightness level, then read it back.
    ///
    /// The device acknowledges a `withResponse` GATT write as soon as the frame
    /// is received, whether or not it accepts the setting, so the write alone
    /// proves nothing - firmware v145.4.3 refuses the holder register outright
    /// and replied success to the old command anyway.
    /// Brightness as the device stores it, `0…100`.
    public func readBrightnessPercentage() async throws -> UInt8 {
        try require(.brightness)
        let frame = try await request(registers.brightness)
        return try IQOSProtocolParser.brightnessPercentage(
            from: frame,
            isPercent: registers.brightnessIsPercent
        )
    }

    /// Set an arbitrary brightness level.
    ///
    /// The percentage register takes the value directly; the older flag register
    /// cannot, so it gets the nearest preset instead of failing the whole call.
    public func setBrightness(percentage: UInt8) async throws {
        try require(.brightness)
        let clamped = min(percentage, IQOSProtocol.Brightness.highPercent)
        if !registers.brightnessIsPercent {
            try await setBrightness(
                clamped >= IQOSProtocol.Brightness.highPercent / 2 ? .high : .low
            )
            return
        }

        let register = registers.brightness
        let value = [clamped, 0x00, 0x00, 0x00]
        try await transport.write(IQOSProtocol.write(register, value: value), register: register)

        let applied = try await readBrightnessPercentage()
        guard applied == clamped else {
            throw IQOSError.protocolDecode(
                "brightness did not change: asked for \(clamped)%, device reports \(applied)%"
            )
        }
    }

    public func setBrightness(_ level: IQOSBrightnessLevel) async throws {
        try require(.brightness)
        let register = registers.brightness
        let value = [IQOSProtocol.Brightness.percent(for: level), 0x00, 0x00, 0x00]
        try await transport.write(IQOSProtocol.write(register, value: value), register: register)

        let applied = try await readBrightness()
        guard applied == level else {
            throw IQOSError.protocolDecode(
                "brightness did not change: asked for \(level.rawValue), device reports \(applied.rawValue)"
            )
        }
    }

    public func readFlexPuffEnabled() async throws -> Bool {
        try require(.flexPuff)
        let frame = try await request(
            IQOSProtocol.flexPuffRegister,
            selector: IQOSProtocol.Selector.flexPuff
        )
        return try IQOSProtocolParser.flexPuffEnabled(from: frame)
    }

    public func setFlexPuffEnabled(_ enabled: Bool) async throws {
        try require(.flexPuff)
        let register = IQOSProtocol.flexPuffRegister
        try await transport.write(
            IQOSProtocol.write(
                register,
                value: [IQOSProtocol.Selector.flexPuff, enabled ? 0x01 : 0x00, 0, 0]
            ),
            register: register
        )
        let applied = try await readFlexPuffEnabled()
        guard applied == enabled else {
            throw IQOSError.protocolDecode(
                "FlexPuff did not change: asked for \(enabled), device reports \(applied)"
            )
        }
    }

    public func readFlexBatterySettings() async throws -> IQOSFlexBatterySettings {
        try require(.flexBattery)
        let mode = try await request(IQOSProtocol.flexBatteryRegister)
        let pause = try await request(
            registers.gesture,
            selector: IQOSProtocol.Selector.pauseMode
        )
        return IQOSFlexBatterySettings(
            mode: try IQOSProtocolParser.flexBatteryMode(from: mode),
            pauseMode: try IQOSProtocolParser.gestureFlag(
                from: pause,
                selector: IQOSProtocol.Selector.pauseMode,
                label: "Pause Mode"
            )
        )
    }

    public func setFlexBatterySettings(_ settings: IQOSFlexBatterySettings) async throws {
        try require(.flexBattery)
        let modeRegister = IQOSProtocol.flexBatteryRegister
        try await transport.write(
            IQOSProtocol.write(
                modeRegister,
                value: [settings.mode == .eco ? 0x01 : 0x00, 0, 0, 0]
            ),
            register: modeRegister
        )
        if let pauseMode = settings.pauseMode {
            let gestureRegister = registers.gesture
            try await transport.write(
                IQOSProtocol.write(
                    gestureRegister,
                    value: [
                        IQOSProtocol.Selector.pauseMode,
                        pauseMode ? 0x01 : 0x00,
                        0, 0
                    ]
                ),
                register: gestureRegister
            )
        }

        let applied = try await readFlexBatterySettings()
        guard applied.mode == settings.mode, applied.pauseMode == settings.pauseMode else {
            throw IQOSError.protocolDecode(
                "battery settings did not change: device reports mode \(applied.mode.rawValue), "
                    + "pause \(applied.pauseMode.map(String.init) ?? "nil")"
            )
        }
    }

    public func readSmartGestureEnabled() async throws -> Bool {
        try require(.smartGesture)
        let frame = try await request(
            registers.gesture,
            selector: IQOSProtocol.Selector.signal
        )
        return try IQOSProtocolParser.gestureFlag(
            from: frame,
            selector: IQOSProtocol.Selector.signal,
            label: "Smart Gesture"
        )
    }

    public func setSmartGestureEnabled(_ enabled: Bool) async throws {
        try require(.smartGesture)
        let register = registers.gesture
        try await transport.write(
            IQOSProtocol.write(
                register,
                value: [IQOSProtocol.Selector.signal, enabled ? 0x01 : 0x00, 0, 0]
            ),
            register: register
        )
        let applied = try await readSmartGestureEnabled()
        guard applied == enabled else {
            throw IQOSError.protocolDecode(
                "Smart Gesture did not change: asked for \(enabled), device reports \(applied)"
            )
        }
    }

    public func readAutoStartEnabled() async throws -> Bool {
        try require(.autoStart)
        let frame = try await request(
            registers.gesture,
            selector: IQOSProtocol.Selector.autoStart
        )
        return try IQOSProtocolParser.gestureFlag(
            from: frame,
            selector: IQOSProtocol.Selector.autoStart,
            label: "Auto Start"
        )
    }

    public func setAutoStartEnabled(_ enabled: Bool) async throws {
        try require(.autoStart)
        let register = registers.gesture
        try await transport.write(
            IQOSProtocol.write(
                register,
                value: [IQOSProtocol.Selector.autoStart, enabled ? 0x01 : 0x00, 0, 0]
            ),
            register: register
        )
        let applied = try await readAutoStartEnabled()
        guard applied == enabled else {
            throw IQOSError.protocolDecode(
                "Auto Start did not change: asked for \(enabled), device reports \(applied)"
            )
        }
    }

    public func lock() async throws {
        try await setLocked(true)
    }

    /// The lock flag as the device holds it: `02 FF 00 00` locked, `00 00 00 00` unlocked.
    ///
    /// Readable at any time, which matters because the row on screen used to show only what
    /// this app had written itself: a health lock applied on an earlier launch, or a flag
    /// the firmware had already cleared, was reported wrong until the next write.
    public func readLockState() async throws -> Bool {
        try require(.deviceLock)
        let frame = try await request(registers.lock)
        try IQOSProtocolParser.rejectIfRefused(frame, "Device lock")
        return (frame.payload.first ?? 0x00) != 0x00
    }
    /// Unlocking mirrors [`lock()`](lock()), clearing the same flag.
    public func unlock() async throws {
        try await setLocked(false)
    }

    /// Write the lock flag, then read the register back.
    ///
    /// The firmware commits the flag on the read, not on the write, so the
    /// read-back is part of the operation rather than a verification.
    private func setLocked(_ locked: Bool) async throws {
        try require(.deviceLock)
        let register = registers.lock
        try await transport.write(
            IQOSProtocol.write(
                register,
                value: locked ? IQOSProtocol.lockValue : IQOSProtocol.unlockValue
            ),
            register: register
        )

        let frame = try await request(register)
        try IQOSProtocolParser.rejectIfRefused(frame, "Device lock")
        let applied = (frame.payload.first ?? 0x00) != 0x00
        guard applied == locked else {
            throw IQOSError.protocolDecode(
                "lock did not change: asked for \(locked), device reports \(applied)"
            )
        }
    }

    public func readVibrationSettings() async throws -> IQOSVibrationSettings {
        try require(.vibration)
        var chargeStart: Bool?
        if transport.model.supports(.chargeStartVibration) {
            let frame = try await request(
                IQOSProtocol.chargeStartVibrationRegister,
                selector: IQOSProtocol.Selector.chargeStartVibration
            )
            chargeStart = try IQOSProtocolParser.chargeStartVibration(from: frame)
        }

        // The main vibration frame is a plain read: `00 C9 00 23 E9`.
        let frame = try await request(IQOSProtocol.vibrationRegister)
        var settings = try IQOSProtocolParser.vibrationSettings(from: frame)
        settings.whenChargingStart = chargeStart
        return settings
    }

    public func setVibrationSettings(_ settings: IQOSVibrationSettings) async throws {
        try require(.vibration)
        var register: UInt16 = 0
        if settings.whenHeatingStart { register |= 0x0100 }
        if settings.whenStartingToUse { register |= 0x1000 }
        if settings.whenPuffEnd { register |= 0x0001 }
        if settings.whenManuallyTerminated { register |= 0x0010 }

        // Write shape: `00 C9 44 23 10 00 hi lo cks`.
        try await transport.send(
            IQOSProtocol.write(
                IQOSProtocol.vibrationRegister,
                value: [0x10, 0x00, UInt8(register >> 8), UInt8(register & 0x00FF)]
            )
        )
    }

    /// Serial number stored in the device's own register (`C0/0x0C`).
    ///
    /// Distinct from [`IQOSDeviceInfo.serialNumber`], which is the Bluetooth
    /// `2A25` value the OS caches and can be absent for a peripheral that has not
    /// been re-discovered since the app started.
    public func readInternalSerial() async throws -> String {
        try IQOSProtocolParser.productNumber(from: await request(IQOSProtocol.serialRegister))
    }

    /// Find My IQOS: `C0/0x89` with `01 1E` starts the burst, `00 1E` stops it.
    ///
    /// ILUMA i ONE refuses this register (rejection code 2), so the command is
    /// gated and its reply checked instead of being sent blindly.
    public func startFindMyIQOS() async throws {
        try await setFindMyIQOS(active: true)
    }

    public func stopFindMyIQOS() async throws {
        try await setFindMyIQOS(active: false)
    }

    private func setFindMyIQOS(active: Bool) async throws {
        try require(.findMyIQOS)
        let register = Register(network: 0xC0, address: 0x89)
        try await transport.write(
            IQOSProtocol.write(register, value: [active ? 0x01 : 0x00, 0x1E, 0x00, 0x00]),
            register: register
        )
    }

    // MARK: - Telemetry

    /// Read the lifetime counter block.
    ///
    /// The counters live in a plain register read; the earlier telemetry-stream
    /// approach never matched this device's reply headers.
    public func readDiagnosis() async throws -> IQOSDiagnosticData {
        var data = IQOSDiagnosticData()

        let counters = try IQOSProtocolParser.counters(
            from: await request(IQOSProtocol.countersRegister, timeout: 10)
        )
        data.totalSticks = counters.sticks
        data.totalPuffs = counters.puffs
        data.usageSeconds = counters.usageSeconds

        // Deliberately no voltage read. `C9/0x83` does not answer on this firmware, so it
        // cost a full timeout inside the one window that matters - the few seconds the
        // device is awake - and nothing in the app reads the value anyway.
        data.temperature = try? IQOSProtocolParser.temperature(
            from: await request(IQOSProtocol.temperatureRegister, timeout: 5)
        )
        return data
    }

    public func readFirmwareVersion(kind: IQOSFirmwareKind) async throws -> IQOSFirmwareVersion {
        let register = kind == .stick
            ? IQOSProtocol.firmwareRegister
            : Register(network: 0xC9, address: 0x00)
        return try IQOSProtocolParser.firmwareVersion(
            from: await request(register)
        )
    }

    public func readProductNumber(kind: IQOSProductNumberKind) async throws -> String {
        let register = kind == .stick
            ? IQOSProtocol.productCodeRegister
            : Register(network: 0xC9, address: 0x0C)
        return try IQOSProtocolParser.productNumber(
            from: await request(register)
        )
    }

    // Deliberately no `readBatteryVoltage`. `C9/0x83` is not a cell voltage on this
    // firmware (see `PROTOCOL.md`), so the read cost a full timeout inside the one
    // window that matters - the few seconds the device is awake - for a number nothing
    // displays. Battery level comes from the GATT characteristic.

    public func readDeviceStatus() async throws -> IQOSDeviceStatus {
        let productNumber = try await readProductNumber(kind: .stick)
        let stickFirmware = try await readFirmwareVersion(kind: .stick)

        var holderProductNumber: String?
        var holderFirmware: IQOSFirmwareVersion?
        if transport.model.supportsHolderFeatures {
            holderProductNumber = try? await readProductNumber(kind: .holder)
            holderFirmware = try? await readFirmwareVersion(kind: .holder)
        }

        return IQOSDeviceStatus(
            model: transport.model,
            deviceInfo: transport.deviceInfo,
            productNumber: productNumber,
            stickFirmware: stickFirmware,
            holderProductNumber: holderProductNumber,
            holderFirmware: holderFirmware
        )
    }

    // MARK: - Internals

    private func request(_ register: Register, timeout: TimeInterval = 5) async throws -> IQOSFrame {
        try await transport.request(
            IQOSProtocol.read(register),
            register: register,
            timeout: timeout
        )
    }

    private func request(_ register: Register, selector: UInt8) async throws -> IQOSFrame {
        try await transport.request(
            IQOSProtocol.read(register, selector: selector),
            register: register,
            timeout: 5
        )
    }

    private func require(_ capability: IQOSDeviceCapability) throws {
        guard transport.model.supports(capability) else {
            throw IQOSError.unsupported("\(capability) is not supported for model \(transport.model.rawValue)")
        }
    }

}
