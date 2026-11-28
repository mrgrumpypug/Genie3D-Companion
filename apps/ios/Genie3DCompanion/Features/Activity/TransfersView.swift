import SwiftUI
import PhotosUI

public struct TransfersView: View {
    @ObservedObject var networkService = NetworkService.shared
    @ObservedObject private var workspaceModel = DesktopWorkspaceModel.shared
    @Binding var selectedTab: Int

    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var importError = ""
    #if DEBUG
    @State private var uiFixtureItems: [TransferQueueItem] = []
    #endif

    public init(selectedTab: Binding<Int>) {
        _selectedTab = selectedTab
    }

    private var displayedQueue: [TransferQueueItem] {
        #if DEBUG
        if !uiFixtureItems.isEmpty { return uiFixtureItems }
        #endif
        return networkService.uploadQueue
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                GenieTokens.Colors.bgBase.ignoresSafeArea()

                if displayedQueue.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "tray")
                            .font(.system(size: 48))
                            .foregroundStyle(GenieTokens.Colors.textMuted)
                        Text("No Transfers in Queue")
                            .font(.headline)
                            .foregroundStyle(GenieTokens.Colors.textPrimary)
                        Text("Photos taken during scans or picked from library are queued here and automatically transferred to your desktop.")
                            .font(.footnote)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(GenieTokens.Colors.textMuted)
                            .padding(.horizontal, 32)
                    }
                } else {
                    List {
                        Section {
                            Text("Review staged inputs and start generation from Workspace. Received photos are not automatically selected.")
                                .font(.footnote)
                                .foregroundStyle(GenieTokens.Colors.textSecondary)
                        } header: {
                            Text("Workspace")
                                .foregroundStyle(GenieTokens.Colors.textMuted)
                        }
                        .listRowBackground(GenieTokens.Colors.bgPanel)

                        ForEach(displayedQueue) { item in
                            HStack(spacing: 12) {
                                Image(systemName: item.status == .waitingForConnection ? "wifi.exclamationmark" : "photo")
                                    .font(.system(size: 22))
                                    .foregroundStyle(statusColor(for: item.status))

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.filename)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(GenieTokens.Colors.textPrimary)

                                    if let error = item.errorMessage {
                                        Text(error)
                                            .font(.caption)
                                            .foregroundStyle(GenieTokens.Colors.statusError)
                                    }

                                    Text(item.status == .waitingForConnection
                                        ? "Queued · Waiting for connection"
                                        : item.status.displayLabel)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(statusColor(for: item.status))

                                    if let meta = item.uploadMetadata {
                                        Text(savingsSummary(meta))
                                            .font(.caption2)
                                            .foregroundStyle(GenieTokens.Colors.textMuted)
                                    }
                                }

                                Spacer()

                                if networkService.currentDesktop?.remote == true
                                    && [.pending, .waitingForConnection, .uploading, .paused, .failed].contains(item.status) {
                                    HStack(spacing: 6) {
                                        if item.status != .failed && item.status != .waitingForConnection {
                                            Button(item.status == .paused ? "Resume" : "Pause") {
                                                Task {
                                                    await networkService.controlTransfer(item.id, item.status == .paused ? "resume" : "pause")
                                                }
                                            }
                                            .buttonStyle(.borderless)
                                        }
                                        Button("Cancel", role: .destructive) {
                                            Task { await networkService.controlTransfer(item.id, "cancel") }
                                        }
                                        .buttonStyle(.borderless)
                                    }
                                }

                                if item.status == .uploading || item.status == .importing {
                                    VStack {
                                        ProgressView()
                                            .tint(GenieTokens.Colors.blueLight)
                                        Text("\(Int(item.progress * 100))%")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(GenieTokens.Colors.textSecondary)
                                    }
                                } else if item.status == .uploadedAndVerified {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(GenieTokens.Colors.statusOnline)
                                } else if item.status == .failed {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(GenieTokens.Colors.statusError)
                                }
                            }
                            .padding(.vertical, 4)
                            .listRowBackground(GenieTokens.Colors.bgPanel)
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("Activity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(GenieTokens.Colors.bgPanel, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            #if DEBUG
            .onAppear {
                if ProcessInfo.processInfo.arguments.contains("-transfers-fixture") {
                    uiFixtureItems = [
                        TransferQueueItem(
                            id: "fixture-waiting",
                            localFileURL: URL(fileURLWithPath: "/tmp/fixture.jpg"),
                            filename: "orbit-frame-01.jpg",
                            checksumSha256: String(repeating: "b", count: 64),
                            status: .waitingForConnection,
                            progress: 0,
                            uploadMetadata: UploadImageMetadata(
                                uploadMode: .compressed,
                                originalWidth: 4032,
                                originalHeight: 3024,
                                originalBytes: 4_200_000,
                                encodedWidth: 1600,
                                encodedHeight: 1200,
                                encodedBytes: 245_000,
                                exifBaked: true
                            )
                        )
                    ]
                }
            }
            #endif
            .safeAreaInset(edge: .top) {
                if let job = workspaceModel.workspace?.job {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(workspaceModel.workspace?.project ?? "Current project")
                            .font(.headline)
                            .foregroundStyle(GenieTokens.Colors.textPrimary)
                        Text(job.stage ?? job.state)
                            .font(.subheadline)
                            .foregroundStyle(GenieTokens.Colors.textSecondary)
                        if let error = job.error {
                            Text(error)
                                .foregroundStyle(GenieTokens.Colors.statusError)
                        }
                        if let progress = job.progress {
                            ProgressView(value: progress)
                                .tint(GenieTokens.Colors.bluePrimary)
                        }
                        if !networkService.connectionState.isConnected {
                            Text("Connection lost. Desktop work may still be running.")
                                .font(.caption)
                                .foregroundStyle(GenieTokens.Colors.statusConnecting)
                        }
                        Button("Open workspace") { selectedTab = 0 }
                            .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .obsidianPanel(cornerRadius: 0)
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if !importError.isEmpty {
                        Text(importError)
                            .font(.footnote)
                            .foregroundStyle(GenieTokens.Colors.statusError)
                    }
                    PhotosPicker(selection: $selectedPhotos, maxSelectionCount: 20, matching: .images) {
                        Label("Choose Photos", systemImage: "photo.on.rectangle.angled")
                            .frame(maxWidth: .infinity, minHeight: GenieTokens.Layout.minTouchTarget)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(GenieTokens.Colors.bluePrimary)
                }
                .padding()
                .frame(maxWidth: .infinity)
                .background(GenieTokens.Colors.bgPanel)
            }
            .onChange(of: selectedPhotos) { _, photos in
                guard !photos.isEmpty else { return }
                Task { @MainActor in
                    importError = ""
                    for photo in photos {
                        do {
                            guard let data = try await photo.loadTransferable(type: Data.self) else {
                                importError = "Photo unavailable."
                                continue
                            }
                            guard networkService.uploadQueue.count < 20 else {
                                importError = "The queue supports up to 20 photos."
                                break
                            }
                            let prepared = try CompanionPhotoImport.prepare(data)
                            networkService.enqueuePhoto(
                                fileURL: prepared.url,
                                filename: prepared.name,
                                metadata: nil,
                                uploadMetadata: prepared.uploadMetadata
                            )
                            await Task.yield()
                        } catch {
                            importError = error.localizedDescription
                        }
                    }
                    selectedPhotos = []
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("New Batch") { networkService.beginNewBatch() }
                        .disabled(
                            networkService.generationRunning
                                || networkService.uploadQueue.contains { $0.status == .uploading }
                                || networkService.uploadQueue.isEmpty
                        )
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack {
                        if networkService.currentDesktop?.remote == true {
                            Button("Cancel all") {
                                Task { await networkService.cancelAllTransfers() }
                            }
                        }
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
    }

    private func savingsSummary(_ meta: UploadImageMetadata) -> String {
        let orig = ByteCountFormatter.string(fromByteCount: Int64(meta.originalBytes), countStyle: .file)
        let enc = ByteCountFormatter.string(fromByteCount: Int64(meta.encodedBytes), countStyle: .file)
        if meta.bytesSavedPercent > 0 {
            return "\(meta.encodedWidth)×\(meta.encodedHeight) · \(orig) → \(enc) (-\(meta.bytesSavedPercent)%)"
        }
        return "\(meta.encodedWidth)×\(meta.encodedHeight) · \(enc) · \(meta.uploadMode.displayName)"
    }

    private func statusColor(for status: TransferItemStatus) -> Color {
        switch status {
        case .uploadedAndVerified: return GenieTokens.Colors.statusOnline
        case .uploading, .importing: return GenieTokens.Colors.blueLight
        case .waitingForConnection, .paused, .pending: return GenieTokens.Colors.statusConnecting
        case .cancelled: return GenieTokens.Colors.textMuted
        case .failed: return GenieTokens.Colors.statusError
        }
    }
}
