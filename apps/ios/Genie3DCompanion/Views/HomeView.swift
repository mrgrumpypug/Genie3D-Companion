import SwiftUI

public struct HomeView: View {
    @ObservedObject var networkService = NetworkService.shared
    @Binding var selectedTab: Int
    
    public init(selectedTab: Binding<Int>) {
        self._selectedTab = selectedTab
    }
    
    public var body: some View {
        NavigationView {
            ZStack {
                Color(red: 11/255, green: 16/255, blue: 32/255)
                    .edgesIgnoringSafeArea(.all)
                
                ScrollView {
                    VStack(spacing: 20) {
                        // Desktop connection status card
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("DESKTOP CONNECTION")
                                    .font(.caption)
                                    .fontWeight(.bold)
                                    .foregroundColor(.gray)
                                Spacer()
                                Circle()
                                    .fill(statusColor)
                                    .frame(width: 10, height: 10)
                                Text(networkService.connectionState.rawValue)
                                    .font(.caption)
                                    .foregroundColor(.white)
                            }
                            
                            if let desktop = networkService.currentDesktop {
                                Text(desktop.name)
                                    .font(.title3)
                                    .fontWeight(.semibold)
                                    .foregroundColor(.white)
                                Text(desktop.endpoint)
                                    .font(.footnote)
                                    .foregroundColor(.gray)
                            } else {
                                Text("No Desktop Paired")
                                    .font(.title3)
                                    .fontWeight(.semibold)
                                    .foregroundColor(.white)
                                Text("Scan the QR code displayed in Genie3D desktop to link your phone.")
                                    .font(.footnote)
                                    .foregroundColor(.gray)
                                
                                Button(action: { selectedTab = 4 }) {
                                    Text("Pair with Desktop")
                                        .font(.subheadline)
                                        .fontWeight(.semibold)
                                        .foregroundColor(.white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(LinearGradient(colors: [.blue, .purple], startPoint: .leading, endPoint: .trailing))
                                        .cornerRadius(8)
                                }
                                .padding(.top, 4)
                            }
                        }
                        .padding(16)
                        .background(Color(red: 17/255, green: 24/255, blue: 46/255))
                        .cornerRadius(12)
                        
                        // Primary Scan CTA Card
                        VStack(spacing: 16) {
                            Image(systemName: "camera.viewfinder")
                                .font(.system(size: 48))
                                .foregroundColor(.blue)
                            
                            VStack(spacing: 4) {
                                Text("Genie Scan 2.0")
                                    .font(.title2)
                                    .fontWeight(.bold)
                                    .foregroundColor(.white)
                                Text("Automatic orbit photography with ARKit visual-inertial tracking")
                                    .font(.footnote)
                                    .multilineTextAlignment(.center)
                                    .foregroundColor(.gray)
                            }
                            
                            Button(action: { selectedTab = 1 }) {
                                HStack {
                                    Image(systemName: "play.fill")
                                    Text("Start Orbit Scan")
                                }
                                .font(.headline)
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(LinearGradient(colors: [.blue, .purple], startPoint: .leading, endPoint: .trailing))
                                .cornerRadius(10)
                            }
                        }
                        .padding(24)
                        .background(Color(red: 17/255, green: 24/255, blue: 46/255))
                        .cornerRadius(16)
                        
                        // Transfer Summary Card
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("TRANSFER QUEUE")
                                    .font(.caption)
                                    .fontWeight(.bold)
                                    .foregroundColor(.gray)
                                Text("\(networkService.uploadQueue.filter { $0.status == .pending || $0.status == .uploading }.count) pending")
                                    .font(.headline)
                                    .foregroundColor(.white)
                            }
                            Spacer()
                            Button(action: { selectedTab = 3 }) {
                                Text("View Queue")
                                    .font(.footnote)
                                    .fontWeight(.semibold)
                                    .foregroundColor(.blue)
                            }
                        }
                        .padding(16)
                        .background(Color(red: 17/255, green: 24/255, blue: 46/255))
                        .cornerRadius(12)
                    }
                    .padding()
                }
            }
            .navigationTitle("Genie3D")
        }
    }
    
    private var statusColor: Color {
        switch networkService.connectionState {
        case .connectedLocal, .connectedRemote:
            return .green
        case .connecting, .authenticating, .reconnecting:
            return .yellow
        case .connectionFailed:
            return .red
        default:
            return .gray
        }
    }
}
