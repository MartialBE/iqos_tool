import SwiftUI

/// The shareable picture of a period.
///
/// Drawn at phone width (390 pt, 1170 px at 3×) because that is the width a chat or a
/// feed gives it, and in whatever light or dark appearance the app is using. The
/// layout is deliberately poster-like rather than a dashboard: one number to catch
/// the eye, one sentence that says what it means, then a small grid of the facts
/// worth repeating, a strip of the days, and two ratio bars that show a shape
/// instead of a number.
///
/// Sizes here are fixed rather than Dynamic Type: this is an image, and an image that
/// reflowed with the reader's text size would be a different picture for every reader.
/// Everything in the app around it does scale.
///
/// Colour is restrained on purpose. Six tinted fact tiles in six hues left nothing to
/// look at first; the icon carries the hue and the number stays in the text colour.
struct ReportCardView: View {
    let range: StatsRange
    let totals: UsageTotals
    let previousTotals: UsageTotals
    let insights: UsageQuery.Insights
    let dayBuckets: [StackedBucket]
    /// Hour-resolution buckets, used only for the "most active" share.
    let hourBuckets: [StackedBucket]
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
        VStack(alignment: .leading, spacing: 16) {
            header
            Divider()
            hero
            factGrid
            dayStrip
            ratioBars
            if let healthLockMinutes {
                lockRow(healthLockMinutes)
            }
            footer
        }
        .padding(20)
        // Fills whatever it is given. The export pins this to `width`; on screen the
        // parent's padding decides - a fixed 390 pt card inside a 358 pt column
        // overflowed by 16 pt on each side and ate the page margins.
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background)
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text("IQ TOOL")
                    .font(.system(size: 11, weight: .heavy))
                    .tracking(1.6)
                    .foregroundStyle(.secondary)
                Text(rangeTitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let comparison {
                HStack(spacing: 3) {
                    Image(systemName: comparison > 0.02 ? "arrow.up.right" : (comparison < -0.02 ? "arrow.down.right" : "minus"))
                        .font(.system(size: 10, weight: .bold))
                    Text("\(abs(Int((comparison * 100).rounded())))%")
                        .font(.system(size: 12, weight: .bold).monospacedDigit())
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(tint.opacity(0.16), in: .capsule)
                .foregroundStyle(tint)
            }
        }
    }

    // MARK: - Hero

    private var hero: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(totals.sticks)")
                    .font(.system(size: 84, weight: .black, design: .rounded))
                    .monospacedDigit()
                    .tracking(-3)
                Text("sticks")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            Text(periodPhrase)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
            Text(verdict)
                .font(.system(size: 15, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
    }

    private var periodPhrase: String {
        String(format: String(localized: "over %lld days"), days)
    }

    private var verdict: String {
        let perDay = days > 0 ? Double(totals.sticks) / Double(days) : 0
        let base = String(format: String(localized: "%.1f sticks a day on average"), perDay)
        guard let comparison else { return base + "." }
        let delta = totals.sticks - previousTotals.sticks
        if delta == 0 { return base + String(localized: ", the same as last period.") }
        let template = delta > 0
            ? String(localized: ", %lld more than last period.")
            : String(localized: ", %lld fewer than last period.")
        return base + String(format: template, abs(delta))
    }

    // MARK: - Facts

    private var factGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            fact(
                "calendar", "Busiest day",
                insights.bestDay.map { String(format: String(localized: "%d sticks"), $0.sticks) } ?? "–",
                insights.bestDay.map { weekdayName($0.dayIdentifier) } ?? String(localized: "no data"),
                .orange
            )
            fact(
                "clock", "Most often at",
                insights.busiestHour.map { String(format: "%02d:00", $0) } ?? "–",
                insights.busiestHour.map { partOfDay($0) } ?? String(localized: "no data"),
                .purple
            )
            fact("timer", "Smoking time", String(format: String(localized: "%.1f h"), totals.heatingHours), perStickPhrase, .blue)
            fact(
                "banknote", "Spend",
                totals.isPriced ? MoneyFormat.compact(totals.spend) : "–",
                perDaySpend,
                .green
            )
            fact(
                "shippingbox", "Packs per day",
                insights.packsPerDay.map { String(format: "%.2f", $0) } ?? "–",
                String(localized: "at this pace"),
                .pink
            )
            fact(
                "hourglass", "Between sticks",
                insights.averageSpacingHours.map { String(format: String(localized: "%.1f h"), $0) } ?? "–",
                String(localized: "roughly"),
                .teal
            )
            fact(
                "lock.open", "Early unlocks",
                "\(insights.earlyUnlocks)",
                String(localized: "released before the deadline"),
                .red
            )
        }
    }

    private var perStickPhrase: String {
        guard let seconds = totals.secondsPerStick else { return "" }
        return String(format: String(localized: "%.0f s per stick"), seconds)
    }

    private var perDaySpend: String {
        guard totals.isPriced, days > 0 else { return "" }
        return String(format: String(localized: "%@ a day"), MoneyFormat.compact(totals.spend / Double(days)))
    }

    private func fact(
        _ systemImage: String,
        _ title: LocalizedStringKey,
        _ value: String,
        _ note: String,
        _ accent: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accent)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Text(value)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if !note.isEmpty, value != "–" {
                Text(note)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(Palette.tile, in: .rect(cornerRadius: 12))
    }

    // MARK: - Days

    /// Four weeks of days, one cell each, weekday letters underneath: a shape you can
    /// recognise at a glance, which a bar chart of the same data does not give.
    private var dayStrip: some View {
        let cells = Array(dayBuckets.prefix(35))
        let peak = max(cells.map { $0.total.sticks }.max() ?? 0, 1)
        let calendar = Calendar.current
        let leading = cells.first.map { (calendar.component(.weekday, from: $0.start) - calendar.firstWeekday + 7) % 7 } ?? 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "calendar.day.timeline.left")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("Every day")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("darker means more")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 4) {
                ForEach(Array(weekdayLetters().enumerated()), id: \.offset) { _, letter in
                    Text(letter)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                ForEach(0..<leading, id: \.self) { _ in
                    Color.clear.frame(height: 16)
                }
                ForEach(cells) { bucket in
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.metricTint(.sticks).opacity(0.1 + 0.9 * min(Double(bucket.total.sticks) / Double(peak), 1)))
                        .frame(height: 16)
                }
            }
        }
    }

    private func weekdayLetters() -> [String] {
        let symbols = Calendar.current.veryShortStandaloneWeekdaySymbols
        let first = Calendar.current.firstWeekday - 1
        return (0..<7).map { symbols[(first + $0) % symbols.count] }
    }

    // MARK: - Ratio bars

    private var ratioBars: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let share = insights.weekendShare, totals.sticks > 0 {
                ratioRow(
                    "sun.max",
                    "Weekend",
                    leading: share,
                    leftLabel: "\(Int((share * 100).rounded()))%",
                    rightLabel: "\(100 - Int((share * 100).rounded()))%",
                    leftTitle: String(localized: "weekend"),
                    rightTitle: String(localized: "weekdays")
                )
            }
            if let hour = insights.busiestHour, totals.sticks > 0 {
                ratioRow(
                    "moon",
                    "Most active",
                    leading: busiestShare,
                    leftLabel: "\(Int((busiestShare * 100).rounded()))%",
                    rightLabel: String(format: "%02d:00", hour),
                    leftTitle: String(localized: "of sticks"),
                    rightTitle: String(localized: "peak")
                )
            }
        }
    }

    /// Share of sticks that fall in the three hours around the busiest one, counted
    /// from the hour buckets so the bar is a measurement, not a guess.
    private var busiestShare: Double {
        guard let hour = insights.busiestHour, totals.sticks > 0 else { return 0 }
        let calendar = Calendar.current
        var sum = 0
        for bucket in hourBuckets {
            let bucketHour = calendar.component(.hour, from: bucket.start)
            let distance = min((bucketHour - hour + 24) % 24, (hour - bucketHour + 24) % 24)
            if distance <= 1 { sum += bucket.total.sticks }
        }
        return min(Double(sum) / Double(totals.sticks), 1)
    }

    private func ratioRow(
        _ systemImage: String,
        _ title: LocalizedStringKey,
        leading: Double,
        leftLabel: String,
        rightLabel: String,
        leftTitle: String,
        rightTitle: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(leftLabel) \(leftTitle) · \(rightLabel) \(rightTitle)")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            GeometryReader { geometry in
                HStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.metricTint(.sticks).opacity(0.85))
                        .frame(width: max(geometry.size.width * leading - 1, 3))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.secondary.opacity(0.18))
                }
            }
            .frame(height: 8)
        }
    }

    // MARK: - Lock and footer

    private func lockRow(_ minutes: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.fill")
                .font(.system(size: 11))
                .foregroundStyle(.orange)
            Text(String(format: String(localized: "Locked for %lld minutes after each stick"), minutes))
                .font(.system(size: 11, weight: .semibold))
            Spacer()
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.12), in: .rect(cornerRadius: 12))
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Text("IQ Tool")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("·").foregroundStyle(.secondary)
            Text(Date().formatted(date: .abbreviated, time: .omitted))
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Spacer()
            Text(deviceFooter)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private var deviceFooter: String {
        if deviceRows.count > 1 {
            return String(format: String(localized: "%lld devices"), deviceRows.count)
        }
        return deviceRows.first?.device.name ?? ""
    }

    /// A solid card with a hairline, not a picture of a glass pane.
    ///
    /// The previous version filled with `.background` and laid a 220 pt tinted circle
    /// over the corner. In dark mode the fill resolved to the same near-black as the
    /// page behind it, so the card had no edge at all, and the circle read as a smudge.
    private var background: some View {
        RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(Palette.grouped)
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(Palette.separator)
            }
    }

    // MARK: - Helpers

    private var rangeTitle: String {
        let start = range.interval.start.formatted(date: .abbreviated, time: .omitted)
        let end = range.interval.end.addingTimeInterval(-1).formatted(date: .abbreviated, time: .omitted)
        switch range.period {
        case .day: return start
        case .year: return range.interval.start.formatted(.dateTime.year())
        case .all: return String(localized: "All records")
        default: return "\(start) – \(end)"
        }
    }

    private func weekdayName(_ identifier: String) -> String {
        guard let date = Calendar.current.date(fromUsageDay: identifier) else { return identifier }
        return date.formatted(.dateTime.weekday(.wide))
    }

    private func partOfDay(_ hour: Int) -> String {
        switch hour {
        case 0..<5: return String(localized: "late night")
        case 5..<11: return String(localized: "morning")
        case 11..<14: return String(localized: "midday")
        case 14..<18: return String(localized: "afternoon")
        case 18..<22: return String(localized: "evening")
        default: return String(localized: "late night")
        }
    }
}
