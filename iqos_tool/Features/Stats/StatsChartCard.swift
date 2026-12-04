import Charts
import SwiftUI

/// The main chart: one bar per bucket, stacked by device, with a tooltip that follows
/// the finger and a detail strip that keeps the numbers after it lifts.
///
/// The tooltip alone is not enough on a phone: the finger covers the bar it is asking
/// about, so the same numbers are repeated in `selectionStrip` below the plot.
struct StatsChartCard: View {
    let buckets: [StackedBucket]
    /// The whole period, so the axis spans it even when most of it is empty.
    let interval: DateInterval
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

    /// How many buckets between two labels: enough labels to read the axis, few
    /// enough that they do not overlap on a 390 pt screen.
    private var labelStride: Int {
        switch dimension {
        case .hour: return 3
        case .day: return buckets.count > 14 ? 5 : 1
        case .week: return 2
        case .month: return buckets.count > 12 ? 2 : 1
        case .year: return 1
        }
    }

    private var active: StackedBucket? {
        if let selection, let match = nearestBucket(to: selection) { return match }
        return pinned
    }

    var body: some View {
        Card {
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
                    }
                }
                .chartXSelection(value: $selection)
                // Per bucket, not per sample: the drag reports a new date continuously,
                // and buzzing on that would be a rattle rather than a tick.
                .sensoryFeedback(.selection, trigger: active?.start)
                // The strip under the plot claims the numbers stay after the finger
                // lifts, which needs `pinned` to follow the drag. Not animated: a drag
                // that lags its finger is the one thing worse than no motion at all.
                .onChange(of: selection) { _, newValue in
                    guard let newValue, let bucket = nearestBucket(to: newValue) else { return }
                    pinned = bucket
                }
                .chartXScale(domain: interval.start...interval.end)
                .chartForegroundStyleScale(domain: domain, range: colors)
                .chartLegend(buckets.count > 1 ? .visible : .hidden)
                .chartXAxis {
                    // A tick for every bucket, so the timeline reads as continuous.
                    AxisMarks(values: .stride(by: unit, count: 1)) { _ in
                        AxisGridLine().foregroundStyle(.primary.opacity(0.05))
                    }
                    // Labels are thinned to what fits, but they never skip a gap in
                    // the axis itself.
                    AxisMarks(values: .stride(by: unit, count: labelStride)) { value in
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
                // The tooltip lives in an overlay rather than in a mark annotation:
                // an annotation shares the layer of the marks, so the bars of the other
                // devices draw straight over its text and its background disappears
                // into them. Here it is painted after the plot, on an opaque surface,
                // and it never swallows the drag that drives `chartXSelection`.
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        if let active,
                           let plotAnchor = proxy.plotFrame,
                           let x = proxy.position(forX: active.start) {
                            let plot = geo[plotAnchor]
                            let width: CGFloat = 150
                            let centre = min(
                                max(plot.minX + x, plot.minX + width / 2),
                                plot.maxX - width / 2
                            )
                            tooltip(active)
                                .frame(width: width, alignment: .leading)
                                .offset(x: centre - width / 2, y: plot.minY + 4)
                        }
                    }
                    .allowsHitTesting(false)
                }

                if buckets.allSatisfy({ $0.total.sticks == 0 }) {
                    Text("This range has nothing recorded yet. Usage is only counted while the app can reach a device.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Press and drag across the chart to read a bar; the numbers stay below after you let go.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Tooltip and strip

    private func tooltip(_ bucket: StackedBucket) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(bucketLabel(bucket))
                .font(.caption.weight(.semibold))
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
        .foregroundStyle(.primary)
        .padding(8)
        // A solid, opaque surface. Drawn as a shape style inside `.background` it
        // resolved to nothing and the bars showed through the numbers.
        .background(Palette.grouped, in: .rect(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(Palette.separator)
        }
        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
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
        Card(tint: .accentColor) {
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
                            Text("\(slice.totals.sticks) sticks · \(slice.totals.puffs) puffs · \(String(format: "%.1f", slice.totals.heatingHours)) h")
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
