import Foundation

public protocol IQOSTransport: Sendable {
    var model: IQOSDeviceModel { get }
    var deviceInfo: IQOSDeviceInfo { get }

    func readBatteryLevel() async throws -> UInt8
    /// Send a read command and return the reply belonging to `register`.
    func request(_ command: [UInt8], register: Register, timeout: TimeInterval) async throws -> IQOSFrame
    func send(_ command: [UInt8]) async throws
}

public extension IQOSTransport {
    func request(_ command: [UInt8], register: Register) async throws -> IQOSFrame {
        try await request(command, register: register, timeout: 5)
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

    public func readBrightness() async throws -> IQOSBrightnessLevel {
        try require(.brightness)
        let frame = try await request(IQOSProtocol.brightnessRegister)
        return try IQOSProtocolParser.brightness(from: frame)
    }

    /// Apply the brightness level, then read it back.
    ///
    /// The device acknowledges a `withResponse` write as soon as the frame is
    /// received, whether or not it accepts the setting, so the write alone proves
    /// nothing. Firmware v145.4.3 refuses this register outright on ILUMA i ONE.
    public func setBrightness(_ level: IQOSBrightnessLevel) async throws {
        try require(.brightness)
        for command in brightnessCommands(for: level) {
            try await transport.send(command)
        }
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
        try await transport.send(
            IQOSProtocol.write(IQOSProtocol.flexPuffRegister, value: [0x03, enabled ? 0x01 : 0x00, 0, 0])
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
            IQOSProtocol.gestureRegister,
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
        try await transport.send(
            IQOSProtocol.write(
                IQOSProtocol.flexBatteryRegister,
                value: [settings.mode == .eco ? 0x01 : 0x00, 0, 0, 0]
            )
        )
        if let pauseMode = settings.pauseMode {
            try await transport.send(
                IQOSProtocol.write(
                    IQOSProtocol.gestureRegister,
                    value: [
                        IQOSProtocol.Selector.pauseMode,
                        pauseMode ? 0x01 : 0x00,
                        0, 0
                    ]
                )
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
            IQOSProtocol.gestureRegister,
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
        try await transport.send(
            IQOSProtocol.write(
                IQOSProtocol.gestureRegister,
                value: [IQOSProtocol.Selector.signal, enabled ? 0x01 : 0x00, 0, 0]
            )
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
            IQOSProtocol.gestureRegister,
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
        try await transport.send(
            IQOSProtocol.write(
                IQOSProtocol.gestureRegister,
                value: [IQOSProtocol.Selector.autoStart, enabled ? 0x01 : 0x00, 0, 0]
            )
        )
        let applied = try await readAutoStartEnabled()
        guard applied == enabled else {
            throw IQOSError.protocolDecode(
                "Auto Start did not change: asked for \(enabled), device reports \(applied)"
            )
        }
    }

    /// Locking is a three command sequence on `0xC9/0x10`: set the flag, read the
    /// register back, then confirm on `0xC0/0x01`. A single write is ignored.
    public func lock() async throws {
        try require(.deviceLock)
        for command in IQOSProtocol.lockCommands {
            try await transport.send(command)
        }
    }

    /// Unlocking mirrors [`lock()`](lock()), clearing the same flag.
    public func unlock() async throws {
        try require(.deviceLock)
        for command in IQOSProtocol.unlockCommands {
            try await transport.send(command)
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

    public func startFindMyIQOS() async throws {
        try await transport.send(
            IQOSProtocol.write(Register(network: 0xC0, address: 0x89), value: [0x01, 0x1E, 0, 0])
        )
    }

    public func stopFindMyIQOS() async throws {
        try await transport.send(
            IQOSProtocol.write(Register(network: 0xC0, address: 0x89), value: [0x00, 0x1E, 0, 0])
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

        data.batteryVoltage = try? IQOSProtocolParser.voltage(
            from: await request(IQOSProtocol.voltageRegister, timeout: 10)
        )
        data.temperature = try? IQOSProtocolParser.temperature(
            from: await request(IQOSProtocol.temperatureRegister, timeout: 10)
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

    public func readBatteryVoltage() async throws -> Float {
        try IQOSProtocolParser.voltage(
            from: await request(IQOSProtocol.voltageRegister)
        )
    }

    public func readDeviceStatus() async throws -> IQOSDeviceStatus {
        let productNumber = try await readProductNumber(kind: .stick)
        let stickFirmware = try await readFirmwareVersion(kind: .stick)

        var holderProductNumber: String?
        var holderFirmware: IQOSFirmwareVersion?
        if transport.model.supportsHolderFeatures {
            holderProductNumber = try? await readProductNumber(kind: .holder)
            holderFirmware = try? await readFirmwareVersion(kind: .holder)
        }

        let voltage = try? await readBatteryVoltage()

        return IQOSDeviceStatus(
            model: transport.model,
            deviceInfo: transport.deviceInfo,
            productNumber: productNumber,
            stickFirmware: stickFirmware,
            holderProductNumber: holderProductNumber,
            holderFirmware: holderFirmware,
            batteryVoltage: voltage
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

    /// Brightness is written as a two-register sequence; the LED register takes
    /// the level and the companion register mirrors it.
    private func brightnessCommands(for level: IQOSBrightnessLevel) -> [[UInt8]] {
        let value: UInt8 = level == .high ? 0x64 : 0x1E
        return [
            IQOSProtocol.write(IQOSProtocol.brightnessRegister, value: [value, 0, 0, 0]),
            IQOSProtocol.read(IQOSProtocol.brightnessRegister),
            IQOSProtocol.write(Register(network: 0xC9, address: 0x90), value: [value, 0, 0, 0])
        ]
    }
}
