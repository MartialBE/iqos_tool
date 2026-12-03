import SwiftUI

@main
struct IQOSToolApp: App {
    @StateObject private var manager = DeviceManager.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // The background handler has to be registered before launch finishes, which
        // is why the manager is a shared instance rather than a @StateObject the view
        // creates later.
        #if os(iOS)
        BackgroundRefresh.register(manager: DeviceManager.shared)
        #endif
    }

    var body: some Scene {
        WindowGroup {
            AppShell()
                .environmentObject(manager)
        }
    }
}
