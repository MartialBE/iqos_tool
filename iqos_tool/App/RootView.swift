import SwiftUI

enum AppTab: Hashable {
    case devices
    case statistics
    case report
    case settings
}

/// The app shell: compliance first, then the tabs.
struct AppShell: View {
    @State private var complianceStatus = ComplianceGateStore.status

    var body: some View {
        Group {
            switch complianceStatus {
            case .allowed:
                RootView()
            case .blockedAge, .blockedRegion:
                ComplianceBlockedView(status: complianceStatus)
            case .pending:
                ComplianceGateView { status in
                    ComplianceGateStore.status = status
                    withAnimation(Motion.settle) { complianceStatus = status }
                }
            }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var manager: DeviceManager
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: AppTab = .devices

    var body: some View {
        TabView(selection: $tab) {
            DevicesView()
                .tabItem { Label("Devices", systemImage: "dot.radiowaves.left.and.right") }
                .tag(AppTab.devices)

            StatsView()
                .tabItem { Label("Statistics", systemImage: "chart.bar.xaxis") }
                .tag(AppTab.statistics)

            ReportView()
                .tabItem { Label("Report", systemImage: "doc.richtext") }
                .tag(AppTab.report)

            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                manager.enterBackground()
            case .active:
                manager.enterForeground()
            default:
                break
            }
        }
        .task {
            manager.enterForeground()
        }
    }
}
