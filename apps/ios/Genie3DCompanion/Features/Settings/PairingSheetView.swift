import SwiftUI
import AVFoundation

@MainActor public struct PairingSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var showScanner = false
    @State private var scannedCode: String?

    public init() {}

    public var body: some View {
        NavigationStack {
            ZStack {
                GenieTokens.Colors.bgBase.ignoresSafeArea()

                Form {
                    PairingSectionContent(
                        onOpenScanner: { showScanner = true },
                        externalScannedCode: $scannedCode,
                        showSectionHeader: false
                    )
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
        .fullScreenCover(isPresented: $showScanner) {
            QRScannerModal(isPresented: $showScanner) { code in
                scannedCode = code
            }
        }
    }
}

@MainActor public struct PairingSectionContent: View {
    @ObservedObject private var networkService = NetworkService.shared
    @ObservedObject private var workspaceModel = DesktopWorkspaceModel.shared

    let onOpenScanner: () -> Void
    @Binding var externalScannedCode: String?
    let showSectionHeader: Bool

    @State private var showManualPairing = false
    @State private var manualEndpoint = ""
    @State private var manualToken = ""
    @State private var pairingCode = ""
    @State private var scannedInvitation = ""
    @State private var pairingMessage = ""
    @State private var pairingBusy = false
    @State private var verificationNumber = ""
    @State private var pairingTask: Task<Void, Never>?
    @State private var pairingAttemptId = UUID()

    public init(
        onOpenScanner: @escaping () -> Void = {},
        externalScannedCode: Binding<String?> = .constant(nil),
        showSectionHeader: Bool = true
    ) {
        self.onOpenScanner = onOpenScanner
        _externalScannedCode = externalScannedCode
        self.showSectionHeader = showSectionHeader
        if ProcessInfo.processInfo.arguments.contains("-pairing-confirm-fixture") {
            _pairingBusy = State(initialValue: true)
            _verificationNumber = State(initialValue: "842999")
        }
    }

    public var body: some View {
        Section {
            if let desktop = networkService.currentDesktop {
                connectedDesktopContent(desktop)
            } else if pairingBusy {
                pairingInProgressContent
            } else {
                pairingEntryContent
            }
        } header: {
            if showSectionHeader {
                Text("Device Pairing")
                    .foregroundStyle(GenieTokens.Colors.textMuted)
            }
        }
        .listRowBackground(GenieTokens.Colors.bgPanel)
        .onChange(of: externalScannedCode) { _, newValue in
            guard let code = newValue, !code.isEmpty else { return }
            externalScannedCode = nil
            handleScannedCode(code)
        }
        .onDisappear {
            if pairingBusy {
                cancelPairing()
            }
        }
    }

    @ViewBuilder
    private func connectedDesktopContent(_ desktop: PairedDesktop) -> some View {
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
    }

    @ViewBuilder
    private var pairingInProgressContent: some View {
        if verificationNumber.isEmpty {
            VStack(spacing: 14) {
                ProgressView()
                Text("Connecting to desktop…")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(GenieTokens.Colors.textSecondary)
                Button("Cancel") {
                    cancelPairing()
                }
                .genieGlassButton(prominent: false)
                .accessibilityIdentifier("pairing-cancel-button")
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
            .listRowSeparator(.hidden)
        } else {
            VStack(spacing: 16) {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Confirm on desktop")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(GenieTokens.Colors.statusOnline)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule()
                        .fill(GenieTokens.Colors.statusOnline.opacity(0.14))
                        .overlay(
                            Capsule()
                                .stroke(GenieTokens.Colors.statusOnline.opacity(0.35), lineWidth: 1)
                        )
                )

                Text(verificationNumber)
                    .font(.system(size: 40, weight: .heavy, design: .monospaced))
                    .tracking(6)
                    .foregroundStyle(GenieTokens.Colors.textPrimary)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("pairing-verification-code")

                Text("Make sure this number matches your desktop, then click Confirm & Pair there.")
                    .font(.footnote)
                    .foregroundStyle(GenieTokens.Colors.textMuted)
                    .multilineTextAlignment(.center)

                Button("Cancel") {
                    cancelPairing()
                }
                .genieGlassButton(prominent: false)
                .accessibilityIdentifier("pairing-cancel-button")
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .listRowSeparator(.hidden)
        }
    }

    @ViewBuilder
    private var pairingEntryContent: some View {
        VStack(spacing: 14) {
            Button {
                onOpenScanner()
            } label: {
                HStack {
                    Image(systemName: "qrcode.viewfinder")
                    Text("Scan Pairing QR Code")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity, minHeight: GenieTokens.Layout.minTouchTarget)
            }
            .genieGlassButton(prominent: true, tint: GenieTokens.Colors.bluePrimary)
            .accessibilityIdentifier("scan-pairing-qr-button")

            HStack(spacing: 10) {
                Rectangle()
                    .fill(Color.white.opacity(0.08))
                    .frame(height: 1)
                Text("or enter code")
                    .font(.caption)
                    .foregroundStyle(GenieTokens.Colors.textMuted)
                Rectangle()
                    .fill(Color.white.opacity(0.08))
                    .frame(height: 1)
            }

            TextField("XXXX-XXXX", text: $pairingCode)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .multilineTextAlignment(.center)
                .font(.system(size: 20, weight: .semibold, design: .monospaced))
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(GenieTokens.Colors.bgElevated.opacity(0.65))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(GenieTokens.Colors.borderSubtle, lineWidth: 1)
                        )
                )
                .onChange(of: pairingCode) { _, value in
                    if !value.hasPrefix("https://") {
                        let upper = value.uppercased()
                        if upper != value { pairingCode = upper }
                        if !scannedInvitation.isEmpty && !scannedInvitation.contains("code=\(upper)") {
                            scannedInvitation = ""
                        }
                    }
                }

            if !pairingCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    startPairing(scannedInvitation.isEmpty ? pairingCode : scannedInvitation)
                } label: {
                    Text("Pair with desktop")
                        .frame(maxWidth: .infinity, minHeight: GenieTokens.Layout.minTouchTarget)
                }
                .genieGlassButton(prominent: true, tint: GenieTokens.Colors.bluePrimary)
                .disabled(pairingCode.count < 8)
            }

            if !pairingMessage.isEmpty {
                Text(pairingMessage)
                    .font(.footnote)
                    .foregroundStyle(GenieTokens.Colors.statusError)
                    .multilineTextAlignment(.center)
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

    private func cancelPairing() {
        pairingAttemptId = UUID()
        pairingTask?.cancel()
        pairingTask = nil
        pairingBusy = false
        verificationNumber = ""
        pairingMessage = ""
    }

    private func startPairing(_ input: String) {
        guard !pairingBusy else { return }
        let attempt = UUID()
        pairingAttemptId = attempt
        pairingBusy = true
        verificationNumber = ""
        pairingMessage = ""
        pairingTask?.cancel()
        pairingTask = Task {
            do {
                let desktop = try await RemotePairingClient.pair(code: input) { number in
                    Task { @MainActor in
                        guard pairingAttemptId == attempt else { return }
                        verificationNumber = number
                    }
                }
                await MainActor.run {
                    guard pairingAttemptId == attempt else { return }
                    networkService.saveDesktop(desktop)
                    pairingCode = ""
                    scannedInvitation = ""
                    verificationNumber = ""
                    pairingMessage = ""
                    pairingBusy = false
                    pairingTask = nil
                }
            } catch {
                await MainActor.run {
                    guard pairingAttemptId == attempt, !Task.isCancelled else { return }
                    pairingMessage = error.localizedDescription
                    verificationNumber = ""
                    pairingBusy = false
                    pairingTask = nil
                }
            }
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

@MainActor struct QRScannerModal: View {
    @Environment(\.openURL) private var openURL
    @Binding var isPresented: Bool
    let onScan: @MainActor (String) -> Void
    @State private var cameraError = ""
    @State private var permissionDenied = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            PairingCameraPreview(
                onScan: { value in
                    onScan(value)
                    isPresented = false
                },
                onError: { message, denied in
                    cameraError = message
                    permissionDenied = denied
                }
            )
            .ignoresSafeArea()

            if cameraError.isEmpty {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.75),
                                GenieTokens.Colors.blueLight.opacity(0.65),
                                Color.white.opacity(0.75)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 2
                    )
                    .frame(width: 248, height: 248)
                    .shadow(color: GenieTokens.Colors.blueLight.opacity(0.35), radius: 16)
                    .allowsHitTesting(false)
            }

            VStack(spacing: 16) {
                HStack {
                    Text("Scan Desktop QR")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button {
                        isPresented = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                    }
                    .genieGlassButton(prominent: false, circular: true)
                    .frame(minWidth: GenieTokens.Layout.minTouchTarget, minHeight: GenieTokens.Layout.minTouchTarget)
                    .accessibilityLabel("Dismiss scanner")
                    .accessibilityIdentifier("qr-scanner-dismiss-button")
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)

                Spacer()

                if !cameraError.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "camera.fill")
                            .font(.title2)
                            .foregroundStyle(GenieTokens.Colors.statusConnecting)
                        Text(cameraError)
                            .font(.subheadline)
                            .foregroundStyle(GenieTokens.Colors.textPrimary)
                            .multilineTextAlignment(.center)

                        HStack(spacing: 10) {
                            if permissionDenied, let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                                Button("Open Settings") {
                                    openURL(settingsURL)
                                }
                                .genieGlassButton(prominent: false)
                            }

                            Button("Enter Code Manually") {
                                isPresented = false
                            }
                            .genieGlassButton(prominent: true, tint: GenieTokens.Colors.bluePrimary)
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: 340)
                    .genieGlassSurface(in: RoundedRectangle(cornerRadius: GenieTokens.Radius.lg, style: .continuous), interactive: true)
                    .padding(.horizontal, 24)
                } else {
                    Text("Point camera at the QR code on your Genie3D desktop screen")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .genieGlassSurface(in: Capsule(), interactive: false)
                        .padding(.horizontal, 24)
                }

                Spacer().frame(height: 28)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("qr-scanner-modal")
    }
}

private final class CameraPreviewHostView: UIView {
    override class var layerClass: AnyClass {
        AVCaptureVideoPreviewLayer.self
    }

    var previewLayer: AVCaptureVideoPreviewLayer {
        // Guaranteed by `layerClass` override.
        layer as! AVCaptureVideoPreviewLayer
    }
}

private final class QRScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.genie3d.companion.qrscanner", qos: .userInitiated)
    private var isConfigured = false
    private var isDisappearing = false
    private var didEmitScan = false
    private var runtimeErrorObserver: NSObjectProtocol?

    var onScan: (@MainActor (String) -> Void)?
    var onError: (@MainActor (String, Bool) -> Void)?

    override func loadView() {
        let previewHost = CameraPreviewHostView()
        previewHost.backgroundColor = .black
        previewHost.previewLayer.videoGravity = .resizeAspectFill
        previewHost.previewLayer.session = session
        view = previewHost
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        runtimeErrorObserver = NotificationCenter.default.addObserver(
            forName: .AVCaptureSessionRuntimeError,
            object: session,
            queue: .main
        ) { [weak self] notification in
            let err = notification.userInfo?[AVCaptureSessionErrorKey] as? NSError
            let message = err?.localizedDescription ?? "Camera unavailable. Enter the pairing code manually."
            Task { @MainActor [weak self] in
                self?.onError?(message, false)
            }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        sessionQueue.async { [weak self] in
            self?.isDisappearing = false
        }

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            sessionQueue.async { [weak self] in
                self?.configureAndStartOnSessionQueue()
            }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self else { return }
                if granted {
                    self.sessionQueue.async {
                        self.configureAndStartOnSessionQueue()
                    }
                } else {
                    Task { @MainActor [weak self] in
                        self?.onError?(
                            "Camera permission is required to scan the QR code. You can enable it in Settings or enter the code manually.",
                            true
                        )
                    }
                }
            }
        case .denied, .restricted:
            Task { @MainActor [weak self] in
                self?.onError?(
                    "Camera access is disabled. Enable Camera in iOS Settings or enter the pairing code manually.",
                    true
                )
            }
        @unknown default:
            Task { @MainActor [weak self] in
                self?.onError?("Camera unavailable. Enter the pairing code manually.", false)
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.isDisappearing = true
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    deinit {
        if let observer = runtimeErrorObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        let session = self.session
        sessionQueue.async {
            if session.isRunning {
                session.stopRunning()
            }
        }
    }

    private func configureAndStartOnSessionQueue() {
        guard !isDisappearing, !didEmitScan else { return }

        if !isConfigured {
            var needsCommit = true
            session.beginConfiguration()
            defer {
                if needsCommit {
                    session.commitConfiguration()
                }
            }

            do {
                let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                    ?? AVCaptureDevice.default(for: .video)
                guard let camera else {
                    Task { @MainActor [weak self] in
                        self?.onError?("Camera unavailable on this device. Enter the pairing code manually.", false)
                    }
                    return
                }

                let input = try AVCaptureDeviceInput(device: camera)
                guard session.canAddInput(input) else {
                    Task { @MainActor [weak self] in
                        self?.onError?("Camera input unavailable. Enter the pairing code manually.", false)
                    }
                    return
                }
                session.addInput(input)

                let output = AVCaptureMetadataOutput()
                guard session.canAddOutput(output) else {
                    Task { @MainActor [weak self] in
                        self?.onError?("QR metadata output unavailable. Enter the pairing code manually.", false)
                    }
                    return
                }
                session.addOutput(output)
                output.setMetadataObjectsDelegate(self, queue: sessionQueue)

                guard output.availableMetadataObjectTypes.contains(.qr) else {
                    Task { @MainActor [weak self] in
                        self?.onError?("QR scanning is unavailable on this camera. Enter the pairing code manually.", false)
                    }
                    return
                }
                output.metadataObjectTypes = [.qr]

                session.commitConfiguration()
                needsCommit = false
                isConfigured = true
            } catch {
                Task { @MainActor [weak self] in
                    self?.onError?("Camera unavailable. Enter the pairing code manually.", false)
                }
                return
            }
        }

        if !isDisappearing && !didEmitScan && !session.isRunning {
            session.startRunning()
        }
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard !didEmitScan,
              let code = metadataObjects.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first,
              !code.isEmpty else {
            return
        }
        didEmitScan = true
        if session.isRunning {
            session.stopRunning()
        }
        Task { @MainActor [weak self] in
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            self?.onScan?(code)
        }
    }
}

private struct PairingCameraPreview: UIViewControllerRepresentable {
    let onScan: @MainActor (String) -> Void
    let onError: @MainActor (String, Bool) -> Void

    func makeUIViewController(context: Context) -> QRScannerViewController {
        let controller = QRScannerViewController()
        controller.onScan = onScan
        controller.onError = onError
        return controller
    }

    func updateUIViewController(_ uiViewController: QRScannerViewController, context: Context) {
        uiViewController.onScan = onScan
        uiViewController.onError = onError
    }
}
