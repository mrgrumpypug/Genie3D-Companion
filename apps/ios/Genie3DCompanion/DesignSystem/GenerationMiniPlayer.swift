import SwiftUI

@MainActor public struct GenerationMiniPlayer: View {
    @ObservedObject private var workspaceModel = DesktopWorkspaceModel.shared
    @ObservedObject private var networkService = NetworkService.shared
    @Binding var selectedTab: Int
    @State private var expanded = false

    public init(selectedTab: Binding<Int>) {
        _selectedTab = selectedTab
    }

    private var activeQueueItems: [TransferQueueItem] {
        networkService.uploadQueue.filter {
            [.pending, .waitingForConnection, .uploading, .paused, .importing].contains($0.status)
        }
    }

    private var activeJob: WorkspaceJob? {
        workspaceModel.workspace?.job
    }

    private var isQueuePaused: Bool {
        networkService.isQueuePaused || (
            !activeQueueItems.isEmpty
            && activeQueueItems.allSatisfy { $0.status == .paused }
        )
    }

    public var isVisible: Bool {
        activeJob != nil || !activeQueueItems.isEmpty
    }

    private var primaryProgress: Double {
        if let jobProgress = activeJob?.progress {
            return min(1, max(0, jobProgress))
        }
        if let uploading = activeQueueItems.first(where: { $0.status == .uploading || $0.status == .importing }) {
            return uploading.progress
        }
        if networkService.generationRunning {
            return networkService.generationProgress
        }
        return 0
    }

    private var summaryTitle: String {
        if let job = activeJob {
            return job.stage ?? job.state.capitalized
        }
        if let uploading = activeQueueItems.first(where: { $0.status == .uploading || $0.status == .importing }) {
            return "Uploading \(uploading.filename)"
        }
        if isQueuePaused, let paused = activeQueueItems.first(where: { $0.status == .paused }) {
            return "Paused · \(paused.filename)"
        }
        if let waiting = activeQueueItems.first(where: { $0.status == .waitingForConnection }) {
            return "Waiting for connection · \(waiting.filename)"
        }
        if let queued = activeQueueItems.first {
            return "Queued · \(queued.filename)"
        }
        return "Idle"
    }

    private var summaryIconName: String {
        if activeJob != nil { return "sparkles" }
        if isQueuePaused { return "pause.circle.fill" }
        return "arrow.up.doc"
    }

    public var body: some View {
        if isVisible {
            VStack(spacing: 0) {
                if expanded {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            if let job = activeJob {
                                HStack {
                                    Image(systemName: "cube.transparent")
                                        .foregroundStyle(GenieTokens.Colors.blueLight)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(workspaceModel.workspace?.project.isEmpty == false ? workspaceModel.workspace!.project : "Desktop Generation")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(GenieTokens.Colors.textPrimary)
                                        Text(job.stage ?? job.state)
                                            .font(.caption2)
                                            .foregroundStyle(GenieTokens.Colors.textMuted)
                                    }
                                    Spacer()
                                    if let progress = job.progress {
                                        Text("\(Int(progress * 100))%")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(GenieTokens.Colors.blueSoft)
                                    }
                                    Button("Open") {
                                        selectedTab = 0
                                        expanded = false
                                    }
                                    .font(.caption.weight(.semibold))
                                    .buttonStyle(.bordered)
                                }
                                .padding(10)
                                .background(GenieTokens.Colors.bgElevated.opacity(0.65), in: RoundedRectangle(cornerRadius: GenieTokens.Radius.row))
                            }

                            ForEach(activeQueueItems) { item in
                                HStack(spacing: 8) {
                                    Image(systemName: item.status == .waitingForConnection ? "wifi.exclamationmark" : (item.status == .paused ? "pause.circle" : "arrow.up.circle"))
                                        .foregroundStyle(item.status == .waitingForConnection || item.status == .paused ? GenieTokens.Colors.statusConnecting : GenieTokens.Colors.blueLight)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.filename)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(GenieTokens.Colors.textPrimary)
                                            .lineLimit(1)
                                        Text(item.status.displayLabel)
                                            .font(.caption2)
                                            .foregroundStyle(GenieTokens.Colors.textMuted)
                                    }
                                    Spacer()
                                    if item.status != .importing {
                                        Button {
                                            Task {
                                                await networkService.controlTransfer(item.id, item.status == .paused ? "resume" : "pause")
                                            }
                                        } label: {
                                            Image(systemName: item.status == .paused ? "play.fill" : "pause.fill")
                                                .font(.caption)
                                                .foregroundStyle(item.status == .paused ? GenieTokens.Colors.statusOnline : GenieTokens.Colors.statusConnecting)
                                        }
                                        .buttonStyle(.plain)
                                        .minTouchTarget()
                                        .accessibilityLabel(item.status == .paused ? "Resume \(item.filename)" : "Pause \(item.filename)")
                                        .accessibilityIdentifier("mini-player-pause-item-\(item.id)")

                                        Button(role: .destructive) {
                                            Task {
                                                await networkService.removeTransfer(item.id)
                                            }
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.caption)
                                                .foregroundStyle(GenieTokens.Colors.statusError)
                                        }
                                        .buttonStyle(.plain)
                                        .minTouchTarget()
                                        .accessibilityLabel("Remove \(item.filename)")
                                        .accessibilityIdentifier("mini-player-remove-item-\(item.id)")
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(GenieTokens.Colors.bgElevated.opacity(0.55), in: RoundedRectangle(cornerRadius: GenieTokens.Radius.row))
                            }

                            if !activeQueueItems.isEmpty {
                                HStack(spacing: 8) {
                                    Button {
                                        Task {
                                            if isQueuePaused {
                                                await networkService.resumeQueue()
                                            } else {
                                                await networkService.pauseQueue()
                                            }
                                        }
                                    } label: {
                                        Label(isQueuePaused ? "Resume" : "Pause", systemImage: isQueuePaused ? "play.fill" : "pause.fill")
                                            .font(.caption.weight(.semibold))
                                            .frame(maxWidth: .infinity, minHeight: 34)
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(isQueuePaused ? GenieTokens.Colors.statusOnline : GenieTokens.Colors.statusConnecting)
                                    .accessibilityIdentifier("mini-player-pause-all")

                                    Button(role: .destructive) {
                                        Task {
                                            await networkService.clearQueue()
                                            expanded = false
                                        }
                                    } label: {
                                        Label("Clear Queue", systemImage: "trash")
                                            .font(.caption.weight(.semibold))
                                            .frame(maxWidth: .infinity, minHeight: 34)
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(GenieTokens.Colors.statusError)
                                    .accessibilityIdentifier("mini-player-clear-queue")
                                }
                            }

                            Button {
                                selectedTab = 3
                                expanded = false
                            } label: {
                                HStack {
                                    Text("View all activity")
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(GenieTokens.Colors.blueSoft)
                                .padding(.horizontal, 6)
                                .frame(minHeight: 36)
                            }
                        }
                        .padding(10)
                    }
                    .frame(maxHeight: 280)
                    Divider().background(GenieTokens.Colors.borderSubtle)
                }

                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        expanded.toggle()
                    }
                } label: {
                    VStack(spacing: 6) {
                        HStack(spacing: 10) {
                            Image(systemName: summaryIconName)
                                .foregroundStyle(isQueuePaused ? GenieTokens.Colors.statusConnecting : GenieTokens.Colors.blueLight)
                            Text(summaryTitle)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(GenieTokens.Colors.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            if !activeQueueItems.isEmpty {
                                Text("\(activeQueueItems.count)")
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(GenieTokens.Colors.textPrimary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(GenieTokens.Colors.bluePrimary.opacity(0.35), in: Capsule())
                            }
                            Text("\(Int(primaryProgress * 100))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(GenieTokens.Colors.textSecondary)
                            Image(systemName: expanded ? "chevron.down" : "chevron.up")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(GenieTokens.Colors.textMuted)
                        }

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(GenieTokens.Colors.textDim.opacity(0.5))
                                Capsule()
                                    .fill(GenieTokens.Colors.miniPlayerProgress)
                                    .frame(width: max(4, geo.size.width * primaryProgress))
                            }
                        }
                        .frame(height: 2)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .frame(minHeight: GenieTokens.Layout.minTouchTarget)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("mini-player-toggle-button")
            }
            .background(
                RoundedRectangle(cornerRadius: GenieTokens.Radius.row, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 30 / 255, green: 36 / 255, blue: 49 / 255, opacity: 0.94),
                                Color(red: 14 / 255, green: 18 / 255, blue: 29 / 255, opacity: 0.97)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: GenieTokens.Radius.row, style: .continuous)
                    .stroke(Color(red: 148 / 255, green: 163 / 255, blue: 184 / 255, opacity: 0.17), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.45), radius: 14, x: 0, y: 6)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("generation-mini-player")
        }
    }
}
