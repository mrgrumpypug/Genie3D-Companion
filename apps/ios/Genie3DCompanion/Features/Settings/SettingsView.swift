import SwiftUI

public struct SettingsView: View {
    @EnvironmentObject private var deviceLock: CompanionDeviceLock

    @AppStorage(UploadQualityPreferences.userDefaultsKey)
    private var uploadQualityRaw: String = UploadQualityMode.compressed.rawValue

    @State private var showAdvanced = false
    @State private var showDeviceLock = false
    @State private var showScanSettings = false
    @State private var showAbout = false
    @State private var showScanner = false
    @State private var scannedCode: String?

    public init() {}

    private var uploadQualityMode: UploadQualityMode {
        UploadQualityMode(rawValue: uploadQualityRaw) ?? .compressed
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                GenieTokens.Colors.bgBase.ignoresSafeArea()

                Form {
                    PairingSectionContent(
                        onOpenScanner: { showScanner = true },
                        externalScannedCode: $scannedCode
                    )

                    Section {
                        DisclosureGroup(isExpanded: $showDeviceLock) {
                            if deviceLock.enabled {
                                Button("Lock now") { deviceLock.lock() }
                                Button("Turn off device lock") { deviceLock.turnOff() }
                            } else {
                                Button("Set up device lock") { Task { await deviceLock.verify() } }
                                    .disabled(deviceLock.authenticating)
                            }
                            if let feedback = deviceLock.feedback {
                                Text(feedback).font(.footnote)
                            }
                        } label: {
                            LabeledContent("Device lock", value: deviceLock.enabled ? "On" : "Off")
                        }

                        DisclosureGroup("Scan configuration", isExpanded: $showScanSettings) {
                            LabeledContent("Motion shutter threshold", value: "15 cm / 12°")
                            LabeledContent("Max velocity", value: "0.4 m/s")
                            LabeledContent("Tracking system", value: "ARKit 6 WorldTracking")
                        }

                        DisclosureGroup(isExpanded: $showAdvanced) {
                            Menu {
                                ForEach(UploadQualityMode.allCases, id: \.rawValue) { mode in
                                    Toggle(isOn: Binding(
                                        get: { uploadQualityMode == mode },
                                        set: { if $0 { uploadQualityRaw = mode.rawValue } }
                                    )) {
                                        Text(mode.displayName)
                                        Text(mode.detailDescription)
                                    }
                                    .menuActionDismissBehavior(.enabled)
                                }
                            } label: {
                                LabeledContent("Photo upload quality", value: uploadQualityMode.displayName)
                            }
                            .menuOrder(.fixed)
                            .accessibilityLabel("Photo upload quality")
                            .accessibilityValue(uploadQualityMode.displayName)
                            .accessibilityIdentifier("photo-upload-quality-picker")
                        } label: {
                            Text("Advanced")
                                .accessibilityIdentifier("advanced-disclosure")
                                .accessibilityAddTraits(.isButton)
                        }

                        DisclosureGroup("About", isExpanded: $showAbout) {
                            LabeledContent(
                                "Version",
                                value: "\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"))"
                            )
                            LabeledContent("Engine target", value: "Genie3D Windows 11")
                        }
                    }
                    .listRowBackground(GenieTokens.Colors.bgPanel)
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .fullScreenCover(isPresented: $showScanner) {
                QRScannerModal(isPresented: $showScanner) { code in
                    scannedCode = code
                }
            }
        }
    }
}
