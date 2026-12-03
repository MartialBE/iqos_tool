import Foundation

/// Everything one slice of usage can be measured by.
///
/// The device only ever reports lifetime totals, so every field here is derived
/// from the *growth* of those totals between two reads. That makes the numbers
/// honest about what is known: nothing before the first read, nothing while the
/// app cannot reach the device.
struct UsageTotals: Codable, Equatable, Sendable {
    var sticks: Int = 0
    var puffs: Int = 0
    var heatingSeconds: Int = 0
    var spend: Double = 0
    /// False until a pack price was known while these sticks were recorded, which
    /// keeps "not priced" distinct from "cost nothing".
    var isPriced: Bool = false

    static let zero = UsageTotals()

    var isEmpty: Bool {
        sticks == 0 && puffs == 0 && heatingSeconds == 0 && spend == 0
    }

    var heatingHours: Double {
        Double(heatingSeconds) / 3600
    }

    /// Puffs per stick, e.g. `13.4`. `nil` until both counters are known.
    var puffsPerStick: Double? {
        guard sticks > 0, puffs > 0 else { return nil }
        return Double(puffs) / Double(sticks)
    }

    /// Seconds of heating per stick, i.e. how long each session lasted.
    var secondsPerStick: Double? {
        guard sticks > 0, heatingSeconds > 0 else { return nil }
        return Double(heatingSeconds) / Double(sticks)
    }

    /// Seconds of heating per puff.
    var secondsPerPuff: Double? {
        guard puffs > 0, heatingSeconds > 0 else { return nil }
        return Double(heatingSeconds) / Double(puffs)
    }

    mutating func add(_ other: UsageTotals) {
        sticks += other.sticks
        puffs += other.puffs
        heatingSeconds += other.heatingSeconds
        spend += other.spend
        isPriced = isPriced || other.isPriced
    }

    static func + (lhs: UsageTotals, rhs: UsageTotals) -> UsageTotals {
        var sum = lhs
        sum.add(rhs)
        return sum
    }

    init(
        sticks: Int = 0,
        puffs: Int = 0,
        heatingSeconds: Int = 0,
        spend: Double = 0,
        isPriced: Bool = false
    ) {
        self.sticks = sticks
        self.puffs = puffs
        self.heatingSeconds = heatingSeconds
        self.spend = spend
        self.isPriced = isPriced
    }
}

/// The lifetime counters exactly as the device reports them (`C9/0x86`).
struct LifetimeCounters: Codable, Equatable, Sendable {
    var sticks: Int
    var puffs: Int
    var heatingSeconds: Int

    init(sticks: Int, puffs: Int, heatingSeconds: Int) {
        self.sticks = sticks
        self.puffs = puffs
        self.heatingSeconds = heatingSeconds
    }

    init(_ counters: IQOSCounterBlock) {
        self.sticks = Int(counters.sticks)
        self.puffs = Int(counters.puffs)
        self.heatingSeconds = Int(counters.usageSeconds)
    }

    /// Difference to `older`, clamped at zero per counter.
    ///
    /// A counter that went *down* means the device was reset (factory reset, a
    /// repair, a firmware flash). The difference is then meaningless, so callers
    /// rebaseline instead of billing negative usage.
    func growth(since older: LifetimeCounters) -> Growth {
        let delta = LifetimeCounters(
            sticks: max(sticks - older.sticks, 0),
            puffs: max(puffs - older.puffs, 0),
            heatingSeconds: max(heatingSeconds - older.heatingSeconds, 0)
        )
        let reset = sticks < older.sticks || puffs < older.puffs || heatingSeconds < older.heatingSeconds
        return Growth(delta: delta, counterWentBackwards: reset)
    }

    struct Growth: Equatable, Sendable {
        var delta: LifetimeCounters
        var counterWentBackwards: Bool
    }
}

/// Which number the UI is charting.
enum UsageMetric: String, CaseIterable, Identifiable, Codable, Sendable {
    case sticks
    case puffs
    case heatingTime
    case spend

    var id: String { rawValue }

    func value(_ totals: UsageTotals) -> Double {
        switch self {
        case .sticks: return Double(totals.sticks)
        case .puffs: return Double(totals.puffs)
        case .heatingTime: return totals.heatingHours
        case .spend: return totals.spend
        }
    }
}

/// The time axis the UI is charting.
enum UsageDimension: String, CaseIterable, Identifiable, Codable, Sendable {
    case hour
    case day
    case week
    case month
    case year

    var id: String { rawValue }

    var calendarComponent: Calendar.Component {
        switch self {
        case .hour: return .hour
        case .day: return .day
        case .week: return .weekOfYear
        case .month: return .month
        case .year: return .year
        }
    }

    /// Interval the UI offers by default for this dimension.
    func defaultInterval(endingAt date: Date, calendar: Calendar) -> DateInterval {
        switch self {
        case .hour:
            return calendar.dateInterval(of: .day, for: date)
                ?? DateInterval(start: date, duration: 86_400)
        case .day:
            let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) ?? date
            let start = calendar.date(byAdding: .day, value: -29, to: calendar.startOfDay(for: date)) ?? date
            return DateInterval(start: start, end: end)
        case .week:
            let end = calendar.dateInterval(of: .weekOfYear, for: date)?.end
                ?? calendar.date(byAdding: .day, value: 1, to: date) ?? date
            let start = calendar.date(byAdding: .weekOfYear, value: -11, to: end) ?? end
            return DateInterval(start: start, end: end)
        case .month:
            let end = calendar.dateInterval(of: .month, for: date)?.end
                ?? calendar.date(byAdding: .day, value: 1, to: date) ?? date
            let start = calendar.date(byAdding: .month, value: -11, to: end) ?? end
            return DateInterval(start: start, end: end)
        case .year:
            let end = calendar.dateInterval(of: .year, for: date)?.end
                ?? calendar.date(byAdding: .day, value: 1, to: date) ?? date
            let start = calendar.date(byAdding: .year, value: -4, to: end) ?? end
            return DateInterval(start: start, end: end)
        }
    }
}

/// One bar/point on the chart.
struct UsageBucket: Identifiable, Equatable, Sendable {
    let start: Date
    let end: Date
    var totals: UsageTotals

    var id: Date { start }

    func value(_ metric: UsageMetric) -> Double {
        metric.value(totals)
    }
}
