import SwiftUI
import WidgetKit

/// The widget reads one small JSON file written by the app: today's numbers, the
/// streak and the battery of each paired device. It deliberately does not open the
/// ledger, so the extension never has to understand the data model or its migration.
struct IQOSStatsEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct IQOSStatsProvider: TimelineProvider {
    func placeholder(in context: Context) -> IQOSStatsEntry {
        IQOSStatsEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (IQOSStatsEntry) -> Void) {
        completion(IQOSStatsEntry(date: Date(), snapshot: WidgetBridge.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<IQOSStatsEntry>) -> Void) {
        let entry = IQOSStatsEntry(date: Date(), snapshot: WidgetBridge.load())
        // The app reloads the timeline on every successful read; the 30 minute
        // fallback only refreshes the "x minutes ago" text.
        let next = Date().addingTimeInterval(30 * 60)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

struct IQOSStatsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: IQOSStatsEntry

    private var today: UsageTotals { entry.snapshot.today }

    var body: some View {
        switch family {
        case .accessoryInline:
            Text("\(today.sticks) sticks · \(today.puffs) puffs")
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text("IQ Tool").font(.caption2).foregroundStyle(.secondary)
                Text("\(today.sticks) sticks · \(today.puffs) puffs")
                    .font(.headline)
                Text("\(entry.snapshot.devices.filter(\.isReachable).count)/\(entry.snapshot.devices.count) devices reachable")
                    .font(.caption2)
            }
        case .systemSmall:
            VStack(alignment: .leading, spacing: 6) {
                Text("Today").font(.caption2).foregroundStyle(.secondary)
                Text("\(today.sticks)").font(.system(size: 34, weight: .semibold, design: .rounded))
                Text("sticks · \(today.puffs) puffs").font(.caption2).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if entry.snapshot.streakDays > 0 {
                    Label("\(entry.snapshot.streakDays) day streak", systemImage: "flame.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Today").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(entry.snapshot.generatedAt.formatted(date: .omitted, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(today.sticks)").font(.system(size: 30, weight: .semibold, design: .rounded))
                    Text("sticks").font(.caption).foregroundStyle(.secondary)
                    Text("\(today.puffs)").font(.system(size: 22, weight: .medium, design: .rounded))
                    Text("puffs").font(.caption).foregroundStyle(.secondary)
                }
                if let perStick = today.puffsPerStick {
                    Text(String(format: "%.1f puffs per stick", perStick))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Divider()
                HStack(spacing: 12) {
                    summary("Week", entry.snapshot.week)
                    summary("Month", entry.snapshot.month)
                    if entry.snapshot.isPriced {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Spent").font(.caption2).foregroundStyle(.secondary)
                            Text(MoneyFormat.compact(entry.snapshot.today.spend))
                                .font(.caption.weight(.semibold))
                        }
                    }
                }
                if !entry.snapshot.devices.isEmpty {
                    Divider()
                    ForEach(entry.snapshot.devices.prefix(3)) { device in
                        HStack(spacing: 6) {
                            Circle()
                                .fill(device.isReachable ? Color.green : Color.secondary.opacity(0.4))
                                .frame(width: 6, height: 6)
                            Text(device.name).font(.caption2).lineLimit(1)
                            Spacer()
                            Text(device.battery.map { "\($0)%" } ?? "–")
                                .font(.caption2.monospacedDigit())
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func summary(_ title: LocalizedStringKey, _ totals: UsageTotals) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text("\(totals.sticks)").font(.caption.weight(.semibold).monospacedDigit())
        }
    }
}

/// Compiled, but not in the bundle.
///
/// Nothing writes `WidgetBridge`'s snapshot - `WidgetBridge.write` has no caller in the app -
/// and the App Group is not available in a sideloaded build either, so this widget could only
/// ever draw `WidgetSnapshot.placeholder`: a confident zero. It comes back the moment
/// something writes the snapshot and the extension is signed with the group.
struct IQOSStatsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetBridge.usageWidgetKind, provider: IQOSStatsProvider()) { entry in
            IQOSStatsWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("IQOS usage")
        .description("Today's sticks and puffs, the streak, and each device's battery.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryInline, .accessoryRectangular])
    }
}

@main
struct IQOSWidgetBundle: WidgetBundle {
    var body: some Widget {
        HealthLockLiveActivity()
    }
}
