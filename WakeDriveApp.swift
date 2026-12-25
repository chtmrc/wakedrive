import SwiftUI

@main
struct WakeDriveApp: App {
    var body: some Scene {
        WindowGroup {
            #if os(iOS)
            iOSContentView()
                .task {
                    await PermissionBootstrap.shared.requestAllIfNeeded()
                }
            #else
            ContentView()
                .task {
                    await PermissionBootstrap.shared.requestAllIfNeeded()
                }
            #endif
        }
    }
}
