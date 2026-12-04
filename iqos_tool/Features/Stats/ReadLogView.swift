import SwiftUI

/// Every observation the app made, newest first.
///
/// This is deliberately not grouped: the ledger only knows "the device's counters had
/// grown this much when the app read them at 13:37:54", so a flat list of those reads
/// is the most precise thing there is. Grouping by day would only hide the times.
struct ReadLogView: View {
    let devices: [KnownDevicesRow]
    let reads: [UsageQuery.ReadRow]
    let rangeTitle: String
    let isPriced: Bool

    struct KnownDevicesRow: Identifiable {
        let id: String
        let name: String
    }

    private var totals: UsageTotals {
        reads.reduce(.zero) { $0 + $1.totals }
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 16) {
                    figure("\(reads.count)", "reads")
                    figure("\(totals.sticks)", "sticks")
                    figure("\(totals.puffs)", "puffs")
                    figure(String(format: "%.0f", totals.heatingHours * 60), "min")
                }
                .padding(.vertical, 4)
            } header: {
                Text(rangeTitle)
            } footer: {
                Text("Each row is the moment the app connected and saw the lifetime counters grow. The device does not record per-stick times, so these are the most precise times there are.")
            }

            Section {
                if reads.isEmpty {
                    Text("No new usage was observed in this range.")
                        .foregroundStyle(.secondary)
                }
                ForEach(reads) { read in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(read.date.formatted(date: .abbreviated, time: .standard))
                                .font(.subheadline.monospacedDigit())
                            Text(verbatim: read.deviceName)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("\(read.totals.sticks) sticks · \(read.totals.puffs) puffs")
                                .font(.subheadline.monospacedDigit())
                            Text(
                                "\(String(format: "%.0f", read.totals.heatingHours * 60)) min"
                                    + (isPriced ? " · \(MoneyFormat.compact(read.totals.spend))" : "")
                            )
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Read log")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func figure(_ value: String, _ unit: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.headline.monospacedDigit())
            Text(unit).font(.caption2).foregroundStyle(.secondary)
        }
    }
}
