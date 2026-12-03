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
}
