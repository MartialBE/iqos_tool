import SwiftUI

/// The device list: one glass card per paired device, plus pairing.
struct DevicesView: View {
    @EnvironmentObject private var manager: DeviceManager
    @State private var isShowingScanner = false
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(spacing: 14) {
                    if manager.knownDevices.isEmpty {
                        emptyState
                    } else {
                        summaryCard
                        ForEach(manager.knownDevices) { device in
                            NavigationLink(value: device.id) {
                                DeviceSummaryCard(
                                    device: device,
                                    status: manager.statuses[device.id] ?? .unknown,
                                    today: todayTotals(for: device.id),
                                    pendingCount: manager.pendingActions.filter { $0.deviceID == device.id }.count
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .navigationTitle("Devices")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isShowingScanner = true
                        manager.startScan()
                    } label: {
                        Label("Pair", systemImage: "plus.circle")
                    }
                }
            }
            .navigationDestination(for: String.self) { id in
                DeviceDetailView(deviceID: id)
                    .environmentObject(manager)
            }
            .sheet(isPresented: $isShowingScanner, onDismiss: { manager.stopScan() }) {
                DeviceScannerSheet()
                    .environmentObject(manager)
            }
            .refreshable { manager.refreshAll() }
        }
    }

    private func todayTotals(for id: String) -> UsageTotals {
        let interval = Calendar.current.dateInterval(of: .day, for: Date())
        guard let interval else { return .zero }
        return manager.totals(interval: interval, deviceID: id)
    }

    private var summaryCard: some View {
        let interval = Calendar.current.dateInterval(of: .day, for: Date())
        let today = interval.map { manager.totals(interval: $0, deviceID: nil) } ?? .zero
        return GlassCard(tint: .orange) {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeading("Today", subtitle: "All devices combined")
                HStack(spacing: 10) {
                    MetricTile(
                        title: "Sticks",
                        value: "\(today.sticks)",
                        caption: today.sticks == 0 ? "nothing recorded yet" : nil,
                        icon: "rectangle.portrait.fill",
                        tint: .orange
                    )
                    MetricTile(
                        title: "Puffs",
                        value: "\(today.puffs)",
                        caption: today.puffsPerStick.map { String(format: "%.1f per stick", $0) },
                        icon: "wind",
                        tint: .teal
                    )
                    MetricTile(
                        title: "Heating",
                        value: heatText(today),
                        caption: today.sticks > 0 ? "across \(today.sticks) sticks" : nil,
                        icon: "flame",
                        tint: .purple
                    )
                }
            }
        }
    }

    private func heatText(_ totals: UsageTotals) -> String {
        let seconds = totals.heatingSeconds
        if seconds >= 3600 { return String(format: "%.1f h", Double(seconds) / 3600) }
        return "\(seconds / 60) min"
    }

    private var emptyState: some View {
        GlassCard {
            VStack(spacing: 12) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(.tint)
                Text("No device paired yet")
                    .font(.headline)
                Text("Wake your IQOS (a puff or the charger) so it advertises, then pair it. You can pair more than one.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button {
                    isShowingScanner = true
                    manager.startScan()
                } label: {
                    Text("Scan for devices").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
            }
        }
    }
}

private struct DeviceSummaryCard: View {
    let device: KnownDevice
    let status: DeviceManager.DeviceStatus
    let today: UsageTotals
    let pendingCount: Int

    private var cardState: GlassCardState {
        status.isReachable ? .on : .off
    }

    var body: some View {
        GlassCard(state: cardState, tint: .green) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    ZStack {
                        StatusRing(progress: Double(status.battery ?? 0) / 100, tint: .green)
                        Text(status.battery.map { "\($0)" } ?? "–")
                            .font(.footnote.weight(.semibold).monospacedDigit())
                    }
                    .frame(width: 44, height: 44)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(device.displayName)
                            .font(.headline)
                        Text(verbatim: device.model.rawValue)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let serial = device.displaySerial {
                            Text(serial)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                        }
                    }
                    Spacer(minLength: 6)
                    VStack(alignment: .trailing, spacing: 6) {
                        StatusPill(
                            text: status.isReachable ? "Connected" : "Out of range",
                            systemImage: status.isReachable ? "checkmark.circle" : "wifi.slash",
                            tone: status.isReachable ? .success : .neutral
                        )
                        if status.isLocked == true {
                            StatusPill(text: "Locked", systemImage: "lock.fill", tone: .warning)
                        }
                    }
                }

                HStack(spacing: 8) {
                    MetricTile(title: "Today", value: "\(today.sticks)", icon: "rectangle.portrait.fill", tint: .orange)
                    MetricTile(title: "Puffs", value: "\(today.puffs)", icon: "wind", tint: .teal)
                    if pendingCount > 0 {
                        MetricTile(
                            title: "Queued",
                            value: "\(pendingCount)",
                            caption: "applies on connect",
                            icon: "clock.arrow.circlepath",
                            tint: .orange
                        )
                    } else if let deadline = status.healthLockDeadline, deadline > Date() {
                        // Ticks on its own: the tile only re-renders when the status
                        // changes, so a plain `Text` here froze between page switches.
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            MetricTile(
                                title: "Lock",
                                value: HealthLockPolicy.countdown(until: deadline, now: context.date),
                                caption: "health lock",
                                icon: "figure.cooldown",
                                tint: .pink
                            )
                        }
                    }
                }
            }
        }
    }
}

struct DeviceScannerSheet: View {
    @EnvironmentObject private var manager: DeviceManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    HStack(spacing: 8) {
                        if manager.isScanning {
                            ProgressView()
                        }
                        Text(manager.isScanning ? "Scanning…" : "Scan stopped")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    if manager.discoveredDevices.isEmpty {
                        GlassCard {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Nothing found yet")
                                    .font(.headline)
                                Text("The IQOS only advertises while it is awake. Take it out of the case, or plug it in, and it will appear within a few seconds.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    ForEach(manager.discoveredDevices) { device in
                        let alreadyPaired = manager.knownDevices.contains { $0.id == device.id.uuidString }
                        GlassCard {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(device.name ?? "Unknown device")
                                        .font(.subheadline.weight(.semibold))
                                    Text("\(device.model.rawValue) · RSSI \(device.rssi.map(String.init) ?? "–")")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(alreadyPaired ? "Paired" : "Pair") {
                                    Task {
                                        await manager.add(device)
                                        dismiss()
                                    }
                                }
                                .buttonStyle(.glass)
                                .disabled(alreadyPaired)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle("Pair a device")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                if !manager.isScanning { manager.startScan() }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
