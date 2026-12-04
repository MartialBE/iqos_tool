import SwiftUI

/// Period, date, device filter and the four totals.
///
/// The period chips get a row of their own — they were scrolling off the edge — and
/// "all" moved out of the row into a round button in the corner, because it is a
/// different kind of choice: not a period, but "no period at all".
struct StatsHeaderView: View {
    @Binding var period: StatsPeriod
    let range: StatsRange?
    let totals: UsageTotals
    let previousTotals: UsageTotals?
    let deviceLabel: String
    let onStep: (Int) -> Void
    let onPickDate: () -> Void
    let onPickDevices: () -> Void

    private var comparison: Double? {
        guard let previousTotals, previousTotals.sticks > 0 else { return nil }
        return (Double(totals.sticks) - Double(previousTotals.sticks)) / Double(previousTotals.sticks)
    }

    var body: some View {
        VStack(spacing: 10) {
            periodRow
            rangeRow
            totalsRow
        }
    }

    // MARK: - Row 1: periods, then "all"

    private var periodRow: some View {
        HStack(spacing: 8) {
            ForEach([StatsPeriod.day, .week, .month, .year, .custom]) { candidate in
                let active = candidate == period
                Button {
                    period = candidate
                } label: {
                    Text(title(candidate))
                        .font(.subheadline.weight(active ? .semibold : .regular))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            active ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05),
                            in: .capsule
                        )
                        .overlay(
                            Capsule().strokeBorder(active ? Color.accentColor : .clear, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }

            Button {
                period = .all
            } label: {
                Image(systemName: "infinity")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 34, height: 34)
                    .background(
                        period == .all ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.05),
                        in: .circle
                    )
                    .overlay(Circle().strokeBorder(period == .all ? Color.accentColor : .clear))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("All records")
        }
    }

    // MARK: - Row 2: the date and the filters

    private var rangeRow: some View {
        HStack(spacing: 8) {
            if period != .all {
                Button { onStep(-1) } label: {
                    Image(systemName: "chevron.left").font(.footnote.weight(.semibold))
                }
                .buttonStyle(.glass)
            }
            Button(action: onPickDate) {
                HStack(spacing: 5) {
                    Text(rangeTitle)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if period != .all {
                        Image(systemName: "calendar").font(.caption2)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(period == .all)
            if period != .all {
                Button { onStep(1) } label: {
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                }
                .buttonStyle(.glass)
                .disabled(!(range?.canStepForward ?? false))
            }
            Spacer(minLength: 0)
            if let comparison {
                StatusPill(
                    text: "\(comparison >= 0 ? "+" : "")\(Int((comparison * 100).rounded()))%",
                    systemImage: comparison > 0.02 ? "arrow.up.right" : (comparison < -0.02 ? "arrow.down.right" : "equal"),
                    tone: comparison > 0.02 ? .warning : (comparison < -0.02 ? .success : .neutral)
                )
            }
            Button(action: onPickDevices) {
                Label(deviceLabel, systemImage: "line.3.horizontal.decrease.circle")
                    .font(.caption)
                    .lineLimit(1)
            }
            .buttonStyle(.glass)
        }
    }

    // MARK: - Row 3: four equal tiles

    private var totalsRow: some View {
        HStack(spacing: 8) {
            tile("\(totals.sticks)", "sticks", "🚬", .metric(.sticks))
            tile("\(totals.puffs)", "puffs", "💨", .metric(.puffs))
            tile(String(format: "%.1f", totals.heatingHours), "hours", "⏱", .metric(.heatingTime))
            if totals.isPriced {
                tile(MoneyFormat.compact(totals.spend), "spend", "💰", .metric(.spend))
            } else {
                tile("–", "spend", "💰", .secondary)
            }
        }
    }

    /// Every tile takes the same width and never wraps: the money tile used to grow
    /// to two lines and push its neighbours out of line.
    private func tile(_ value: String, _ unit: LocalizedStringKey, _ emoji: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(emoji).font(.caption)
            Text(value)
                .font(.headline.monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
            Text(unit)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 12))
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
