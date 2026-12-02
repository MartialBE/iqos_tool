import Foundation

/// Decides which advertisement callbacks are worth forwarding.
///
/// The central scans with `CBCentralManagerScanOptionAllowDuplicatesKey` so RSSI
/// stays live, but CoreBluetooth then reports the same peripheral every 50–100 ms.
/// Forwarding all of it re-renders the list dozens of times a second and buries
/// the log, so a device is published when it is first seen, and afterwards only
/// once it has been quiet for `settleInterval` *and* its RSSI actually moved.
struct AdvertisementThrottle {
    struct Entry: Equatable {
        var date: Date
        var rssi: Int?
    }

    let settleInterval: TimeInterval
    private(set) var published: [UUID: Entry] = [:]

    init(settleInterval: TimeInterval = 1.0) {
        self.settleInterval = settleInterval
    }

    mutating func reset() {
        published = [:]
    }

    /// Returns true when this reading should be published, recording it if so.
    mutating func shouldPublish(id: UUID, rssi: Int?, at date: Date) -> Bool {
        guard let previous = published[id] else {
            published[id] = Entry(date: date, rssi: rssi)
            return true
        }

        let settled = date.timeIntervalSince(previous.date) >= settleInterval
        guard settled, previous.rssi != rssi else { return false }

        published[id] = Entry(date: date, rssi: rssi)
        return true
    }
}
