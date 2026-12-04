import Charts
import SwiftUI

/// One screen that answers: how much, when, against what, and per device.
///
/// Order is deliberate — period, range, totals, chart, the touched bar, the density
/// view, then the conclusions, the device split and finally the raw reads.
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
        return "\(selectedDevices.count) devices"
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
                VStack(spacing: 12) {
                    StatsHeaderView(
                        period: $period,
                        range: range,
                        totals: totals,
                        previousTotals: previousTotals,
                        deviceLabel: deviceLabel,
                        onStep: step,
                        onPickDate: { isPickingDate = true },
                        onPickDevices: { isPickingDevices = true }
                    )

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
                                onClear: { self.pinned = nil }
                            )
                        }
                    } else {
                        allTimeCard
                    }

                    miniTrends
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
                    deviceSplitCard
                    lifetimeCard
                    readLogLink
                }
                .padding(16)
            }
            .navigationTitle("Statistics")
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

    // MARK: - Date control

    private var datePickerSheet: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if period.usesRangePicker {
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
                } else {
                    DatePicker(
                        "Pick",
                        selection: $anchor,
                        in: ...Date(),
                        displayedComponents: pickerComponents
                    )
                    .datePickerStyle(.graphical)
                }
                Spacer()
            }
            .padding(16)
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

    // MARK: - Sections

    private var rhythmCard: some View {
        let shares = insights
        return GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading("Rhythm", subtitle: "The shape of this period")
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    cell("Streak", "\(shares.streakDays)", note: "longest \(shares.longestStreakInRange)")
                    if let best = shares.bestDay {
                        cell("Busiest day", "\(best.sticks) sticks", note: weekdayName(for: best.dayIdentifier))
                    } else {
                        cell("Busiest day", "–", note: "No records yet")
                    }
                    if let hour = shares.busiestHour {
                        cell("Busiest hour", "\(String(format: "%02d", hour)):00", note: "\(shares.trackedDays) days with records")
                    } else {
                        cell("Busiest hour", "–", note: "No records yet")
                    }
                    if let share = shares.weekendShare {
                        cell("Weekend share", "\(Int((share * 100).rounded()))%", note: "weekend vs weekdays")
                    } else {
                        cell("Weekend share", "–", note: "No records yet")
                    }
                    if let spacing = shares.averageSpacingHours {
                        cell("Spacing", String(format: String(localized: "%.1f h"), spacing), note: "estimated from read times")
                    } else {
                        cell("Spacing", "–", note: "needs 2+ sticks in a day")
                    }
                    if let perDay = shares.packsPerDay, let sticks = shares.sticksPerDay {
                        cell("Packs per day", String(format: String(localized: "%.2f packs"), perDay), note: String(format: String(localized: "%.1f sticks a day"), sticks))
                    } else {
                        cell("Packs per day", "–", note: "No records yet")
                    }
                }
            }
        }
    }

    private var miniTrends: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading("All four at once", subtitle: "Puffs, smoking time and spend over the same buckets")
                trendRow("Puffs", values: buckets.map { Double($0.total.puffs) }, tint: .metric(.puffs))
                trendRow("Smoking time", values: buckets.map { $0.total.heatingHours * 60 }, tint: .metric(.heatingTime))
                if totals.isPriced {
                    trendRow("Spend", values: buckets.map(\.total.spend), tint: .metric(.spend))
                }
            }
        }
    }

    private func trendRow(_ title: LocalizedStringKey, values: [Double], tint: Color) -> some View {
        let peak = max(values.max() ?? 0, 1)
        let total = values.reduce(0, +)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption)
                Text(title == "Spend" ? MoneyFormat.compact(total) : formatted(sum: total, title: title))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(width: 74, alignment: .leading)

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
                .fill(tint.opacity(0.14))

                Path { path in
                    for (index, point) in points.enumerated() {
                        if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                }
                .stroke(tint, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))

                Path { path in
                    path.move(to: CGPoint(x: 0, y: height - 0.5))
                    path.addLine(to: CGPoint(x: geometry.size.width, y: height - 0.5))
                }
                .stroke(Color.secondary.opacity(0.2), lineWidth: 0.5)
            }
            .frame(height: 30)
        }
    }

    private func formatted(sum: Double, title: LocalizedStringKey) -> String {
        if title == "Smoking time" { return String(format: String(localized: "%.0f min"), sum) }
        return String(format: "%.0f", sum)
    }

    private var weekdayCard: some View {
        let profile = weekdayProfile
        let peak = max(profile.map(\.value).max() ?? 0, 1)
        return GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading("Weekday distribution", subtitle: "Which days carry the most")
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(Array(profile.enumerated()), id: \.offset) { _, entry in
                        VStack(spacing: 3) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color.metric(.sticks).opacity(entry.value > 0 ? 0.85 : 0.12))
                                .frame(height: max(6, 44 * entry.value / peak))
                            Text(entry.label).font(.system(size: 8)).foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity)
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
        return GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading("Per device", subtitle: "What each device used in this range")
                if rows.isEmpty {
                    Text("No devices to show.").font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(Array(rows.enumerated()), id: \.element.device.id) { index, row in
                    HStack(spacing: 8) {
                        Circle().fill(Color.seriesColor(index)).frame(width: 7, height: 7)
                        Text(verbatim: row.device.name).font(.subheadline)
                        Spacer()
                        Text("\(row.totals.sticks) sticks · \(row.totals.puffs) puffs")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    GeometryReader { geometry in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.seriesColor(index).opacity(0.7))
                            .frame(width: geometry.size.width * CGFloat(Double(row.totals.sticks) / Double(peak)))
                    }
                    .frame(height: 5)
                }
            }
        }
    }

    private var lifetimeCard: some View {
        let rows = UsageQuery.lifetime(in: manager.ledger, deviceID: deviceIDs.count == 1 ? deviceIDs.first : nil)
            .filter { deviceIDs.isEmpty || deviceIDs.contains($0.device.id) }
        return GlassCard(tint: .purple) {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading("Lifetime totals", subtitle: "Counted by the device itself since it was made")
                if rows.isEmpty {
                    Text("No lifetime counters yet. They appear after the first successful read.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                ForEach(rows) { row in
                    HStack {
                        Text(verbatim: row.device.name).font(.subheadline)
                        Spacer()
                        if let counters = row.counters {
                            Text("\(counters.sticks) sticks · \(counters.puffs) puffs · \(String(format: "%.0f", Double(counters.heatingSeconds) / 3600)) h")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        } else {
                            Text("not read yet").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private var readLogLink: some View {
        let reads = readsInRange
        return NavigationLink {
            ReadLogView(
                reads: reads,
                rangeTitle: range.map(rangeDescription) ?? "All",
                isPriced: totals.isPriced
            )
        } label: {
            GlassCard {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Read log").font(.subheadline.weight(.semibold))
                        Text("\(reads.count) reads · by the time they happened")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var allTimeCard: some View {
        GlassCard(tint: .purple) {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeading("All records", subtitle: "Across devices, from the first record")
                Text("The lifetime view has no comparable time axis, so there is no chart. The lifetime totals and the read log below cover everything.")
                    .font(.caption2)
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

    /// Sunday-first weekday initials from the current locale, so the axis is not
    /// hard-coded to one language.
    private func weekdayLetters() -> [Int: String] {
        var letters: [Int: String] = [:]
        var calendar = Calendar.current
        calendar.firstWeekday = 1
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        for (index, symbol) in symbols.enumerated() {
            letters[index + 1] = symbol
        }
        return letters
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
        let labels: [Int: String] = weekdayLetters()
        let first = calendar.firstWeekday
        return (0..<7).map { offset in
            let weekday = (first - 1 + offset) % 7 + 1
            let count = counts[weekday] ?? 0
            return WeekdayEntry(
                label: labels[weekday] ?? "?",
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

    private func cell(_ title: LocalizedStringKey, _ value: String, note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.headline.monospacedDigit())
            Text(note).font(.system(size: 9)).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 10))
    }

    private func step(_ direction: Int) {
        guard let current = range else { return }
        let moved = current.stepped(by: direction)
        anchor = moved.interval.start
        if period == .custom { customRange = moved.interval }
        pinned = nil
    }
}
