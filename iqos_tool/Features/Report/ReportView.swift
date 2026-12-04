import SwiftUI

/// Picks a range, previews the card, and shares it as one image.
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
                        card(for: range)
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
        let renderer = ImageRenderer(content: card(for: range).environment(\.colorScheme, colorScheme))
        renderer.scale = 3
        rendered = renderer.uiImage
        isRendering = false
        if rendered != nil { isSharing = true }
    }
}
