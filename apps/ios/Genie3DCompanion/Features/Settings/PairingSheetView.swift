import SwiftUI
import AVFoundation

@MainActor public struct PairingSheetView: View {
    @Environment(\.dismiss) private var dismiss

    public init() {}

    public var body: some View {
        NavigationStack {
            ZStack {
                GenieTokens.Colors.bgBase.ignoresSafeArea()

                Form {
                    PairingSectionContent()
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Desktop Pairing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

@MainActor public struct PairingSectionContent: View {
    @ObservedObject private var networkService = NetworkService.shared
    @ObservedObject private var workspaceModel = DesktopWorkspaceModel.shared

    @State private var showScanner = false
    @State private var showManualPairing = false
    @State private var manualEndpoint = ""
    @State private var manualToken = ""
    @State private var pairingCode = ""
    @State private var scannedInvitation = ""
    @State private var pairingMessage = ""
    @State private var pairingBusy = false

    public init() {}

    public var body: some View {
        Section {
            if let desktop = networkService.currentDesktop {
                LabeledContent("Desktop", value: desktop.name)
                LabeledContent("Endpoint", value: desktop.endpoint)
                HStack {
                    Text("Route")
                    Spacer()
                    ConnectionRouteBadge(
                        state: networkService.connectionState,
                        route: networkService.connectionRoute
                    )
                }
                LabeledContent("Status", value: networkService.connectionState.rawValue)

                Button("Refresh Workspace") {
                    Task { await workspaceModel.refresh() }
                }
                .frame(minHeight: GenieTokens.Layout.minTouchTarget)

                Button("Unpair Device", role: .destructive) {
                    networkService.forgetDesktop()
                }
                .frame(minHeight: GenieTokens.Layout.minTouchTarget)
            } else {
                VStack(spacing: 14) {
                    Button {
                        showScanner = true
                    } label: {
                        HStack {
                            Image(systemName: "qrcode.viewfinder")
                            Text("Scan Pairing QR Code")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity, minHeight: GenieTokens.Layout.minTouchTarget)
                    }
                    .genieGlassButton(prominent: true, tint: GenieTokens.Colors.bluePrimary)
                    .disabled(pairingBusy)
                    .accessibilityIdentifier("scan-pairing-qr-button")

                    TextField("XXXX-XXXX", text: $pairingCode)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .multilineTextAlignment(.center)
                        .font(.system(size: 28, weight: .bold, design: .monospaced))
                        .disabled(pairingBusy)
                        .onChange(of: pairingCode) { _, value in
                            if !value.hasPrefix("https://") {
                                let upper = value.uppercased()
                                if upper != value { pairingCode = upper }
                                if !scannedInvitation.isEmpty && !scannedInvitation.contains("code=\(upper)") {
                                    scannedInvitation = ""
                                }
                            }
                        }

                    Button {
                        startPairing(scannedInvitation.isEmpty ? pairingCode : scannedInvitation)
                    } label: {
                        Text(pairingBusy ? "Waiting for desktop approval…" : "Pair with desktop")
                            .frame(maxWidth: .infinity, minHeight: GenieTokens.Layout.minTouchTarget)
                    }
                    .genieGlassButton(prominent: true, tint: GenieTokens.Colors.bluePrimary)
                    .disabled(pairingBusy || pairingCode.count < 8)

                    if !pairingMessage.isEmpty {
                        Text(pairingMessage)
                            .font(.callout)
                            .accessibilityLabel(pairingMessage)
                    }
                }
                .padding(.vertical, 6)
                .listRowSeparator(.hidden)

                DisclosureGroup("Manual LAN Setup", isExpanded: $showManualPairing) {
                    VStack(alignment: .leading, spacing: 10) {
                        TextField("http://192.168.1.50:8000", text: $manualEndpoint)
                            .foregroundStyle(GenieTokens.Colors.textPrimary)
                        TextField("Pairing Token", text: $manualToken)
                            .foregroundStyle(GenieTokens.Colors.textPrimary)
                        Button("Connect") {
                            if !manualEndpoint.isEmpty && !manualToken.isEmpty {
                                let desktop = PairedDesktop(
                                    deviceId: UUID().uuidString,
                                    name: "Genie3D Desktop",
                                    endpoint: manualEndpoint,
                                    fingerprint: "manual",
                                    token: manualToken
                                )
                                networkService.saveDesktop(desktop)
                                showManualPairing = false
                            }
                        }
                        .frame(minHeight: GenieTokens.Layout.minTouchTarget)
                    }
                    .padding(.vertical, 4)
                }
                .listRowSeparator(.hidden)
            }
        } header: {
            Text("Device Pairing")
                .foregroundStyle(GenieTokens.Colors.textMuted)
        }
        .listRowBackground(GenieTokens.Colors.bgPanel)
        .sheet(isPresented: $showScanner) {
            QRScannerModal(isPresented: $showScanner) { scannedString in
                handleScannedCode(scannedString)
            }
        }
    }

    private func startPairing(_ input: String) {
        guard !pairingBusy else { return }
        pairingBusy = true
        Task {
            do {
                let desktop = try await RemotePairingClient.pair(code: input) { number in
                    pairingMessage = "Check \(number) matches your desktop, then approve there."
                }
                await MainActor.run {
                    networkService.saveDesktop(desktop)
                    pairingMessage = "Paired"
                }
            } catch {
                await MainActor.run { pairingMessage = error.localizedDescription }
            }
            await MainActor.run { pairingBusy = false }
        }
    }

    private func handleScannedCode(_ code: String) {
        if let url = URL(string: code), let fragment = url.fragment,
           let components = URLComponents(string: "https://pair.invalid/?\(fragment)"),
           let value = components.queryItems?.first(where: { $0.name == "code" })?.value {
            let hasAddress = components.queryItems?.contains(where: { $0.name == "address" }) == true
            scannedInvitation = hasAddress ? code : ""
            pairingCode = value.uppercased()
            startPairing(hasAddress ? code : value)
            return
        }
        if code.hasPrefix("http") {
            guard let url = URL(string: code) else { return }
            let endpoint = "\(url.scheme ?? "http")://\(url.host ?? ""):\(url.port ?? 80)"
            let token = url.fragment?.replacingOccurrences(of: "token=", with: "") ?? ""
            let desktop = PairedDesktop(
                deviceId: UUID().uuidString,
                name: "Genie3D Desktop",
                endpoint: endpoint,
                fingerprint: "qr-verified",
                token: token
            )
            networkService.saveDesktop(desktop)
        }
    }
}

struct QRScannerModal: View {
    @Binding var isPresented: Bool
    let onScan: (String) -> Void
    @State private var cameraError = ""

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.edgesIgnoringSafeArea(.all)
                VStack(spacing: 20) {
                    Text("Point camera at the QR code on your Genie3D desktop screen")
                        .foregroundStyle(.white)
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .padding()

                    PairingCameraPreview(
                        onScan: { value in
                            onScan(value)
                            isPresented = false
                        },
                        onError: { cameraError = $0 }
                    )
                    .frame(width: 250, height: 250)
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                    if !cameraError.isEmpty {
                        Text(cameraError)
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                            .padding()
                    }

                    Button("Dismiss") {
                        isPresented = false
                    }
                    .foregroundStyle(.white)
                }
            }
            .navigationTitle("Scan Desktop QR")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private final class PairingPreviewSurface: UIView {
    var preview: AVCaptureVideoPreviewLayer?
    override func layoutSubviews() {
        super.layoutSubviews()
        preview?.frame = bounds
    }
}

private struct PairingCameraPreview: UIViewRepresentable {
    let onScan: (String) -> Void
    let onError: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onScan: onScan, onError: onError) }

    func makeUIView(context: Context) -> PairingPreviewSurface {
        let view = PairingPreviewSurface()
        context.coordinator.start(view)
        return view
    }

    func updateUIView(_ view: PairingPreviewSurface, context: Context) {}

    static func dismantleUIView(_ view: PairingPreviewSurface, coordinator: Coordinator) {
        coordinator.stop()
    }

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        let session = AVCaptureSession()
        let queue = DispatchQueue(label: "genie.pairing.camera")
        let onScan: (String) -> Void
        let onError: (String) -> Void
        var scanned = false
        var stopped = false

        init(onScan: @escaping (String) -> Void, onError: @escaping (String) -> Void) {
            self.onScan = onScan
            self.onError = onError
        }

        func start(_ view: PairingPreviewSurface) {
            AVCaptureDevice.requestAccess(for: .video) { granted in
                guard granted else {
                    DispatchQueue.main.async {
                        self.onError("Camera permission is required. You can also enter the pairing code in Settings.")
                    }
                    return
                }
                self.queue.async {
                    guard !self.stopped else { return }
                    do {
                        guard let camera = AVCaptureDevice.default(for: .video) else {
                            throw NSError(domain: "GenieCamera", code: 1)
                        }
                        let input = try AVCaptureDeviceInput(device: camera)
                        let output = AVCaptureMetadataOutput()
                        guard self.session.canAddInput(input), self.session.canAddOutput(output) else {
                            throw NSError(domain: "GenieCamera", code: 2)
                        }
                        self.session.addInput(input)
                        self.session.addOutput(output)
                        output.setMetadataObjectsDelegate(self, queue: .main)
                        guard output.availableMetadataObjectTypes.contains(.qr) else {
                            throw NSError(domain: "GenieCamera", code: 3)
                        }
                        output.metadataObjectTypes = [.qr]
                        DispatchQueue.main.async {
                            let preview = AVCaptureVideoPreviewLayer(session: self.session)
                            preview.videoGravity = .resizeAspectFill
                            view.preview = preview
                            view.layer.addSublayer(preview)
                            view.setNeedsLayout()
                        }
                        self.session.startRunning()
                    } catch {
                        DispatchQueue.main.async {
                            self.onError("Camera unavailable. Enter the pairing code in Settings.")
                        }
                    }
                }
            }
        }

        func stop() {
            queue.async {
                self.stopped = true
                self.session.stopRunning()
            }
        }

        func metadataOutput(
            _ output: AVCaptureMetadataOutput,
            didOutput metadataObjects: [AVMetadataObject],
            from connection: AVCaptureConnection
        ) {
            guard !scanned,
                  let code = metadataObjects.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first else {
                return
            }
            scanned = true
            stop()
            onScan(code)
        }
    }
}
