import Foundation

// Usage history and the money attached to it. Foundation only, so the billing
// rules can be exercised without a device or a UI.

struct DailyUsageEntry: Identifiable, Codable {
    let dayIdentifier: String
    let date: Date
    var count: Int
    /// Money spent on this day's sticks. `nil` for entries recorded before a price
    /// was configured, which keeps "no price set" distinct from "spent nothing".
    var spent: Double?

    var id: String { dayIdentifier }

    var spentAmount: Double { spent ?? 0 }
}

struct UsageSnapshot {
    var todayCount: Int
    var yesterdayCount: Int
    var entries: [DailyUsageEntry]
    var historyEntries: [DailyUsageEntry]

    static let empty = UsageSnapshot(
        todayCount: 0,
        yesterdayCount: 0,
        entries: LocalUsageHistoryStore.weekEntries(from: []),
        historyEntries: []
    )

    var todaySpend: Double {
        spent(on: Date())
    }

    var monthSpend: Double {
        let calendar = Calendar.current
        return historyEntries
            .filter { calendar.isDate($0.date, equalTo: Date(), toGranularity: .month) }
            .reduce(0) { $0 + $1.spentAmount }
    }

    var totalSpend: Double {
        historyEntries.reduce(0) { $0 + $1.spentAmount }
    }

    var totalSticksRecorded: Int {
        historyEntries.reduce(0) { $0 + $1.count }
    }

    var monthSticks: Int {
        let calendar = Calendar.current
        return historyEntries
            .filter { calendar.isDate($0.date, equalTo: Date(), toGranularity: .month) }
            .reduce(0) { $0 + $1.count }
    }

    func spent(on date: Date) -> Double {
        let day = Calendar.current.dayIdentifier(for: date)
        return historyEntries.first { $0.dayIdentifier == day }?.spentAmount ?? 0
    }

    /// Consecutive days ending today that recorded at least one stick.
    var currentStreak: Int {
        let calendar = Calendar.current
        let byDay = Dictionary(uniqueKeysWithValues: historyEntries.map { ($0.dayIdentifier, $0.count) })
        var streak = 0
        for offset in 0..<366 {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: Date()) else { break }
            let count = byDay[calendar.dayIdentifier(for: date)] ?? 0
            if count > 0 {
                streak += 1
            } else if offset > 0 {
                break
            }
            // A zero count on the current day does not break a streak yet.
        }
        return streak
    }
}

enum LocalUsageHistoryStore {
    private struct State: Codable {
        var day: String?
        var baseline: Int?
        var lastTotal: Int?
        var entries: [DailyUsageEntry]
    }

    private static let key = "usage.history.v1"
    private static let historyRetentionDays = 365

    static func loadSnapshot(date: Date = Date(), store: UserDefaults = .standard) -> UsageSnapshot {
        snapshot(from: loadState(store), date: date)
    }

    /// Record the lifetime counter and bill whatever grew since the last read.
    ///
    /// `pricePerStick` is the price in force *right now*, so sticks counted later
    /// today are billed at the price the user has set at that moment rather than
    /// re-pricing the whole day. A zero or absent price leaves the day's spend
    /// untouched.
    static func update(
        totalSticks: UInt32,
        pricePerStick: Double?,
        date: Date = Date(),
        store: UserDefaults = .standard
    ) -> UsageSnapshot {
        var state = loadState(store)
        let day = dayIdentifier(for: date)
        let currentTotal = Int(totalSticks)
        var baseline = state.baseline ?? currentTotal

        if state.day != day {
            baseline = state.lastTotal ?? currentTotal
            state.day = day
            state.baseline = baseline
        }

        if currentTotal < baseline {
            baseline = currentTotal
            state.baseline = baseline
        }

        let todayCount = max(currentTotal - baseline, 0)
        let previousCount = state.entries.first { $0.dayIdentifier == day }?.count ?? 0
        let newSticks = max(todayCount - previousCount, 0)
        state.lastTotal = currentTotal

        var charge = 0.0
        if let pricePerStick, pricePerStick > 0 {
            charge = Double(newSticks) * pricePerStick
        }
        upsert(day: day, date: startOfDay(for: date), count: todayCount, charge: charge, in: &state.entries)
        state.entries = prunedEntries(state.entries, date: date)
        saveState(state, store: store)
        return snapshot(from: state, date: date)
    }

    /// Re-price every recorded day at one price, used when the user accepts the
    /// one-time "bill the history too?" offer.
    static func repriceHistory(
        perStick pricePerStick: Double,
        date: Date = Date(),
        store: UserDefaults = .standard
    ) -> UsageSnapshot {
        var state = loadState(store)
        for index in state.entries.indices {
            let count = state.entries[index].count
            state.entries[index].spent = count > 0 ? Double(count) * pricePerStick : nil
        }
        saveState(state, store: store)
        return snapshot(from: state, date: date)
    }

    static func weekEntries(from entries: [DailyUsageEntry], date: Date = Date()) -> [DailyUsageEntry] {
        let existing = Dictionary(uniqueKeysWithValues: entries.map { ($0.dayIdentifier, $0) })
        return (0..<7).reversed().map { offset in
            let dayDate = Calendar.current.date(byAdding: .day, value: -offset, to: startOfDay(for: date)) ?? date
            let day = dayIdentifier(for: dayDate)
            return existing[day] ?? DailyUsageEntry(dayIdentifier: day, date: dayDate, count: 0, spent: nil)
        }
    }

    private static func snapshot(from state: State, date: Date) -> UsageSnapshot {
        let today = dayIdentifier(for: date)
        let yesterdayDate = Calendar.current.date(byAdding: .day, value: -1, to: startOfDay(for: date)) ?? date
        let yesterday = dayIdentifier(for: yesterdayDate)
        let entries = weekEntries(from: state.entries, date: date)
        return UsageSnapshot(
            todayCount: entries.first(where: { $0.dayIdentifier == today })?.count ?? 0,
            yesterdayCount: entries.first(where: { $0.dayIdentifier == yesterday })?.count ?? 0,
            entries: entries,
            historyEntries: state.entries
        )
    }

    private static func loadState(_ store: UserDefaults) -> State {
        guard let data = store.data(forKey: key),
              let state = try? JSONDecoder().decode(State.self, from: data) else {
            return State(day: nil, baseline: nil, lastTotal: nil, entries: [])
        }
        return state
    }

    private static func saveState(_ state: State, store: UserDefaults) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        store.set(data, forKey: key)
    }

    private static func upsert(
        day: String,
        date: Date,
        count: Int,
        charge: Double,
        in entries: inout [DailyUsageEntry]
    ) {
        if let index = entries.firstIndex(where: { $0.dayIdentifier == day }) {
            entries[index].count = count
            if charge > 0 {
                entries[index].spent = entries[index].spentAmount + charge
            }
        } else {
            entries.append(
                DailyUsageEntry(
                    dayIdentifier: day,
                    date: date,
                    count: count,
                    spent: charge > 0 ? charge : nil
                )
            )
        }
    }

    private static func prunedEntries(_ entries: [DailyUsageEntry], date: Date) -> [DailyUsageEntry] {
        let minimumDate = Calendar.current.date(byAdding: .day, value: -historyRetentionDays, to: startOfDay(for: date)) ?? date
        return entries
            .filter { $0.date >= minimumDate }
            .sorted { $0.date < $1.date }
    }

    private static func startOfDay(for date: Date) -> Date {
        Calendar.current.startOfDay(for: date)
    }

    private static func dayIdentifier(for date: Date) -> String {
        let components = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(components.year ?? 0)-\(components.month ?? 0)-\(components.day ?? 0)"
    }
}

extension Calendar {
    /// Stable `year-month-day` key used as the identifier for a usage day.
    func dayIdentifier(for date: Date) -> String {
        let components = dateComponents([.year, .month, .day], from: date)
        return "\(components.year ?? 0)-\(components.month ?? 0)-\(components.day ?? 0)"
    }
}
