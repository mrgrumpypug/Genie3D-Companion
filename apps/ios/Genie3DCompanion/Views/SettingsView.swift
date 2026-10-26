import SwiftUI
import AVFoundation

public struct SettingsView: View {
    @ObservedObject var networkService = NetworkService.shared
    @State private var showScanner: Bool = false
    @State private var manualEndpoint: String = ""
    @State private var manualToken: String = ""
    @State private var showManualPairing: Bool = false
    @State private var pairingCode = ""
    @State private var scannedInvitation = ""
    @State private var pairingMessage = ""
    @State private var pairingBusy = false
    
    public init() {}
    
    public var body: some View {
        NavigationView {
            ZStack {
                Color(red: 11/255, green: 16/255, blue: 32/255)
                    .edgesIgnoringSafeArea(.all)
                
                Form {
                    Section(header: Text("Device Pairing").foregroundColor(.gray)) {
                        if let desktop = networkService.currentDesktop {
                            HStack {
                                Text("Desktop")
                                Spacer()
                                Text(desktop.name).foregroundColor(.gray)
                            }
                            HStack {
                                Text("Endpoint")
                                Spacer()
                                Text(desktop.endpoint).foregroundColor(.gray)
                            }
                            HStack {
                                Text("Status")
                                Spacer()
                                Text(networkService.connectionState.rawValue)
                                    .foregroundColor(.blue)
                            }
                            Button("Unpair Device", role: .destructive) {
                                networkService.forgetDesktop()
                            }
                        } else {
                            Button(action: { showScanner = true }) {
                                HStack {
                                    Image(systemName: "qrcode.viewfinder")
                                    Text("Scan Pairing QR Code")
                                        .fontWeight(.semibold)
                                }
                            }
                            .disabled(pairingBusy)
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
                            Button(pairingBusy ? "Waiting for desktop approval…" : "Pair with desktop") {
                                startPairing(scannedInvitation.isEmpty ? pairingCode : scannedInvitation)
                            }.disabled(pairingBusy || pairingCode.count < 8)
                            if !pairingMessage.isEmpty { Text(pairingMessage).font(.callout).accessibilityLabel(pairingMessage) }
                            Button(action: { showManualPairing.toggle() }) {
                                HStack {
                                    Image(systemName: "pencil")
                                    Text("Enter Manual Details")
                                }
                            }
                        }
                    }
                    .listRowBackground(Color(red: 17/255, green: 24/255, blue: 46/255))
                    
                    if showManualPairing && networkService.currentDesktop == nil {
                        Section(header: Text("Manual Setup").foregroundColor(.gray)) {
                            TextField("http://192.168.1.50:8000", text: $manualEndpoint)
                                .foregroundColor(.white)
                            TextField("Pairing Token", text: $manualToken)
                                .foregroundColor(.white)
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
                        }
                        .listRowBackground(Color(red: 17/255, green: 24/255, blue: 46/255))
                    }
                    
                    Section(header: Text("Genie Scan Configuration").foregroundColor(.gray)) {
                        HStack {
                            Text("Motion Shutter Threshold")
                            Spacer()
                            Text("15 cm / 12°").foregroundColor(.gray)
                        }
                        HStack {
                            Text("Max Velocity Guard")
                            Spacer()
                            Text("0.4 m/s (Anti-blur)").foregroundColor(.gray)
                        }
                        HStack {
                            Text("Tracking System")
                            Spacer()
                            Text("ARKit 6 WorldTracking").foregroundColor(.gray)
                        }
                    }
                    .listRowBackground(Color(red: 17/255, green: 24/255, blue: 46/255))
                    
                    Section(header: Text("About").foregroundColor(.gray)) {
                        HStack {
                            Text("Version")
                            Spacer()
                            Text("\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"))").foregroundColor(.gray)
                        }
                        HStack {
                            Text("Engine Target")
                            Spacer()
                            Text("Genie3D Windows 11").foregroundColor(.gray)
                        }
                    }
                    .listRowBackground(Color(red: 17/255, green: 24/255, blue: 46/255))
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Settings")
            .sheet(isPresented: $showScanner) {
                QRScannerModal(isPresented: $showScanner) { scannedString in
                    handleScannedCode(scannedString)
                }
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
                await MainActor.run { networkService.saveDesktop(desktop); pairingMessage = "Paired" }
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
        // Can be http://ip:port/#token=... or JSON pairing payload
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
        NavigationView {
            ZStack {
                Color.black.edgesIgnoringSafeArea(.all)
                VStack(spacing: 20) {
                    Text("Point camera at the QR code on your Genie3D desktop screen")
                        .foregroundColor(.white)
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .padding()
                    
                    PairingCameraPreview(onScan: { value in onScan(value); isPresented = false }, onError: { cameraError = $0 })
                        .frame(width: 250, height: 250).clipShape(RoundedRectangle(cornerRadius: 12))
                    if !cameraError.isEmpty { Text(cameraError).foregroundColor(.orange).multilineTextAlignment(.center).padding() }
                    
                    Button("Dismiss") {
                        isPresented = false
                    }
                    .foregroundColor(.white)
                }
            }
            .navigationTitle("Scan Desktop QR")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}


private final class PairingPreviewSurface: UIView {
    var preview: AVCaptureVideoPreviewLayer?
    override func layoutSubviews() { super.layoutSubviews(); preview?.frame = bounds }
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
    static func dismantleUIView(_ view: PairingPreviewSurface, coordinator: Coordinator) { coordinator.stop() }
    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        let session = AVCaptureSession()
        let queue = DispatchQueue(label: "genie.pairing.camera")
        let onScan: (String) -> Void
        let onError: (String) -> Void
        var scanned = false
        var stopped = false
        init(onScan: @escaping (String) -> Void, onError: @escaping (String) -> Void) { self.onScan = onScan; self.onError = onError }
        func start(_ view: PairingPreviewSurface) {
            AVCaptureDevice.requestAccess(for: .video) { granted in
                guard granted else { DispatchQueue.main.async { self.onError("Camera permission is required. You can also enter the pairing code in Settings.") }; return }
                self.queue.async {
                    guard !self.stopped else { return }
                    do {
                        guard let camera = AVCaptureDevice.default(for: .video) else { throw NSError(domain: "GenieCamera", code: 1) }
                        let input = try AVCaptureDeviceInput(device: camera)
                        let output = AVCaptureMetadataOutput()
                        guard self.session.canAddInput(input), self.session.canAddOutput(output) else { throw NSError(domain: "GenieCamera", code: 2) }
                        self.session.addInput(input); self.session.addOutput(output)
                        output.setMetadataObjectsDelegate(self, queue: .main)
                        guard output.availableMetadataObjectTypes.contains(.qr) else { throw NSError(domain: "GenieCamera", code: 3) }
                        output.metadataObjectTypes = [.qr]
                        DispatchQueue.main.async {
                            let preview = AVCaptureVideoPreviewLayer(session: self.session)
                            preview.videoGravity = .resizeAspectFill; view.preview = preview; view.layer.addSublayer(preview); view.setNeedsLayout()
                        }
                        self.session.startRunning()
                    } catch { DispatchQueue.main.async { self.onError("Camera unavailable. Enter the pairing code in Settings.") } }
                }
            }
        }
        func stop() { queue.async { self.stopped = true; self.session.stopRunning() } }
        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
            guard !scanned, let code = metadataObjects.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first else { return }
            scanned = true; stop(); onScan(code)
        }
    }
}
