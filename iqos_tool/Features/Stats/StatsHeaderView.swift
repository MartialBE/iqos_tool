import SwiftUI

/// Period, date, and the four totals.
///
/// The period is a segmented control, which is the control for "one of a few", and it
/// is what Apple's own health and activity screens use for exactly this choice. The
/// hand-built capsules did the same job but had to be sized by hand, could not be
/// reached as one adjuster, and grew a sixth one ("all records") that is not a period
/// at all - that one is in the date menu, where "no period" belongs.
struct StatsHeaderView: View {
    @Binding var period: StatsPeriod
    let range: StatsRange?
    let totals: UsageTotals
    let previousTotals: UsageTotals?
    /// Locks released before their deadline inside the range.
    let earlyUnlocks: Int
    let onStep: (Int) -> Void
    let onPickDate: () -> Void
    let onPickCustomRange: () -> Void
    let onShowAll: () -> Void

    /// The periods that are a span of time. `custom` picks one, `all` has none.
    private static let segmented: [StatsPeriod] = [.day, .week, .month, .year, .custom]

    private var comparison: Double? {
        guard let previousTotals, previousTotals.sticks > 0 else { return nil }
        return (Double(totals.sticks) - Double(previousTotals.sticks)) / Double(previousTotals.sticks)
    }

    var body: some View {
        VStack(spacing: Metric.rowSpacing) {
            periodRow
            rangeRow
            totalsRow
            if earlyUnlocks > 0 {
                releaseNote
            }
        }
    }

    // MARK: - Row 1: the period

    private var periodRow: some View {
        Picker("Period", selection: $period) {
            ForEach(Self.segmented) { candidate in
                Text(title(candidate)).tag(candidate)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityLabel("Period")
    }

    // MARK: - Row 2: the date, and what it compares to

    private var rangeRow: some View {
        HStack(spacing: 8) {
            if period.hasStep {
                Button { onStep(-1) } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .accessibilityLabel("Previous")
            }

            // The title is the menu, because that is where "custom range" and "all
            // records" live: both change what the date means, and neither is a step.
            Menu {
                Button {
                    onPickDate()
                } label: {
                    Label("Pick a date", systemImage: "calendar")
                }
                Button {
                    onPickCustomRange()
                } label: {
                    Label("Custom range", systemImage: "calendar.badge.clock")
                }
                Button {
                    onShowAll()
                } label: {
                    Label("All records", systemImage: "infinity")
                }
            } label: {
                HStack(spacing: 4) {
                    Text(rangeTitle)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if period != .all {
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .disabled(period == .all)

            if period.hasStep {
                Button { onStep(1) } label: {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .disabled(!(range?.canStepForward() ?? false))
                .accessibilityLabel("Next")
            }

            Spacer(minLength: 0)

            if period.hasStep, let comparison {
                StatusPill(
                    text: "\(comparison >= 0 ? "+" : "")\(Int((comparison * 100).rounded()))%",
                    systemImage: comparison > 0.02 ? "arrow.up.right" : (comparison < -0.02 ? "arrow.down.right" : "equal"),
                    tone: comparison > 0.02 ? .warning : (comparison < -0.02 ? .success : .neutral)
                )
            }
        }
    }

    // MARK: - Row 3: four equal tiles

    private var totalsRow: some View {
        HStack(spacing: Metric.tileSpacing) {
            MetricTile(
                title: "sticks",
                value: "\(totals.sticks)",
                icon: "rectangle.portrait.fill",
                tint: .metricTint(.sticks)
            )
            MetricTile(
                title: "puffs",
                value: "\(totals.puffs)",
                icon: "wind",
                tint: .metricTint(.puffs)
            )
            MetricTile(
                title: "hours",
                value: String(format: "%.1f", totals.heatingHours),
                icon: "clock",
                tint: .metricTint(.heatingTime)
            )
            MetricTile(
                title: "spend",
                value: totals.isPriced ? MoneyFormat.compact(totals.spend) : "–",
                icon: "banknote",
                tint: totals.isPriced ? .metricTint(.spend) : .secondary
            )
        }
    }

    /// The health lock is the only thing in the app that stops a device heating, so how often
    /// it is overridden is a fact about the numbers above rather than a footnote.
    private var releaseNote: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock.open")
            Text(String(format: String(localized: "%d released early"), earlyUnlocks))
            Spacer(minLength: 0)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func title(_ period: StatsPeriod) -> LocalizedStringKey {
        switch period {
        case .day: return "Day"
        case .week: return "Week"
        case .month: return "Month"
        case .year: return "Year"
        case .custom: return "Custom"
        case .all: return "All"
        }
    }

    private var rangeTitle: String {
        guard let range else { return String(localized: "No records yet") }
        switch period {
        case .day:
            return range.interval.start.formatted(date: .abbreviated, time: .omitted)
        case .week, .month, .custom:
            let start = range.interval.start.formatted(date: .abbreviated, time: .omitted)
            let end = range.interval.end.addingTimeInterval(-1).formatted(date: .abbreviated, time: .omitted)
            return "\(start) – \(end)"
        case .year:
            return range.interval.start.formatted(.dateTime.year())
        case .all:
            return String(localized: "All records")
        }
    }
}

extension StatsPeriod {
    /// Whether the period is a span the ‹ › control can move through.
    var hasStep: Bool { stepComponent != nil }
}
