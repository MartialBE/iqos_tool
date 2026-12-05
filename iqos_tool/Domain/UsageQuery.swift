import Foundation

/// Reads the ledger: totals over a range, bucketed series for the charts, and the
/// derived numbers the insight cards show.
///
/// Every entry answers "what did the app *observe*", never "what did the device
/// do at that instant": the device reports lifetime totals, so a day only has data
/// for the times the app managed to connect.
enum UsageQuery {
    // MARK: - Totals

    /// Sum of every day record that starts inside `interval`.
    static func totals(
        in interval: DateInterval,
        deviceID: String?,
        ledger: UsageLedger,
        calendar: Calendar = .current
    ) -> UsageTotals {
        devices(in: ledger, deviceID: deviceID).reduce(.zero) { sum, device in
            device.days.reduce(into: sum) { result, entry in
                guard let date = calendar.date(fromUsageDay: entry.key),
                      date >= interval.start, date < interval.end else { return }
                result.add(entry.value.totals)
            }
        }
    }

    /// Every hour of one day, for the hourly chart and the heat map.
    static func hours(
        on day: Date,
        deviceID: String?,
        ledger: UsageLedger,
        calendar: Calendar = .current
    ) -> [UsageBucket] {
        let identifier = calendar.usageDayIdentifier(for: day)
        var perHour: [Int: UsageTotals] = [:]
        for device in devices(in: ledger, deviceID: deviceID) {
            guard let record = device.days[identifier] else { continue }
            for (hour, totals) in record.hours {
                perHour[hour, default: .zero].add(totals)
            }
        }
        let start = calendar.startOfDay(for: day)
        return (0..<24).compactMap { hour in
            guard let bucketStart = calendar.date(byAdding: .hour, value: hour, to: start),
                  let bucketEnd = calendar.date(byAdding: .hour, value: 1, to: bucketStart) else { return nil }
            return UsageBucket(start: bucketStart, end: bucketEnd, totals: perHour[hour] ?? .zero)
        }
    }

    // MARK: - Series

    /// A continuous series for the chart: buckets with no usage are kept as zero so
    /// the axis does not silently skip empty days.
    static func buckets(
        _ dimension: UsageDimension,
        in interval: DateInterval,
        deviceID: String?,
        ledger: UsageLedger,
        calendar: Calendar = .current
    ) -> [UsageBucket] {
        if dimension == .hour {
            return hours(on: interval.start, deviceID: deviceID, ledger: ledger, calendar: calendar)
        }

        var perBucket: [Date: UsageTotals] = [:]
        for device in devices(in: ledger, deviceID: deviceID) {
            for (identifier, record) in device.days {
                guard let day = calendar.date(fromUsageDay: identifier),
                      day >= interval.start, day < interval.end,
                      let bucketStart = start(of: dimension, containing: day, calendar: calendar) else { continue }
                perBucket[bucketStart, default: .zero].add(record.totals)
            }
        }

        var series: [UsageBucket] = []
        var cursor = start(of: dimension, containing: interval.start, calendar: calendar) ?? interval.start
        while cursor < interval.end {
            guard let next = calendar.date(byAdding: dimension.calendarComponent, value: 1, to: cursor) else { break }
            series.append(UsageBucket(start: cursor, end: next, totals: perBucket[cursor] ?? .zero))
            cursor = next
        }
        return series
    }

    static func start(
        of dimension: UsageDimension,
        containing date: Date,
        calendar: Calendar = .current
    ) -> Date? {
        switch dimension {
        case .hour:
            return calendar.dateInterval(of: .hour, for: date)?.start
        case .day:
            return calendar.startOfDay(for: date)
        case .week:
            return calendar.dateInterval(of: .weekOfYear, for: date)?.start
        case .month:
            return calendar.dateInterval(of: .month, for: date)?.start
        case .year:
            return calendar.dateInterval(of: .year, for: date)?.start
        }
    }

    // MARK: - Breakdowns

    /// Hour-of-day profile over a range, used for "when do you smoke" cards.
    static func hourProfile(
        in interval: DateInterval,
        deviceID: String?,
        ledger: UsageLedger,
        calendar: Calendar = .current
    ) -> [Int: UsageTotals] {
        var profile: [Int: UsageTotals] = [:]
        for device in devices(in: ledger, deviceID: deviceID) {
            for (identifier, record) in device.days {
                guard let day = calendar.date(fromUsageDay: identifier),
                      day >= interval.start, day < interval.end else { continue }
                for (hour, totals) in record.hours {
                    profile[hour, default: .zero].add(totals)
                }
            }
        }
        return profile
    }

    /// Per-device totals over a range, for the device filter and the report table.
    static func totalsByDevice(
        in interval: DateInterval,
        ledger: UsageLedger,
        calendar: Calendar = .current
    ) -> [(device: DeviceLedger, totals: UsageTotals)] {
        ledger.devices.map { device in
            let totals = device.days.reduce(into: UsageTotals.zero) { result, entry in
                guard let date = calendar.date(fromUsageDay: entry.key),
                      date >= interval.start, date < interval.end else { return }
                result.add(entry.value.totals)
            }
            return (device, totals)
        }
        .sorted { $0.totals.sticks > $1.totals.sticks }
    }

    /// One device's lifetime counters, as last read from the device itself.
    ///
    /// The device keeps totals since manufacture, so these numbers do not depend on
    /// the app having been installed, and they never reset when the detail rows age
    /// out. `recorded` is what this app saw grow, which is the part it can attribute
    /// to a day.
    struct LifetimeRow: Equatable, Sendable, Identifiable {
        var device: DeviceLedger
        var counters: LifetimeCounters?
        var recorded: UsageTotals

        var id: String { device.id }

        var puffsPerStick: Double? {
            guard let counters, counters.sticks > 0, counters.puffs > 0 else { return nil }
            return Double(counters.puffs) / Double(counters.sticks)
        }

        var heatingHours: Double? {
            counters.map { Double($0.heatingSeconds) / 3600 }
        }
    }

    static func lifetime(
        in ledger: UsageLedger,
        deviceID: String?
    ) -> [LifetimeRow] {
        ledger.devices
            .filter { deviceID == nil || $0.id == deviceID }
            .map { device in
                LifetimeRow(
                    device: device,
                    counters: device.lastCounters,
                    recorded: device.totals
                )
            }
            .sorted { ($0.counters?.sticks ?? 0) > ($1.counters?.sticks ?? 0) }
    }

    /// The same insight set for a multi-device selection.
    static func insights(
        in interval: DateInterval,
        deviceIDs: Set<String>,
        ledger: UsageLedger,
        calendar: Calendar = .current,
        now: Date = Date()
    ) -> Insights {
        let selected = devices(in: ledger, deviceIDs: deviceIDs)
        var scoped = ledger
        scoped.devices = selected
        // A set with a single member behaves exactly like the old single-device path.
        return insights(
            in: interval,
            deviceID: selected.count == 1 ? selected[0].id : nil,
            ledger: deviceIDs.isEmpty ? ledger : scoped,
            calendar: calendar,
            now: now
        )
    }

    // MARK: - Insights

    struct BestDay: Equatable, Sendable {
        var dayIdentifier: String
        var sticks: Int
    }

    struct Insights: Equatable {
        var streakDays: Int = 0
        var trackedDays: Int = 0
        var bestDay: BestDay?
        var puffsPerStick: Double?
        var secondsPerStick: Double?
        var busiestHour: Int?
        var averageSticksPerTrackedDay: Double?
        var averageSpendPerDay: Double?
        var daysSinceFirstRecord: Int?
        /// Share of sticks that landed on a Saturday or Sunday, `0…1`.
        var weekendShare: Double?
        /// Longest run of consecutive days with usage inside the range.
        var longestStreakInRange: Int = 0
        /// Hours between sticks on the days that allow measuring it at all.
        var averageSpacingHours: Double?
        /// Sticks per day over the whole range, not only the days with usage. This is
        /// what "a pack lasts N days" has to be based on to stay honest.
        var sticksPerDay: Double?
        /// Packs per day, i.e. `sticksPerDay / sticksPerPack`.
        var packsPerDay: Double?
        /// Locks the user released before their deadline inside the range.
        var earlyUnlocks: Int = 0
        var packsPerDaySticks: Int { PackPricingConstants.sticksPerPack }
    }

    static func insights(
        in interval: DateInterval,
        deviceID: String?,
        ledger: UsageLedger,
        calendar: Calendar = .current,
        now: Date = Date()
    ) -> Insights {
        var insights = Insights()
        let totals = totals(in: interval, deviceID: deviceID, ledger: ledger, calendar: calendar)
        insights.puffsPerStick = totals.puffsPerStick
        insights.earlyUnlocks = devices(in: ledger, deviceID: deviceID).reduce(0) { count, device in
            count + device.unlocks.filter { $0.date >= interval.start && $0.date < interval.end }.count
        }
        insights.secondsPerStick = totals.secondsPerStick

        // Days with at least one stick, so "tracked day" means a day we saw usage.
        var sticksPerDay: [Date: Int] = [:]
        for device in devices(in: ledger, deviceID: deviceID) {
            for (identifier, record) in device.days {
                guard let day = calendar.date(fromUsageDay: identifier),
                      day >= interval.start, day < interval.end,
                      record.totals.sticks > 0 else { continue }
                sticksPerDay[calendar.startOfDay(for: day), default: 0] += record.totals.sticks
            }
        }
        insights.trackedDays = sticksPerDay.count
        if let best = sticksPerDay.max(by: { $0.value < $1.value }) {
            insights.bestDay = BestDay(dayIdentifier: calendar.usageDayIdentifier(for: best.key), sticks: best.value)
        }
        if insights.trackedDays > 0 {
            insights.averageSticksPerTrackedDay = Double(totals.sticks) / Double(insights.trackedDays)
        }
        if totals.isPriced, let span = calendar.dateComponents([.day], from: interval.start, to: interval.end).day,
           span > 0 {
            insights.averageSpendPerDay = totals.spend / Double(span)
        }

        // Streak: consecutive days ending today (or yesterday, if today is still
        // empty and the day is young) that recorded at least one stick.
        var streak = 0
        var cursor = calendar.startOfDay(for: now)
        if sticksPerDay[cursor] == nil {
            cursor = calendar.date(byAdding: .day, value: -1, to: cursor) ?? cursor
        }
        while sticksPerDay[cursor] != nil {
            streak += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        insights.streakDays = streak

        // Weekend share, longest streak and spacing all want the per-day numbers.
        let weekendSticks = sticksPerDay.reduce(0) { sum, entry in
            let weekday = calendar.component(.weekday, from: entry.key)
            return weekday == 1 || weekday == 7 ? sum + entry.value : sum
        }
        let allSticks = sticksPerDay.values.reduce(0, +)
        if allSticks > 0 {
            insights.weekendShare = Double(weekendSticks) / Double(allSticks)
        }
        var longest = 0
        var run = 0
        var day = calendar.startOfDay(for: interval.start)
        while day < interval.end {
            if sticksPerDay[day] != nil {
                run += 1
                longest = max(longest, run)
            } else {
                run = 0
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        insights.longestStreakInRange = longest

        // Spacing: only days with at least two sticks in at least two different hours
        // say anything. Everything else would be a fabricated number.
        var spacings: [Double] = []
        for device in devices(in: ledger, deviceID: deviceID) {
            for (identifier, record) in device.days {
                guard let parsed = calendar.date(fromUsageDay: identifier),
                      parsed >= interval.start, parsed < interval.end,
                      record.totals.sticks >= 2 else { continue }
                let hours = record.hours.filter { $0.value.sticks > 0 }.keys.sorted()
                guard hours.count >= 2, let first = hours.first, let last = hours.last else { continue }
                spacings.append(Double(last - first) / Double(record.totals.sticks - 1))
            }
        }
        if !spacings.isEmpty {
            insights.averageSpacingHours = spacings.reduce(0, +) / Double(spacings.count)
        }

        if let days = calendar.dateComponents([.day], from: interval.start, to: interval.end).day, days > 0 {
            let perDay = Double(totals.sticks) / Double(days)
            insights.sticksPerDay = perDay
            insights.packsPerDay = perDay / Double(PackPricingConstants.sticksPerPack)
        }

        let profile = hourProfile(in: interval, deviceID: deviceID, ledger: ledger, calendar: calendar)
        insights.busiestHour = profile.max { lhs, rhs in
            lhs.value.sticks < rhs.value.sticks
        }?.key

        if let oldest = ledger.devices
            .flatMap({ $0.days.keys })
            .compactMap({ calendar.date(fromUsageDay: $0) })
            .min() {
            insights.daysSinceFirstRecord = calendar.dateComponents(
                [.day],
                from: calendar.startOfDay(for: oldest),
                to: calendar.startOfDay(for: now)
            ).day
        }
        return insights
    }

    // MARK: - Helpers

    private static func devices(in ledger: UsageLedger, deviceID: String?) -> [DeviceLedger] {
        guard let deviceID else { return ledger.devices }
        return ledger.devices.filter { $0.id == deviceID }
    }

    /// An empty set means "every device", which is what the picker's default is.
    private static func devices(in ledger: UsageLedger, deviceIDs: Set<String>) -> [DeviceLedger] {
        deviceIDs.isEmpty ? ledger.devices : ledger.devices.filter { deviceIDs.contains($0.id) }
    }

    static func totals(
        in interval: DateInterval,
        deviceIDs: Set<String>,
        ledger: UsageLedger,
        calendar: Calendar = .current
    ) -> UsageTotals {
        devices(in: ledger, deviceIDs: deviceIDs).reduce(.zero) { sum, device in
            device.days.reduce(into: sum) { result, entry in
                guard let date = calendar.date(fromUsageDay: entry.key),
                      date >= interval.start, date < interval.end else { return }
                result.add(entry.value.totals)
            }
        }
    }
}

// MARK: - Stacked series and the read log

/// One bucket of the chart, split by device so a bar can be stacked and its tooltip
/// can name every device in it.
struct StackedBucket: Identifiable, Equatable, Sendable {
    struct Slice: Identifiable, Equatable, Sendable {
        var id: String { deviceID }
        var deviceID: String
        var name: String
        var totals: UsageTotals
    }

    var start: Date
    var end: Date
    var total: UsageTotals
    /// Largest first, so the stack order and the legend agree.
    var slices: [Slice]

    var id: Date { start }
}

extension UsageQuery {
    static func stackedBuckets(
        _ dimension: UsageDimension,
        in interval: DateInterval,
        deviceIDs: Set<String>,
        ledger: UsageLedger,
        calendar: Calendar = .current
    ) -> [StackedBucket] {
        let selected = devices(in: ledger, deviceIDs: deviceIDs)
        var perBucket: [Date: [String: UsageTotals]] = [:]
        var names: [String: String] = [:]

        for device in selected {
            names[device.id] = device.name
            for (identifier, record) in device.days {
                guard let day = calendar.date(fromUsageDay: identifier),
                      day >= interval.start, day < interval.end else { continue }
                for (hour, totals) in record.hours where dimension == .hour {
                    guard let bucketStart = calendar.dateInterval(of: .hour, for: hourDate(day, hour, calendar))?.start else { continue }
                    perBucket[bucketStart, default: [:]][device.id, default: .zero].add(totals)
                }
                guard dimension != .hour,
                      let bucketStart = start(of: dimension, containing: day, calendar: calendar) else { continue }
                perBucket[bucketStart, default: [:]][device.id, default: .zero].add(record.totals)
            }
        }

        var series: [StackedBucket] = []
        var cursor: Date
        if dimension == .hour {
            cursor = calendar.startOfDay(for: interval.start)
        } else {
            cursor = start(of: dimension, containing: interval.start, calendar: calendar) ?? interval.start
        }
        while cursor < interval.end {
            guard let next = calendar.date(byAdding: dimension.calendarComponent, value: 1, to: cursor) else { break }
            let parts = perBucket[cursor] ?? [:]
            let slices = parts
                .map { StackedBucket.Slice(deviceID: $0.key, name: names[$0.key] ?? $0.key, totals: $0.value) }
                .sorted { $0.totals.sticks > $1.totals.sticks }
            let total = slices.reduce(UsageTotals.zero) { $0 + $1.totals }
            series.append(StackedBucket(start: cursor, end: next, total: total, slices: slices))
            cursor = next
        }
        return series
    }

    /// One observed read, for the detail screen: a timestamp and what had grown.
    struct ReadRow: Identifiable, Equatable, Sendable {
        var id: UUID
        var date: Date
        var deviceID: String
        var deviceName: String
        var totals: UsageTotals
    }

    static func reads(
        in interval: DateInterval,
        deviceIDs: Set<String>,
        ledger: UsageLedger
    ) -> [ReadRow] {
        devices(in: ledger, deviceIDs: deviceIDs)
            .flatMap { device in
                device.reads.compactMap { entry -> ReadRow? in
                    guard entry.date >= interval.start, entry.date < interval.end else { return nil }
                    return ReadRow(
                        id: entry.id,
                        date: entry.date,
                        deviceID: device.id,
                        deviceName: device.name,
                        totals: entry.delta
                    )
                }
            }
            .sorted { $0.date > $1.date }
    }

    private static func hourDate(_ day: Date, _ hour: Int, _ calendar: Calendar) -> Date {
        calendar.date(byAdding: .hour, value: hour, to: calendar.startOfDay(for: day)) ?? day
    }
}
