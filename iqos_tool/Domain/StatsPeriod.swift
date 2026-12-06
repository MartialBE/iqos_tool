import Foundation

/// The period the statistics screen is showing, and what a period means for the
/// chart, the date control and the comparison.
///
/// This replaced a set of independent filters: the period decides the bucketing, so
/// the user never has to think about "hour vs day" separately from "this week".
enum StatsPeriod: String, CaseIterable, Identifiable, Codable, Sendable {
    case day
    case week
    case month
    case year
    case custom
    case all

    var id: String { rawValue }

    /// How the chart splits the range. `nil` means "no chart": a lifetime span has
    /// no meaningful axis, and drawing one would only invite a wrong reading.
    var dimension: UsageDimension? {
        switch self {
        case .day: return .hour
        case .week, .month, .custom: return .day
        case .year: return .month
        case .all: return nil
        }
    }

    /// What one step of the ‹ › control moves.
    var stepComponent: Calendar.Component? {
        switch self {
        case .day: return .day
        case .week: return .weekOfYear
        case .month: return .month
        case .year: return .year
        case .custom, .all: return nil
        }
    }

    /// The unit the date control picks, mirroring `stepComponent`.
    var pickerComponent: Calendar.Component {
        switch self {
        case .day: return .day
        case .week: return .weekOfYear
        case .month: return .month
        case .year: return .year
        case .custom: return .day
        case .all: return .year
        }
    }

    var usesRangePicker: Bool { self == .custom }
    var hasChart: Bool { dimension != nil }
    var isComparable: Bool { self != .all && self != .custom }
}

/// A concrete range: the interval, the buckets inside it, and the range before it.
struct StatsRange: Equatable, Sendable {
    var period: StatsPeriod
    var interval: DateInterval
    /// `nil` when there is nothing to compare against — the lifetime view, or a span
    /// that starts at the first record.
    var previous: DateInterval?

    private static let customDefaultDays = 30

    static func make(
        period: StatsPeriod,
        anchor: Date,
        customRange: DateInterval?,
        ledger: UsageLedger,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> StatsRange? {
        switch period {
        case .day, .week, .month, .year:
            guard let component = period.stepComponent,
                  let interval = calendar.dateInterval(of: component, for: anchor) else { return nil }
            guard let previousStart = calendar.date(byAdding: component, value: -1, to: interval.start) else {
                return StatsRange(period: period, interval: interval, previous: nil)
            }
            let previous = DateInterval(start: previousStart, end: interval.start)
            return StatsRange(period: period, interval: interval, previous: previous)

        case .custom:
            if let customRange, customRange.duration > 0 {
                // Same length immediately before: the only honest comparison for a
                // window the user drew by hand.
                let previous = DateInterval(
                    start: customRange.start.addingTimeInterval(-customRange.duration),
                    end: customRange.start
                )
                return StatsRange(period: .custom, interval: customRange, previous: previous)
            }
            let end = calendar.startOfDay(for: now)
            guard let start = calendar.date(byAdding: .day, value: -customDefaultDays, to: end) else { return nil }
            let interval = DateInterval(start: start, end: end.addingTimeInterval(86_400))
            return StatsRange(period: .custom, interval: interval, previous: nil)

        case .all:
            guard let earliest = ledger.devices
                .flatMap({ $0.days.keys })
                .compactMap({ calendar.date(fromUsageDay: $0) })
                .min() else { return nil }
            let start = calendar.startOfDay(for: earliest)
            let end = max(now, start.addingTimeInterval(86_400))
            return StatsRange(period: .all, interval: DateInterval(start: start, end: end), previous: nil)
        }
    }

    /// Move the window one step in either direction, never past today.
    func stepped(by direction: Int, now: Date = Date(), calendar: Calendar = .current) -> StatsRange {
        guard let component = period.stepComponent else { return self }
        guard let moved = calendar.date(byAdding: component, value: direction, to: interval.start) else { return self }
        let candidate = StatsRange.make(
            period: period,
            anchor: moved,
            customRange: nil,
            ledger: UsageLedger.empty,
            now: now,
            calendar: calendar
        )
        guard let candidate else { return self }
        return candidate.interval.start <= calendar.startOfDay(for: now) ? candidate : self
    }

    /// True while the period after this one is today's period or earlier. The old
    /// check used `<`, which disabled the button as soon as the next period *was*
    /// today — standing on yesterday, forward was dead.
    ///
    /// The clock and calendar are parameters because this decides a button: read from
    /// `Date()` and `Calendar.current` it disagrees with the range it is asked about,
    /// which was built from explicit ones. A view standing on a period near a day
    /// boundary enabled or disabled "next" depending on the device's time zone.
    func canStepForward(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let component = period.stepComponent,
              let next = calendar.date(byAdding: component, value: 1, to: interval.start) else {
            return false
        }
        guard let nextInterval = calendar.dateInterval(of: component, for: next) else { return false }
        return nextInterval.start <= calendar.startOfDay(for: now)
    }
}
