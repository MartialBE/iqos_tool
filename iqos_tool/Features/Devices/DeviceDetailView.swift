import SwiftUI

/// One device: the numbers it reported, the settings it accepts, and whatever the app
/// still owes it.
///
/// Settings the device accepts are real `Toggle`s. A button styled to look like a card
/// switch cannot be read by VoiceOver as a switch, does not get the system's press and
/// drag behaviour, and cannot show the mixed "not read yet" state.
struct DeviceDetailView: View {
    @EnvironmentObject private var manager: DeviceManager
    let deviceID: String

    @State private var brightnessDraft: Double = 100
    @State private var isEditingBrightness = false
    @State private var isShowingRename = false
    @State private var renameText = ""
    /// Counts only the switches the user threw, so a value arriving from the device
    /// in the background does not buzz for something nobody touched.
    @State private var userActionTick = 0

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
                VStack(spacing: Metric.stackSpacing) {
                    header(device)
                    controls(device)
                    healthLockCard(device)
                    lifetimeCard(device)
                    infoCard(device)
                    pendingCard
                    logCard
                }
                .padding(.horizontal, Metric.screenPadding)
                .padding(.vertical, Metric.rowSpacing)
            } else {
                ContentUnavailableView(
                    "This device is no longer in the list.",
                    systemImage: "questionmark.circle"
                )
            }
        }
        .background(BackgroundWash())
        // Casuality: each of these follows something the user did or something the
        // device reported, never a repaint. `.error` on `lastError` also fires when a
        // read fails, which is the moment to notice it.
        .sensoryFeedback(.impact(weight: .medium), trigger: status.isLocked)
        .sensoryFeedback(.impact(weight: .light), trigger: userActionTick)
        .sensoryFeedback(.error, trigger: status.lastError)
        .navigationTitle(device?.displayName ?? String(localized: "Device"))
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
                Menu {
                    Button {
                        renameText = device?.customName ?? ""
                        isShowingRename = true
                    } label: {
                        Label("Rename", systemImage: "pencil")
                    }
                    Toggle(isOn: Binding(
                        get: { device?.isAutoRefreshEnabled ?? false },
                        set: { manager.setAutoRefresh($0, for: deviceID) }
                    )) {
                        Label("Refresh in background", systemImage: "arrow.triangle.2.circlepath")
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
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
        Card(state: status.isReachable ? .on : .off, tint: .green) {
            VStack(alignment: .leading, spacing: Metric.rowSpacing) {
                HStack(spacing: Metric.screenPadding) {
                    StatusRing(
                        progress: Double(status.battery ?? 0) / 100,
                        tint: status.isReachable ? .green : .secondary,
                        diameter: 60,
                        lineWidth: 6
                    )
                    .overlay {
                        VStack(spacing: 0) {
                            Text(status.battery.map { "\($0)" } ?? "–")
                                .font(.title3.weight(.semibold).monospacedDigit())
                            Text("%")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .opacity(status.battery == nil ? 0 : 1)
                        }
                    }
                    .accessibilityElement()
                    .accessibilityLabel("Battery")
                    .accessibilityValue(LocalizedStringKey(status.battery.map { "\($0)%" } ?? "Not read yet"))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: device.model.rawValue)
                            .font(.subheadline.weight(.semibold))
                        Text(
                            status.lastRead.map { "Read \($0.formatted(date: .omitted, time: .shortened))" }
                                ?? String(localized: "Not read yet")
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        if let error = status.lastError {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 0)
                }
                if !status.isReachable || status.isLocked == true || !pending.isEmpty {
                    HStack(spacing: 6) {
                        if !status.isReachable {
                            StatusPill(text: "Out of range", systemImage: "wifi.slash", tone: .neutral)
                        }
                        if status.isLocked == true {
                            StatusPill(text: "Locked", systemImage: "lock.fill", tone: .warning)
                        }
                        if !pending.isEmpty {
                            StatusPill(text: "\(pending.count) queued", systemImage: "clock", tone: .warning)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    // MARK: - Controls

    private func controls(_ device: KnownDevice) -> some View {
        Card(padding: 0) {
            VStack(spacing: 0) {
                if device.model.supports(.brightness) {
                    brightnessSection
                }
                if device.model.supports(.autoStart) {
                    if device.model.supports(.brightness) { Divider().padding(.leading, 46) }
                    Toggle(isOn: Binding(
                        get: { status.autoStart ?? false },
                        set: {
                            userActionTick += 1
                            manager.setAutoStart($0, for: deviceID)
                        }
                    )) {
                        SettingLabel(
                            title: "Auto Start",
                            subtitle: "Starts heating when you insert a stick",
                            systemImage: "bolt.fill",
                            tint: .yellow
                        )
                    }
                    .disabled(status.isBusy)
                    .disabled(status.autoStart == nil)
                    // A control that cannot do anything should not look like it can.
                    .opacity(status.isBusy || status.autoStart == nil ? 0.55 : 1)
                    .settingRow()
                }
                if device.model.supports(.flexPuff) {
                    Divider().padding(.leading, 46)
                    Toggle(isOn: Binding(
                        get: { status.flexPuff ?? false },
                        set: {
                            userActionTick += 1
                            manager.setFlexPuff($0, for: deviceID)
                        }
                    )) {
                        SettingLabel(
                            title: "FlexPuff",
                            subtitle: "Extra puffs from FlexPuff sticks",
                            systemImage: "wind",
                            tint: .teal
                        )
                    }
                    .disabled(status.isBusy)
                    .disabled(status.flexPuff == nil)
                    .opacity(status.isBusy || status.flexPuff == nil ? 0.55 : 1)
                    .settingRow()
                }
                if device.model.supports(.deviceLock) {
                    Divider().padding(.leading, 46)
                    lockRow
                }
            }
        }
    }

    private var brightnessSection: some View {
        let isOn = (status.brightnessPercent ?? 0) > 0
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                SettingIcon(systemImage: "light.max", tint: .orange)
                Text("Indicator Light")
                    .font(.body)
                Spacer(minLength: 8)
                Text("\(Int(brightnessDraft.rounded()))%")
                    .font(.body.monospacedDigit())
                    .contentTransition(.numericText())
                    .animation(Motion.roll, value: brightnessDraft)
                    .foregroundStyle(isOn ? Color.orange : .secondary)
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
            .padding(.leading, 34)
            if status.brightnessPercent == nil {
                Text("Not read yet — the value shown is the last one you set.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 34)
            }
        }
        .padding(.horizontal, Metric.cardPadding)
        .padding(.vertical, 12)
        .accessibilityElement(children: .contain)
    }

    private var lockRow: some View {
        let locked = status.isLocked == true
        return HStack(spacing: 12) {
            SettingIcon(systemImage: locked ? "lock.fill" : "lock.open", tint: .red)
            VStack(alignment: .leading, spacing: 2) {
                Text("Device Lock")
                    .font(.body)
                Text(locked ? "The device will not heat until unlocked" : "Device is unlocked")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button(locked ? "Unlock" : "Lock") {
                manager.setLocked(!locked, for: deviceID)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(status.isBusy)
        }
        .settingRow()
    }

    private func healthLockCard(_ device: KnownDevice) -> some View {
        Group {
            if let deadline = status.healthLockDeadline, deadline > Date() {
                Card(state: .on, tint: .pink) {
                    HStack(spacing: 12) {
                        SettingIcon(systemImage: "figure.cooldown", tint: .pink)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Health lock")
                                .font(.subheadline.weight(.semibold))
                            TimelineView(.periodic(from: .now, by: 1)) { context in
                                Text("Unlocks at \(deadline.formatted(date: .omitted, time: .shortened)) · \(HealthLockPolicy.countdown(until: deadline, now: context.date))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                        Spacer(minLength: 8)
                        Button("Release") {
                            // Clear the local lock and its reminder, then tell the device.
                            manager.releaseHealthLock(for: device.id)
                            manager.setLocked(false, for: device.id)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    // MARK: - Information

    private func infoCard(_ device: KnownDevice) -> some View {
        Card {
            VStack(alignment: .leading, spacing: Metric.rowSpacing) {
                SectionHeading("Device information")
                InfoRow(title: "Name", value: device.displayName)
                Divider()
                InfoRow(title: "Model", value: device.model.rawValue)
                Divider()
                InfoRow(title: "Serial number", value: device.displaySerial ?? String(localized: "not reported"), monospaced: true)
                if let gattSerial = status.serialNumber, gattSerial != device.displaySerial {
                    Divider()
                    InfoRow(title: "Bluetooth serial", value: gattSerial, monospaced: true)
                }
                Divider()
                InfoRow(title: "Product number", value: status.productNumber ?? String(localized: "not reported"), monospaced: true)
                Divider()
                InfoRow(title: "Firmware", value: status.firmware ?? String(localized: "not reported"), monospaced: true)
                Divider()
                InfoRow(title: "Temperature", value: status.temperature.map { String(format: "%.1f °C", $0) } ?? String(localized: "not reported"))
                Divider()
                InfoRow(title: "Last read", value: status.lastRead.map { $0.formatted(date: .abbreviated, time: .standard) } ?? String(localized: "never"))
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

        return Card {
            VStack(alignment: .leading, spacing: Metric.rowSpacing) {
                SectionHeading(
                    "Lifetime on the device",
                    subtitle: "Counted by the device itself, from new"
                )
                if let counters {
                    HStack(spacing: Metric.tileSpacing) {
                        MetricTile(
                            title: "sticks",
                            value: "\(counters.sticks)",
                            icon: "rectangle.portrait.fill",
                            tint: .metricTint(.sticks),
                            surface: .inset
                        )
                        MetricTile(
                            title: "puffs",
                            value: "\(counters.puffs)",
                            icon: "wind",
                            tint: .metricTint(.puffs),
                            surface: .inset
                        )
                        MetricTile(
                            title: "hours heating",
                            value: String(format: "%.1f", Double(counters.heatingSeconds) / 3600),
                            icon: "flame",
                            tint: .metricTint(.heatingTime),
                            surface: .inset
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

    private var pendingCard: some View {
        Group {
            if !pending.isEmpty {
                Card(state: .on, tint: .orange) {
                    VStack(alignment: .leading, spacing: Metric.rowSpacing) {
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
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
    }

    private var logCard: some View {
        let entries = manager.log.filter { $0.deviceID == deviceID }.prefix(8)
        return Group {
            if !entries.isEmpty {
                Card {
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

// MARK: - Row pieces

/// The icon in a settings row: a fixed-size tinted glyph in a column, so the titles
/// of every row line up whether or not their icon is wide.
struct SettingIcon: View {
    let systemImage: String
    var tint: Color = .accentColor

    var body: some View {
        Image(systemName: systemImage)
            .font(.subheadline)
            .foregroundStyle(tint)
            .frame(width: 22)
            .accessibilityHidden(true)
    }
}

/// A title and an explanation, for the leading side of a settings row.
struct SettingLabel: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?
    let systemImage: String
    var tint: Color = .accentColor

    var body: some View {
        HStack(spacing: 12) {
            SettingIcon(systemImage: systemImage, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

extension View {
    /// The padding and hit area every row inside a card uses.
    func settingRow() -> some View {
        padding(.horizontal, Metric.cardPadding)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
