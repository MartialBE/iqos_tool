import Charts
import SwiftUI

/// The statistics screen: a dimension, a metric, and the numbers that fall out of
/// them.
struct StatsView: View {
    @EnvironmentObject private var manager: DeviceManager

    @State private var dimension: UsageDimension = .day
    @State private var metric: UsageMetric = .sticks
    @State private var anchor = Date()
    @State private var deviceScope: String?

    private var calendar: Calendar { .current }

    private var interval: DateInterval {
        dimension.defaultInterval(endingAt: anchor, calendar: calendar)
    }

    private var buckets: [UsageBucket] {
        manager.buckets(dimension, interval: interval, deviceID: deviceScope)
    }

    private var totals: UsageTotals {
        manager.totals(interval: interval, deviceID: deviceScope)
    }

    private var insights: UsageQuery.Insights {
        manager.insights(interval: interval, deviceID: deviceScope)
    }

    /// Same length window immediately before this one, for the "vs previous" line.
    private var previousTotals: UsageTotals {
        let length = interval.duration
        let previous = DateInterval(start: interval.start.addingTimeInterval(-length), duration: length)
        return manager.totals(interval: previous, deviceID: deviceScope)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    scopePicker
                    pickers
                    headlineCard
                    chartCard
                    insightsGrid
                    heatmapCard
                    if deviceScope == nil, manager.knownDevices.count > 1 {
                        breakdownCard
                    }
                    lifetimeCard
                }
                .padding(16)
            }
            .navigationTitle("Statistics")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        shift(-1)
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                }
                ToolbarItem(placement: .principal) {
                    Text(rangeTitle)
                        .font(.subheadline.weight(.semibold))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        shift(1)
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(anchor >= Date())
                }
            }
        }
    }

    // MARK: - Pickers

    private var scopePicker: some View {
        ChipPicker(
            options: [String?.none] + manager.knownDevices.map { Optional($0.id) },
            title: { id in
                guard let id else { return String(localized: "All devices") }
                return manager.knownDevices.first { $0.id == id }?.displayName ?? id
            },
            selection: $deviceScope
        )
    }

    private var pickers: some View {
        VStack(spacing: 8) {
            ChipPicker(
                options: UsageDimension.allCases,
                title: { dimensionTitle($0) },
                selection: $dimension
            )
            ChipPicker(
                options: UsageMetric.allCases,
                title: { metricTitle($0) },
                selection: $metric
            )
        }
    }

    // MARK: - Headline

    private var headlineCard: some View {
        let delta = metric.value(totals) - metric.value(previousTotals)
        return GlassCard(tint: .metricTint(metric)) {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading(
                    dimension == .hour ? "Selected day" : "Selected range",
                    subtitle: deviceScope == nil ? "All devices merged" : "One device"
                )
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(formatted(metric.value(totals), metric: metric))
                        .font(.system(size: 38, weight: .semibold, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText())
                    Text(metricUnit(metric))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if delta != 0 {
                        Label(
                            "\(delta > 0 ? "+" : "")\(formatted(delta, metric: metric))",
                            systemImage: delta > 0 ? "arrow.up.right" : "arrow.down.right"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(delta > 0 ? .orange : .green)
                    }
                }
                HStack(spacing: 10) {
                    MetricTile(title: "Sticks", value: "\(totals.sticks)", icon: "rectangle.portrait.fill", tint: .orange)
                    MetricTile(title: "Puffs", value: "\(totals.puffs)", icon: "wind", tint: .teal)
                    MetricTile(title: "Heating", value: heatText(totals), icon: "flame", tint: .purple)
                }
                if totals.isPriced {
                    Text("Spent \(MoneyFormat.compact(totals.spend))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if totals.sticks > 0 {
                    Text("No pack price set yet, so money is not counted.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Chart

    private var chartCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading(LocalizedStringKey(metricTitle(metric)), subtitle: dimensionSubtitle)
                Chart(buckets) { bucket in
                    BarMark(
                        x: .value("Time", bucket.start, unit: chartUnit),
                        y: .value(metricTitle(metric), bucket.value(metric)),
                        width: dimension == .hour ? .fixed(9) : .ratio(0.6)
                    )
                    .foregroundStyle(Color.metricTint(metric).gradient)
                    .cornerRadius(dimension == .hour ? 3 : 5)
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: dimension == .hour ? 6 : 5)) { value in
                        AxisGridLine().foregroundStyle(.white.opacity(0.08))
                        AxisValueLabel(format: axisFormat)
                    }
                }
                .chartYAxis {
                    AxisMarks { value in
                        AxisGridLine().foregroundStyle(.white.opacity(0.08))
                        AxisValueLabel {
                            if let raw = value.as(Double.self) {
                                Text(formatted(raw, metric: metric))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(height: 180)
                .animation(.smooth(duration: 0.3), value: buckets)

                if buckets.allSatisfy({ $0.totals.isEmpty }) {
                    Text("Nothing recorded in this range yet. The app can only record usage while it can reach the device.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    // MARK: - Insights

    private var insightsGrid: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                MetricTile(
                    title: "Streak",
                    value: "\(insights.streakDays) d",
                    caption: "days in a row",
                    icon: "flame.fill",
                    tint: .orange
                )
                MetricTile(
                    title: "Puffs / stick",
                    value: insights.puffsPerStick.map { String(format: "%.1f", $0) } ?? "–",
                    caption: insights.trackedDays > 0 ? "\(insights.trackedDays) tracked days" : nil,
                    icon: "wind",
                    tint: .teal
                )
            }
            HStack(spacing: 10) {
                MetricTile(
                    title: "Time / stick",
                    value: insights.secondsPerStick.map { "\(Int($0.rounded())) s" } ?? "–",
                    caption: "heating per stick",
                    icon: "timer",
                    tint: .purple
                )
                MetricTile(
                    title: "Busiest hour",
                    value: insights.busiestHour.map { String(format: "%02d:00", $0) } ?? "–",
                    caption: insights.bestDay.map { "best day \($0.sticks)" },
                    icon: "clock",
                    tint: .indigo
                )
            }
        }
    }

    // MARK: - Heat map

    private var heatmapCard: some View {
        let profile = UsageQuery.hourProfile(
            in: interval,
            deviceID: deviceScope,
            ledger: manager.ledger,
            calendar: calendar
        )
        let maximum = max(profile.values.map(\.sticks).max() ?? 0, 1)
        return GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading("When you smoke", subtitle: "Hour of day, darker is more")
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(0..<24, id: \.self) { hour in
                        let sticks = profile[hour]?.sticks ?? 0
                        let intensity = Double(sticks) / Double(maximum)
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color.metricTint(.sticks).opacity(sticks == 0 ? 0.08 : 0.25 + intensity * 0.75))
                            .frame(height: 18 + intensity * 46)
                            .overlay(alignment: .bottom) {
                                if hour % 6 == 0 {
                                    Text(String(format: "%02d", hour))
                                        .font(.system(size: 8))
                                        .foregroundStyle(.secondary)
                                        .offset(y: 12)
                                }
                            }
                    }
                }
                .frame(height: 76, alignment: .bottom)
                .padding(.bottom, 10)
            }
        }
    }

    // MARK: - Breakdown

    private var breakdownCard: some View {
        let rows = UsageQuery.totalsByDevice(in: interval, ledger: manager.ledger, calendar: calendar)
        return GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading("Per device")
                ForEach(rows, id: \.device.id) { row in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.device.name).font(.subheadline)
                            Text("\(row.totals.sticks) sticks · \(row.totals.puffs) puffs")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if totals.sticks > 0 {
                            Text("\(Int(Double(row.totals.sticks) / Double(totals.sticks) * 100))%")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    /// The device's own lifetime counters, next to what this app could attribute to
    /// a period.
    ///
    /// The range filter above decides what the app recorded; these numbers do not
    /// follow it, because the device only ever reports one running total. Showing
    /// both is the honest picture: "everything this device ever did" and "what this
    /// period holds".
    private var lifetimeCard: some View {
        let rows = UsageQuery.lifetime(in: manager.ledger, deviceID: deviceScope)
        let totalSticks = rows.reduce(0) { $0 + ($1.counters?.sticks ?? 0) }
        return GlassCard(tint: .purple) {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeading(
                    "Lifetime totals",
                    subtitle: "Counted by the device from new, so it includes time before the app"
                )
                if rows.isEmpty {
                    Text("No lifetime counters yet. They arrive with the first successful read.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(verbatim: row.device.name).font(.subheadline)
                            Spacer()
                            if let counters = row.counters {
                                Text("\(counters.sticks) sticks")
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if let counters = row.counters {
                            Text(
                                "\(counters.puffs) puffs · \(String(format: "%.1f", Double(counters.heatingSeconds) / 3600)) h heating"
                            )
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            if totalSticks > 0, rows.count > 1 {
                                ProgressView(value: Double(counters.sticks), total: Double(totalSticks))
                                    .tint(.purple)
                            }
                            Text("This app watched \(row.recorded.sticks) sticks and \(row.recorded.puffs) puffs grow.")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        } else {
                            Text("Not read yet")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func shift(_ direction: Int) {
        let component = dimension.calendarComponent
        let step = dimension == .hour ? 1 : (dimension == .day ? 1 : 1)
        guard let moved = calendar.date(byAdding: component, value: direction * step, to: anchor) else { return }
        anchor = min(moved, Date())
    }

    private var chartUnit: Calendar.Component {
        dimension == .hour ? .hour : dimension.calendarComponent
    }

    private var axisFormat: Date.FormatStyle {
        switch dimension {
        case .hour: return .dateTime.hour()
        case .day: return .dateTime.month(.defaultDigits).day()
        case .week: return .dateTime.month(.defaultDigits).day()
        case .month: return .dateTime.month(.abbreviated)
        case .year: return .dateTime.year()
        }
    }

    private var rangeTitle: String {
        switch dimension {
        case .hour:
            return interval.start.formatted(date: .abbreviated, time: .omitted)
        case .day, .week:
            return "\(interval.start.formatted(date: .abbreviated, time: .omitted)) – \(interval.end.addingTimeInterval(-1).formatted(date: .abbreviated, time: .omitted))"
        case .month:
            return interval.start.formatted(.dateTime.year().month(.wide))
        case .year:
            return "\(Calendar.current.component(.year, from: interval.start))"
        }
    }

    private var dimensionSubtitle: LocalizedStringKey {
        switch dimension {
        case .hour: return "Per hour"
        case .day: return "Per day"
        case .week: return "Per week"
        case .month: return "Per month"
        case .year: return "Per year"
        }
    }

    private func dimensionTitle(_ dimension: UsageDimension) -> String {
        switch dimension {
        case .hour: return String(localized: "Hour")
        case .day: return String(localized: "Day")
        case .week: return String(localized: "Week")
        case .month: return String(localized: "Month")
        case .year: return String(localized: "Year")
        }
    }

    private func metricTitle(_ metric: UsageMetric) -> String {
        switch metric {
        case .sticks: return String(localized: "Sticks")
        case .puffs: return String(localized: "Puffs")
        case .heatingTime: return String(localized: "Heating time")
        case .spend: return String(localized: "Spend")
        }
    }

    private func metricUnit(_ metric: UsageMetric) -> String {
        switch metric {
        case .sticks: return String(localized: "sticks")
        case .puffs: return String(localized: "puffs")
        case .heatingTime: return String(localized: "hours")
        case .spend: return ""
        }
    }

    private func formatted(_ value: Double, metric: UsageMetric) -> String {
        switch metric {
        case .spend: return MoneyFormat.compact(value)
        case .heatingTime: return String(format: "%.1f", value)
        default: return "\(Int(value.rounded()))"
        }
    }

    private func heatText(_ totals: UsageTotals) -> String {
        if totals.heatingSeconds >= 3600 {
            return String(format: "%.1f h", totals.heatingHours)
        }
        return "\(totals.heatingSeconds / 60) min"
    }
}
