import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var manager: DeviceManager

    @State private var packPriceText = ""
    @State private var isShowingBackfill = false
    @State private var isShowingClearConfirmation = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    pricingCard
                    healthLockCard
                    backgroundCard
                    devicesCard
                    diagnosticsCard
                }
                .padding(16)
            }
            .navigationTitle("Settings")
            .onAppear {
                packPriceText = manager.settings.packPrice > 0
                    ? String(format: "%.0f", manager.settings.packPrice)
                    : ""
            }
            .alert("Price the history too?", isPresented: $isShowingBackfill) {
                Button("Not now", role: .cancel) { manager.declineBackfill() }
                Button("Yes, re-price") { manager.repriceHistory() }
            } message: {
                Text("The days recorded before a price was set have no money attached. Re-price them at \(MoneyFormat.compact(manager.settings.perStickPrice)) per stick?")
            }
        }
    }

    // MARK: - Pricing

    private var pricingCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading("Pricing", subtitle: "Used to turn sticks into money")
                HStack {
                    Text("Pack price")
                        .font(.subheadline)
                    Spacer()
                    TextField("0", text: $packPriceText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 120)
                        .textFieldStyle(.roundedBorder)
                }
                Text("A pack is \(PackPricingConstants.sticksPerPack) sticks, so one stick is \(MoneyFormat.compact(manager.settings.perStickPrice)).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button {
                    savePrice()
                } label: {
                    Text("Save price").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                if manager.settings.isPriced, manager.hasUnpricedHistory, !manager.settings.hasOfferedBackfill {
                    Button("Price the earlier days as well") {
                        isShowingBackfill = true
                    }
                    .font(.footnote)
                }
            }
        }
    }

    private func savePrice() {
        let normalized = packPriceText.replacingOccurrences(of: ",", with: ".")
        let value = Double(normalized) ?? 0
        manager.settings.packPrice = max(value, 0)
        manager.applyPriceChange()
        if manager.settings.isPriced, manager.hasUnpricedHistory, !manager.settings.hasOfferedBackfill {
            isShowingBackfill = true
        }
    }

    // MARK: - Health lock

    private var healthLockCard: some View {
        GlassCard(state: manager.settings.healthLockEnabled ? .on : .off, tint: .pink) {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading("Health lock", subtitle: "Lock the device after each new stick")
                Toggle("Enable health lock", isOn: Binding(
                    get: { manager.settings.healthLockEnabled },
                    set: { manager.settings.healthLockEnabled = $0 }
                ))
                .font(.subheadline)

                if manager.settings.healthLockEnabled {
                    HStack {
                        Text("Lock for")
                            .font(.subheadline)
                        Spacer()
                        Stepper(
                            "\(manager.settings.healthLockMinutes) min",
                            value: Binding(
                                get: { manager.settings.healthLockMinutes },
                                set: {
                                    manager.settings.healthLockMinutes = min($0, manager.settings.healthLockMaximumMinutes)
                                }
                            ),
                            in: 1...manager.settings.healthLockMaximumMinutes
                        )
                    }
                    Text("The lock is applied the moment a new stick is counted. The app can only unlock the device while it can reach it, so the maximum stays at \(manager.settings.healthLockMaximumMinutes) minutes and the app reminds you when a lock is still on.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Background

    private var backgroundCard: some View {
        GlassCard(state: manager.settings.backgroundRefreshEnabled ? .on : .off, tint: .blue) {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading("Background reading", subtitle: "What iOS actually allows")
                Toggle("Read known devices in the background", isOn: Binding(
                    get: { manager.settings.backgroundRefreshEnabled },
                    set: { manager.settings.backgroundRefreshEnabled = $0 }
                ))
                .font(.subheadline)
                Stepper(
                    "Foreground refresh every \(manager.settings.autoRefreshInterval / 60) min",
                    value: Binding(
                        get: { manager.settings.autoRefreshInterval },
                        set: { manager.settings.autoRefreshInterval = $0 }
                    ),
                    in: 60...3600,
                    step: 60
                )
                .font(.footnote)
                Text("iOS wakes the app when a paired device becomes reachable, which is why the app notices a puff even after being closed. It also grants an opportunistic refresh task — minutes or hours, at the system's discretion. Neither is a timer, so the device is only read when you use it or the system decides to.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Devices

    private var devicesCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading("Devices", subtitle: "Everything recorded is merged unless you filter")
                if manager.knownDevices.isEmpty {
                    Text("No device paired yet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                ForEach(manager.knownDevices) { device in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(device.name).font(.subheadline)
                            Text(device.displaySerial ?? device.model.rawValue)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { device.isAutoRefreshEnabled },
                            set: { manager.setAutoRefresh($0, for: device.id) }
                        ))
                        .labelsHidden()
                        Button(role: .destructive) {
                            manager.remove(id: device.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.glass)
                    }
                }
            }
        }
    }

    // MARK: - Diagnostics

    private var diagnosticsCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading("Diagnostics", subtitle: "What the app can and cannot do here")
                InfoRow(title: "Shared container", value: UsageStore.isSharedContainerAvailable ? "available" : "missing")
                InfoRow(title: "Widget snapshot", value: WidgetBridge.fileURL == nil ? "not writable" : "writable")
                InfoRow(title: "Queued actions", value: "\(manager.pendingActions.count)")
                InfoRow(title: "Recorded devices", value: "\(manager.ledger.devices.count)")
                InfoRow(
                    title: "Background modes",
                    value: "bluetooth-central"
                )
                if !manager.pendingActions.isEmpty {
                    ForEach(manager.pendingActions) { action in
                        HStack {
                            Text(action.action.localizedSummary)
                                .font(.caption)
                            Spacer()
                            Text(manager.knownDevices.first { $0.id == action.deviceID }?.name ?? action.deviceID)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Button {
                        manager.drainAllPending()
                    } label: {
                        Text("Retry now").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                }
                DisclosureGroup("Recent log") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(manager.log.prefix(40)) { entry in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(entry.date.formatted(date: .omitted, time: .standard))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                                Text(entry.message)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.top, 6)
                }
                .font(.footnote)
            }
        }
    }
}
