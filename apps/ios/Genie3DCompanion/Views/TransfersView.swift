import SwiftUI
import PhotosUI

public struct TransfersView: View {
    @ObservedObject var networkService = NetworkService.shared
    
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var importError = ""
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
                        if networkService.currentDesktop?.remote == true {
                            Section("Desktop Generation") {
                                Button("Generate 3D Model on Desktop") { networkService.startRemoteGeneration() }
                                    .disabled(networkService.generationRunning || !networkService.connectionState.isConnected || !networkService.uploadQueue.contains { $0.status == .uploadedAndVerified })
                                if !networkService.generationMessage.isEmpty { Text(networkService.generationMessage).font(.footnote) }
                                if networkService.generationRunning { ProgressView(value: networkService.generationProgress) }
                            }.listRowBackground(Color(red: 17/255, green: 24/255, blue: 46/255))
                        }
                        ForEach(networkService.uploadQueue) { item in
                            HStack(spacing: 12) {
                                Image(systemName: "photo")
                                    .font(.system(size: 24))
                                    .foregroundColor(.blue)
                                
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.filename)
                                        .font(.subheadline)
                                        .foregroundColor(.white)
                                    if let error = item.errorMessage { Text(error).font(.caption).foregroundColor(.red) }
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
            .safeAreaInset(edge: .bottom) {
                VStack {
                    if !importError.isEmpty { Text(importError).font(.footnote).foregroundColor(.red) }
                    PhotosPicker(selection: $selectedPhotos, maxSelectionCount: 20, matching: .images) {
                        Label("Choose Photos", systemImage: "photo.on.rectangle.angled")
                    }.buttonStyle(.borderedProminent)
                }.padding().frame(maxWidth: .infinity).background(Color(red: 11/255, green: 16/255, blue: 32/255))
            }
            .onChange(of: selectedPhotos) { _, photos in
                guard !photos.isEmpty else { return }
                Task { @MainActor in
                    importError = ""
                    for photo in photos {
                        do {
                            guard let data = try await photo.loadTransferable(type: Data.self), data.count <= 32 * 1024 * 1024,
                                  let image = UIImage(data: data), let jpeg = image.jpegData(compressionQuality: 0.95), jpeg.count <= 32 * 1024 * 1024 else {
                                importError = "Could not import a photo. Choose images up to 32 MiB."; continue
                            }
                            guard networkService.uploadQueue.count < 20 else { importError = "The queue supports up to 20 photos."; break }
                            let name = "gallery-\(UUID().uuidString).jpg"
                            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
                            try jpeg.write(to: url, options: .atomic)
                            networkService.enqueuePhoto(fileURL: url, filename: name, metadata: nil)
                            await Task.yield()
                        } catch { importError = error.localizedDescription }
                    }
                    selectedPhotos = []
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("New Batch") { networkService.beginNewBatch() }
                        .disabled(networkService.generationRunning || networkService.uploadQueue.contains { $0.status == .uploading } || networkService.uploadQueue.isEmpty)
                }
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
