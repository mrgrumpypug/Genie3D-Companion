import LocalAuthentication
import SwiftUI

@MainActor
final class CompanionDeviceLock: ObservableObject {
    private static let preference = "companionDeviceLockEnabled"

    @Published private(set) var enabled: Bool
    @Published private(set) var locked: Bool
    @Published private(set) var authenticating = false
    @Published private(set) var feedback: String?

    init() {
        let enabled = UserDefaults.standard.bool(forKey: Self.preference)
        self.enabled = enabled
        self.locked = enabled
    }

    func lock() {
        guard enabled else { return }
        feedback = nil
        locked = true
    }

    func turnOff() {
        guard !locked else { return }
        UserDefaults.standard.set(false, forKey: Self.preference)
        enabled = false
        feedback = nil
    }

    func verify() async {
        guard !authenticating else { return }
        feedback = nil
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            feedback = error?.code == LAError.Code.passcodeNotSet.rawValue
                ? "Set a device passcode in Settings, then try again."
                : "Device verification is unavailable. Try again."
            return
        }

        authenticating = true
        defer { authenticating = false }
        do {
            let verified = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: locked ? "Unlock Genie3D Companion" : "Set up Genie3D Companion device lock"
            )
            guard verified else { return }
            if !enabled {
                UserDefaults.standard.set(true, forKey: Self.preference)
                enabled = true
            }
            locked = false
        } catch {
            feedback = "Verification stopped. Try again when you’re ready."
        }
    }
}

struct CompanionLockScreen: View {
    @EnvironmentObject private var deviceLock: CompanionDeviceLock

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.fill")
                .font(.largeTitle)
                .accessibilityHidden(true)
            Text("Companion is locked")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Text("Use Face ID, Touch ID, or your device passcode.")
                .foregroundStyle(GenieTokens.Colors.textMuted)
            Button("Unlock Companion") { Task { await deviceLock.verify() } }
                .buttonStyle(.borderedProminent)
                .disabled(deviceLock.authenticating)
            if let feedback = deviceLock.feedback {
                Text(feedback).font(.footnote)
            }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(GenieTokens.Colors.bgBase.ignoresSafeArea())
    }
}
