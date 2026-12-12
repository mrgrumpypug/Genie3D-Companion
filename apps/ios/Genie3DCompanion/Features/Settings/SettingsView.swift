import SwiftUI

public struct SettingsView: View {
    @AppStorage(UploadQualityPreferences.userDefaultsKey)
    private var uploadQualityRaw: String = UploadQualityMode.compressed.rawValue

    @State private var showAdvanced = false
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
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Photo upload quality")
                                            .foregroundStyle(GenieTokens.Colors.textPrimary)
                                        Text(uploadQualityMode.displayName)
                                            .font(.subheadline)
                                            .foregroundStyle(GenieTokens.Colors.textSecondary)
                                    }
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.down")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(GenieTokens.Colors.textSecondary)
                                        .accessibilityHidden(true)
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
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
