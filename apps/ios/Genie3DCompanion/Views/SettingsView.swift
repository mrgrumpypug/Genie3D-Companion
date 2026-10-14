import SwiftUI

public struct SettingsView: View {
    @ObservedObject var networkService = NetworkService.shared
    @State private var showScanner: Bool = false
    @State private var manualEndpoint: String = ""
    @State private var manualToken: String = ""
    @State private var showManualPairing: Bool = false
    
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
                                }
                            }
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
                            Text("2.0.0-alpha").foregroundColor(.gray)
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
    
    private func handleScannedCode(_ code: String) {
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
                    
                    Rectangle()
                        .stroke(Color.blue, lineWidth: 3)
                        .frame(width: 250, height: 250)
                    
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
