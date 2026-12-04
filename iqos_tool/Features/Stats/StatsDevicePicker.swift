import SwiftUI

/// The device filter, as a sheet that comes up from the bottom.
///
/// Multi-select with an explicit "all" state: an empty selection means every device,
/// which is the default and what "Select all" restores.
struct StatsDevicePicker: View {
    let devices: [KnownDevice]
    @Binding var selection: [String]
    @Environment(\.dismiss) private var dismiss

    private var allSelected: Bool { selection.isEmpty }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        selection = []
                    } label: {
                        HStack {
                            Text("All devices")
                            Spacer()
                            if allSelected {
                                Image(systemName: "checkmark.circle.fill")
                            }
                        }
                    }
                    .foregroundStyle(allSelected ? Color.accentColor : .primary)
                }

                Section {
                    ForEach(Array(devices.enumerated()), id: \.element.id) { index, device in
                        Button {
                            toggle(device.id)
                        } label: {
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(Color.seriesColor(index))
                                    .frame(width: 8, height: 8)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(device.displayName)
                                    Text(device.displaySerial ?? device.model.rawValue)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if selection.contains(device.id) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Color.accentColor)
                                } else {
                                    Image(systemName: "circle")
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                } header: {
                    Text("Which devices to show")
                } footer: {
                    Text("Pick one or more. Selecting none means all of them. Each bar is split by device colour.")
                }
            }
            .navigationTitle("Devices")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func toggle(_ id: String) {
        if let index = selection.firstIndex(of: id) {
            selection.remove(at: index)
        } else {
            selection.append(id)
        }
    }
}
