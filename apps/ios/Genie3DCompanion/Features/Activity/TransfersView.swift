import SwiftUI
import PhotosUI

public struct TransfersView: View {
    @ObservedObject var networkService = NetworkService.shared
    @ObservedObject private var workspaceModel = DesktopWorkspaceModel.shared
    @Binding var selectedTab: Int

    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var importError = ""

    public init(selectedTab: Binding<Int>) {
        _selectedTab = selectedTab
    }

    private var displayedQueue: [TransferQueueItem] {
        networkService.uploadQueue
    }

    private var hasPausableOrResumableItems: Bool {
        displayedQueue.contains {
            [.pending, .waitingForConnection, .uploading, .paused].contains($0.status)
        }
    }

    private var hasActivePausedState: Bool {
        networkService.isQueuePaused || (
            !displayedQueue.isEmpty
            && displayedQueue.contains { $0.status == .paused }
            && !displayedQueue.contains { [.pending, .waitingForConnection, .uploading].contains($0.status) }
        )
    }

    private var queueSummaryText: String {
        let total = displayedQueue.count
        let pausedCount = displayedQueue.filter { $0.status == .paused }.count
        let uploadedCount = displayedQueue.filter { $0.status == .uploadedAndVerified }.count
        if hasActivePausedState {
            return "\(pausedCount) paused · \(total) total"
        }
        if uploadedCount > 0 {
            return "\(uploadedCount)/\(total) uploaded"
        }
        return "\(total) \(total == 1 ? "item" : "items") in queue"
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
                        Text("Photos sent from Capture or picked from library are queued here for transfer to your desktop.")
                            .font(.footnote)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(GenieTokens.Colors.textMuted)
                            .padding(.horizontal, 32)
                    }
                } else {
                    List {
                        Section {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text(queueSummaryText)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(GenieTokens.Colors.textPrimary)
                                    Spacer()
                                }

                                HStack(spacing: 10) {
                                    if hasPausableOrResumableItems {
                                        Button {
                                            Task {
                                                if hasActivePausedState {
                                                    await networkService.resumeQueue()
                                                } else {
                                                    await networkService.pauseQueue()
                                                }
                                            }
                                        } label: {
                                            Label(
                                                hasActivePausedState ? "Resume" : "Pause",
                                                systemImage: hasActivePausedState ? "play.fill" : "pause.fill"
                                            )
                                            .font(.caption.weight(.semibold))
                                            .frame(maxWidth: .infinity, minHeight: 36)
                                        }
                                        .buttonStyle(.bordered)
                                        .tint(hasActivePausedState ? GenieTokens.Colors.statusOnline : GenieTokens.Colors.statusConnecting)
                                        .accessibilityIdentifier("transfers-pause-resume-button")
                                    }

                                    Button(role: .destructive) {
                                        Task { await networkService.clearQueue() }
                                    } label: {
                                        Label("Clear Queue", systemImage: "trash")
                                            .font(.caption.weight(.semibold))
                                            .frame(maxWidth: .infinity, minHeight: 36)
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(GenieTokens.Colors.statusError)
                                    .accessibilityIdentifier("transfers-clear-queue-button")
                                }
                            }
                            .padding(.vertical, 2)
                        } header: {
                            Text("Queue Controls")
                                .foregroundStyle(GenieTokens.Colors.textMuted)
                        }
                        .listRowBackground(GenieTokens.Colors.bgPanel)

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
                                Image(systemName: iconName(for: item.status))
                                    .font(.system(size: 22))
                                    .foregroundStyle(statusColor(for: item.status))

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.filename)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(GenieTokens.Colors.textPrimary)
                                    if item.saveToLibrary {
                                        Text(item.status == .uploadedAndVerified ? "Saved to Library" : "Media Library")
                                            .font(.caption)
                                            .foregroundStyle(GenieTokens.Colors.textSecondary)
                                    }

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

                                if [.pending, .waitingForConnection, .uploading, .paused].contains(item.status) {
                                    HStack(spacing: 4) {
                                        Button {
                                            Task {
                                                await networkService.controlTransfer(item.id, item.status == .paused ? "resume" : "pause")
                                            }
                                        } label: {
                                            Image(systemName: item.status == .paused ? "play.circle.fill" : "pause.circle.fill")
                                                .font(.system(size: 20))
                                                .foregroundStyle(item.status == .paused ? GenieTokens.Colors.statusOnline : GenieTokens.Colors.statusConnecting)
                                        }
                                        .buttonStyle(.borderless)
                                        .minTouchTarget()
                                        .accessibilityLabel(item.status == .paused ? "Resume \(item.filename)" : "Pause \(item.filename)")

                                        Button(role: .destructive) {
                                            Task { await networkService.removeTransfer(item.id) }
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.system(size: 20))
                                                .foregroundStyle(GenieTokens.Colors.statusError)
                                        }
                                        .buttonStyle(.borderless)
                                        .minTouchTarget()
                                        .accessibilityLabel("Remove \(item.filename)")
                                    }
                                } else if item.status == .failed || item.status == .cancelled {
                                    HStack(spacing: 4) {
                                        Button("Retry") {
                                            networkService.retryTransfer(item.id)
                                        }
                                        .buttonStyle(.borderless)
                                        .font(.caption.weight(.semibold))

                                        Button(role: .destructive) {
                                            Task { await networkService.removeTransfer(item.id) }
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.system(size: 20))
                                                .foregroundStyle(GenieTokens.Colors.statusError)
                                        }
                                        .buttonStyle(.borderless)
                                        .minTouchTarget()
                                        .accessibilityLabel("Remove \(item.filename)")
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
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button("Remove", role: .destructive) {
                                    Task { await networkService.removeTransfer(item.id) }
                                }
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("Activity")
            .navigationBarTitleDisplayMode(.inline)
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
                    Button("Clear", role: .destructive) {
                        Task { await networkService.clearQueue() }
                    }
                    .disabled(networkService.uploadQueue.isEmpty)
                    .accessibilityIdentifier("toolbar-clear-queue-button")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Retry Failed") {
                        networkService.retryFailedTransfers()
                    }
                    .disabled(!networkService.uploadQueue.contains { $0.status == .failed })
                }
            }
        }
    }

    private func iconName(for status: TransferItemStatus) -> String {
        switch status {
        case .waitingForConnection: return "wifi.exclamationmark"
        case .paused: return "pause.circle"
        case .cancelled: return "xmark.circle"
        default: return "photo"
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
