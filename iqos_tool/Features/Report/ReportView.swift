import Charts
import SwiftUI

/// Builds a shareable picture of a period: the numbers, a chart and the device
/// breakdown, rendered with `ImageRenderer` so it can leave the app as one image.
struct ReportView: View {
    @EnvironmentObject private var manager: DeviceManager

    private enum Range: String, CaseIterable, Identifiable {
        case thisMonth
        case thisYear
        case custom

        var id: String { rawValue }
    }

    @State private var range: Range = .thisMonth
    @State private var customStart = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
    @State private var customEnd = Date()
    @State private var rendered: UIImage?
    @State private var isSharing = false
    @State private var isRendering = false

    private var interval: DateInterval {
        let calendar = Calendar.current
        switch range {
        case .thisMonth:
            return calendar.dateInterval(of: .month, for: Date()) ?? DateInterval(start: Date(), duration: 86_400)
        case .thisYear:
            return calendar.dateInterval(of: .year, for: Date()) ?? DateInterval(start: Date(), duration: 86_400 * 365)
        case .custom:
            let start = calendar.startOfDay(for: min(customStart, customEnd))
            let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: max(customStart, customEnd)))
                ?? customEnd
            return DateInterval(start: start, end: end)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    pickers
                    ReportCardView(interval: interval, manager: manager)
                        .clipShape(.rect(cornerRadius: 24))
                    shareCard
                }
                .padding(16)
            }
            .navigationTitle("Report")
            .sheet(isPresented: $isSharing) {
                if let rendered {
                    ActivityView(image: rendered)
                }
            }
        }
    }

    private var pickers: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                ChipPicker(
                    options: Range.allCases,
                    title: { rangeTitle($0) },
                    selection: $range
                )
                if range == .custom {
                    DatePicker("From", selection: $customStart, displayedComponents: .date)
                        .font(.footnote)
                    DatePicker("To", selection: $customEnd, displayedComponents: .date)
                        .font(.footnote)
                }
                Text("\(interval.start.formatted(date: .abbreviated, time: .omitted)) – \(interval.end.addingTimeInterval(-1).formatted(date: .abbreviated, time: .omitted))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var shareCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading("Share as picture", subtitle: "One image with the numbers and the chart")
                HStack(spacing: 10) {
                    Button {
                        render(tint: .black)
                    } label: {
                        Text(isRendering ? "Rendering…" : "Share").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(isRendering)
                    Text("Renders off-screen, so it works without a screenshot.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    private func rangeTitle(_ range: Range) -> String {
        switch range {
        case .thisMonth: return String(localized: "This month")
        case .thisYear: return String(localized: "This year")
        case .custom: return String(localized: "Custom")
        }
    }

    @MainActor
    private func render(tint: Color) {
        isRendering = true
        let view = ReportCardView(interval: interval, manager: manager)
            .frame(width: 900)
            .environment(\.colorScheme, .dark)
            .background(Color(white: 0.07))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        rendered = renderer.uiImage
        isRendering = false
        if rendered != nil { isSharing = true }
    }
}

/// The report itself, shared by the preview and the renderer.
struct ReportCardView: View {
    let interval: DateInterval
    @ObservedObject var manager: DeviceManager

    private var totals: UsageTotals {
        manager.totals(interval: interval, deviceID: nil)
    }

    private var buckets: [UsageBucket] {
        let days = Calendar.current.dateComponents([.day], from: interval.start, to: interval.end).day ?? 0
        let dimension: UsageDimension = days > 62 ? .week : .day
        return manager.buckets(dimension, interval: interval, deviceID: nil)
    }

    private var insights: UsageQuery.Insights {
        manager.insights(interval: interval, deviceID: nil)
    }

    private var deviceRows: [(device: DeviceLedger, totals: UsageTotals)] {
        UsageQuery.totalsByDevice(in: interval, ledger: manager.ledger)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("IQ Tool report")
                    .font(.title2.weight(.semibold))
                Text("\(interval.start.formatted(date: .abbreviated, time: .omitted)) – \(interval.end.addingTimeInterval(-1).formatted(date: .abbreviated, time: .omitted))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                reportTile("Sticks", "\(totals.sticks)")
                reportTile("Puffs", "\(totals.puffs)")
                reportTile("Heating", String(format: "%.1f h", totals.heatingHours))
                if totals.isPriced {
                    reportTile("Spend", MoneyFormat.compact(totals.spend))
                }
            }

            Chart(buckets) { bucket in
                BarMark(
                    x: .value("Time", bucket.start, unit: .day),
                    y: .value("Sticks", Double(bucket.totals.sticks))
                )
                .foregroundStyle(Color.orange.gradient)
                .cornerRadius(4)
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 6))
            }
            .frame(height: 200)

            VStack(alignment: .leading, spacing: 8) {
                Text("Highlights")
                    .font(.subheadline.weight(.semibold))
                highlight("Puffs per stick", insights.puffsPerStick.map { String(format: "%.1f", $0) } ?? "–")
                highlight("Average heating per stick", insights.secondsPerStick.map { "\(Int($0.rounded())) s" } ?? "–")
                highlight("Best day", insights.bestDay.map { "\($0.dayIdentifier) · \($0.sticks)" } ?? "–")
                highlight("Streak", "\(insights.streakDays) days")
                highlight("Busiest hour", insights.busiestHour.map { String(format: "%02d:00", $0) } ?? "–")
                highlight("Tracked days", "\(insights.trackedDays)")
            }

            if deviceRows.count > 1 {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Devices")
                        .font(.subheadline.weight(.semibold))
                    ForEach(deviceRows, id: \.device.id) { row in
                        HStack {
                            Text(row.device.name).font(.footnote)
                            Spacer()
                            Text("\(row.totals.sticks) sticks · \(row.totals.puffs) puffs")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Text("Recorded by IQ Tool from the device's lifetime counters. Usage between reads is attributed to the hour it was read in.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [Color(white: 0.11), Color(white: 0.07)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .foregroundStyle(.white)
    }

    private func reportTile(_ title: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.white.opacity(0.6))
            Text(value).font(.title3.weight(.semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.white.opacity(0.06), in: .rect(cornerRadius: 14))
    }

    private func highlight(_ title: LocalizedStringKey, _ value: String) -> some View {
        HStack {
            Text(title).font(.footnote).foregroundStyle(.white.opacity(0.7))
            Spacer()
            Text(value).font(.footnote.monospacedDigit())
        }
    }
}

/// Minimal wrapper so the rendered image can go through the share sheet.
struct ActivityView: UIViewControllerRepresentable {
    let image: UIImage

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [image], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
