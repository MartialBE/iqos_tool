import Charts
import SwiftUI

/// The main chart: one bar per bucket, stacked by device, with a tooltip that follows
/// the finger and a detail strip that keeps the numbers after it lifts.
///
/// The tooltip alone is not enough on a phone: the finger covers the bar it is asking
/// about, so the same numbers are repeated in `selectionStrip` below the plot.
struct StatsChartCard: View {
    let buckets: [StackedBucket]
    let dimension: UsageDimension
    let isPriced: Bool
    let average: Double
    let bucketLabel: (StackedBucket) -> String
    let axisLabel: (Date) -> String

    @Binding var pinned: StackedBucket?

    @State private var selection: Date?

    private var maxSticks: Double {
        max(buckets.map { Double($0.total.sticks) }.max() ?? 0, 1)
    }

    private var unit: Calendar.Component {
        dimension == .hour ? .hour : dimension.calendarComponent
    }

    private var active: StackedBucket? {
        if let selection, let match = nearestBucket(to: selection) { return match }
        return pinned
    }

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Chart {
                    ForEach(buckets) { bucket in
                        ForEach(bucket.slices) { slice in
                            BarMark(
                                x: .value("Time", bucket.start, unit: unit),
                                y: .value("Sticks", Double(slice.totals.sticks)),
                                width: dimension == .hour ? .fixed(9) : .ratio(0.62)
                            )
                            .foregroundStyle(by: .value("Device", slice.name))
                            .cornerRadius(dimension == .hour ? 2 : 4)
                        }
                    }

                    if average > 0 {
                        RuleMark(y: .value("Average", average))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .foregroundStyle(.secondary.opacity(0.6))
                            .annotation(position: .top, alignment: .leading) {
                                Text("avg \(formatted(average))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                    }

                    if let active {
                        RuleMark(x: .value("Selected", active.start, unit: unit))
                            .lineStyle(StrokeStyle(lineWidth: 1))
                            .foregroundStyle(.primary.opacity(0.35))
                            .annotation(
                                position: .top,
                                spacing: 0,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))
                            ) {
                                tooltip(active)
                            }
                    }
                }
                .chartXSelection(value: $selection)
                .chartForegroundStyleScale(domain: domain, range: colors)
                .chartLegend(buckets.count > 1 ? .visible : .hidden)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: dimension == .hour ? 6 : 5)) { value in
                        AxisGridLine().foregroundStyle(.primary.opacity(0.06))
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                Text(axisLabel(date))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks { value in
                        AxisGridLine().foregroundStyle(.primary.opacity(0.06))
                        AxisValueLabel {
                            if let raw = value.as(Double.self) {
                                Text(formatted(raw))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .chartYScale(domain: 0...(maxSticks * 1.25))
                .frame(height: 190)
                .animation(.smooth(duration: 0.25), value: buckets)

                if buckets.allSatisfy({ $0.total.sticks == 0 }) {
                    Text("This range has nothing recorded yet. Usage is only counted while the app can reach a device.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                } else {
                    Text("Press and drag across the chart to read a bar; the numbers stay below after you let go.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    // MARK: - Tooltip and strip

    private func tooltip(_ bucket: StackedBucket) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(bucketLabel(bucket))
                .font(.caption2.weight(.semibold))
            Text("\(bucket.total.sticks) sticks · \(bucket.total.puffs) puffs")
                .font(.caption2)
                .foregroundStyle(.secondary)
            ForEach(bucket.slices) { slice in
                HStack(spacing: 4) {
                    Circle()
                        .fill(color(for: slice.name))
                        .frame(width: 5, height: 5)
                    Text(verbatim: slice.name)
                        .font(.caption2)
                    Text("\(slice.totals.sticks)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(7)
        .background(.regularMaterial, in: .rect(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.12))
        )
        .fixedSize()
    }

    // MARK: - Helpers

    private var domain: [String] {
        var seen: [String] = []
        for bucket in buckets {
            for slice in bucket.slices where !seen.contains(slice.name) {
                seen.append(slice.name)
            }
        }
        return seen
    }

    private var colors: [Color] {
        domain.enumerated().map { index, _ in Color.seriesColor(index) }
    }

    func color(for name: String) -> Color {
        Color.seriesColor(domain.firstIndex(of: name) ?? 0)
    }

    private func formatted(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }

    private func nearestBucket(to date: Date) -> StackedBucket? {
        buckets.min { lhs, rhs in
            abs(lhs.start.timeIntervalSince(date)) < abs(rhs.start.timeIntervalSince(date))
        }
    }
}

/// The numbers of the touched bar, kept on screen after the finger lifts.
struct StatsSelectionStrip: View {
    let bucket: StackedBucket
    let label: String
    let isPriced: Bool
    let colors: [String: Color]
    let onClear: () -> Void

    var body: some View {
        GlassCard(tint: .accentColor) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(label).font(.subheadline.weight(.semibold))
                    Spacer()
                    Button(action: onClear) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
                HStack(spacing: 16) {
                    figure("\(bucket.total.sticks)", "sticks")
                    figure("\(bucket.total.puffs)", "puffs")
                    figure(String(format: "%.0f", bucket.total.heatingHours * 60), "min")
                    if isPriced {
                        figure(MoneyFormat.compact(bucket.total.spend), "Spend")
                    }
                }
                if bucket.slices.count > 1 {
                    ForEach(bucket.slices) { slice in
                        HStack(spacing: 6) {
                            Circle()
                                .fill(colors[slice.name] ?? Color.seriesColor(0))
                                .frame(width: 6, height: 6)
                            Text(verbatim: slice.name).font(.caption2)
                            Spacer()
                            Text("\(slice.totals.sticks) 支 · \(slice.totals.puffs) 口 · \(String(format: "%.1f", slice.totals.heatingHours)) h")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func figure(_ value: String, _ unit: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.headline.monospacedDigit())
            Text(unit).font(.caption2).foregroundStyle(.secondary)
        }
    }
}
