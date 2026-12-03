import Foundation

/// Where the ledger lives.
///
/// The file sits in the App Group container so the extension can read the same
/// numbers without a second database, and falls back to `UserDefaults` when the
/// container is missing (an unsigned local build has no entitlements).
enum UsageStore {
    static let appGroupIdentifier = "group.iqos-tool.iqos-tool"
    static let ledgerFileName = "usage-ledger.json"
    private static let fallbackKey = "usage.ledger.v2"

    static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)
    }

    static var fileURL: URL? {
        containerURL?.appendingPathComponent(ledgerFileName, isDirectory: false)
    }

    static func load(defaults: UserDefaults = .standard) -> UsageLedger {
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let ledger = try? decoder.decode(UsageLedger.self, from: data) {
            return ledger
        }
        if let data = defaults.data(forKey: fallbackKey),
           let ledger = try? decoder.decode(UsageLedger.self, from: data) {
            return ledger
        }
        return .empty
    }

    @discardableResult
    static func save(_ ledger: UsageLedger, defaults: UserDefaults = .standard) -> Bool {
        guard let data = try? encoder.encode(ledger) else { return false }
        if let fileURL {
            do {
                try FileManager.default.createDirectory(
                    at: fileURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try data.write(to: fileURL, options: [.atomic])
                // Keep the defaults copy in step so a later container failure still
                // has the last known ledger to fall back on.
                defaults.set(data, forKey: fallbackKey)
                return true
            } catch {
                // Container exists but is not writable (unsigned build, revoked
                // entitlement). Fall through to defaults rather than losing the write.
            }
        }
        defaults.set(data, forKey: fallbackKey)
        return true
    }

    /// True when the app group container is reachable, i.e. the widget can read
    /// the same file.
    static var isSharedContainerAvailable: Bool { containerURL != nil }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

/// Converts the pre-2.0 store (a flat list of day counts) into a device ledger.
///
/// The old store only ever recorded sticks and money, with no device identity and
/// no counter baseline, so the migrated days become a pseudo-device that carries
/// history but never absorbs new reads.
enum UsageMigration {
    struct LegacyDay {
        var dayIdentifier: String
        var count: Int
        var spent: Double?
    }

    static let legacyDeviceID = "legacy"
    static let legacyDeviceName = "Earlier records"

    /// - Returns: true when something was migrated.
    @discardableResult
    static func migrate(_ days: [LegacyDay], into ledger: inout UsageLedger, calendar: Calendar = .current) -> Bool {
        let usable = days.filter { $0.count > 0 || ($0.spent ?? 0) > 0 }
        guard !usable.isEmpty else { return false }

        var device = ledger.device(id: legacyDeviceID)
            ?? DeviceLedger(id: legacyDeviceID, name: legacyDeviceName, model: .unknown)

        for day in usable {
            var record = device.days[day.dayIdentifier] ?? DayRecord()
            // Migration must not overwrite days the new store already recorded.
            guard record.totals.sticks == 0, record.totals.spend == 0 else { continue }
            record.totals.sticks = day.count
            record.totals.spend = day.spent ?? 0
            record.totals.isPriced = (day.spent ?? 0) > 0
            device.days[day.dayIdentifier] = record
        }

        if let index = ledger.devices.firstIndex(where: { $0.id == legacyDeviceID }) {
            ledger.devices[index] = device
        } else {
            ledger.devices.append(device)
        }
        return true
    }
}
