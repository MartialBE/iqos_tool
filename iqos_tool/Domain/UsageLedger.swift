import Foundation

/// One day of one device's usage, split by the hour the app observed it.
///
/// Hour buckets are attribution, not observation: the device reports lifetime
/// totals only, so a read at 21:40 attributes everything since the previous read
/// to the 21:00 bucket. A read that spans midnight therefore lands on the read
/// hour, which is the closest the device allows.
struct DayRecord: Codable, Equatable, Sendable {
    var totals: UsageTotals
    /// `key` is the hour of day, `0…23`.
    var hours: [Int: UsageTotals]

    init(totals: UsageTotals = .zero, hours: [Int: UsageTotals] = [:]) {
        self.totals = totals
        self.hours = hours
    }

    mutating func add(_ delta: UsageTotals, hour: Int) {
        totals.add(delta)
        hours[hour, default: .zero].add(delta)
    }

    var isEmpty: Bool { totals.isEmpty }
}

/// One observation: the app connected, read the lifetime counters, and this is what
/// had grown since the previous read.
///
/// The day records aggregate these into hours; keeping the observation itself is
/// what lets the detail screen show a real timestamp instead of an hour bucket.
struct ReadEntry: Codable, Equatable, Sendable, Identifiable {
    var id = UUID()
    var date: Date
    var delta: UsageTotals
}

/// One lock released before its deadline.
///
/// Kept apart from the reads because it is the opposite kind of event: a read says the
/// device was used, this says the app was told not to hold it. The health lock is the only
/// thing in the app that stops a device from heating, so how often it is overridden is the
/// number that says whether the lock is set to something the user can live with - and
/// nothing else in the ledger can answer that.
struct UnlockEntry: Codable, Equatable, Sendable, Identifiable {
    var id = UUID()
    var date: Date
    /// How much of the lock window was still to run when it was released.
    var releasedEarlyBy: TimeInterval
}

/// Everything recorded for one device.
struct DeviceLedger: Codable, Equatable, Sendable {
    /// Stable across launches: the peripheral UUID on iOS, or the serial number
    /// when a device was migrated from the pre-multi-device store.
    var id: String
    var name: String
    var model: IQOSDeviceModel
    var serialNumber: String?
    /// Last lifetime counters seen, used to difference the next read.
    var lastCounters: LifetimeCounters?
    var lastReadAt: Date?
    /// Keyed by `yyyy-m-d` so entries survive timezone-safe archiving.
    var days: [String: DayRecord]
    /// Newest first, capped. Only reads that observed growth are kept.
    var reads: [ReadEntry]
    /// Newest first, capped. Locks the user released before their deadline.
    var unlocks: [UnlockEntry]

    init(
        id: String,
        name: String,
        model: IQOSDeviceModel,
        serialNumber: String? = nil,
        lastCounters: LifetimeCounters? = nil,
        lastReadAt: Date? = nil,
        days: [String: DayRecord] = [:],
        reads: [ReadEntry] = [],
        unlocks: [UnlockEntry] = []
    ) {
        self.id = id
        self.name = name
        self.model = model
        self.serialNumber = serialNumber
        self.lastCounters = lastCounters
        self.lastReadAt = lastReadAt
        self.days = days
        self.reads = reads
        self.unlocks = unlocks
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, model, serialNumber, lastCounters, lastReadAt, days, reads, unlocks
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        model = try container.decodeIfPresent(IQOSDeviceModel.self, forKey: .model) ?? .unknown
        serialNumber = try container.decodeIfPresent(String.self, forKey: .serialNumber)
        lastCounters = try container.decodeIfPresent(LifetimeCounters.self, forKey: .lastCounters)
        lastReadAt = try container.decodeIfPresent(Date.self, forKey: .lastReadAt)
        days = try container.decodeIfPresent([String: DayRecord].self, forKey: .days) ?? [:]
        reads = try container.decodeIfPresent([ReadEntry].self, forKey: .reads) ?? []
        unlocks = try container.decodeIfPresent([UnlockEntry].self, forKey: .unlocks) ?? []
    }

    /// Releases are rarer than reads and matter for a long time: a year of them is a few
    /// hundred entries, and the count is the number the statistics screen reports.
    static let unlockCapacity = 500

    /// How many observations to keep per device. A year of hourly use is a few
    /// thousand rows; this keeps the file small while covering the detail screen.
    static let readCapacity = 1_500

    var totals: UsageTotals {
        days.values.reduce(.zero) { $0 + $1.totals }
    }
}

/// The whole usage database: one entry per device, merged on demand.
struct UsageLedger: Codable, Equatable, Sendable {
    static let currentVersion = 4

    var version: Int
    var devices: [DeviceLedger]

    init(version: Int = UsageLedger.currentVersion, devices: [DeviceLedger] = []) {
        self.version = version
        self.devices = devices
    }

    static let empty = UsageLedger()

    var isEmpty: Bool { devices.allSatisfy { $0.days.isEmpty } }

    func device(id: String) -> DeviceLedger? {
        devices.first { $0.id == id }
    }

    /// How many days of detail to keep. A year of dailies is small (a few hundred
    /// KB) and it is the unit the report screen needs.
    static let retentionDays = 400

    // MARK: - Recording

    /// Fold one device read into the ledger.
    ///
    /// - Parameters:
    ///   - counters: the lifetime counters just read from the device.
    ///   - id/name/model/serialNumber: identity of the device that produced them.
    ///   - pricePerStick: price in force *now*, so sticks counted later today are
    ///     billed at today's price rather than re-pricing earlier usage.
    /// - Returns: what was added, and whether the counter went backwards.
    @discardableResult
    mutating func record(
        counters: LifetimeCounters,
        id: String,
        name: String,
        model: IQOSDeviceModel,
        serialNumber: String? = nil,
        pricePerStick: Double?,
        date: Date = Date(),
        calendar: Calendar = .current
    ) -> RecordOutcome {
        var ledger = device(id: id) ?? DeviceLedger(id: id, name: name, model: model)
        // Identity wins over the stored copy: a device can be renamed.
        ledger.name = name
        ledger.model = model
        if let serialNumber, !serialNumber.isEmpty {
            ledger.serialNumber = serialNumber
        }

        let previous = ledger.lastCounters
        ledger.lastCounters = counters
        ledger.lastReadAt = date

        guard let previous else {
            // First read on this device establishes the baseline only. Counting it
            // would attribute every stick the device ever recorded to today.
            upsert(ledger, id: id)
            return RecordOutcome(delta: .zero, counterWentBackwards: false, isBaseline: true)
        }

        let growth = counters.growth(since: previous)
        guard !growth.counterWentBackwards else {
            upsert(ledger, id: id)
            return RecordOutcome(delta: .zero, counterWentBackwards: true, isBaseline: false)
        }

        var delta = UsageTotals(
            sticks: growth.delta.sticks,
            puffs: growth.delta.puffs,
            heatingSeconds: growth.delta.heatingSeconds
        )
        if let pricePerStick, pricePerStick > 0, delta.sticks > 0 {
            delta.spend = Double(delta.sticks) * pricePerStick
            delta.isPriced = true
        }

        if !delta.isEmpty {
            let day = calendar.usageDayIdentifier(for: date)
            let hour = calendar.component(.hour, from: date)
            var record = ledger.days[day] ?? DayRecord()
            record.add(delta, hour: hour)
            ledger.days[day] = record
            // The same numbers, kept with the moment they were observed: the day
            // record can only say "this hour", the detail screen needs the instant.
            ledger.reads.insert(ReadEntry(date: date, delta: delta), at: 0)
            if ledger.reads.count > DeviceLedger.readCapacity {
                ledger.reads.removeLast(ledger.reads.count - DeviceLedger.readCapacity)
            }
            prune(&ledger, date: date, calendar: calendar)
        }

        upsert(ledger, id: id)
        return RecordOutcome(delta: delta, counterWentBackwards: false, isBaseline: false)
    }

    /// Record that a lock was released before its deadline.
    ///
    /// Recorded against the device that held it, with how much of the window was left, so
    /// the statistics can say how often the health lock is overridden rather than only
    /// that it exists.
    @discardableResult
    mutating func recordEarlyUnlock(
        id: String,
        name: String,
        model: IQOSDeviceModel,
        releasedEarlyBy: TimeInterval,
        date: Date = Date()
    ) -> UnlockEntry {
        var ledger = device(id: id) ?? DeviceLedger(id: id, name: name, model: model)
        ledger.name = name
        ledger.model = model

        let entry = UnlockEntry(date: date, releasedEarlyBy: max(releasedEarlyBy, 0))
        ledger.unlocks.insert(entry, at: 0)
        if ledger.unlocks.count > DeviceLedger.unlockCapacity {
            ledger.unlocks.removeLast(ledger.unlocks.count - DeviceLedger.unlockCapacity)
        }
        upsert(ledger, id: id)
        return entry
    }

    struct RecordOutcome: Equatable, Sendable {
        var delta: UsageTotals
        var counterWentBackwards: Bool
        var isBaseline: Bool
    }

    /// Carry a user-set device name into the ledger, and into the record a rename
    /// has to survive the next read (which rewrites `name` from the caller).
    mutating func rename(id: String, to name: String) {
        guard let index = devices.firstIndex(where: { $0.id == id }) else { return }
        devices[index].name = name
    }

    /// Re-price every recorded day at one price, for the one-time
    /// "price the history too?" answer.
    mutating func reprice(perStick pricePerStick: Double) {
        guard pricePerStick > 0 else { return }
        for deviceIndex in devices.indices {
            for day in devices[deviceIndex].days.keys {
                guard var record = devices[deviceIndex].days[day] else { continue }
                record.totals.spend = Double(record.totals.sticks) * pricePerStick
                record.totals.isPriced = record.totals.sticks > 0
                for hour in record.hours.keys {
                    guard var bucket = record.hours[hour] else { continue }
                    bucket.spend = Double(bucket.sticks) * pricePerStick
                    bucket.isPriced = bucket.sticks > 0
                    record.hours[hour] = bucket
                }
                devices[deviceIndex].days[day] = record
            }
        }
    }

    private mutating func upsert(_ device: DeviceLedger, id: String) {
        if let index = devices.firstIndex(where: { $0.id == id }) {
            devices[index] = device
        } else {
            devices.append(device)
        }
    }

    private mutating func prune(_ device: inout DeviceLedger, date: Date, calendar: Calendar) {
        guard let minimum = calendar.date(
            byAdding: .day,
            value: -UsageLedger.retentionDays,
            to: calendar.startOfDay(for: date)
        ) else { return }
        device.days = device.days.filter { key, _ in
            guard let parsed = calendar.date(fromUsageDay: key) else { return false }
            return parsed >= minimum
        }
        device.reads.removeAll { $0.date < minimum }
        device.unlocks.removeAll { $0.date < minimum }
    }
}

extension Calendar {
    /// `yyyy-m-d`, deliberately not zero padded so old and new entries match.
    func usageDayIdentifier(for date: Date) -> String {
        let components = dateComponents([.year, .month, .day], from: date)
        return "\(components.year ?? 0)-\(components.month ?? 0)-\(components.day ?? 0)"
    }

    func date(fromUsageDay identifier: String) -> Date? {
        let parts = identifier.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var components = DateComponents()
        components.year = parts[0]
        components.month = parts[1]
        components.day = parts[2]
        return date(from: components)
    }
}
