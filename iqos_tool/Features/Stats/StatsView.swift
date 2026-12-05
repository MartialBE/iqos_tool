import Charts
import SwiftUI

/// One screen that answers: how much, when, against what, and per device.
///
/// Order is deliberate — period, range, totals, chart, the touched bar, the shape of
/// the period, then the conclusions, the device split and finally the raw reads.
struct StatsView: View {
    @EnvironmentObject private var manager: DeviceManager

    @State private var period: StatsPeriod = .week
    @State private var anchor = Date()
    @State private var customRange: DateInterval?
    @State private var pinned: StackedBucket?
    @State private var isPickingDevices = false
    @State private var isPickingDate = false

    private var calendar: Calendar { .current }

    private var deviceIDs: Set<String> {
        Set(manager.settings.statisticsDeviceIDs)
    }

    private var selectedDevices: [KnownDevice] {
        let ids = deviceIDs
        guard !ids.isEmpty else { return manager.knownDevices }
        return manager.knownDevices.filter { ids.contains($0.id) }
    }

    private var deviceLabel: String {
        if deviceIDs.isEmpty || selectedDevices.count == manager.knownDevices.count {
            return String(localized: "All")
        }
        if selectedDevices.count == 1 {
            return selectedDevices[0].displayName
        }
        return String(localized: "\(selectedDevices.count) devices")
    }

    private var range: StatsRange? {
        manager.statsRange(period: period, anchor: anchor, customRange: customRange)
    }

    private var totals: UsageTotals {
        guard let range else { return .zero }
        return manager.totals(in: range.interval, deviceIDs: deviceIDs)
    }

    private var previousTotals: UsageTotals? {
        guard let previous = range?.previous else { return nil }
        let value = manager.totals(in: previous, deviceIDs: deviceIDs)
        return value.sticks > 0 ? value : nil
    }

    private var buckets: [StackedBucket] {
        guard let range, let dimension = period.dimension else { return [] }
        return manager.stacked(dimension, in: range.interval, deviceIDs: deviceIDs)
    }

    private var insights: UsageQuery.Insights {
        guard let range else { return UsageQuery.Insights() }
        return manager.insights(in: range.interval, deviceIDs: deviceIDs)
    }

    private var average: Double {
        guard !buckets.isEmpty else { return 0 }
        return Double(buckets.reduce(0) { $0 + $1.total.sticks }) / Double(buckets.count)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Metric.stackSpacing) {
                    StatsHeaderView(
                        period: $period,
                        range: range,
                        totals: totals,
                        previousTotals: previousTotals,
                        earlyUnlocks: insights.earlyUnlocks,
                        onStep: step,
                        onPickDate: { isPickingDate = true },
                        onPickCustomRange: {
                            period = .custom
                            isPickingDate = true
                        },
                        onShowAll: { period = .all }
                    )
                    .padding(.bottom, 2)

                    if period.hasChart {
                        StatsChartCard(
                            buckets: buckets,
                            interval: range?.interval ?? DateInterval(start: anchor, duration: 86_400),
                            dimension: period.dimension ?? .day,
                            isPriced: totals.isPriced,
                            average: average,
                            bucketLabel: bucketLabel,
                            axisLabel: axisLabel,
                            pinned: $pinned
                        )
                        if let pinned {
                            StatsSelectionStrip(
                                bucket: pinned,
                                label: bucketLabel(pinned),
                                isPriced: totals.isPriced,
                                colors: deviceColors,
                                onClear: {
                                    withAnimation(Motion.settle) { self.pinned = nil }
                                }
                            )
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    } else {
                        allTimeCard
                    }

                    rhythmCard

                    if period.hasChart {
                        StatsHeatmapCard(
                            period: period,
                            buckets: buckets,
                            interval: range?.interval ?? DateInterval(start: anchor, duration: 86_400),
                            isPriced: totals.isPriced
                        )
                    }

                    weekdayCard
                    trendsCard
                    deviceSplitCard
                    lifetimeCard
                    readLogLink
                }
                .padding(.horizontal, Metric.screenPadding)
                .padding(.top, 8)
                .padding(.bottom, Metric.screenPadding)
            }
            .background(BackgroundWash())
            .sensoryFeedback(.selection, trigger: period)
            .sensoryFeedback(.selection, trigger: manager.settings.statisticsDeviceIDs)
            .sensoryFeedback(.impact(weight: .light), trigger: anchor)
            .sensoryFeedback(.impact(weight: .light), trigger: pinned?.start)
            .navigationTitle("Statistics")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            manager.settings.statisticsDeviceIDs = []
                        } label: {
                            Label("All devices", systemImage: deviceIDs.isEmpty ? "checkmark" : "circle")
                        }
                        Divider()
                        ForEach(manager.knownDevices) { device in
                            Button {
                                toggleDevice(device.id)
                            } label: {
                                Label(
                                    device.displayName,
                                    systemImage: deviceIDs.contains(device.id) ? "checkmark" : "circle"
                                )
                            }
                        }
                    } label: {
                        Label(deviceLabel, systemImage: "line.3.horizontal.decrease.circle")
                            .labelStyle(.titleAndIcon)
                    }
                    .accessibilityLabel("Devices to show")
                }
            }
            .sheet(isPresented: $isPickingDevices) {
                StatsDevicePicker(
                    devices: manager.knownDevices,
                    selection: Binding(
                        get: { manager.settings.statisticsDeviceIDs },
                        set: { manager.settings.statisticsDeviceIDs = $0 }
                    )
                )
            }
            .sheet(isPresented: $isPickingDate) {
                datePickerSheet
            }
        }
    }

    private func toggleDevice(_ id: String) {
        var ids = manager.settings.statisticsDeviceIDs
        if let index = ids.firstIndex(of: id) {
            ids.remove(at: index)
        } else {
            ids.append(id)
        }
        manager.settings.statisticsDeviceIDs = ids
    }

    // MARK: - Date control

    private var datePickerSheet: some View {
        NavigationStack {
            Form {
                if period.usesRangePicker {
                    Section {
                        DatePicker(
                            "From",
                            selection: Binding(
                                get: { customRange?.start ?? anchor },
                                set: { start in
                                    let end = customRange?.end ?? Date()
                                    customRange = DateInterval(start: start, end: max(end, start.addingTimeInterval(86_400)))
                                }
                            ),
                            displayedComponents: .date
                        )
                        DatePicker(
                            "To",
                            selection: Binding(
                                get: { customRange?.end.addingTimeInterval(-1) ?? anchor },
                                set: { end in
                                    let start = customRange?.start ?? anchor
                                    customRange = DateInterval(start: start, end: max(end, start).addingTimeInterval(86_400))
                                }
                            ),
                            displayedComponents: .date
                        )
                    }
                } else {
                    Section {
                        DatePicker(
                            "Pick",
                            selection: $anchor,
                            in: ...Date(),
                            displayedComponents: pickerComponents
                        )
                        .datePickerStyle(.graphical)
                    }
                }
            }
            .navigationTitle("Choose a period")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { isPickingDate = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var pickerComponents: DatePickerComponents {
        period == .day ? [.date] : [.date]
    }

    // MARK: - The shape of the period

    private var rhythmCard: some View {
        let shares = insights
        return Card {
            VStack(alignment: .leading, spacing: Metric.rowSpacing) {
                SectionHeading("Rhythm", subtitle: "The shape of this period")
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: Metric.tileSpacing), GridItem(.flexible(), spacing: Metric.tileSpacing)],
                    spacing: Metric.tileSpacing
                ) {
                    cell("Streak", "\(shares.streakDays)", note: Text("longest \(shares.longestStreakInRange)"))
                    if let best = shares.bestDay {
                        cell(
                            "Busiest day",
                            String(format: String(localized: "%lld sticks"), best.sticks),
                            note: Text(verbatim: weekdayName(for: best.dayIdentifier))
                        )
                    } else {
                        cell("Busiest day", "–", note: Text("No records yet"))
                    }
                    if let hour = shares.busiestHour {
                        cell("Busiest hour", "\(String(format: "%02d", hour)):00", note: Text("\(shares.trackedDays) days with records"))
                    } else {
                        cell("Busiest hour", "–", note: Text("No records yet"))
                    }
                    if let share = shares.weekendShare {
                        cell("Weekend share", "\(Int((share * 100).rounded()))%", note: Text("weekend vs weekdays"))
                    } else {
                        cell("Weekend share", "–", note: Text("No records yet"))
                    }
                    if let spacing = shares.averageSpacingHours {
                        cell("Spacing", String(format: String(localized: "%.1f h"), spacing), note: Text("estimated from read times"))
                    } else {
                        cell("Spacing", "–", note: Text("needs 2+ sticks in a day"))
                    }
                    if let perDay = shares.packsPerDay, let sticks = shares.sticksPerDay {
                        cell(
                            "Packs per day",
                            String(format: String(localized: "%.2f packs"), perDay),
                            note: Text(String(format: String(localized: "%.1f sticks a day"), sticks))
                        )
                    } else {
                        cell("Packs per day", "–", note: Text("No records yet"))
                    }
                }
            }
        }
    }

    // MARK: - All four metrics

    private enum Trend {
        case puffs, heating, spend

        var title: LocalizedStringKey {
            switch self {
            case .puffs: return "Puffs"
            case .heating: return "Smoking time"
            case .spend: return "Spend"
            }
        }

        func total(_ buckets: [StackedBucket]) -> String {
            switch self {
            case .puffs:
                return String(format: "%.0f", buckets.reduce(0.0) { $0 + Double($1.total.puffs) })
            case .heating:
                return String(format: String(localized: "%.0f min"), buckets.reduce(0.0) { $0 + $1.total.heatingHours * 60 })
            case .spend:
                return MoneyFormat.compact(buckets.reduce(0.0) { $0 + $1.total.spend })
            }
        }

        func value(_ bucket: StackedBucket) -> Double {
            switch self {
            case .puffs: return Double(bucket.total.puffs)
            case .heating: return bucket.total.heatingHours * 60
            case .spend: return bucket.total.spend
            }
        }

        var tint: Color {
            switch self {
            case .puffs: return .metricTint(.puffs)
            case .heating: return .metricTint(.heatingTime)
            case .spend: return .metricTint(.spend)
            }
        }
    }

    private var trendsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Metric.rowSpacing) {
                SectionHeading("All four at once", subtitle: "Puffs, smoking time and spend over the same buckets")
                trendRow(.puffs)
                trendRow(.heating)
                if totals.isPriced {
                    trendRow(.spend)
                }
            }
        }
    }

    private func trendRow(_ trend: Trend) -> some View {
        let values = buckets.map { trend.value($0) }
        let peak = max(values.max() ?? 0, 1)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(trend.title).font(.caption)
                Text(trend.total(buckets))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(width: 76, alignment: .leading)

            GeometryReader { geometry in
                let height = geometry.size.height
                let step = values.count > 1 ? geometry.size.width / CGFloat(values.count - 1) : 0
                let points = values.enumerated().map { index, value in
                    CGPoint(x: CGFloat(index) * step, y: height * (1 - CGFloat(value / peak)))
                }

                Path { path in
                    guard let first = points.first, let last = points.last else { return }
                    path.move(to: CGPoint(x: first.x, y: height))
                    for point in points { path.addLine(to: point) }
                    path.addLine(to: CGPoint(x: last.x, y: height))
                    path.closeSubpath()
                }
                .fill(trend.tint.opacity(0.14))

                Path { path in
                    for (index, point) in points.enumerated() {
                        if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                }
                .stroke(trend.tint, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            }
            .frame(height: 30)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Weekdays

    private var weekdayCard: some View {
        let profile = weekdayProfile
        let peak = max(profile.map(\.value).max() ?? 0, 1)
        return Card {
            VStack(alignment: .leading, spacing: Metric.rowSpacing) {
                SectionHeading("Weekday distribution", subtitle: "Which days carry the most")
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(Array(profile.enumerated()), id: \.offset) { _, entry in
                        VStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color.metricTint(.sticks).opacity(entry.value > 0 ? 0.85 : 0.12))
                                .frame(height: max(6, 52 * entry.value / peak))
                            Text(entry.label)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .combine)
                        .accessibilityValue(Text("\(Int(entry.value.rounded())) sticks"))
                    }
                }
            }
        }
    }

    private var deviceSplitCard: some View {
        let rows = UsageQuery.totalsByDevice(
            in: range?.interval ?? DateInterval(start: anchor, duration: 0),
            ledger: manager.ledger
        ).filter { deviceIDs.isEmpty || deviceIDs.contains($0.device.id) }
        let peak = max(rows.map { $0.totals.sticks }.max() ?? 0, 1)
        return Card {
            VStack(alignment: .leading, spacing: Metric.rowSpacing) {
                SectionHeading("Per device", subtitle: "What each device used in this range")
                if rows.isEmpty {
                    Text("No devices to show.").font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(Array(rows.enumerated()), id: \.element.device.id) { index, row in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Circle().fill(Color.seriesColor(index)).frame(width: 8, height: 8)
                            Text(verbatim: row.device.name).font(.subheadline)
                            Spacer(minLength: 8)
                            Text("\(row.totals.sticks) sticks · \(row.totals.puffs) puffs")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        GeometryReader { geometry in
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color.seriesColor(index).opacity(0.75))
                                .frame(width: geometry.size.width * CGFloat(Double(row.totals.sticks) / Double(peak)))
                        }
                        .frame(height: 6)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private var lifetimeCard: some View {
        let rows = UsageQuery.lifetime(in: manager.ledger, deviceID: deviceIDs.count == 1 ? deviceIDs.first : nil)
            .filter { deviceIDs.isEmpty || deviceIDs.contains($0.device.id) }
        return Card {
            VStack(alignment: .leading, spacing: Metric.rowSpacing) {
                SectionHeading("Lifetime totals", subtitle: "Counted by the device itself since it was made")
                if rows.isEmpty {
                    Text("No lifetime counters yet. They appear after the first successful read.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                ForEach(rows) { row in
                    HStack {
                        Text(verbatim: row.device.name).font(.subheadline)
                        Spacer(minLength: 8)
                        if let counters = row.counters {
                            Text(
                                String(
                                    format: String(localized: "%lld sticks · %lld puffs · %@ h"),
                                    counters.sticks,
                                    counters.puffs,
                                    String(format: "%.0f", Double(counters.heatingSeconds) / 3600)
                                )
                            )
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        } else {
                            Text("not read yet").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private var readLogLink: some View {
        let reads = readsInRange
        return NavigationLink {
            ReadLogView(
                reads: reads,
                rangeTitle: range.map(rangeDescription) ?? String(localized: "All"),
                isPriced: totals.isPriced
            )
        } label: {
            Card {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Read log").font(.subheadline.weight(.semibold))
                        Text("\(reads.count) reads · by the time they happened")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .buttonStyle(.tappableRow)
    }

    private var allTimeCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                SectionHeading("All records", subtitle: "Across devices, from the first record")
                Text("The lifetime view has no comparable time axis, so there is no chart. The lifetime totals and the read log below cover everything.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let first = range?.interval.start {
                    Text("First record: \(first.formatted(date: .long, time: .omitted))")
                        .font(.caption)
                }
            }
        }
    }

    // MARK: - Derived

    private var readsInRange: [UsageQuery.ReadRow] {
        guard let range else { return [] }
        return manager.reads(in: range.interval, deviceIDs: deviceIDs)
    }

    private var deviceColors: [String: Color] {
        var map: [String: Color] = [:]
        for (index, device) in selectedDevices.enumerated() {
            map[device.displayName] = Color.seriesColor(index)
        }
        return map
    }

    private struct WeekdayEntry {
        let label: String
        let value: Double
    }

    /// Weekday initials from the current locale, rotated to the week the user's
    /// calendar starts on. The heat map and this card both read them from here, so the
    /// axis and the calendar grid cannot disagree about which day is first.
    private func weekdayLetters() -> [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return (0..<7).map { symbols[(first + $0) % symbols.count] }
    }

    private var weekdayProfile: [WeekdayEntry] {
        // Average per weekday, so a month with five Mondays is not inflated.
        var sums: [Int: Double] = [:]
        var counts: [Int: Int] = [:]
        guard let range else { return [] }
        for bucket in manager.stacked(.day, in: range.interval, deviceIDs: deviceIDs) {
            let weekday = calendar.component(.weekday, from: bucket.start)
            sums[weekday, default: 0] += Double(bucket.total.sticks)
            counts[weekday, default: 0] += 1
        }
        let labels = weekdayLetters()
        let first = calendar.firstWeekday
        return (0..<7).map { offset in
            let weekday = (first - 1 + offset) % 7 + 1
            let count = counts[weekday] ?? 0
            return WeekdayEntry(
                label: labels[offset],
                value: count > 0 ? (sums[weekday] ?? 0) / Double(count) : 0
            )
        }
    }

    private func bucketLabel(_ bucket: StackedBucket) -> String {
        switch period {
        case .day:
            return bucket.start.formatted(date: .omitted, time: .shortened)
        case .week, .month, .custom:
            return bucket.start.formatted(.dateTime.month().day().weekday(.abbreviated))
        case .year:
            return bucket.start.formatted(.dateTime.year().month(.wide))
        case .all:
            return bucket.start.formatted(date: .abbreviated, time: .omitted)
        }
    }

    private func axisLabel(_ date: Date) -> String {
        switch period.dimension {
        case .hour: return date.formatted(.dateTime.hour())
        case .month: return date.formatted(.dateTime.month(.narrow))
        default: return date.formatted(.dateTime.month(.defaultDigits).day())
        }
    }

    private func rangeDescription(_ range: StatsRange) -> String {
        let start = range.interval.start.formatted(date: .abbreviated, time: .omitted)
        let end = range.interval.end.addingTimeInterval(-1).formatted(date: .abbreviated, time: .omitted)
        return "\(start) – \(end)"
    }

    private func weekdayName(for identifier: String) -> String {
        guard let date = calendar.date(fromUsageDay: identifier) else { return identifier }
        return date.formatted(.dateTime.weekday(.wide))
    }

    private func cell(_ title: LocalizedStringKey, _ value: String, note: Text) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline.monospacedDigit())
            note
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Metric.tilePadding)
        .background(Color.primary.opacity(0.07), in: .rect(cornerRadius: Metric.tileRadius))
        .accessibilityElement(children: .combine)
    }

    private func step(_ direction: Int) {
        guard let current = range else { return }
        let moved = current.stepped(by: direction)
        anchor = moved.interval.start
        if period == .custom { customRange = moved.interval }
        pinned = nil
    }
}
