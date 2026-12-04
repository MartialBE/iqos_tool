import SwiftUI

/// One device: card controls that say on/off by their edge, the numbers behind
/// them, and whatever the app still owes the device.
struct DeviceDetailView: View {
    @EnvironmentObject private var manager: DeviceManager
    let deviceID: String

    @State private var brightnessDraft: Double = 100
    @State private var isEditingBrightness = false
    @State private var isShowingRename = false
    @State private var renameText = ""

    private var device: KnownDevice? {
        manager.knownDevices.first { $0.id == deviceID }
    }

    private var status: DeviceManager.DeviceStatus {
        manager.statuses[deviceID] ?? .unknown
    }

    private var pending: [QueuedAction] {
        manager.pendingActions.filter { $0.deviceID == deviceID }
    }

    var body: some View {
        ScrollView {
            if let device {
                VStack(spacing: 14) {
                    header(device)
                    controls(device)
                    healthLockCard(device)
                    lifetimeCard(device)
                    infoCard(device)
                    pendingCard
                    logCard
                }
                .padding(16)
            } else {
                Text("This device is no longer in the list.")
                    .foregroundStyle(.secondary)
                    .padding(24)
            }
        }
        .navigationTitle(device?.displayName ?? "Device")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    manager.refresh(deviceID)
                } label: {
                    if status.isBusy {
                        ProgressView()
                    } else {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(status.isBusy)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    renameText = device?.customName ?? ""
                    isShowingRename = true
                } label: {
                    Label("Rename", systemImage: "pencil")
                }
            }
        }
        .alert("Name this device", isPresented: $isShowingRename) {
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Save") { manager.rename(deviceID, to: renameText) }
        } message: {
            Text("Two devices of the same model look alike; the name is yours to choose.")
        }
        .onAppear {
            brightnessDraft = Double(status.brightnessPercent ?? 100)
            manager.refresh(deviceID)
        }
        .onChange(of: status.brightnessPercent) { _, newValue in
            guard !isEditingBrightness, let newValue else { return }
            brightnessDraft = Double(newValue)
        }
    }

    // MARK: - Header

    private func header(_ device: KnownDevice) -> some View {
        GlassCard(state: status.isReachable ? .on : .off, tint: .green) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 16) {
                    ZStack {
                        StatusRing(progress: Double(status.battery ?? 0) / 100, tint: .green, lineWidth: 7)
                        VStack(spacing: 0) {
                            Text(status.battery.map { "\($0)" } ?? "–")
                                .font(.headline.monospacedDigit())
                            Text("%").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 68, height: 68)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(device.model.rawValue)
                            .font(.subheadline.weight(.semibold))
                        Text(status.lastRead.map { "Read \($0.formatted(date: .omitted, time: .shortened))" } ?? "Not read yet")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let error = status.lastError {
                            Text(error)
                                .font(.caption2)
                                .foregroundStyle(.red)
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 0)
                }

                HStack(spacing: 6) {
                    StatusPill(
                        text: status.isReachable ? "Connected" : "Out of range",
                        systemImage: status.isReachable ? "checkmark.circle" : "wifi.slash",
                        tone: status.isReachable ? .success : .neutral
                    )
                    if status.isLocked == true {
                        StatusPill(text: "Locked", systemImage: "lock.fill", tone: .warning)
                    }
                    if !pending.isEmpty {
                        StatusPill(text: "\(pending.count) queued", systemImage: "clock", tone: .warning)
                    }
                }
            }
        }
    }

    // MARK: - Controls

    private func controls(_ device: KnownDevice) -> some View {
        VStack(spacing: 12) {
            if device.model.supports(.brightness) {
                brightnessCard
            }
            if device.model.supports(.autoStart) {
                ToggleGlassCard(
                    title: "Auto Start",
                    subtitle: "Starts heating when you insert a stick",
                    systemImage: "bolt.fill",
                    tint: .yellow,
                    isOn: status.autoStart,
                    isBusy: status.isBusy,
                    supported: true
                ) { enabled in
                    manager.setAutoStart(enabled, for: deviceID)
                }
            }
            if device.model.supports(.flexPuff) {
                ToggleGlassCard(
                    title: "FlexPuff",
                    subtitle: "Extra puffs from FlexPuff sticks",
                    systemImage: "wind",
                    tint: .teal,
                    isOn: status.flexPuff,
                    isBusy: status.isBusy,
                    supported: true
                ) { enabled in
                    manager.setFlexPuff(enabled, for: deviceID)
                }
            }
            if device.model.supports(.deviceLock) {
                lockCard
            }
        }
    }

    private var brightnessCard: some View {
        let isOn = (status.brightnessPercent ?? 0) > 0
        return GlassCard(state: isOn ? .on : .off, tint: .orange) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Indicator Light", systemImage: "light.max")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(Int(brightnessDraft.rounded()))%")
                        .font(.headline.monospacedDigit())
                        .contentTransition(.numericText())
                        .foregroundStyle(isOn ? .orange : .secondary)
                }
                Slider(
                    value: $brightnessDraft,
                    in: 0...100,
                    step: 5,
                    onEditingChanged: { editing in
                        isEditingBrightness = editing
                        if !editing {
                            manager.setBrightness(Int(brightnessDraft.rounded()), for: deviceID)
                        }
                    }
                )
                .tint(.orange)
                .disabled(status.isBusy)
                if status.brightnessPercent == nil {
                    Text("Not read yet — the value shown is the last one you set.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    private var lockCard: some View {
        let locked = status.isLocked
        return GlassCard(state: locked == true ? .on : .off, tint: .red) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Label("Device Lock", systemImage: locked == true ? "lock.fill" : "lock.open")
                        .font(.subheadline.weight(.semibold))
                    Text(locked == true ? "The device will not heat until unlocked" : "Device is unlocked")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    manager.setLocked(!(locked ?? false), for: deviceID)
                } label: {
                    Text(locked == true ? "Unlock" : "Lock")
                        .frame(minWidth: 76)
                }
                .buttonStyle(.glass)
                .disabled(status.isBusy)
            }
        }
    }

    private func healthLockCard(_ device: KnownDevice) -> some View {
        guard let deadline = status.healthLockDeadline, deadline > Date() else { return AnyView(EmptyView()) }
        return AnyView(
            GlassCard(state: .on, tint: .pink) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Label("Health lock", systemImage: "figure.cooldown")
                            .font(.subheadline.weight(.semibold))
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text("Unlocks at \(deadline.formatted(date: .omitted, time: .shortened)) · \(HealthLockPolicy.countdown(until: deadline, now: context.date))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    Spacer()
                    Button("Release") {
                        // Clear the local lock and its reminder, then tell the device.
                        manager.releaseHealthLock(for: device.id)
                        manager.setLocked(false, for: device.id)
                    }
                    .buttonStyle(.glass)
                }
            }
        )
    }

    // MARK: - Information

    private func infoCard(_ device: KnownDevice) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading("Device information")
                InfoRow(title: "Name", value: device.displayName)
                InfoRow(title: "Model", value: device.model.rawValue)
                InfoRow(title: "Serial number", value: device.displaySerial ?? "not reported", monospaced: true)
                if let gattSerial = status.serialNumber, gattSerial != device.displaySerial {
                    InfoRow(title: "Bluetooth serial", value: gattSerial, monospaced: true)
                }
                InfoRow(title: "Product number", value: status.productNumber ?? "not reported", monospaced: true)
                InfoRow(title: "Firmware", value: status.firmware ?? "not reported", monospaced: true)
                InfoRow(title: "Temperature", value: status.temperature.map { String(format: "%.1f °C", $0) } ?? "not reported")
                InfoRow(title: "Battery", value: status.battery.map { "\($0)%" } ?? "not reported")
                InfoRow(
                    title: "Last read",
                    value: status.lastRead.map { $0.formatted(date: .abbreviated, time: .standard) } ?? "never"
                )
                InfoRow(title: "Auto refresh", value: device.isAutoRefreshEnabled ? "on" : "off")
                Toggle(
                    "Refresh in background",
                    isOn: Binding(
                        get: { device.isAutoRefreshEnabled },
                        set: { manager.setAutoRefresh($0, for: deviceID) }
                    )
                )
                .font(.footnote)
            }
        }
    }

    /// What the device itself has counted since it was made.
    ///
    /// These numbers come from the device's own lifetime registers, so they include
    /// everything before the app was installed; the app-recorded totals underneath
    /// are only the part it could watch grow.
    private func lifetimeCard(_ device: KnownDevice) -> some View {
        let entry = manager.ledger.device(id: device.id)
        let counters = entry?.lastCounters
        return GlassCard(tint: .purple) {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading(
                    "Lifetime on the device",
                    subtitle: "Counted by the device itself, from new"
                )
                if let counters {
                    HStack(spacing: 18) {
                        lifetimeMetric(String(counters.sticks), unit: "sticks")
                        lifetimeMetric(String(counters.puffs), unit: "puffs")
                        lifetimeMetric(
                            String(format: "%.1f", Double(counters.heatingSeconds) / 3600),
                            unit: "hours heating"
                        )
                    }
                    if counters.sticks > 0, counters.puffs > 0 {
                        let perStick = Double(counters.puffs) / Double(counters.sticks)
                        Text("About \(String(format: "%.1f", perStick)) puffs per stick over that lifetime.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let recorded = entry?.totals, recorded.sticks > 0 {
                        Text(
                            "This app has watched \(recorded.sticks) sticks and \(recorded.puffs) puffs grow since it was paired."
                        )
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                } else {
                    Text("Not read yet. The device reports its lifetime counters with the rest of the diagnostics.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func lifetimeMetric(_ value: String, unit: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title3.monospacedDigit())
            Text(unit).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private var pendingCard: some View {
        Group {
            if pending.isEmpty {
                EmptyView()
            } else {
                GlassCard(state: .on, tint: .orange) {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeading("Queued until the device is free", subtitle: "Applied on the next connection")
                        ForEach(pending) { action in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(action.action.localizedSummary)
                                        .font(.subheadline)
                                    Text("\(action.createdAt.formatted(date: .omitted, time: .shortened)) · \(action.attempts) attempts")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                        }
                        Button {
                            manager.refresh(deviceID)
                        } label: {
                            Text("Try now").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                    }
                }
            }
        }
    }

    private var logCard: some View {
        let entries = manager.log.filter { $0.deviceID == deviceID }.prefix(8)
        return Group {
            if entries.isEmpty {
                EmptyView()
            } else {
                GlassCard {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeading("Recent activity")
                        ForEach(Array(entries)) { entry in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(entry.date.formatted(date: .omitted, time: .standard))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                                Text(entry.message)
                                    .font(.caption)
                                    .foregroundStyle(color(for: entry.kind))
                            }
                        }
                    }
                }
            }
        }
    }

    private func color(for kind: DeviceManager.LogEntry.Kind) -> Color {
        switch kind {
        case .info: return .secondary
        case .success: return .green
        case .warning: return .orange
        case .failure: return .red
        }
    }
}

/// A card that reads as a switch: the edge lights up when the setting is on.
struct ToggleGlassCard: View {

    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let systemImage: String
    var tint: Color = .accentColor
    let isOn: Bool?
    let isBusy: Bool
    let supported: Bool
    let onChange: (Bool) -> Void

    private var cardState: GlassCardState {
        guard supported else { return .unknown }
        switch isOn {
        case .some(true): return .on
        case .some(false): return .off
        case .none: return .unknown
        }
    }

    var body: some View {
        GlassCard(state: cardState, tint: tint) {
            Button {
                onChange(!(isOn ?? false))
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Label(title, systemImage: systemImage)
                            .font(.subheadline.weight(.semibold))
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if isBusy {
                        ProgressView()
                    } else {
                        Text(isOn == true ? "On" : isOn == false ? "Off" : "–")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isOn == true ? tint : .secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                (isOn == true ? tint : Color.secondary).opacity(0.16),
                                in: .capsule
                            )
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(isBusy || !supported)
        }
    }
}
