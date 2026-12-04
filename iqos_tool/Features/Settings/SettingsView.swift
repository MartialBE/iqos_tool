import SwiftUI
import UniformTypeIdentifiers

/// Settings, as a grouped form.
///
/// This screen is a list of labelled controls, which is what `Form` is: it gives the
/// label/control alignment column, the row separators, the inset grouping, Dynamic
/// Type, and the keyboard and safe-area behaviour for free. Six hand-built cards in a
/// scroll view reproduced none of that - the text fields floated mid-row, the save
/// buttons were three different shapes, and the last card was clipped by the tab bar.
struct SettingsView: View {
    @EnvironmentObject private var manager: DeviceManager
    @State private var notificationsAllowed: Bool?

    @State private var packPriceText = ""
    @State private var isShowingBackfill = false
    @State private var renameTargetID: String?
    @State private var renameText = ""
    @State private var diagnosticsURL: URL?
    @State private var isSharingDiagnostics = false
    @State private var backupURL: URL?
    @State private var isSharingBackup = false
    @State private var isImportingBackup = false
    @State private var pendingImportInfo: PendingImport?
    @State private var importMessage: String?

    /// A backup that has been read but not applied yet, so the user can choose what
    /// happens to the data already on the phone.
    private struct PendingImport: Identifiable {
        let id = UUID()
        let data: Data
        let fileName: String
    }

    /// The price field used to keep the keyboard up over the rest of the screen with
    /// no way to put it away.
    @FocusState private var isPriceFocused: Bool
    @State private var priceConfirmation: SaveConfirmation?

    var body: some View {
        NavigationStack {
            Form {
                pricingSection
                healthLockSection
                backgroundSection
                devicesSection
                dataSection
                diagnosticsSection
            }
            // A form, but not a flat one: the rows are panes of material over the same
            // wash the rest of the app uses, so settings belongs to the same surface
            // language without giving up the row alignment a form provides.
            .scrollContentBackground(.hidden)
            .background(BackgroundWash())
            .sensoryFeedback(.impact(weight: .light), trigger: manager.settings.healthLockEnabled)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Settings")
            .toolbar {
                if isPriceFocused {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Done") { isPriceFocused = false }
                    }
                }
            }
            .task {
                notificationsAllowed = await HealthLockNotifier.authorizationStatus() != .denied
            }
            .sensoryFeedback(.success, trigger: priceConfirmation)
            .task(id: priceConfirmation) {
                guard priceConfirmation != nil else { return }
                try? await Task.sleep(nanoseconds: 1_800_000_000)
                withAnimation(Motion.pop) { priceConfirmation = nil }
            }
            .onAppear {
                packPriceText = manager.settings.packPrice > 0
                    ? String(format: "%.0f", manager.settings.packPrice)
                    : ""
            }
            .alert("Name this device", isPresented: renameRequested) {
                TextField("Name", text: $renameText)
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    if let target = renameTargetID { manager.rename(target, to: renameText) }
                }
            } message: {
                Text("Two devices of the same model look alike; the name is yours to choose.")
            }
            .sheet(isPresented: $isSharingDiagnostics) {
                if let diagnosticsURL {
                    ShareSheet(items: [diagnosticsURL])
                }
            }
            .sheet(isPresented: $isSharingBackup) {
                if let backupURL {
                    ShareSheet(items: [backupURL])
                }
            }
            .fileImporter(
                isPresented: $isImportingBackup,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case let .success(urls):
                    if let url = urls.first { readBackup(from: url) }
                case let .failure(error):
                    importMessage = error.localizedDescription
                }
            }
            .sheet(item: $pendingImportInfo) { pending in
                importConfirmation(pending)
            }
            .alert("Import finished", isPresented: Binding(
                get: { importMessage != nil },
                set: { if !$0 { importMessage = nil } }
            )) {
                Button("OK") { importMessage = nil }
            } message: {
                Text(importMessage ?? "")
            }
            .alert("Price the history too?", isPresented: $isShowingBackfill) {
                Button("Not now", role: .cancel) { manager.declineBackfill() }
                Button("Yes, re-price") { manager.repriceHistory() }
            } message: {
                Text("The days recorded before a price was set have no money attached. Re-price them at \(MoneyFormat.compact(manager.settings.perStickPrice)) per stick?")
            }
        }
    }

    private var renameRequested: Binding<Bool> {
        Binding(
            get: { renameTargetID != nil },
            set: { if !$0 { renameTargetID = nil } }
        )
    }

    // MARK: - Pricing

    private var pricingSection: some View {
        Section {
            LabeledContent("Pack price") {
                TextField("0", text: $packPriceText)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .focused($isPriceFocused)
                    .submitLabel(.done)
                    .onSubmit {
                        isPriceFocused = false
                        savePrice()
                    }
            }
            Button {
                savePrice()
            } label: {
                if priceConfirmation != nil {
                    Label("Saved", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Text("Save price")
                }
            }
            if manager.settings.isPriced, manager.hasUnpricedHistory, !manager.settings.hasOfferedBackfill {
                Button("Price the earlier days as well") {
                    isShowingBackfill = true
                }
            }
        } header: {
            Text("Pricing")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("A pack is \(PackPricingConstants.sticksPerPack) sticks, so one stick is \(MoneyFormat.compact(manager.settings.perStickPrice)).")
                if let priceConfirmation {
                    SaveReceipt(message: priceConfirmation.message)
                }
            }
        }
    .listRowBackground(Rectangle().fill(.regularMaterial))
    }

    private func savePrice() {
        isPriceFocused = false
        let normalized = packPriceText.replacingOccurrences(of: ",", with: ".")
        let value = max(Double(normalized) ?? 0, 0)
        manager.settings.packPrice = value
        manager.applyPriceChange()
        // A receipt, because the field looks identical before and after: the value is
        // written straight to storage and re-rendered from it.
        let confirmation = SaveConfirmation(
            message: value > 0
                ? String(localized: "\(MoneyFormat.compact(manager.settings.perStickPrice)) per stick")
                : String(localized: "Price cleared")
        )
        withAnimation(Motion.pop) { priceConfirmation = confirmation }
        if manager.settings.isPriced, manager.hasUnpricedHistory, !manager.settings.hasOfferedBackfill {
            isShowingBackfill = true
        }
    }

    /// Write the report next to the app's temporary files and hand it to the sheet.
    private func exportDiagnostics() {
        let name = "iqos-diagnostics-\(Date().formatted(.iso8601.year().month().day())).txt"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try manager.exportDiagnostics().write(to: url, atomically: true, encoding: .utf8)
            diagnosticsURL = url
            isSharingDiagnostics = true
        } catch {
            manager.log(.failure, "Could not write diagnostics: \(error)", deviceID: nil)
        }
    }

    // MARK: - Health lock

    private var healthLockSection: some View {
        Section {
            Toggle("Enable health lock", isOn: Binding(
                get: { manager.settings.healthLockEnabled },
                set: { enabled in
                    manager.settings.healthLockEnabled = enabled
                    // Ask here, while the user is looking at the switch and knows
                    // why - not later, inside the scheduling call, where the prompt
                    // would cost the very notification it was arming.
                    if enabled {
                        Task { notificationsAllowed = await HealthLockNotifier.requestAuthorization() }
                    }
                }
            ))

            if manager.settings.healthLockEnabled {
                notificationRow
                Stepper(
                    value: Binding(
                        get: { manager.settings.healthLockMinutes },
                        set: { minutes in
                            manager.settings.healthLockMinutes = minutes
                            manager.log(.success, "Health lock set to \(minutes)m", deviceID: nil)
                        }
                    ),
                    in: 1...manager.settings.healthLockMaximumMinutes
                ) {
                    LabeledContent("Lock for") {
                        Text("\(manager.settings.healthLockMinutes) min")
                            .monospacedDigit()
                    }
                }
            }
        } header: {
            Text("Health lock")
        } footer: {
            Text("The lock is applied the moment a new stick is counted. The app can only unlock the device while it can reach it, so the maximum stays at \(manager.settings.healthLockMaximumMinutes) minutes and the app reminds you when a lock is still on.")
        }
    .listRowBackground(Rectangle().fill(.regularMaterial))
    }

    /// Whether the lock can actually reach the user when it lifts.
    @ViewBuilder
    private var notificationRow: some View {
        if notificationsAllowed == false {
            VStack(alignment: .leading, spacing: 6) {
                Label("Notifications are off", systemImage: "bell.slash")
                    .foregroundStyle(.orange)
                Text("A lock will end silently. Open iOS settings and allow notifications for IQ Tool to be told when it lifts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Open Settings") {
                    guard let url = URL(string: UIApplication.openNotificationSettingsURLString) else { return }
                    UIApplication.shared.open(url)
                }
                .font(.caption)
            }
            .padding(.vertical, 2)
        } else {
            Label(
                "You will be told to pick the device up when a lock lifts.",
                systemImage: "bell.badge"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    // MARK: - Background

    private var backgroundSection: some View {
        Section {
            Toggle("Read known devices in the background", isOn: Binding(
                get: { manager.settings.backgroundRefreshEnabled },
                set: { manager.settings.backgroundRefreshEnabled = $0 }
            ))
            Stepper(
                value: Binding(
                    get: { manager.settings.autoRefreshInterval },
                    set: { manager.settings.autoRefreshInterval = $0 }
                ),
                in: 60...3600,
                step: 60
            ) {
                LabeledContent("Foreground refresh") {
                    Text("\(manager.settings.autoRefreshInterval / 60) min")
                        .monospacedDigit()
                }
            }
        } header: {
            Text("Background reading")
        } footer: {
            Text("iOS wakes the app when a paired device becomes reachable, which is why the app notices a puff even after being closed. It also grants an opportunistic refresh task — minutes or hours, at the system's discretion. Neither is a timer, so the device is only read when you use it or the system decides to.")
        }
    .listRowBackground(Rectangle().fill(.regularMaterial))
    }

    // MARK: - Devices

    private var devicesSection: some View {
        Section {
            if manager.knownDevices.isEmpty {
                Text("No device paired yet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(manager.knownDevices) { device in
                Toggle(isOn: Binding(
                    get: { device.isAutoRefreshEnabled },
                    set: { manager.setAutoRefresh($0, for: device.id) }
                )) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(device.displayName)
                        Text(device.displaySerial ?? device.model.rawValue)
                            .font(.caption)
                            .monospaced()
                            .foregroundStyle(.secondary)
                    }
                }
                .contextMenu {
                    Button {
                        renameTargetID = device.id
                        renameText = device.customName ?? ""
                    } label: {
                        Label("Rename", systemImage: "pencil")
                    }
                    Button(role: .destructive) {
                        manager.remove(id: device.id)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        manager.remove(id: device.id)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    Button {
                        renameTargetID = device.id
                        renameText = device.customName ?? ""
                    } label: {
                        Label("Rename", systemImage: "pencil")
                    }
                    .tint(.indigo)
                }
            }
        } header: {
            Text("Devices")
        } footer: {
            Text("Everything recorded is merged unless you filter. The switch keeps a device's readings going in the background.")
        }
    .listRowBackground(Rectangle().fill(.regularMaterial))
    }

    // MARK: - Data

    private var dataSection: some View {
        Section {
            Button {
                exportBackup()
            } label: {
                Text("Export backup")
            }
            Button {
                isImportingBackup = true
            } label: {
                Text("Import backup")
            }
            LabeledContent("Recorded days") {
                Text("\(manager.ledger.devices.reduce(0) { $0 + $1.days.count })")
                    .monospacedDigit()
            }
        } header: {
            Text("Data")
        } footer: {
            Text("A backup holds the recorded usage, the paired devices and the settings. Importing supports merging into what is already here, or replacing it.")
        }
    .listRowBackground(Rectangle().fill(.regularMaterial))
    }

    private func exportBackup() {
        let name = "iqos-backup-\(Date().formatted(.iso8601.year().month().day())).json"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try manager.makeBackupData().write(to: url, options: .atomic)
            backupURL = url
            isSharingBackup = true
        } catch {
            manager.log(.failure, "Could not write the backup: \(error)", deviceID: nil)
        }
    }

    private func readBackup(from url: URL) {
        let needsAccess = url.startAccessingSecurityScopedResource()
        defer { if needsAccess { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            _ = try BackupPayload.decode(data)
            pendingImportInfo = PendingImport(data: data, fileName: url.lastPathComponent)
        } catch {
            importMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func applyImport(_ pending: PendingImport, replacing: Bool) {
        do {
            let summary = try manager.importBackup(from: pending.data, replacing: replacing)
            importMessage = summary.description
        } catch {
            importMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        pendingImportInfo = nil
    }

    /// What the file holds, and the one decision that matters: merge or replace.
    private func importConfirmation(_ pending: PendingImport) -> some View {
        let payload = try? BackupPayload.decode(pending.data)
        let devices = payload?.ledger.devices.count ?? 0
        let days = payload?.ledger.devices.reduce(0) { $0 + $1.days.count } ?? 0
        let sticks = payload?.ledger.devices.reduce(0) { $0 + $1.totals.sticks } ?? 0
        return NavigationStack {
            Form {
                Section {
                    LabeledContent("Devices") { Text("\(devices)").monospacedDigit() }
                    LabeledContent("Recorded days") { Text("\(days)").monospacedDigit() }
                    LabeledContent("Sticks") { Text("\(sticks)").monospacedDigit() }
                    LabeledContent("Exported") {
                        Text(payload?.exportedAt.formatted(date: .abbreviated, time: .shortened) ?? String(localized: "unknown"))
                    }
                    LabeledContent("From version") {
                        Text(verbatim: payload?.appVersion ?? String(localized: "unknown"))
                    }
                } header: {
                    Text(verbatim: pending.fileName)
                }

                Section {
                    Button {
                        applyImport(pending, replacing: false)
                    } label: {
                        Text("Merge into this phone")
                    }
                    Button(role: .destructive) {
                        applyImport(pending, replacing: true)
                    } label: {
                        Text("Replace everything")
                    }
                } header: {
                    Text("How to apply it")
                } footer: {
                    Text("Merge keeps what is already on this phone and adds the file's days without counting any of them twice. Replace discards this phone's usage, devices and settings and uses the file's instead.")
                }
            }
            .navigationTitle("Import backup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { pendingImportInfo = nil }
                }
            }
        }
    }

    // MARK: - Diagnostics

    private var diagnosticsSection: some View {
        Section {
            LabeledContent("Shared container") {
                Text(UsageStore.isSharedContainerAvailable ? "available" : "missing")
            }
            LabeledContent("Queued actions") {
                Text("\(manager.pendingActions.count)").monospacedDigit()
            }
            LabeledContent("Recorded devices") {
                Text("\(manager.ledger.devices.count)").monospacedDigit()
            }
            Toggle("Debug logging", isOn: Binding(
                get: { manager.settings.debugLoggingEnabled },
                set: { manager.settings.debugLoggingEnabled = $0 }
            ))
            Button {
                exportDiagnostics()
            } label: {
                Text("Export diagnostics")
            }
            LabeledContent("Background modes") {
                Text(verbatim: "bluetooth-central")
            }
            if !manager.pendingActions.isEmpty {
                Button {
                    manager.drainAllPending()
                } label: {
                    Text("Retry now")
                }
            }
            if !manager.log.isEmpty {
                DisclosureGroup("Log (newest first)") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(manager.log.prefix(200)) { entry in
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
                    .padding(.vertical, 4)
                }
                Button(role: .destructive) {
                    manager.clearLog()
                } label: {
                    Text("Clear log")
                }
            }
        } header: {
            Text("Diagnostics")
        } footer: {
            Text("What the app can and cannot do here. The log is the raw record the app keeps; it survives a relaunch.")
        }
    .listRowBackground(Rectangle().fill(.regularMaterial))
    }
}
