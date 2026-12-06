import SwiftUI

public struct SettingsView: View {
    @AppStorage(UploadQualityPreferences.userDefaultsKey)
    private var uploadQualityRaw: String = UploadQualityMode.compressed.rawValue

    @State private var showAdvanced = false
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
                        LabeledContent("Motion Shutter Threshold", value: "15 cm / 12°")
                        LabeledContent("Max Velocity Guard", value: "0.4 m/s (Anti-blur)")
                        LabeledContent("Tracking System", value: "ARKit 6 WorldTracking")
                    } header: {
                        Text("Genie Scan Configuration")
                            .foregroundStyle(GenieTokens.Colors.textMuted)
                    }
                    .listRowBackground(GenieTokens.Colors.bgPanel)

                    Section {
                        DisclosureGroup(isExpanded: $showAdvanced) {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Upload & Bandwidth")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(GenieTokens.Colors.textMuted)

                                Picker("Photo Upload Quality", selection: $uploadQualityRaw) {
                                    ForEach(UploadQualityMode.allCases, id: \.rawValue) { mode in
                                        Text(mode.displayName).tag(mode.rawValue)
                                    }
                                }
                                .accessibilityIdentifier("photo-upload-quality-picker")

                                Text(uploadQualityMode.detailDescription)
                                    .font(.caption)
                                    .foregroundStyle(
                                        uploadQualityMode == .original
                                            ? GenieTokens.Colors.statusConnecting
                                            : GenieTokens.Colors.textMuted
                                    )
                            }
                            .padding(.vertical, 6)
                        } label: {
                            Text("Advanced")
                                .accessibilityIdentifier("advanced-disclosure")
                                .accessibilityAddTraits(.isButton)
                        }
                    } header: {
                        Text("Bandwidth & Diagnostics")
                            .foregroundStyle(GenieTokens.Colors.textMuted)
                    }
                    .listRowBackground(GenieTokens.Colors.bgPanel)

                    Section {
                        LabeledContent(
                            "Version",
                            value: "\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"))"
                        )
                        LabeledContent("Engine Target", value: "Genie3D Windows 11")
                    } header: {
                        Text("About")
                            .foregroundStyle(GenieTokens.Colors.textMuted)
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
