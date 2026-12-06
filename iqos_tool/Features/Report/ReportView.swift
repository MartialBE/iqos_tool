import SwiftUI

/// Picks a range, previews the card, and shares it as one image.
struct ReportView: View {
    @EnvironmentObject private var manager: DeviceManager
    @Environment(\.colorScheme) private var colorScheme

    @State private var period: StatsPeriod = .month
    @State private var anchor = Date()
    @State private var shareItem: ShareItem?
    @State private var isRendering = false
    @State private var renderFailed = false

    /// The periods a poster makes sense for. "All records" and a custom span have no
    /// comparable previous period, which is half of what the card says.
    private static let periods: [StatsPeriod] = [.week, .month, .year]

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
                VStack(spacing: Metric.stackSpacing) {
                    rangeCard

                    if let range {
                        card(for: range)
                            .padding(.vertical, 4)
                    }

                    shareCard
                }
                .padding(.horizontal, Metric.screenPadding)
                .padding(.top, 8)
                .padding(.bottom, Metric.screenPadding)
            }
            .background(BackgroundWash())
            .sensoryFeedback(.success, trigger: shareItem?.id)
            .navigationTitle("Report")
            // Presented from the item, never from a flag next to an optional: the
            // first tap used to open a sheet built while the image was still nil,
            // which is an empty grey panel. By the second tap the value was there.
            .sheet(item: $shareItem) { item in
                ShareSheet(items: [item.image])
            }
        }
    }

    private var rangeCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Metric.rowSpacing) {
                HStack(spacing: 8) {
                    Button { step(-1) } label: {
                        Image(systemName: "chevron.left")
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.circle)
                    .accessibilityLabel("Previous")

                    Spacer(minLength: 4)

                    Text(rangeTitle)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    Spacer(minLength: 4)

                    Button { step(1) } label: {
                        Image(systemName: "chevron.right")
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.circle)
                    .disabled(!(range?.canStepForward() ?? false))
                    .accessibilityLabel("Next")
                }

                Picker("Range", selection: $period) {
                    ForEach(Self.periods) { candidate in
                        Text(label(candidate)).tag(candidate)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: period) { _, _ in anchor = Date() }

                Text("The image follows the current light or dark appearance")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var shareCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Metric.rowSpacing) {
                SectionHeading("Share", subtitle: "One image, at the width of a phone screen")
                Button {
                    render()
                } label: {
                    HStack(spacing: 6) {
                        if isRendering {
                            ProgressView()
                        } else {
                            Image(systemName: "square.and.arrow.up")
                        }
                        Text(isRendering ? "Rendering…" : "Render and share")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isRendering)
                if renderFailed {
                    Label("Could not render the image", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    @MainActor
    private func card(for range: StatsRange) -> some View {
        let hours = range.period.dimension == .hour
            ? manager.stacked(.hour, in: range.interval, deviceIDs: [])
            : []
        return ReportCardView(
            range: range,
            totals: totals,
            previousTotals: previousTotals,
            insights: manager.insights(in: range.interval, deviceIDs: []),
            dayBuckets: manager.stacked(.day, in: range.interval, deviceIDs: []),
            hourBuckets: hours,
            deviceRows: UsageQuery.totalsByDevice(in: range.interval, ledger: manager.ledger),
            healthLockMinutes: manager.settings.healthLockEnabled ? manager.settings.healthLockMinutes : nil,
            days: days
        )
    }

    private var rangeTitle: String {
        guard let range else { return String(localized: "No records yet") }
        let start = range.interval.start.formatted(date: .abbreviated, time: .omitted)
        let end = range.interval.end.addingTimeInterval(-1).formatted(date: .abbreviated, time: .omitted)
        if range.period == .year {
            return range.interval.start.formatted(.dateTime.year())
        }
        return "\(start) – \(end)"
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

    /// One image, at the width the card is designed for.
    @MainActor
    private func render() {
        guard let range else { return }
        isRendering = true
        renderFailed = false
        let renderer = ImageRenderer(
            content: card(for: range)
                .frame(width: ReportCardView.width)
                .environment(\.colorScheme, colorScheme)
        )
        renderer.scale = 3
        isRendering = false
        guard let image = renderer.uiImage else {
            renderFailed = true
            return
        }
        shareItem = ShareItem(image: image)
    }
}

/// The rendered card, wrapped so the sheet can be driven by its presence.
private struct ShareItem: Identifiable {
    let id = UUID()
    let image: UIImage
}
