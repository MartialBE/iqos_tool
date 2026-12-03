import Foundation

/// A device the app has paired with, whether or not it is reachable right now.
///
/// The identifier is the peripheral UUID, which iOS keeps stable per device for
/// this app even across reinstalls of the pairing.
struct KnownDevice: Codable, Identifiable, Equatable, Sendable {
    var id: String
    /// The name the device advertises, kept untouched: the scan fallback matches on
    /// it, so it must not become whatever the user typed.
    var name: String
    /// What the user called this device, so two ILUMA i ONEs stay apart.
    var customName: String?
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
    var displayName: String {
        let trimmed = customName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? name : trimmed
    }

    /// The serial the device reports, preferring its own register over Bluetooth's.
    var displaySerial: String? {
        internalSerial ?? serialNumber
    }

    init(
        id: String,
        name: String,
        customName: String? = nil,
        model: IQOSDeviceModel,
        serialNumber: String? = nil,
        internalSerial: String? = nil,
        addedAt: Date = Date(),
        lastSeen: Date? = nil,
        isAutoRefreshEnabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.customName = customName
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
            // Keep the pairing date, the user's auto-refresh choice and the name the
            // user gave it: a re-pair must not rename a device.
            var merged = device
            merged.addedAt = devices[index].addedAt
            merged.isAutoRefreshEnabled = devices[index].isAutoRefreshEnabled
            merged.customName = devices[index].customName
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
