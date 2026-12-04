import Foundation

public enum IQOSError: Error, Equatable, Sendable {
    case bluetoothUnavailable
    case deviceNotFound
    case disconnected
    case characteristicNotFound(String)
    case unsupported(String)
    case protocolDecode(String)
    case protocolEncode(String)
    case timeout
    case transport(String)
}

/// What to show a person when a device command fails.
///
/// Without this the error reached the screen as `String(describing:)`, so a phone with
/// Bluetooth switched off said `bluetoothUnavailable` in red. A case name is a name for
/// the code, not for the reader; the technical detail the associated value carries stays
/// in the message because it is the only part that says *which* register or command.
extension IQOSError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .bluetoothUnavailable:
            return String(localized: "Bluetooth is off, or this app is not allowed to use it.")
        case .deviceNotFound:
            return String(localized: "The device is not in range.")
        case .disconnected:
            return String(localized: "The device disconnected before it answered.")
        case let .characteristicNotFound(name):
            return String(format: String(localized: "The device has no %@ characteristic."), name)
        case let .unsupported(what):
            return String(format: String(localized: "This device does not support %@."), what)
        case .protocolDecode:
            return String(localized: "The device's reply could not be read.")
        case .protocolEncode:
            return String(localized: "The message to the device could not be built.")
        case .timeout:
            return String(localized: "The device did not answer in time.")
        case let .transport(detail):
            return String(format: String(localized: "Bluetooth reported: %@"), detail)
        }
    }
}
