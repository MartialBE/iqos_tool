import SwiftUI

/// The device list: today's numbers across everything, then one row per paired device.
///
/// The rows are list rows, not cards. A card per device made the reachable state the
/// quietest thing on the screen; a list gives each device a stable title, a trailing
/// status, and the whole row as one tap target with press feedback.
struct DevicesView: View {
    @EnvironmentObject private var manager: DeviceManager
    @State private var isShowingScanner = false
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(spacing: Metric.stackSpacing) {
                    if manager.knownDevices.isEmpty {
                        emptyState
                    } else {
                        summaryCard
                        deviceRows
                    }
                }
                .padding(.horizontal, Metric.screenPadding)
                .padding(.vertical, Metric.rowSpacing)
            }
            .background(Palette.screen)
            .navigationTitle("Devices")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isShowingScanner = true
                        manager.startScan()
                    } label: {
                        Label("Pair", systemImage: "plus")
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
        return Card {
            VStack(alignment: .leading, spacing: Metric.rowSpacing) {
                SectionHeading("Today", subtitle: "All devices combined")
                HStack(spacing: Metric.tileSpacing) {
                    MetricTile(
                        title: "Sticks",
                        value: "\(today.sticks)",
                        caption: today.sticks == 0 ? String(localized: "nothing recorded yet") : nil,
                        icon: "rectangle.portrait.fill",
                        tint: .metricTint(.sticks)
                    )
                    MetricTile(
                        title: "Puffs",
                        value: "\(today.puffs)",
                        caption: today.puffsPerStick.map { String(format: "%.1f per stick", $0) },
                        icon: "wind",
                        tint: .metricTint(.puffs)
                    )
                    MetricTile(
                        title: "Heating",
                        value: heatText(today),
                        caption: nil,
                        icon: "flame",
                        tint: .metricTint(.heatingTime)
                    )
                }
            }
        }
    }

    private var deviceRows: some View {
        Card(padding: 0) {
            VStack(spacing: 0) {
                ForEach(Array(manager.knownDevices.enumerated()), id: \.element.id) { index, device in
                    if index > 0 {
                        Divider().padding(.leading, 44)
                    }
                    NavigationLink(value: device.id) {
                        DeviceRow(
                            device: device,
                            status: manager.statuses[device.id] ?? .unknown,
                            today: todayTotals(for: device.id),
                            pendingCount: manager.pendingActions.filter { $0.deviceID == device.id }.count
                        )
                    }
                    .buttonStyle(.tappableRow)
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
        Card {
            VStack(spacing: 14) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(spacing: 4) {
                    Text("No device paired yet")
                        .font(.headline)
                    Text("Wake your IQOS (a puff or the charger) so it advertises, then pair it. You can pair more than one.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                Button {
                    isShowingScanner = true
                    manager.startScan()
                } label: {
                    Text("Scan for devices").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding(.vertical, 8)
        }
    }
}

/// One device: battery, name, model, and what it has used today.
private struct DeviceRow: View {
    let device: KnownDevice
    let status: DeviceManager.DeviceStatus
    let today: UsageTotals
    let pendingCount: Int

    private var batteryValue: String {
        status.battery.map { "\($0)%" } ?? String(localized: "Not read yet")
    }

    var body: some View {
        HStack(spacing: 12) {
            StatusRing(
                progress: Double(status.battery ?? 0) / 100,
                tint: status.isReachable ? .green : .secondary,
                diameter: 34,
                lineWidth: 4
            )
            .overlay {
                Image(systemName: "battery.50")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .opacity(status.battery == nil ? 1 : 0)
            }
            .accessibilityLabel("Battery")
            .accessibilityValue(LocalizedStringKey(batteryValue))

            VStack(alignment: .leading, spacing: 2) {
                Text(device.displayName)
                    .font(.body)
                    .foregroundStyle(.primary)
                HStack(spacing: 6) {
                    Text(verbatim: device.model.rawValue)
                    if let serial = device.displaySerial {
                        Text(verbatim: "·")
                        Text(serial)
                            .monospaced()
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 3) {
                StatusPill(
                    text: status.isReachable ? "Connected" : "Out of range",
                    systemImage: status.isReachable ? "checkmark.circle.fill" : "wifi.slash",
                    tone: status.isReachable ? .success : .neutral
                )
                Text("\(today.sticks) · \(today.puffs)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, Metric.cardPadding)
        .padding(.vertical, 10)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Opens this device"))
    }
}

/// The pairing sheet: what is advertising right now, and one tap to keep it.
struct DeviceScannerSheet: View {
    @EnvironmentObject private var manager: DeviceManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if manager.discoveredDevices.isEmpty {
                        ContentUnavailableView {
                            Label("Nothing found yet", systemImage: "dot.radiowaves.left.and.right")
                        } description: {
                            Text("The IQOS only advertises while it is awake. Take it out of the case, or plug it in, and it will appear within a few seconds.")
                        }
                        .listRowBackground(Color.clear)
                    }
                    ForEach(manager.discoveredDevices) { device in
                        discoveredRow(device)
                    }
                } header: {
                    HStack(spacing: 8) {
                        if manager.isScanning {
                            ProgressView().controlSize(.mini)
                        }
                        Text(manager.isScanning ? "Scanning…" : "Scan stopped")
                    }
                } footer: {
                    Text("Pairing keeps the device's readings. You can rename it afterwards.")
                }
            }
            .navigationTitle("Pair a device")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                if !manager.isScanning { manager.startScan() }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func discoveredRow(_ device: IQOSDiscoveredDevice) -> some View {
        let alreadyPaired = manager.knownDevices.contains { $0.id == device.id.uuidString }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name ?? String(localized: "Unknown device"))
                    .font(.body)
                HStack(spacing: 6) {
                    Text(verbatim: device.model.rawValue)
                    Text(verbatim: "·")
                    // Signal strength as a word, because a raw dBm number means
                    // nothing to anyone who is not reading a datasheet.
                    Text(signalText(device.rssi))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button {
                Task {
                    await manager.add(device)
                    dismiss()
                }
            } label: {
                Text(alreadyPaired ? "Paired" : "Pair")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(alreadyPaired)
        }
    }

    private func signalText(_ rssi: Int?) -> String {
        guard let rssi else { return String(localized: "signal unknown") }
        switch rssi {
        case ...(-80): return String(localized: "weak signal")
        case ...(-60): return String(localized: "fair signal")
        default: return String(localized: "strong signal")
        }
    }
}
