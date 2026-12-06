import Foundation
import Combine

@MainActor public final class DesktopWorkspaceModel: ObservableObject {
    public static let shared = DesktopWorkspaceModel()

    @Published public var workspace: WorkspaceDocument?
    @Published public var message = "Connect to your desktop to review its workspace."
    @Published public var downloading = false
    @Published public var pending = false
    @Published public var synchronized = false

    @Published public var optimisticPreviewEditState: PreviewEditState?
    @Published public var previewLoadError: String?

    @Published public var projects: [WorkspaceProjectSummary] = []
    @Published public var projectsLoading = false
    @Published public var projectsError: String?

    @Published public var mediaItems: [WorkspaceMediaItem] = []
    @Published public var mediaLoading = false
    @Published public var mediaError: String?

    private var epoch = 0
    private var refreshing = false
    private var deviceID = ""
    private var assetCache: [String: Data] = [:]
    private var cancellables: Set<AnyCancellable> = []

    private init() {
        RemoteTelemetryStore.shared.onWorkspaceRevisionChanged = { [weak self] _ in
            Task { @MainActor in
                await self?.refresh()
            }
        }
        RemoteTelemetryStore.shared.onPreviewReady = { ready in
            let meta = Preview3DMetadata(
                id: ready.id,
                revision: ready.revision,
                sha256: ready.sha256,
                size: ready.size,
                triangles: 0,
                format: ready.format,
                gridSize: ready.gridSize,
                hasNormals: ready.hasNormals,
                editState: .defaultState
            )
            Task {
                await Preview3DCache.shared.prefetch(metadata: meta) { m in
                    try await RemotePairingClient.fetchPreview3D(m)
                }
            }
        }
        NetworkService.shared.$connectionState
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newState in
                guard let self else { return }
                if newState.isConnected {
                    Task { await self.refresh() }
                } else {
                    self.synchronized = false
                    if NetworkService.shared.currentDesktop == nil {
                        self.workspace = nil
                        self.projects = []
                        self.mediaItems = []
                        self.optimisticPreviewEditState = nil
                        self.message = "Pair with your Genie3D desktop to review its workspace."
                    } else {
                        self.message = "Connection lost. Desktop work may still be running."
                    }
                }
            }
            .store(in: &cancellables)
    }

    public var effectivePreviewEditState: PreviewEditState? {
        optimisticPreviewEditState ?? workspace?.preview3d?.editState
    }

    public func refresh() async {
        let network = NetworkService.shared
        guard let desktop = network.currentDesktop else {
            workspace = nil
            deviceID = ""
            synchronized = false
            optimisticPreviewEditState = nil
            message = "Pair with your Genie3D desktop to review its workspace."
            return
        }
        guard desktop.remote == true else {
            synchronized = false
            message = "This older pairing supports photo transfers. Pair with the current desktop to synchronize its workspace."
            return
        }
        guard network.connectionState.isConnected else {
            synchronized = false
            message = "Connection lost. Desktop work may still be running."
            return
        }
        guard !pending && !refreshing && !downloading else { return }

        if deviceID != desktop.deviceId {
            workspace = nil
            projects = []
            mediaItems = []
            assetCache.removeAll()
            optimisticPreviewEditState = nil
            deviceID = desktop.deviceId
        }

        let token = epoch
        refreshing = true
        defer { refreshing = false }

        do {
            let result = try await RemotePairingClient.workspace(["type": "workspace_get"])
            guard epoch == token, NetworkService.shared.currentDesktop?.deviceId == desktop.deviceId else { return }
            let reply = try JSONDecoder().decode(WorkspaceReply.self, from: JSONSerialization.data(withJSONObject: result))
            workspace = reply.workspace
            synchronized = network.connectionState.isConnected
            RemoteTelemetryStore.shared.markWorkspaceRevision(reply.workspace.revision)
            if let tel = reply.workspace.telemetry {
                RemoteTelemetryStore.shared.ingest(telemetry: tel)
            }
            message = "Synchronized with desktop."
        } catch {
            synchronized = false
            message = error.localizedDescription
        }
    }

    public func download(_ file: WorkspaceDownload) async throws -> Data {
        guard !downloading else {
            throw NSError(domain: "GenieWorkspace", code: 1, userInfo: [NSLocalizedDescriptionKey: "A result is already downloading."])
        }
        downloading = true
        message = "Downloading and verifying GLB…"
        defer { downloading = false }
        return try await RemotePairingClient.download(file)
    }

    public func send(_ command: [String: Any]) async {
        guard let current = workspace, synchronized, !pending, NetworkService.shared.connectionState.isConnected else { return }
        let device = NetworkService.shared.currentDesktop?.deviceId
        epoch += 1
        pending = true
        message = "Awaiting desktop acknowledgement…"
        defer { pending = false }

        var request = command
        request["revision"] = command["revision"] ?? current.revision
        request["operationId"] = UUID().uuidString
        request["selectedIds"] = current.inputs.filter { $0.selected }.map { $0.id }

        do {
            let result = try await RemotePairingClient.workspace(request)
            guard NetworkService.shared.currentDesktop?.deviceId == device else { return }
            let reply = try JSONDecoder().decode(WorkspaceReply.self, from: JSONSerialization.data(withJSONObject: result))
            workspace = reply.workspace
            RemoteTelemetryStore.shared.markWorkspaceRevision(reply.workspace.revision)
            if let tel = reply.workspace.telemetry {
                RemoteTelemetryStore.shared.ingest(telemetry: tel)
            }
            message = reply.conflict == true
                ? (reply.message ?? "Desktop changed. Review before applying your edit again.")
                : reply.pending == true
                ? "Desktop accepted; operation is running."
                : "Desktop acknowledged."
        } catch {
            synchronized = false
            message = "\(error.localizedDescription) Refresh before trying again; the request may have reached desktop."
        }
    }

    public func sendPreviewEdit(_ payload: PreviewEditPayload) async {
        guard let current = workspace,
              synchronized,
              !pending,
              NetworkService.shared.connectionState.isConnected else { return }
        let supportsPreviewEdit = current.actions.contains(where: { $0.id == "preview_edit" && $0.enabled })
        guard supportsPreviewEdit else { return }

        let baseline = current.preview3d?.editState ?? .defaultState
        optimisticPreviewEditState = payload.applyingOptimistically(to: baseline)
        previewLoadError = nil
        defer { optimisticPreviewEditState = nil }

        do {
            let json = try payload.jsonString()
            await send([
                "type": "workspace_action",
                "action": "preview_edit",
                "value": json
            ])
        } catch {
            previewLoadError = error.localizedDescription
        }
    }

    public func loadProjects(query: String? = nil) async {
        let network = NetworkService.shared
        guard let desktop = network.currentDesktop,
              desktop.remote == true,
              network.connectionState.isConnected else { return }
        projectsLoading = true
        projectsError = nil
        defer { projectsLoading = false }

        do {
            let reply = try await RemotePairingClient.fetchProjects(
                offset: 0,
                limit: WorkspaceProtocolLimits.listDefaultLimit,
                query: query
            )
            projects = reply.projects
        } catch {
            projectsError = error.localizedDescription
        }
    }

    public func openProject(id: String) async {
        let network = NetworkService.shared
        guard let desktop = network.currentDesktop,
              desktop.remote == true,
              network.connectionState.isConnected,
              !pending else { return }
        let device = desktop.deviceId
        epoch += 1
        pending = true
        message = "Switching desktop project…"
        defer { pending = false }

        do {
            let selected = workspace?.inputs.filter { $0.selected }.map { $0.id } ?? []
            let reply = try await RemotePairingClient.openProject(
                projectId: id,
                revision: workspace?.revision,
                selectedIds: selected
            )
            guard NetworkService.shared.currentDesktop?.deviceId == device else { return }
            workspace = reply.workspace
            synchronized = true
            optimisticPreviewEditState = nil
            message = "Opened \(reply.workspace.project.isEmpty ? "project" : reply.workspace.project)."
            await loadProjects()
        } catch {
            message = error.localizedDescription
        }
    }

    public func createProject(name: String?, mode: String? = nil) async {
        let network = NetworkService.shared
        guard let desktop = network.currentDesktop,
              desktop.remote == true,
              network.connectionState.isConnected,
              !pending else { return }
        let device = desktop.deviceId
        epoch += 1
        pending = true
        message = "Creating project on desktop…"
        defer { pending = false }

        do {
            let selected = workspace?.inputs.filter { $0.selected }.map { $0.id } ?? []
            let reply = try await RemotePairingClient.createProject(
                name: name,
                mode: mode,
                revision: workspace?.revision,
                selectedIds: selected
            )
            guard NetworkService.shared.currentDesktop?.deviceId == device else { return }
            workspace = reply.workspace
            synchronized = true
            optimisticPreviewEditState = nil
            message = "Created project."
            await loadProjects()
        } catch {
            message = error.localizedDescription
        }
    }

    public func loadMediaList(kind: String = "all", query: String? = nil) async {
        let network = NetworkService.shared
        guard let desktop = network.currentDesktop,
              desktop.remote == true,
              network.connectionState.isConnected else { return }
        mediaLoading = true
        mediaError = nil
        defer { mediaLoading = false }

        do {
            let reply = try await RemotePairingClient.fetchMediaList(
                offset: 0,
                limit: WorkspaceProtocolLimits.listDefaultLimit,
                kind: kind,
                query: query
            )
            mediaItems = reply.items
        } catch {
            mediaError = error.localizedDescription
        }
    }

    public func fetchAssetData(id: String) async -> Data? {
        if let cached = assetCache[id] {
            return cached
        }
        guard NetworkService.shared.currentDesktop?.remote == true,
              NetworkService.shared.connectionState.isConnected else {
            return nil
        }
        guard let data = try? await RemotePairingClient.fetchAsset(id: id) else {
            return nil
        }
        if assetCache.count >= 64, let oldestKey = assetCache.keys.first {
            assetCache.removeValue(forKey: oldestKey)
        }
        assetCache[id] = data
        return data
    }
}
