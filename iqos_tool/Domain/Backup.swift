import Foundation

/// A whole install's worth of data, in one file.
///
/// Used to move to a new phone or to keep a copy before reinstalling. The payload is
/// the models the app already has, so nothing here can drift out of date; only the
/// wrapper is versioned.
struct BackupPayload: Codable, Equatable, Sendable {
    /// Bumped when the shape changes in a way an older build cannot read.
    static let currentVersion = 1

    var version: Int
    var exportedAt: Date
    var appVersion: String
    var ledger: UsageLedger
    var devices: [KnownDevice]
    var settings: AppSettings
    var pendingActions: [QueuedAction]

    init(
        version: Int = BackupPayload.currentVersion,
        exportedAt: Date = Date(),
        appVersion: String,
        ledger: UsageLedger,
        devices: [KnownDevice],
        settings: AppSettings,
        pendingActions: [QueuedAction]
    ) {
        self.version = version
        self.exportedAt = exportedAt
        self.appVersion = appVersion
        self.ledger = ledger
        self.devices = devices
        self.settings = settings
        self.pendingActions = pendingActions
    }
}

/// What an import did, so the UI can say it rather than "done".
struct BackupImportSummary: Equatable, Sendable {
    var devices: Int
    var days: Int
    var sticks: Int
    var puffs: Int
    var replaced: Bool

    var description: String {
        let verb = replaced ? "Replaced with" : "Merged"
        return "\(verb) \(devices) device(s), \(days) day(s), \(sticks) sticks, \(puffs) puffs."
    }
}

extension BackupPayload {
    enum ImportError: LocalizedError {
        case unsupportedVersion(Int)
        case unreadable

        var errorDescription: String? {
            switch self {
            case let .unsupportedVersion(version):
                return "This backup was written by a newer version (format \(version))."
            case .unreadable:
                return "The file is not an IQ Tool backup."
            }
        }
    }

    static func decode(_ data: Data) throws -> BackupPayload {
        guard let payload = try? JSONDecoder().decode(BackupPayload.self, from: data) else {
            throw ImportError.unreadable
        }
        guard payload.version <= currentVersion else {
            throw ImportError.unsupportedVersion(payload.version)
        }
        return payload
    }

    func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(self)) ?? Data()
    }

    /// Add the file's data to what is already here, without ever counting the same
    /// day twice: every field is combined with `max`, so importing the same file
    /// again changes nothing.
    func merged(into ledger: inout UsageLedger, devices: inout [KnownDevice]) -> BackupImportSummary {
        var days = 0
        var sticks = 0
        var puffs = 0

        for imported in self.ledger.devices {
            guard var target = ledger.device(id: imported.id) else {
                ledger.devices.append(imported)
                days += imported.days.count
                sticks += imported.totals.sticks
                puffs += imported.totals.puffs
                continue
            }

            days += imported.days.count
            sticks += imported.totals.sticks
            puffs += imported.totals.puffs

            target.name = imported.name
            target.model = imported.model
            target.serialNumber = imported.serialNumber ?? target.serialNumber
            if let importedSeen = imported.lastReadAt {
                target.lastReadAt = max(importedSeen, target.lastReadAt ?? importedSeen)
            }
            if let importedCounters = imported.lastCounters {
                if let existing = target.lastCounters {
                    // The higher counter wins: a lower one would look like the device
                    // was replaced and make the next read re-record history.
                    target.lastCounters = importedCounters.isAhead(of: existing) ? importedCounters : existing
                } else {
                    target.lastCounters = importedCounters
                }
            }
            for (key, record) in imported.days {
                guard let existing = target.days[key] else {
                    target.days[key] = record
                    continue
                }
                target.days[key] = existing.merged(with: record)
            }

            if let index = ledger.devices.firstIndex(where: { $0.id == target.id }) {
                ledger.devices[index] = target
            }
        }

        var added = 0
        for importedDevice in self.devices {
            if let index = devices.firstIndex(where: { $0.id == importedDevice.id }) {
                // Keep what this phone already knows, fill what it does not.
                devices[index].serialNumber = devices[index].serialNumber ?? importedDevice.serialNumber
                devices[index].internalSerial = devices[index].internalSerial ?? importedDevice.internalSerial
                if devices[index].customName == nil {
                    devices[index].customName = importedDevice.customName
                }
                if let importedSeen = importedDevice.lastSeen {
                    devices[index].lastSeen = max(importedSeen, devices[index].lastSeen ?? importedSeen)
                }
            } else {
                devices.append(importedDevice)
                added += 1
            }
        }

        return BackupImportSummary(
            devices: self.devices.count,
            days: days,
            sticks: sticks,
            puffs: puffs,
            replaced: false
        )
    }

    /// Replace everything with the file, for a real migration.
    func replacing(ledger: inout UsageLedger, devices: inout [KnownDevice], settings: inout AppSettings) -> BackupImportSummary {
        ledger = self.ledger
        devices = self.devices
        settings = self.settings
        return BackupImportSummary(
            devices: self.ledger.devices.count,
            days: self.ledger.devices.reduce(0) { $0 + $1.days.count },
            sticks: self.ledger.devices.reduce(0) { $0 + $1.totals.sticks },
            puffs: self.ledger.devices.reduce(0) { $0 + $1.totals.puffs },
            replaced: true
        )
    }
}

extension LifetimeCounters {
    /// Whether this read is further along than another, by sticks first.
    func isAhead(of other: LifetimeCounters) -> Bool {
        if sticks != other.sticks { return sticks > other.sticks }
        return puffs > other.puffs
    }
}

extension DayRecord {
    /// Field-wise maximum, so the same day from two files cannot double count.
    func merged(with other: DayRecord) -> DayRecord {
        var hours = self.hours
        for (hour, totals) in other.hours {
            hours[hour] = hours[hour]?.merged(with: totals) ?? totals
        }
        return DayRecord(totals: totals.merged(with: other.totals), hours: hours)
    }
}

extension UsageTotals {
    func merged(with other: UsageTotals) -> UsageTotals {
        UsageTotals(
            sticks: max(sticks, other.sticks),
            puffs: max(puffs, other.puffs),
            heatingSeconds: max(heatingSeconds, other.heatingSeconds),
            spend: max(spend, other.spend),
            isPriced: isPriced || other.isPriced
        )
    }
}
