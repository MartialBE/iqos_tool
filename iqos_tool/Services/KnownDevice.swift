import Foundation

/// A device the app has paired with, whether or not it is reachable right now.
///
/// The identifier is the peripheral UUID, which iOS keeps stable per device for
/// this app even across reinstalls of the pairing.
struct KnownDevice: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    var model: IQOSDeviceModel
    /// Bluetooth `2A25` serial, when the OS reported it during discovery.
    var serialNumber: String?
    /// Serial read from the device's own register (`C0/0x0C`).
    var internalSerial: String?
    var addedAt: Date
    var lastSeen: Date?
    /// Whether the background refresh and the "refresh all" action include it.
    var isAutoRefreshEnabled: Bool

    var uuid: UUID? { UUID(uuidString: id) }

    /// What the UI shows as the device's identity.
    var displaySerial: String? {
        internalSerial ?? serialNumber
    }

    init(
        id: String,
        name: String,
        model: IQOSDeviceModel,
        serialNumber: String? = nil,
        internalSerial: String? = nil,
        addedAt: Date = Date(),
        lastSeen: Date? = nil,
        isAutoRefreshEnabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.model = model
        self.serialNumber = serialNumber
        self.internalSerial = internalSerial
        self.addedAt = addedAt
        self.lastSeen = lastSeen
        self.isAutoRefreshEnabled = isAutoRefreshEnabled
    }
}

/// Persists the paired devices.
final class KnownDeviceStore {
    static let appGroupIdentifier = "group.iqos-tool.iqos-tool"
    private static let key = "devices.known.v1"
    private let defaults: UserDefaults

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
            ?? UserDefaults(suiteName: KnownDeviceStore.appGroupIdentifier)
            ?? .standard
    }

    func all() -> [KnownDevice] {
        guard let data = defaults.data(forKey: Self.key),
              let devices = try? JSONDecoder().decode([KnownDevice].self, from: data) else {
            return []
        }
        return devices.sorted { $0.addedAt < $1.addedAt }
    }

    @discardableResult
    func save(_ devices: [KnownDevice]) -> Bool {
        guard let data = try? JSONEncoder().encode(devices) else { return false }
        defaults.set(data, forKey: Self.key)
        return true
    }

    func upsert(_ device: KnownDevice) -> [KnownDevice] {
        var devices = all()
        if let index = devices.firstIndex(where: { $0.id == device.id }) {
            // Keep the pairing date and the user's auto-refresh choice.
            var merged = device
            merged.addedAt = devices[index].addedAt
            merged.isAutoRefreshEnabled = devices[index].isAutoRefreshEnabled
            merged.internalSerial = device.internalSerial ?? devices[index].internalSerial
            merged.serialNumber = device.serialNumber ?? devices[index].serialNumber
            devices[index] = merged
        } else {
            devices.append(device)
        }
        save(devices)
        return devices
    }

    func remove(id: String) -> [KnownDevice] {
        let devices = all().filter { $0.id != id }
        save(devices)
        return devices
    }
}
