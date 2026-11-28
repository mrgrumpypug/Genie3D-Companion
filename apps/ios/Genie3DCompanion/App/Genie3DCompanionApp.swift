import SwiftUI

@main
struct Genie3DCompanionApp: App {
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            AdaptiveShell()
                .preferredColorScheme(.dark)
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                NetworkService.shared.handleAppBecameActive()
            }
        }
    }
}
