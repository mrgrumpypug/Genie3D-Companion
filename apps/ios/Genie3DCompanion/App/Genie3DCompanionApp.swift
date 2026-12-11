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
            .onReceive(NetworkService.shared.$needsReconnectVerification) { required in
                if required { deviceLock.lock() }
            }
            .environmentObject(deviceLock)
            .preferredColorScheme(.dark)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            let network = NetworkService.shared
            if phase == .background { deviceLock.didEnterBackground() }
            if phase == .active {
                deviceLock.willEnterForeground(hasSavedComputer: network.currentDesktop != nil)
                applyConnectionAuthorization()
            }
        }
        .onChange(of: deviceLock.locked) { _, _ in applyConnectionAuthorization() }
        .onChange(of: deviceLock.enabled) { _, _ in applyConnectionAuthorization() }
    }

    private func applyConnectionAuthorization() {
        let network = NetworkService.shared
        network.authorizeDesktopConnection(!deviceLock.locked, expires: deviceLock.enabled)
        if !deviceLock.locked && scenePhase == .active { network.handleAppBecameActive() }
    }
}
