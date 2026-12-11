import SwiftUI

@main
@MainActor
struct Genie3DCompanionApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var deviceLock = CompanionDeviceLock()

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
            ZStack {
                if deviceLock.locked {
                    CompanionLockScreen()
                } else {
                    AdaptiveShell()
                        .accessibilityHidden(deviceLock.enabled && scenePhase != .active)
                }
                if deviceLock.enabled && scenePhase != .active {
                    GenieTokens.Colors.bgBase.ignoresSafeArea()
                }
            }
            .environmentObject(deviceLock)
            .preferredColorScheme(.dark)
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background { deviceLock.lock() }
            if newPhase == .active {
                NetworkService.shared.handleAppBecameActive()
            }
        }
    }
}
