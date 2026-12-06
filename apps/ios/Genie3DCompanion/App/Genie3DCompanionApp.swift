import SwiftUI

@main
struct Genie3DCompanionApp: App {
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-transfers-fixture") {
            Task { @MainActor in
                NetworkService.shared.seedDebugQueueForUITests()
            }
        }
        if args.contains("-capture-fixture") {
            Task { @MainActor in
                CaptureSessionModel.shared.seedDebugStagedFramesForUITests()
            }
        }
        #endif
    }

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
