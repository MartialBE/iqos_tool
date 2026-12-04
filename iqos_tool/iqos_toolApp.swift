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
        // Before anything else: a notification delivered during launch is discarded if
        // the delegate is not already installed.
        NotificationPresenter.install()
        let registered = BackgroundRefresh.register(manager: DeviceManager.shared)
        DeviceManager.shared.log(
            registered ? .info : .warning,
            registered
                ? "Background refresh handler registered"
                : "Background refresh handler refused: check BGTaskSchedulerPermittedIdentifiers",
            deviceID: nil
        )
        #endif
    }

    var body: some Scene {
        WindowGroup {
            AppShell()
                .environmentObject(manager)
        }
    }
}
