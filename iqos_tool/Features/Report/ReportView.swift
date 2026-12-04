import SwiftUI

/// The shareable picture of a period.
///
/// Sized at phone width (390 pt, so 1170 px at 3×) because that is what a chat or a
/// feed shows it at: anything wider is shrunk and the type becomes unreadable. It
/// follows the app's current appearance instead of forcing dark.
struct ReportCardView: View {
    let range: StatsRange
    let totals: UsageTotals
    let previousTotals: UsageTotals
    let insights: UsageQuery.Insights
    let dayBuckets: [StackedBucket]
    let deviceRows: [(device: DeviceLedger, totals: UsageTotals)]
    let healthLockMinutes: Int?
    let days: Int

    static let width: CGFloat = 390

    private var comparison: Double? {
        guard previousTotals.sticks > 0 else { return nil }
        return (Double(totals.sticks) - Double(previousTotals.sticks)) / Double(previousTotals.sticks)
    }

    private var tint: Color {
        guard let comparison else { return .secondary }
        if comparison > 0.02 { return .orange }
        if comparison < -0.02 { return .green }
        return .secondary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            hero
            calendarStrip
            costBlock
            if let healthLockMinutes {
                lockBlock(healthLockMinutes)
            }
            footer
        }
        .padding(22)
        .frame(width: Self.width, alignment: .leading)
        .background(cardBackground)
        .clipShape(.rect(cornerRadius: 26))
    }

    // MARK: - Pieces

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("IQ Tool")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(rangeTitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let comparison {
                Text("\(comparison >= 0 ? "+" : "")\(Int((comparison * 100).rounded()))%")
                    .font(.footnote.weight(.bold).monospacedDigit())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(tint.opacity(0.16), in: .capsule)
                    .foregroundStyle(tint)
            }
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(totals.sticks)")
                    .font(.system(size: 84, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                Text("sticks")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            Text(verdict)
                .font(.headline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var verdict: String {
        let perDay = days > 0 ? Double(totals.sticks) / Double(days) : 0
        let base = String(format: String(localized: "%.1f sticks a day on average"), perDay)
        guard let comparison else { return base + "." }
        let delta = totals.sticks - previousTotals.sticks
        if delta == 0 {
            return base + String(localized: ", the same as last period.")
        }
        // Two templates rather than one with a direction placeholder: Chinese and
        // English want the number and the word in opposite orders, and a single
        // sentence cannot be natural in both.
        let template = delta > 0
            ? String(localized: ", %lld more than last period.")
            : String(localized: ", %lld fewer than last period.")
        return base + String(format: template, abs(delta))
    }

    /// Six weeks of days at most: a year of cells would be an unreadable hairbrush.
    private var recentDays: [StackedBucket] {
        Array(dayBuckets.suffix(42))
    }

    private var calendarStrip: some View {
        let peak = max(recentDays.map { $0.total.sticks }.max() ?? 0, 1)
        return VStack(alignment: .leading, spacing: 6) {
            Text("Every day")
                .font(.caption2)
                .foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                ForEach(recentDays) { bucket in
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.orange.opacity(0.12 + 0.88 * min(Double(bucket.total.sticks) / Double(peak), 1)))
                        .frame(height: 18)
                }
            }
        }
    }

    private var costBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What it costs")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            row("Smoking time", String(format: String(localized: "%.1f h"), totals.heatingHours))
            if totals.isPriced {
                row("Spend", MoneyFormat.string(totals.spend))
            }
            if let best = insights.bestDay {
                row("Busiest day", "\(best.sticks) sticks · \(weekdayName(best.dayIdentifier))")
            }
            if let hour = insights.busiestHour {
                row("Most often at", "\(String(format: "%02d", hour)):00 · \(periodName(hour))")
            }
            if let packs = insights.packsPerDay {
                row("Packs per day", String(format: String(localized: "%.2f packs"), packs))
            }
            if let share = insights.weekendShare, share > 0 {
                row("Weekend share", "\(Int((share * 100).rounded()))%")
            }
        }
    }

    private func lockBlock(_ minutes: Int) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.shield.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Locked for \(minutes) minutes after each stick")
                    .font(.footnote.weight(.semibold))
                Text("Numbers come from the device's own counters")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(12)
        .background(Color.orange.opacity(0.12), in: .rect(cornerRadius: 14))
    }

    private var footer: some View {
        HStack {
            Text("IQ Tool · \(Date().formatted(date: .abbreviated, time: .omitted))")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Spacer()
            if let device = deviceRows.first, deviceRows.count == 1 {
                Text(verbatim: device.device.name)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            } else if deviceRows.count > 1 {
                Text("\(deviceRows.count) devices")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 26)
            .fill(.background)
            .overlay(
                RoundedRectangle(cornerRadius: 26)
                    .strokeBorder(.primary.opacity(0.08))
            )
    }

    // MARK: - Helpers

    private func row(_ title: LocalizedStringKey, _ value: String) -> some View {
        HStack {
            Text(title).font(.subheadline)
            Spacer()
            Text(value).font(.subheadline.weight(.semibold).monospacedDigit())
        }
    }

    private var rangeTitle: String {
        let start = range.interval.start.formatted(date: .abbreviated, time: .omitted)
        let end = range.interval.end.addingTimeInterval(-1).formatted(date: .abbreviated, time: .omitted)
        switch range.period {
        case .day: return start
        case .year: return range.interval.start.formatted(.dateTime.year())
        case .all: return "All records"
        default: return "\(start) – \(end)"
        }
    }

    private func weekdayName(_ identifier: String) -> String {
        guard let date = Calendar.current.date(fromUsageDay: identifier) else { return identifier }
        return date.formatted(.dateTime.weekday(.wide))
    }

    private func periodName(_ hour: Int) -> String {
        switch hour {
        case 0..<5: return "late night"
        case 5..<11: return "morning"
        case 11..<14: return "midday"
        case 14..<18: return "afternoon"
        case 18..<22: return "evening"
        default: return "late night"
        }
    }
}

/// Picks the range, then renders and shares the card above.
struct ReportView: View {
    @EnvironmentObject private var manager: DeviceManager
    @Environment(\.colorScheme) private var colorScheme

    @State private var period: StatsPeriod = .month
    @State private var anchor = Date()
    @State private var rendered: UIImage?
    @State private var isSharing = false
    @State private var isRendering = false

    private var range: StatsRange? {
        manager.statsRange(period: period, anchor: anchor, customRange: nil)
    }

    private var totals: UsageTotals {
        guard let range else { return .zero }
        return manager.totals(in: range.interval, deviceIDs: [])
    }

    private var previousTotals: UsageTotals {
        guard let previous = range?.previous else { return .zero }
        return manager.totals(in: previous, deviceIDs: [])
    }

    private var days: Int {
        guard let range, let count = Calendar.current.dateComponents([.day], from: range.interval.start, to: range.interval.end).day else {
            return 0
        }
        return max(count, 1)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    pickers
                    if let range {
                        ReportCardView(
                            range: range,
                            totals: totals,
                            previousTotals: previousTotals,
                            insights: manager.insights(in: range.interval, deviceIDs: []),
                            dayBuckets: manager.stacked(.day, in: range.interval, deviceIDs: []),
                            deviceRows: UsageQuery.totalsByDevice(in: range.interval, ledger: manager.ledger),
                            healthLockMinutes: manager.settings.healthLockEnabled ? manager.settings.healthLockMinutes : nil,
                            days: days
                        )
                        .shadow(color: .black.opacity(0.12), radius: 18, y: 8)
                        .frame(maxWidth: .infinity)
                    }
                    shareCard
                }
                .padding(16)
            }
            .navigationTitle("Report")
            .sheet(isPresented: $isSharing) {
                if let rendered {
                    ShareSheet(items: [rendered])
                }
            }
        }
    }

    private var pickers: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading("Which range to share", subtitle: "The image follows the current light or dark appearance")
                HStack(spacing: 8) {
                    ForEach([StatsPeriod.week, .month, .year]) { candidate in
                        let active = candidate == period
                        Button {
                            period = candidate
                            anchor = Date()
                        } label: {
                            Text(label(candidate))
                                .font(.subheadline.weight(active ? .semibold : .regular))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(
                                    active ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06),
                                    in: .capsule
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    Button { step(-1) } label: { Image(systemName: "chevron.left") }
                        .buttonStyle(.glass)
                    Button { step(1) } label: { Image(systemName: "chevron.right") }
                        .buttonStyle(.glass)
                }
            }
        }
    }

    private var shareCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading("Share", subtitle: "390 pt wide, exactly a phone screen")
                Button {
                    render()
                } label: {
                    HStack {
                        if isRendering { ProgressView() } else { Image(systemName: "square.and.arrow.up") }
                        Text(isRendering ? "Rendering…" : "Render and share")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .disabled(isRendering)
            }
        }
    }

    private func label(_ period: StatsPeriod) -> LocalizedStringKey {
        switch period {
        case .week: return "Week"
        case .month: return "Month"
        case .year: return "Year"
        default: return "Month"
        }
    }

    private func step(_ direction: Int) {
        guard let range else { return }
        anchor = range.stepped(by: direction).interval.start
    }

    @MainActor
    private func render() {
        guard let range else { return }
        isRendering = true
        let card = ReportCardView(
            range: range,
            totals: totals,
            previousTotals: previousTotals,
            insights: manager.insights(in: range.interval, deviceIDs: []),
            dayBuckets: manager.stacked(.day, in: range.interval, deviceIDs: []),
            deviceRows: UsageQuery.totalsByDevice(in: range.interval, ledger: manager.ledger),
            healthLockMinutes: manager.settings.healthLockEnabled ? manager.settings.healthLockMinutes : nil,
            days: days
        )
        .environment(\.colorScheme, colorScheme)

        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        rendered = renderer.uiImage
        isRendering = false
        if rendered != nil { isSharing = true }
    }
}
