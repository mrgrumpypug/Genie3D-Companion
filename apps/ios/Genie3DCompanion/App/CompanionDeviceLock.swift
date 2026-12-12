import LocalAuthentication
import SwiftUI

enum CompanionReconnectSession {
    static let duration: TimeInterval = 15 * 60

    static func expired(since date: Date?, now: Date = .now) -> Bool {
        guard let date else { return true }
        let age = now.timeIntervalSince(date)
        return age < 0 || age >= duration
    }
}

@MainActor
final class CompanionDeviceLock: ObservableObject {
    private static let optOutKey = "companionReconnectVerificationOptOut"
    private static let backgroundKey = "companionLastBackgroundedAt"

    private let defaults: UserDefaults

    @Published private(set) var enabled: Bool
    @Published private(set) var locked: Bool
    @Published private(set) var authenticating = false
    @Published private(set) var feedback: String?

    init(defaults: UserDefaults = .standard, now: Date = .now) {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-reconnect-verification-fixture"),
           let testDefaults = UserDefaults(suiteName: "Genie3DCompanion.ReconnectTest") {
            self.defaults = testDefaults
            testDefaults.removePersistentDomain(forName: "Genie3DCompanion.ReconnectTest")
            enabled = true
            locked = true
            return
        }
        #endif
        self.defaults = defaults
        let requiresVerification = !defaults.bool(forKey: Self.optOutKey)
        enabled = requiresVerification
        let hasSavedComputer = defaults.data(forKey: "saved_desktop") != nil
        let backgroundedAt = defaults.object(forKey: Self.backgroundKey) as? Date
        locked = requiresVerification && hasSavedComputer && CompanionReconnectSession.expired(since: backgroundedAt, now: now)
    }

    func didEnterBackground() {
        if locked {
            defaults.removeObject(forKey: Self.backgroundKey)
        } else {
            defaults.set(Date.now, forKey: Self.backgroundKey)
        }
    }

    func willEnterForeground(hasSavedComputer: Bool) {
        let backgroundedAt = defaults.object(forKey: Self.backgroundKey) as? Date
        if hasSavedComputer, let backgroundedAt, CompanionReconnectSession.expired(since: backgroundedAt) {
            lock()
        }
        defaults.removeObject(forKey: Self.backgroundKey)
    }

    func lock() {
        guard enabled else { return }
        feedback = nil
        locked = true
    }

    func verify(turningOff: Bool = false) async {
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
                localizedReason: locked ? "Reconnect Genie3D Companion to your computer" : "Enable verification for computer reconnections"
            )
            guard verified else { return }
            if turningOff {
                defaults.set(true, forKey: Self.optOutKey)
                enabled = false
            } else if !enabled {
                defaults.removeObject(forKey: Self.optOutKey)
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
    @State private var optOut = false

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.fill")
                .font(.largeTitle)
                .accessibilityHidden(true)
            Text("Verify to reconnect")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Text("Use Face ID, Touch ID, or your device passcode.")
                .foregroundStyle(GenieTokens.Colors.textMuted)
            Button("Verify device") { Task { await deviceLock.verify() } }
                .genieGlassButton(prominent: true, tint: GenieTokens.Colors.bluePrimary)
                .disabled(deviceLock.authenticating)
                .accessibilityIdentifier("verify-reconnection")

            Button {
                optOut.toggle()
            } label: {
                Label("I don’t want to be bothered, I don’t care about security",
                      systemImage: optOut ? "checkmark.square.fill" : "square")
                    .font(.footnote)
                    .foregroundStyle(GenieTokens.Colors.statusError)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.plain)
            .disabled(deviceLock.authenticating)
            .accessibilityAddTraits(optOut ? .isSelected : [])
            .accessibilityIdentifier("reconnect-security-opt-out")

            if optOut {
                Button("Verify and turn off future checks") {
                    Task { await deviceLock.verify(turningOff: true) }
                }
                    .genieGlassButton()
                    .disabled(deviceLock.authenticating)
                    .accessibilityIdentifier("confirm-reconnect-security-opt-out")
            }
            if let feedback = deviceLock.feedback {
                Text(feedback).font(.footnote)
            }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: 380)
        .genieGlassSurface(in: RoundedRectangle(cornerRadius: 28), interactive: false)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(GenieTokens.Colors.bgBase.ignoresSafeArea())
    }
}
