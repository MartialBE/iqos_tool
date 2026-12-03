import Foundation

/// Wire format for the IQOS SCP control channel (`E16C6E20-…`).
///
/// ## Requests
///
/// Every request is a single GATT write:
///
/// ```
/// 00  net  op|a_lo  a_hi  [args…]  crc8(byte2…byte[n-1])
/// ```
///
/// `a_lo = register & 3`, `a_hi = register >> 2`, so the addressable range is
/// 10-bit. `op` selects the command class:
///
/// | op       | meaning                                  |
/// |----------|------------------------------------------|
/// | `0x00`   | plain register read                      |
/// | `0x01`   | parameterised read (one selector byte)   |
/// | `0x04`   | streaming / telemetry read               |
/// | `0x11`   | write                                    |
///
/// ## Responses (notifications)
///
/// ```
/// 00  net_echo  type|a_lo  a_hi  [payload…]  crc8(byte2…byte[n-1])
/// ```
///
/// `type = (byte2 & 0x3C) >> 2`; `payload` is `byte[4…<count-1]`; the final
/// byte is a CRC-8 (poly `0x07`, init `0`) over `byte[2…<count-1]`.
///
/// `net_echo` is **device dependent** — it is not a copy of the request's net
/// byte. Observed on ILUMA i ONE (firmware `IQOS 4.1M SW v145.4.3`):
/// net `0xC0` → echo `0xC0`, net `0xC9` → echo `0x08`, net `0xD2` → echo `0x51`.
/// Never validate it; match replies on the echoed register instead.
///
/// Response types observed:
///
/// | type | payload                                  |
/// |------|------------------------------------------|
/// | 1    | 4-byte little-endian scalar / short text |
/// | 2    | ASCII string                             |
/// | 3    | 24-byte counter block                    |
/// | 4    | variable length stream                   |
/// | 9    | rejection, payload starts with `u32` code|
///
/// See `PROTOCOL.md` for the full capture-backed map.
enum IQOSProtocol {
    static let deviceInfoServiceUUID = "180A"
    static let coreServiceUUID = "DAEBB240-B041-11E4-9E45-0002A5D5C51B"
    static let batteryCharacteristicUUID = "F8A54120-B041-11E4-9BE7-0002A5D5C51B"
    static let scpControlCharacteristicUUID = "E16C6E20-B041-11E4-A4C3-0002A5D5C51B"

    static let modelNumberCharacteristicUUID = "2A24"
    static let serialNumberCharacteristicUUID = "2A25"
    static let softwareRevisionCharacteristicUUID = "2A28"
    static let manufacturerNameCharacteristicUUID = "2A29"

    /// Register holding battery voltage in millivolts.
    static let voltageRegister = Register(network: 0xC9, address: 0x83)
    /// Register holding the thermistor reading in hundredths of a degree C.
    static let temperatureRegister = Register(network: 0xC0, address: 0x84)
    /// Register holding the lifetime counter block.
    static let countersRegister = Register(network: 0xC9, address: 0x86)
    /// Register holding the internal device serial (ASCII).
    static let serialRegister = Register(network: 0xC0, address: 0x0C)
    /// Register holding the four character product code (ASCII).
    static let productCodeRegister = Register(network: 0xC9, address: 0x88)
    /// Register holding the firmware signature block.
    static let firmwareRegister = Register(network: 0xC0, address: 0x00)

    /// Registers that differ between device families.
    ///
    /// `ilumaIOne` is capture verified on hardware: product code `4PT`, firmware
    /// `IQOS 4.1M SW v145.4.3`. Each value was written, read back and restored.
    /// `holderBased` is the mapping taken from two-piece packet captures; the
    /// reads it issues (`C9/0x93`, `C0/0x8E`) are **refused** by the firmware
    /// above, so treat it as unverified.
    ///
    /// The whole difference is the network byte: a one-piece device answers on
    /// `0xC0` where a holder-based device answers on `0xC9`.
    struct FamilyRegisters: Sendable {
        /// Indicator-light brightness.
        var brightness: Register
        /// Auto Start / Pause Mode / Smart Gesture, addressed by a selector byte.
        var gesture: Register
        /// Lock flag; `lockValue` locks, `unlockValue` unlocks.
        var lock: Register
        /// The brightness register holds a `0…100` percentage rather than a flag.
        var brightnessIsPercent: Bool

        static let ilumaIOne = FamilyRegisters(
            brightness: Register(network: 0xC0, address: 0x90),
            gesture: Register(network: 0xC0, address: 0x93),
            lock: Register(network: 0xC0, address: 0x10),
            brightnessIsPercent: true
        )

        static let holderBased = FamilyRegisters(
            brightness: Register(network: 0xC0, address: 0x8E),
            gesture: Register(network: 0xC9, address: 0x93),
            lock: Register(network: 0xC9, address: 0x10),
            brightnessIsPercent: false
        )

        static func registers(for model: IQOSDeviceModel) -> FamilyRegisters {
            model == .ilumaIOne ? .ilumaIOne : .holderBased
        }
    }

    /// FlexPuff setting; read via selector on network `0xD2` (mirrored on `0xC9`).
    static let flexPuffRegister = Register(network: 0xD2, address: 0x89)
    /// FlexBattery mode (`0x94`), reached with a plain read.
    static let flexBatteryRegister = Register(network: 0xC9, address: 0x94)
    /// Vibration flags, reached with a plain read on `0xC9/0x8C`.
    static let vibrationRegister = Register(network: 0xC9, address: 0x8C)
    /// Charge-start vibration bit, a parameterised read with selector `0x04`.
    static let chargeStartVibrationRegister = Register(network: 0xC9, address: 0x13)

    /// Lock payloads: the first two bytes carry the flag, the rest is padding.
    static let lockValue: [UInt8] = [0x02, 0xFF, 0x00, 0x00]
    static let unlockValue: [UInt8] = [0x00, 0x00, 0x00, 0x00]

    /// Brightness presets. The percentage register accepts `0…100` and clamps
    /// above 100; the flag register only knows the two endpoints.
    enum Brightness {
        static let highPercent: UInt8 = 100
        static let lowPercent: UInt8 = 30

        static func percent(for level: IQOSBrightnessLevel) -> UInt8 {
            switch level {
            case .high: return highPercent
            case .low: return lowPercent
            }
        }
    }

    /// Command class bytes.
    enum Op {
        static let read: UInt8 = 0x00
        static let readParameterised: UInt8 = 0x04
        static let write: UInt8 = 0x44
    }

    /// The trailing selectors the firmware expects on parameterised reads.
    enum Selector {
        static let autoStart: UInt8 = 0x01
        static let pauseMode: UInt8 = 0x02
        static let flexPuff: UInt8 = 0x03
        static let signal: UInt8 = 0x04
        static let chargeStartVibration: UInt8 = 0x04
        static let vibration: UInt8 = 0x05
    }
}

/// A `(network, register)` pair addressing one 10-bit device register.
public struct Register: Hashable, Sendable {
    public let network: UInt8
    public let address: UInt16

    public init(network: UInt8, address: UInt16) {
        self.network = network
        self.address = address
    }

    var addressLow: UInt8 { UInt8(address & 3) }
    var addressHigh: UInt8 { UInt8((address >> 2) & 0xFF) }
}

// MARK: - Frame construction

extension IQOSProtocol {
    /// CRC-8, polynomial `0x07`, init `0`, no reflection, no final XOR.
    static func crc8(_ bytes: some Sequence<UInt8>) -> UInt8 {
        var crc: UInt8 = 0
        for byte in bytes {
            crc ^= byte
            for _ in 0..<8 {
                crc = (crc & 0x80) != 0 ? (crc << 1) ^ 0x07 : crc << 1
            }
        }
        return crc
    }

    /// Plain register read: `00 net op|a_lo a_hi crc8`.
    static func read(_ register: Register) -> [UInt8] {
        build(
            network: register.network,
            op: Op.read,
            register: register,
            arguments: []
        )
    }

    /// Parameterised read: `00 net op|a_lo a_hi selector 00 00 00 crc8`.
    static func read(_ register: Register, selector: UInt8) -> [UInt8] {
        build(
            network: register.network,
            op: Op.readParameterised,
            register: register,
            arguments: [selector, 0x00, 0x00, 0x00]
        )
    }

    /// Register write: `00 net op|a_lo a_hi value… crc8`.
    static func write(_ register: Register, value: [UInt8]) -> [UInt8] {
        build(
            network: register.network,
            op: Op.write,
            register: register,
            arguments: value
        )
    }

    static func build(network: UInt8, op: UInt8, register: Register, arguments: [UInt8]) -> [UInt8] {
        var frame: [UInt8] = [0x00, network, op | register.addressLow, register.addressHigh]
        frame.append(contentsOf: arguments)
        frame.append(crc8(frame[2...]))
        return frame
    }
}

// MARK: - Frame decoding

/// A decoded SCP notification.
public struct IQOSFrame: Sendable, Equatable {
    public enum Kind: Equatable, Sendable {
        /// Type 0: the device accepted a write. Carries no payload.
        case acknowledgement
        case scalar
        case text
        case block
        case stream
        case rejection(code: UInt32)
        case unknown(UInt8)
    }

    public let networkEcho: UInt8
    public let register: UInt16
    public let kind: Kind
    public let payload: [UInt8]
    public let raw: [UInt8]

    public init?(raw: [UInt8]) {
        // A write acknowledgement carries no payload: `00 net header a_hi crc8`
        // is only five bytes, and it is the frame that says whether the device
        // accepted a setting.
        guard raw.count >= 5, raw[0] == 0x00 else { return nil }
        // The trailing byte is the checksum itself; it covers bytes 2...n-2.
        let checksumIndex = raw.index(before: raw.endIndex)
        let checksum = IQOSProtocol.crc8(raw[2..<checksumIndex])
        guard checksum == raw[checksumIndex] else { return nil }

        networkEcho = raw[1]
        self.raw = raw
        let header = raw[2]
        let addressLow = header & 0x03
        let addressHigh = raw[3]
        register = (UInt16(addressHigh) << 2) | UInt16(addressLow)
        payload = Array(raw[4..<raw.index(before: raw.endIndex)])

        let type = (header & 0x3C) >> 2
        switch type {
        case 0: kind = .acknowledgement
        case 1: kind = .scalar
        case 2: kind = .text
        case 3: kind = .block
        case 4: kind = .stream
        case 9: kind = .rejection(code: IQOSFrame.uint32(payload, at: 0) ?? 0)
        default: kind = .unknown(type)
        }
    }

    /// True when the device refused the command for this register.
    public var isRejection: Bool {
        if case .rejection = kind { return true }
        return false
    }

    public var rejectionCode: UInt32? {
        if case let .rejection(code) = kind { return code }
        return nil
    }

    public func uint16(at offset: Int) -> UInt16? {
        guard offset >= 0, payload.count >= offset + 2 else { return nil }
        return UInt16(payload[offset]) | UInt16(payload[offset + 1]) << 8
    }

    public func uint32(at offset: Int) -> UInt32? {
        IQOSFrame.uint32(payload, at: offset)
    }

    public var text: String? {
        guard !payload.isEmpty else { return nil }
        let trimmed = payload.prefix { $0 != 0x00 }
        guard !trimmed.isEmpty else { return nil }
        let scalars = trimmed.map { byte -> Character in
            byte >= 0x20 && byte <= 0x7E ? Character(UnicodeScalar(byte)) : "."
        }
        return String(scalars).trimmingCharacters(in: .whitespaces)
    }

    public static func uint32(_ bytes: [UInt8], at offset: Int) -> UInt32? {
        guard offset >= 0, bytes.count >= offset + 4 else { return nil }
        return UInt32(bytes[offset])
            | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16
            | UInt32(bytes[offset + 3]) << 24
    }
}

// MARK: - Parsing

enum IQOSProtocolParser {
    /// Throw when the device refused a command, naming the register in the message.
    static func rejectIfRefused(_ frame: IQOSFrame, _ label: String) throws {
        guard let code = frame.rejectionCode else { return }
        throw IQOSError.unsupported(
            String(format: "%@ is not available on this device (device replied 0x%02X)", label, code)
        )
    }

    /// Decodes the indicator-light brightness.
    ///
    /// Two encodings are in the wild: the percentage register (`C0/0x90`) holds
    /// `0…100`, while the flag register (`C0/0x8E`) holds `0x64`/`0x1E` or
    /// `0x01`/`0x00`. The UI only offers the two presets, so a percentage is
    /// mapped onto the nearer of them.
    /// The raw brightness as a percentage, normalising both register encodings.
    ///
    /// The percentage register already holds `0…100`; the flag register only knows
    /// its two presets, so it reports `100`/`30` and nothing in between.
    static func brightnessPercentage(from frame: IQOSFrame, isPercent: Bool) throws -> UInt8 {
        try rejectIfRefused(frame, "Indicator light brightness")
        guard let raw = frame.payload.first else {
            throw IQOSError.protocolDecode("invalid brightness response: payload too short")
        }
        guard isPercent else {
            switch raw {
            case 0x64, 0x01: return IQOSProtocol.Brightness.highPercent
            case 0x1E: return IQOSProtocol.Brightness.lowPercent
            case 0x00: return 0
            default: throw IQOSError.protocolDecode("invalid brightness response: unknown level \(raw)")
            }
        }
        guard raw <= IQOSProtocol.Brightness.highPercent else {
            throw IQOSError.protocolDecode("invalid brightness response: \(raw)% is outside 0…100")
        }
        return raw
    }

    static func brightness(from frame: IQOSFrame, isPercent: Bool) throws -> IQOSBrightnessLevel {
        try rejectIfRefused(frame, "Indicator light brightness")
        guard let raw = frame.payload.first else {
            throw IQOSError.protocolDecode("invalid brightness response: payload too short")
        }

        guard isPercent else {
            switch raw {
            case 0x64, 0x01: return .high
            case 0x1E, 0x00: return .low
            default: throw IQOSError.protocolDecode("invalid brightness response: unknown level \(raw)")
            }
        }

        guard raw <= IQOSProtocol.Brightness.highPercent else {
            throw IQOSError.protocolDecode("invalid brightness response: \(raw)% is outside 0…100")
        }
        let high = IQOSProtocol.Brightness.highPercent
        let low = IQOSProtocol.Brightness.lowPercent
        return abs(Int(raw) - Int(high)) < abs(Int(raw) - Int(low)) ? .high : .low
    }

    static func flexPuffEnabled(from frame: IQOSFrame) throws -> Bool {
        try rejectIfRefused(frame, "FlexPuff")
        // Payload is `selector value 00 00`; the flag follows the selector.
        guard frame.payload.count >= 2 else {
            throw IQOSError.protocolDecode("invalid FlexPuff response: payload too short")
        }
        switch frame.payload[1] {
        case 0x01: return true
        case 0x00: return false
        default: throw IQOSError.protocolDecode("invalid FlexPuff response: unknown flag \(frame.payload[1])")
        }
    }

    static func flexBatteryMode(from frame: IQOSFrame) throws -> IQOSFlexBatteryMode {
        try rejectIfRefused(frame, "Battery mode")
        guard let value = frame.uint16(at: 0) else {
            throw IQOSError.protocolDecode("invalid battery mode response: payload too short")
        }
        switch value {
        case 0x00: return .performance
        case 0x01: return .eco
        default: throw IQOSError.protocolDecode("invalid battery mode response: unknown mode \(value)")
        }
    }

    /// Decodes the shared `Auto Start` / `Pause Mode` bitfield.
    ///
    /// The payload is `settingID value 00 00`; `settingID` is `0x01` for Auto
    /// Start and `0x02` for Pause Mode.
    static func gestureFlag(from frame: IQOSFrame, selector: UInt8, label: String) throws -> Bool {
        try rejectIfRefused(frame, label)
        guard frame.payload.count >= 2 else {
            throw IQOSError.protocolDecode("invalid \(label) response: payload too short")
        }
        guard frame.payload[0] == selector else {
            throw IQOSError.protocolDecode(
                "invalid \(label) response: expected setting \(selector), got \(frame.payload[0])"
            )
        }
        switch frame.payload[1] {
        case 0x00: return false
        case 0x01: return true
        default:
            throw IQOSError.protocolDecode("invalid \(label) response: unknown flag \(frame.payload[1])")
        }
    }

    static func firmwareVersion(from frame: IQOSFrame) throws -> IQOSFirmwareVersion {
        try rejectIfRefused(frame, "Firmware version")
        // Payload: `?? ?? major minor patch …`
        // A stick reporting version 145.4.3 sends `16 00 91 04 03 …`, matching
        // the GATT software revision string `IQOS 4.1M SW v145.4.3`.
        guard frame.payload.count >= 5 else {
            throw IQOSError.protocolDecode("invalid firmware response: payload too short")
        }
        return IQOSFirmwareVersion(
            major: frame.payload[2],
            minor: frame.payload[3],
            patch: frame.payload[4]
        )
    }

    static func productNumber(from frame: IQOSFrame) throws -> String {
        try rejectIfRefused(frame, "Product number")
        guard let text = frame.text, !text.isEmpty else {
            throw IQOSError.protocolDecode("invalid product number response: no text payload")
        }
        return text
    }

    static func vibrationSettings(from frame: IQOSFrame) throws -> IQOSVibrationSettings {
        try rejectIfRefused(frame, "Vibration")
        guard frame.payload.count >= 4 else {
            throw IQOSError.protocolDecode("invalid vibration response: payload too short")
        }
        return IQOSVibrationSettings(
            whenHeatingStart: (frame.payload[2] & 0x01) != 0,
            whenStartingToUse: (frame.payload[2] & 0x10) != 0,
            whenPuffEnd: (frame.payload[3] & 0x01) != 0,
            whenManuallyTerminated: (frame.payload[3] & 0x10) != 0
        )
    }

    static func chargeStartVibration(from frame: IQOSFrame) throws -> Bool {
        try rejectIfRefused(frame, "Charge-start vibration")
        guard frame.payload.count >= 2 else {
            throw IQOSError.protocolDecode("invalid charge-start vibration response: payload too short")
        }
        return frame.payload[1] == 0x01
    }

    /// Lifetime counters, decoded from the 24-byte block at register `0x86`.
    ///
    /// Layout (little endian, offsets into the payload):
    ///
    /// | offset | width | field                                    |
    /// |--------|-------|------------------------------------------|
    /// | 0      | u32   | lifetime sticks                          |
    /// | 4      | u16   | lifetime sticks, mirrored                |
    /// | 6      | u32   | accumulated puff time in quarter seconds |
    /// | 10     | u32   | lifetime puffs                           |
    ///
    /// The upper halves of these counters are non-zero on used devices, so they
    /// must be read as 32-bit values; a 16-bit read truncates puffs above 65535.
    static func counters(from frame: IQOSFrame) throws -> IQOSCounterBlock {
        try rejectIfRefused(frame, "Lifetime counters")
        guard frame.payload.count >= 14 else {
            throw IQOSError.protocolDecode("invalid counters response: payload too short")
        }
        guard
            let sticks = frame.uint32(at: 0),
            let quarterSeconds = frame.uint32(at: 6),
            let puffs = frame.uint32(at: 10)
        else {
            throw IQOSError.protocolDecode("invalid counters response: truncated block")
        }
        return IQOSCounterBlock(
            sticks: sticks,
            puffs: puffs,
            usageSeconds: quarterSeconds / 4
        )
    }

    static func voltage(from frame: IQOSFrame) throws -> Float {
        try rejectIfRefused(frame, "Battery voltage")
        guard let millivolts = frame.uint16(at: 0) else {
            throw IQOSError.protocolDecode("invalid voltage response: payload too short")
        }
        return Float(millivolts) / 1000.0
    }

    static func temperature(from frame: IQOSFrame) throws -> Float {
        try rejectIfRefused(frame, "Temperature")
        guard let hundredths = frame.uint16(at: 0) else {
            throw IQOSError.protocolDecode("invalid temperature response: payload too short")
        }
        return Float(hundredths) / 100.0
    }
}

/// Lifetime counters read from the device.
public struct IQOSCounterBlock: Equatable, Sendable {
    public var sticks: UInt32
    public var puffs: UInt32
    public var usageSeconds: UInt32

    public init(sticks: UInt32, puffs: UInt32, usageSeconds: UInt32) {
        self.sticks = sticks
        self.puffs = puffs
        self.usageSeconds = usageSeconds
    }

    /// Mean puffs per stick, derived from the lifetime totals.
    public var puffsPerStick: Double? {
        guard sticks > 0 else { return nil }
        return Double(puffs) / Double(sticks)
    }
}
