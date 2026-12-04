import SwiftUI

/// The log, on a screen of its own.
///
/// It was a disclosure group inside the diagnostics form, which is the wrong shape for
/// something that grows to hundreds of lines: the entries were squeezed into a footer's
/// column, the form scrolled underneath them, and two hundred rows turned the settings
/// screen into a scroller. A pushed screen gives the lines the full width and a scroll
/// position of their own.
struct AppLogView: View {
    @EnvironmentObject private var manager: DeviceManager
    @State private var isConfirmingClear = false

    var body: some View {
        List {
            if manager.log.isEmpty {
                Text("No entries.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .listRowSeparator(.hidden)
            }
            ForEach(manager.log) { entry in
                row(entry)
                    .listRowSeparator(.hidden)
                    .listRowInsets(
                        EdgeInsets(
                            top: 7,
                            leading: Metric.screenPadding,
                            bottom: 7,
                            trailing: Metric.screenPadding
                        )
                    )
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(BackgroundWash())
        .navigationTitle("Log")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Clear log") { isConfirmingClear = true }
                    .disabled(manager.log.isEmpty)
            }
        }
        .confirmationDialog(
            "Clear the log?",
            isPresented: $isConfirmingClear,
            titleVisibility: .visible
        ) {
            Button("Clear log", role: .destructive) { manager.clearLog() }
        }
    }

    private func row(_ entry: DeviceManager.LogEntry) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: entry.kind.symbol)
                .font(.caption2)
                .foregroundStyle(entry.kind.tint)
                .frame(width: 15, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.message)
                    .font(.caption)
                    .textSelection(.enabled)
                HStack(spacing: 8) {
                    Text(entry.date.formatted(date: .abbreviated, time: .standard))
                    if let deviceID = entry.deviceID {
                        Text(deviceName(for: deviceID))
                    }
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
            }
        }
    }

    /// The name the user gave the device, because a peripheral identifier in a log line
    /// is not something anyone can read.
    private func deviceName(for id: String) -> String {
        manager.knownDevices.first { $0.id == id }?.displayName ?? String(id.prefix(8))
    }
}
