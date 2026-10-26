import SwiftUI
import PhotosUI

public struct TransfersView: View {
    @ObservedObject var networkService = NetworkService.shared
    @ObservedObject private var workspaceModel = DesktopWorkspaceModel.shared
    @Binding var selectedTab: Int
    
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var importError = ""
    public init(selectedTab: Binding<Int>) { _selectedTab = selectedTab }
    
    public var body: some View {
        NavigationStack {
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
                        Section("Workspace") { Text("Review staged inputs and start generation from Workspace. Received photos are not automatically selected.").font(.footnote) }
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
                                
                                if networkService.currentDesktop?.remote == true && [.pending, .uploading, .paused, .failed].contains(item.status) {
                                    HStack {
                                        if item.status != .failed { Button(item.status == .paused ? "Resume" : "Pause") { Task { await networkService.controlTransfer(item.id, item.status == .paused ? "resume" : "pause") } }.buttonStyle(.borderless) }
                                        Button("Cancel", role: .destructive) { Task { await networkService.controlTransfer(item.id, "cancel") } }.buttonStyle(.borderless)
                                    }
                                }
                                Spacer()
                                
                                if item.status == .uploading || item.status == .importing {
                                    VStack { ProgressView(); Text("\(Int(item.progress * 100))%").font(.caption2) }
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
            .navigationTitle("Activity")
            .safeAreaInset(edge: .top) {
                if let job = workspaceModel.workspace?.job {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(workspaceModel.workspace?.project ?? "Current project").font(.headline)
                        Text(job.stage ?? job.state).font(.subheadline)
                        if let error = job.error { Text(error).foregroundStyle(.red) }
                        if let progress = job.progress { ProgressView(value: progress) }
                        if !networkService.connectionState.isConnected { Text("Connection lost. Desktop work may still be running.").font(.caption) }
                        Button("Open workspace") { selectedTab = 0 }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding().background(.background)
                }
            }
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
                            guard let data = try await photo.loadTransferable(type: Data.self) else { importError = "Photo unavailable."; continue }
                            guard networkService.uploadQueue.count < 20 else { importError = "The queue supports up to 20 photos."; break }
                            let prepared = try CompanionPhotoImport.prepare(data)
                            networkService.enqueuePhoto(fileURL: prepared.url, filename: prepared.name, metadata: nil)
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
                    if networkService.currentDesktop?.remote == true { Button("Cancel all") { Task { await networkService.cancelAllTransfers() } } }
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
        case .uploading, .importing: return .blue
        case .paused: return .orange
        case .cancelled: return .gray
        case .pending: return .orange
        case .failed: return .red
        }
    }
}
