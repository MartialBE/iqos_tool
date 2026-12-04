import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var manager: DeviceManager
    @State private var notificationsAllowed: Bool?

    @State private var packPriceText = ""
    @State private var isShowingBackfill = false
    @State private var isShowingClearConfirmation = false
    @State private var isShowingRename = false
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
    @FocusState private var isLockMinutesFocused: Bool
    @State private var lockMinutesText = ""
    @State private var priceConfirmation: SaveConfirmation?
    @State private var lockConfirmation: SaveConfirmation?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    pricingCard
                    dataCard
                    healthLockCard
                    backgroundCard
                    devicesCard
                    diagnosticsCard
                }
                .padding(16)
                .contentShape(.rect)
                .onTapGesture {
                    isPriceFocused = false
                    isLockMinutesFocused = false
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Settings")
            .toolbar {
                if isPriceFocused || isLockMinutesFocused {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Done") {
                            isPriceFocused = false
                            isLockMinutesFocused = false
                        }
                    }
                }
            }
            .task {
                notificationsAllowed = await HealthLockNotifier.authorizationStatus() != .denied
            }
            .sensoryFeedback(.success, trigger: priceConfirmation)
            .sensoryFeedback(.success, trigger: lockConfirmation)
            .task(id: priceConfirmation) {
                guard priceConfirmation != nil else { return }
                try? await Task.sleep(nanoseconds: 1_800_000_000)
                withAnimation(.easeOut(duration: 0.2)) { priceConfirmation = nil }
            }
            .task(id: lockConfirmation) {
                guard lockConfirmation != nil else { return }
                try? await Task.sleep(nanoseconds: 1_800_000_000)
                withAnimation(.easeOut(duration: 0.2)) { lockConfirmation = nil }
            }
            .onAppear {
                packPriceText = manager.settings.packPrice > 0
                    ? String(format: "%.0f", manager.settings.packPrice)
                    : ""
                lockMinutesText = "\(manager.settings.healthLockMinutes)"
            }
            .alert("Name this device", isPresented: $isShowingRename) {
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
                        .monospacedDigit()
                        .frame(width: 120)
                        .focused($isPriceFocused)
                        .fieldSurface(isFocused: isPriceFocused, tint: .green)
                        .submitLabel(.done)
                        .onSubmit {
                            isPriceFocused = false
                            savePrice()
                        }
                }
                Text("A pack is \(PackPricingConstants.sticksPerPack) sticks, so one stick is \(MoneyFormat.compact(manager.settings.perStickPrice)).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let priceConfirmation {
                    SaveReceipt(message: priceConfirmation.message)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button {
                    savePrice()
                } label: {
                    HStack(spacing: 6) {
                        if priceConfirmation != nil {
                            Image(systemName: "checkmark.circle.fill")
                        }
                        Text(priceConfirmation != nil ? "Saved" : "Save price")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .tint(priceConfirmation != nil ? .green : .accentColor)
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
        isPriceFocused = false
        let normalized = packPriceText.replacingOccurrences(of: ",", with: ".")
        let value = max(Double(normalized) ?? 0, 0)
        manager.settings.packPrice = value
        manager.applyPriceChange()
        // A receipt, because the field looks identical before and after: the value is
        // written straight to storage and re-rendered from it.
        priceConfirmation = SaveConfirmation(
            message: value > 0
                ? String(localized: "\(MoneyFormat.compact(manager.settings.perStickPrice)) per stick")
                : String(localized: "Price cleared")
        )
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

    // MARK: - Data

    private var dataCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading(
                    "Data",
                    subtitle: "Move usage and settings to another phone"
                )
                HStack(spacing: 8) {
                    Button {
                        exportBackup()
                    } label: {
                        Text("Export backup").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                    Button {
                        isImportingBackup = true
                    } label: {
                        Text("Import backup").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                }
                Text("A backup holds the recorded usage, the paired devices and the settings. Importing supports merging into what is already here, or replacing it.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                InfoRow(title: "Recorded days", value: "\(manager.ledger.devices.reduce(0) { $0 + $1.days.count })")
            }
        }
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
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionHeading("Backup contents")
                            Text(verbatim: pending.fileName)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                            InfoRow(title: "Devices", value: "\(devices)")
                            InfoRow(title: "Recorded days", value: "\(days)")
                            InfoRow(title: "Sticks", value: "\(sticks)")
                            InfoRow(
                                title: "Exported",
                                value: payload?.exportedAt.formatted(date: .abbreviated, time: .shortened) ?? "unknown"
                            )
                            InfoRow(title: "From version", value: payload?.appVersion ?? "unknown")
                        }
                    }
                    GlassCard {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionHeading("How to apply it")
                            Text("Merge keeps what is already on this phone and adds the file's days without counting any of them twice. Replace discards this phone's usage, devices and settings and uses the file's instead.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button {
                                applyImport(pending, replacing: false)
                            } label: {
                                Text("Merge into this phone").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glass)
                            Button(role: .destructive) {
                                applyImport(pending, replacing: true)
                            } label: {
                                Text("Replace everything").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glass)
                        }
                    }
                }
                .padding(16)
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

    // MARK: - Health lock

    /// What the typed minutes mean, or nil when they are acceptable.
    private var parsedLockMinutes: Int? {
        let trimmed = lockMinutesText.trimmingCharacters(in: .whitespaces)
        guard let value = Int(trimmed) else { return nil }
        return value >= 1 && value <= manager.settings.healthLockMaximumMinutes ? value : nil
    }

    private var isLockMinutesValid: Bool { parsedLockMinutes != nil }

    private var lockMinutesValidationMessage: String? {
        let trimmed = lockMinutesText.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return String(localized: "Enter a number of minutes") }
        guard let value = Int(trimmed) else { return String(localized: "Minutes are a whole number") }
        if value < 1 { return String(localized: "At least 1 minute") }
        if value > manager.settings.healthLockMaximumMinutes {
            return String(localized: "At most \(manager.settings.healthLockMaximumMinutes) minutes")
        }
        return nil
    }

    /// Commit the typed minutes. The field is then normalised, so a typed "007" reads
    /// back as the number that was actually stored.
    private func saveLockMinutes() {
        isLockMinutesFocused = false
        guard let minutes = parsedLockMinutes else { return }
        manager.settings.healthLockMinutes = minutes
        lockMinutesText = "\(minutes)"
        lockConfirmation = SaveConfirmation(message: String(localized: "\(minutes) min"))
        manager.log(.success, "Health lock set to \(minutes)m", deviceID: nil)
    }

    private var healthLockCard: some View {
        GlassCard(state: manager.settings.healthLockEnabled ? .on : .off, tint: .pink) {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading("Health lock", subtitle: "Lock the device after each new stick")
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
                .font(.subheadline)

                if manager.settings.healthLockEnabled {
                    notificationRow
                }

                if manager.settings.healthLockEnabled {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text("Lock for")
                                .font(.subheadline)
                            Spacer()
                            TextField("15", text: $lockMinutesText)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .monospacedDigit()
                                .frame(width: 64)
                                .focused($isLockMinutesFocused)
                                .fieldSurface(isFocused: isLockMinutesFocused, tint: .pink)
                                .submitLabel(.done)
                            Text("min")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Button {
                                saveLockMinutes()
                            } label: {
                                Text(lockConfirmation != nil ? "Saved" : "Save")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .buttonStyle(.glass)
                            .tint(lockConfirmation != nil ? .green : .accentColor)
                            .disabled(!isLockMinutesValid)
                        }
                        if !isLockMinutesValid, let message = lockMinutesValidationMessage {
                            Text(message)
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        } else if let lockConfirmation {
                            SaveReceipt(message: lockConfirmation.message)
                        }
                    }
                    Text("The lock is applied the moment a new stick is counted. The app can only unlock the device while it can reach it, so the maximum stays at \(manager.settings.healthLockMaximumMinutes) minutes and the app reminds you when a lock is still on.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    /// Whether the lock can actually reach the user when it lifts.
    @ViewBuilder
    private var notificationRow: some View {
        if notificationsAllowed == false {
            VStack(alignment: .leading, spacing: 6) {
                Label("Notifications are off", systemImage: "bell.slash")
                    .font(.caption)
                    .foregroundStyle(.orange)
                Text("A lock will end silently. Open iOS settings and allow notifications for IQ Tool to be told when it lifts.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Button("Open Settings") {
                    guard let url = URL(string: UIApplication.openNotificationSettingsURLString) else { return }
                    UIApplication.shared.open(url)
                }
                .buttonStyle(.glass)
                .font(.caption)
            }
        } else {
            Label(
                "You will be told to pick the device up when a lock lifts.",
                systemImage: "bell.badge"
            )
            .font(.caption2)
            .foregroundStyle(.secondary)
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
                            Text(device.displayName).font(.subheadline)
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
                        Button {
                            renameTargetID = device.id
                            renameText = device.customName ?? ""
                            isShowingRename = true
                        } label: {
                            Image(systemName: "pencil")
                        }
                        .buttonStyle(.glass)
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
                InfoRow(title: "Queued actions", value: "\(manager.pendingActions.count)")
                InfoRow(title: "Recorded devices", value: "\(manager.ledger.devices.count)")
                Toggle(
                    "Debug logging",
                    isOn: Binding(
                        get: { manager.settings.debugLoggingEnabled },
                        set: { manager.settings.debugLoggingEnabled = $0 }
                    )
                )
                .font(.footnote)
                Button {
                    exportDiagnostics()
                } label: {
                    Text("Export diagnostics").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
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
                if !manager.log.isEmpty {
                    Button(role: .destructive) {
                        manager.clearLog()
                    } label: {
                        Text("Clear log").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                }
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
                    .padding(.top, 6)
                }
                .font(.footnote)
            }
        }
    }
}
