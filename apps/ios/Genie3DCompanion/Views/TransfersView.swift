import SwiftUI

public struct TransfersView: View {
    @ObservedObject var networkService = NetworkService.shared
    
    public init() {}
    
    public var body: some View {
        NavigationView {
            ZStack {
                Color(red: 11/255, green: 16/255, blue: 32/255)
                    .edgesIgnoringSafeArea(.all)
                
                if networkService.uploadQueue.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "tray")
                            .font(.system(size: 48))
                            .foregroundColor(.gray)
                        Text("No Transfers in Queue")
                            .font(.headline)
                            .foregroundColor(.white)
                        Text("Photos taken during scans are queued here and automatically transferred to your desktop.")
                            .font(.footnote)
                            .multilineTextAlignment(.center)
                            .foregroundColor(.gray)
                            .padding(.horizontal, 32)
                    }
                } else {
                    List {
                        ForEach(networkService.uploadQueue) { item in
                            HStack(spacing: 12) {
                                Image(systemName: "photo")
                                    .font(.system(size: 24))
                                    .foregroundColor(.blue)
                                
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.filename)
                                        .font(.subheadline)
                                        .foregroundColor(.white)
                                    Text(item.status.rawValue)
                                        .font(.caption2)
                                        .foregroundColor(statusColor(for: item.status))
                                }
                                
                                Spacer()
                                
                                if item.status == .uploading {
                                    ProgressView()
                                        .progressViewStyle(CircularProgressViewStyle(tint: .blue))
                                } else if item.status == .uploadedAndVerified {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(.green)
                                } else if item.status == .failed {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundColor(.red)
                                }
                            }
                            .listRowBackground(Color(red: 17/255, green: 24/255, blue: 46/255))
                        }
                    }
                    .listStyle(PlainListStyle())
                }
            }
            .navigationTitle("Transfers")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Retry Failed") {
                        for i in 0..<networkService.uploadQueue.count {
                            if networkService.uploadQueue[i].status == .failed {
                                networkService.uploadQueue[i].status = .pending
                            }
                        }
                        networkService.processNextQueueItem()
                    }
                    .disabled(!networkService.uploadQueue.contains { $0.status == .failed })
                }
            }
        }
    }
    
    private func statusColor(for status: TransferItemStatus) -> Color {
        switch status {
        case .uploadedAndVerified: return .green
        case .uploading: return .blue
        case .pending: return .orange
        case .failed: return .red
        }
    }
}
