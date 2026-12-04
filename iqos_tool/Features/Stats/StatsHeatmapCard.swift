import SwiftUI

/// The density view under the chart. What a cell means changes with the period, so
/// the same card answers "which hour", "which day", "which week of the month" or
/// "which month" without the user choosing anything.
struct StatsHeatmapCard: View {
    let period: StatsPeriod
    let buckets: [StackedBucket]
    let interval: DateInterval
    let isPriced: Bool

    private var calendar: Calendar { .current }
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading(title, subtitle: subtitle)
                content
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch period {
        case .day:
            hourStrip
        case .week:
            dayGrid(cells: weekCells)
        case .month, .custom:
            calendarGrid
        case .year:
            monthGrid
        case .all:
            EmptyView()
        }
    }

    // MARK: - Day: 24 hours

    private var hourStrip: some View {
        let totals = Dictionary(uniqueKeysWithValues: buckets.map { ($0.start, $0.total) })
        let peak = buckets.max { $0.total.sticks < $1.total.sticks }?.total.sticks ?? 0
        let hours = (0..<24).compactMap { hour -> (Date, UsageTotals)? in
            guard let start = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: interval.start) else { return nil }
            return (start, totals[start] ?? .zero)
        }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(hours, id: \.0) { hour, usage in
                    VStack(spacing: 3) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.metric(.sticks).opacity(opacity(usage.sticks, peak: peak)))
                            .frame(height: 26)
                        Text(hour == hours.first?.0 || calendar.component(.hour, from: hour) % 6 == 0
                             ? "\(calendar.component(.hour, from: hour))"
                             : "")
                            .font(.system(size: 7))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            if peak > 0, let busiest = hours.max(by: { $0.1.sticks < $1.1.sticks }) {
                Text("Peak \(String(format: "%02d", calendar.component(.hour, from: busiest.0))):00 · \(busiest.1.sticks) sticks")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Week: seven days

    private struct Cell: Identifiable {
        let id: Date
        let label: String
        let totals: UsageTotals
    }

    private var weekCells: [Cell] {
        let byStart = Dictionary(uniqueKeysWithValues: buckets.map { ($0.start, $0.total) })
        return buckets.map { bucket in
            Cell(
                id: bucket.start,
                label: bucket.start.formatted(.dateTime.weekday(.narrow)),
                totals: byStart[bucket.start] ?? .zero
            )
        }
    }

    private func dayGrid(cells: [Cell]) -> some View {
        let peak = cells.map(\.totals.sticks).max() ?? 0
        return LazyVGrid(columns: columns, spacing: 4) {
            ForEach(cells) { cell in
                VStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.metric(.sticks).opacity(opacity(cell.totals.sticks, peak: peak)))
                        .frame(height: 34)
                        .overlay(
                            Text("\(cell.totals.sticks)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(cell.totals.sticks > max(peak / 2, 1) ? Color.white : Color.secondary)
                        )
                    Text(cell.label).font(.caption2).foregroundStyle(.tertiary)
                }
            }
        }
    }

    // MARK: - Month: a calendar

    private var calendarGrid: some View {
        let byDay = Dictionary(
            uniqueKeysWithValues: buckets.map { (calendar.startOfDay(for: $0.start), $0.total) }
        )
        let peak = byDay.values.map(\.sticks).max() ?? 0
        let firstDay = calendar.startOfDay(for: interval.start)
        let leading = (calendar.component(.weekday, from: firstDay) - calendar.firstWeekday + 7) % 7
        let dayCount = max(calendar.dateComponents([.day], from: interval.start, to: interval.end).day ?? 0, 0)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(.system(size: 8))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(0..<leading, id: \.self) { _ in
                    Color.clear.frame(height: 26)
                }
                ForEach(0..<dayCount, id: \.self) { offset in
                    let day = calendar.date(byAdding: .day, value: offset, to: firstDay) ?? firstDay
                    let usage = byDay[day] ?? .zero
                    RoundedRectangle(cornerRadius: 5)
                        .fill(Color.metric(.sticks).opacity(opacity(usage.sticks, peak: peak)))
                        .frame(height: 26)
                        .overlay(
                            Text("\(calendar.component(.day, from: day))")
                                .font(.system(size: 9).monospacedDigit())
                                .foregroundStyle(usage.sticks > max(peak / 2, 1) ? Color.white : Color.secondary)
                        )
                }
            }
        }
    }

    private var weekdaySymbols: [String] {
        let symbols = ["Day", "一", "二", "三", "四", "五", "六"]
        let first = calendar.firstWeekday - 1
        return (0..<7).map { symbols[(first + $0) % 7] }
    }

    // MARK: - Year: twelve months

    private var monthGrid: some View {
        let byMonth = Dictionary(
            uniqueKeysWithValues: buckets.map {
                (calendar.dateInterval(of: .month, for: $0.start)?.start ?? $0.start, $0.total)
            }
        )
        let peak = byMonth.values.map(\.sticks).max() ?? 0
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
            ForEach(buckets) { bucket in
                let key = calendar.dateInterval(of: .month, for: bucket.start)?.start ?? bucket.start
                let usage = byMonth[key] ?? .zero
                VStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.metric(.sticks).opacity(opacity(usage.sticks, peak: peak)))
                        .frame(height: 30)
                    Text(bucket.start.formatted(.dateTime.month(.abbreviated)))
                        .font(.system(size: 8))
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    // MARK: - Copy

    private var title: LocalizedStringKey {
        switch period {
        case .day: return "Hours of the day"
        case .week: return "This week"
        case .month, .custom: return "Across these days"
        case .year: return "Months of the year"
        case .all: return "All"
        }
    }

    private var subtitle: LocalizedStringKey {
        switch period {
        case .day: return "Darker means more sticks in that hour"
        case .week: return "Each cell is that day's sticks"
        case .month, .custom: return "Calendar; darker means more sticks"
        case .year: return "One cell per month; darker means more"
        case .all: return ""
        }
    }

    private func opacity(_ value: Int, peak: Int) -> Double {
        guard peak > 0, value > 0 else { return 0.06 }
        return 0.15 + 0.85 * min(Double(value) / Double(peak), 1)
    }
}

extension Color {
    /// The tint of a metric, shared by the heat maps so the axes stay recognisable.
    static func metric(_ metric: UsageMetric) -> Color {
        metricTint(metric)
    }
}
