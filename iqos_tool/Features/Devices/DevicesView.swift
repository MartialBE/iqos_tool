import SwiftUI

/// The device list: today's numbers across everything, then one card per paired device.
///
/// A device is a card, not a row: its battery, its name, whether it is reachable, and
/// what it has used today are four facts that belong to one object, and a card draws
/// that boundary. The tiles are labelled - "今日 2" says what "2" is, and a bare pair of
/// numbers on the right edge of a row does not.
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
            .background(BackgroundWash())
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
            // The two moments a person actually wants to feel: a device was kept, and a
            // device came back into range.
            .sensoryFeedback(.success, trigger: manager.knownDevices.count)
            .sensoryFeedback(.impact(weight: .light), trigger: reachableCount)
            // A pull is a person asking, and it outranks any cooldown the app set for
            // itself: the device is in their hand, so the advertised-timeout case the
            // backoff protects against does not apply.
            .refreshable { manager.refreshAll(force: true) }
        }
    }

    private var reachableCount: Int {
        manager.knownDevices.filter { manager.statuses[$0.id]?.isReachable == true }.count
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
                        tint: .metricTint(.sticks),
                        surface: .inset
                    )
                    MetricTile(
                        title: "Puffs",
                        value: "\(today.puffs)",
                        caption: today.puffsPerStick.map { String(format: String(localized: "%.1f per stick"), $0) },
                        icon: "wind",
                        tint: .metricTint(.puffs),
                        surface: .inset
                    )
                    MetricTile(
                        title: "Heating",
                        value: heatText(today),
                        caption: nil,
                        icon: "flame",
                        tint: .metricTint(.heatingTime),
                        surface: .inset
                    )
                }
            }
        }
    }

    private var deviceRows: some View {
        ForEach(Array(manager.knownDevices.enumerated()), id: \.element.id) { index, device in
            NavigationLink(value: device.id) {
                DeviceSummaryCard(
                    device: device,
                    status: manager.statuses[device.id] ?? .unknown,
                    today: todayTotals(for: device.id),
                    pendingCount: manager.pendingActions.filter { $0.deviceID == device.id }.count,
                    index: index
                )
            }
            .buttonStyle(.tappableRow)
        }
    }

    private func heatText(_ totals: UsageTotals) -> String {
        let seconds = totals.heatingSeconds
        if seconds >= 3600 {
            return String(format: String(localized: "%.1f h"), Double(seconds) / 3600)
        }
        return String(format: String(localized: "%lld min"), seconds / 60)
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

/// One paired device: who it is, whether it is reachable, and what it used today.
private struct DeviceSummaryCard: View {
    let device: KnownDevice
    let status: DeviceManager.DeviceStatus
    let today: UsageTotals
    let pendingCount: Int
    let index: Int

    private var seriesColor: Color { .seriesColor(index) }

    private var batteryValue: String {
        status.battery.map { "\($0)%" } ?? String(localized: "Not read yet")
    }

    var body: some View {
        Card(state: status.isReachable ? .on : .off, tint: seriesColor) {
            VStack(alignment: .leading, spacing: Metric.rowSpacing) {
                HStack(spacing: 12) {
                    StatusRing(
                        progress: Double(status.battery ?? 0) / 100,
                        tint: status.isReachable ? seriesColor : .secondary,
                        diameter: 46,
                        lineWidth: 5
                    )
                    .overlay {
                        Text(status.battery.map { "\($0)" } ?? "–")
                            .font(.footnote.weight(.semibold).monospacedDigit())
                    }
                    .accessibilityElement()
                    .accessibilityLabel("Battery")
                    .accessibilityValue(LocalizedStringKey(batteryValue))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(device.displayName)
                            .font(.headline)
                        HStack(spacing: 6) {
                            Text(verbatim: device.model.rawValue)
                            if let serial = device.displaySerial {
                                Text(verbatim: "·")
                                Text(serial).monospaced()
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    StatusPill(
                        text: status.isReachable ? "Connected" : "Out of range",
                        systemImage: status.isReachable ? "checkmark.circle.fill" : "wifi.slash",
                        tone: status.isReachable ? .success : .neutral
                    )
                }

                HStack(spacing: Metric.tileSpacing) {
                    MetricTile(
                        title: "Today",
                        value: "\(today.sticks)",
                        icon: "rectangle.portrait.fill",
                        tint: .metricTint(.sticks),
                        surface: .inset
                    )
                    MetricTile(
                        title: "Puffs",
                        value: "\(today.puffs)",
                        icon: "wind",
                        tint: .metricTint(.puffs),
                        surface: .inset
                    )
                    if pendingCount > 0 {
                        MetricTile(
                            title: "Queued",
                            value: "\(pendingCount)",
                            caption: String(localized: "applies on connect"),
                            icon: "clock.arrow.circlepath",
                            tint: .orange,
                            surface: .inset
                        )
                    } else if let deadline = status.healthLockDeadline, deadline > Date() {
                        // Ticks on its own: the tile only re-renders when the status
                        // changes, so a plain `Text` here froze between page switches.
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            MetricTile(
                                title: "Lock",
                                value: HealthLockPolicy.countdown(until: deadline, now: context.date),
                                caption: String(localized: "health lock"),
                                icon: "figure.cooldown",
                                tint: .pink,
                                surface: .inset
                            )
                        }
                    } else if status.isLocked == true {
                        MetricTile(
                            title: "Locked",
                            value: String(localized: "On"),
                            icon: "lock.fill",
                            tint: .red,
                            surface: .inset
                        )
                    }
                }
            }
        }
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
                    Text("Its readings are kept. Rename it later if you like.")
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
