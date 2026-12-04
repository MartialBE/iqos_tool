import Charts
import SwiftUI

/// Everything above the chart on the statistics screen: period, date, device filter
/// and the four totals.
///
/// The old screen had three independent filter rows and showed one metric at a time.
/// This one shows all four numbers at once and asks a single question — which period.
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
            periodChips
            rangeRow
            totalsRow
        }
    }

    private var periodChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(StatsPeriod.allCases) { candidate in
                    let active = candidate == period
                    Button {
                        period = candidate
                    } label: {
                        Text(title(candidate))
                            .font(.subheadline.weight(active ? .semibold : .regular))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(
                                active ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06),
                                in: .capsule
                            )
                            .overlay(
                                Capsule().strokeBorder(active ? Color.accentColor : .clear)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 2)
        }
    }

    private var rangeRow: some View {
        HStack(spacing: 8) {
            if period != .all {
                Button { onStep(-1) } label: {
                    Image(systemName: "chevron.left").font(.footnote.weight(.semibold))
                }
                .buttonStyle(.glass)
            }
            Button {
                onPickDate()
            } label: {
                HStack(spacing: 5) {
                    Text(rangeTitle)
                        .font(.subheadline.weight(.semibold))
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
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.glass)
        }
    }

    private var totalsRow: some View {
        HStack(spacing: 8) {
            tile("\(totals.sticks)", "sticks", .metric(.sticks))
            tile("\(totals.puffs)", "puffs", .metric(.puffs))
            tile(String(format: "%.1f", totals.heatingHours), "smoking hours", .metric(.heatingTime))
            if totals.isPriced {
                tile(MoneyFormat.compact(totals.spend), "Spend", .metric(.spend))
            }
        }
    }

    private func tile(_ value: String, _ unit: LocalizedStringKey, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(tint)
            Text(unit).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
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
        guard let range else { return "No records yet" }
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
            return "All records"
        }
    }
}
