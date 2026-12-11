import Foundation
import CryptoKit
import Network
import UIKit

public final class NetworkService: ObservableObject {
    public static let shared = NetworkService()

    @Published public var connectionState: ConnectionState = .unpaired
    @Published public var connectionRoute: ConnectionRoute = .offline
    @Published public var currentDesktop: PairedDesktop?
    @Published public var uploadQueue: [TransferQueueItem] = []
    @Published public var isQueuePaused: Bool = false
    @Published private(set) var needsReconnectVerification = false

    private var desktopConnectionAuthorized = false
    private var expireDisconnectedSession = true
    private var lastDesktopContact = Date.now
    private var authorizationRevision = 0

    @Published public var generationMessage = ""
    @Published public var generationProgress = 0.0
    @Published public var generationRunning = false

    private var remoteUploadID: String?
    private var activeLocalUploadID: String?
    private var activeLocalUploadTask: URLSessionUploadTask?
    private var verifiedTransfers: [String: String] = [:]
    private var generationTask: Task<Void, Never>?
    private var heartbeatChecking = false
    private var heartbeatCompletions: [(Bool) -> Void] = []
    private var heartbeatTimer: Timer?
    private var offlineAttemptCount = 0
    private var nextReconnectAt: Date = .distantPast
    private let urlSession: URLSession

    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.genie3d.network.monitor")
    private var isNetworkReachable = true
    private var lastInterfaceSignature = ""

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15.0
        config.timeoutIntervalForResource = 300.0
        self.urlSession = URLSession(configuration: config)
        setupPathMonitor()
        loadSavedDesktop()
        Task { @MainActor in
            PeerTransport.shared.onPush = { topic, data in
                RemoteTelemetryStore.shared.ingestPush(topic: topic, payload: data)
            }
        }
    }

    deinit {
        pathMonitor.cancel()
    }

    private func setupPathMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let signature = Self.interfaceSignature(for: path)
            let satisfied = path.status == .satisfied
            DispatchQueue.main.async {
                let becameReachable = !self.isNetworkReachable && satisfied
                let interfaceChanged = satisfied && !self.lastInterfaceSignature.isEmpty && signature != self.lastInterfaceSignature
                self.isNetworkReachable = satisfied
                self.lastInterfaceSignature = signature

                guard self.currentDesktop != nil else {
                    self.connectionRoute = .offline
                    return
                }

                if !satisfied {
                    if self.connectionState.isConnected {
                        self.connectionState = .reconnecting
                    }
                    self.updateRoute()
                } else if becameReachable || interfaceChanged {
                    self.offlineAttemptCount = 0
                    self.nextReconnectAt = .distantPast
                    self.startReconnection()
                }
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }

    private static func interfaceSignature(for path: NWPath) -> String {
        guard path.status == .satisfied else { return "none" }
        if path.usesInterfaceType(.wifi) { return "wifi" }
        if path.usesInterfaceType(.cellular) { return "cellular" }
        if path.usesInterfaceType(.wiredEthernet) { return "wired" }
        return "other"
    }

    @MainActor func authorizeDesktopConnection(_ allowed: Bool, expires: Bool) {
        expireDisconnectedSession = expires
        if allowed {
            if !desktopConnectionAuthorized { lastDesktopContact = .now }
            desktopConnectionAuthorized = true
            needsReconnectVerification = false
            PeerTransport.shared.setLocked(false)
        } else {
            desktopConnectionAuthorized = false
            authorizationRevision += 1
            stopHeartbeat()
            activeLocalUploadTask?.cancel()
            if currentDesktop != nil { connectionState = .pairedOffline }
            updateRoute()
            PeerTransport.shared.setLocked(true)
        }
    }

    public func handleAppBecameActive() {
        guard desktopConnectionAuthorized, currentDesktop != nil else { return }
        offlineAttemptCount = 0
        nextReconnectAt = .distantPast
        if !connectionState.isConnected {
            startReconnection()
        } else {
            // Immediate probe after iOS suspension to catch dropped sockets early.
            checkHeartbeat { [weak self] alive in
                DispatchQueue.main.async {
                    guard let self, self.desktopConnectionAuthorized, self.currentDesktop != nil else { return }
                    if !alive {
                        self.connectionState = .reconnecting
                        self.updateRoute()
                        self.startReconnection()
                    }
                }
            }
        }
    }

    private func updateRoute() {
        connectionRoute = RemotePairingClient.currentRouteHint(for: currentDesktop, connectionState: connectionState)
    }

    private func loadSavedDesktop() {
        if let data = UserDefaults.standard.data(forKey: "saved_desktop"),
           let desktop = try? JSONDecoder().decode(PairedDesktop.self, from: data) {
            self.currentDesktop = desktop
            self.connectionState = .pairedOffline
            self.updateRoute()
        }
    }

    public func saveDesktop(_ desktop: PairedDesktop) {
        lastDesktopContact = .now
        self.currentDesktop = desktop
        if let encoded = try? JSONEncoder().encode(desktop) {
            UserDefaults.standard.set(encoded, forKey: "saved_desktop")
        }
        _ = KeychainManager.shared.saveToken(desktop.token, forDeviceId: desktop.deviceId)
        self.offlineAttemptCount = 0
        self.nextReconnectAt = .distantPast
        self.connectionState = .pairedOffline
        self.updateRoute()
        startReconnection()
    }

    public func forgetDesktop() {
        for index in uploadQueue.indices where uploadQueue[index].status != .uploadedAndVerified {
            uploadQueue[index].status = .cancelled
        }
        activeLocalUploadTask?.cancel()
        activeLocalUploadTask = nil
        activeLocalUploadID = nil
        remoteUploadID = nil
        isQueuePaused = false
        generationTask?.cancel()
        generationTask = nil
        verifiedTransfers.removeAll()
        generationRunning = false
        generationMessage = ""
        if currentDesktop?.remote == true { RemotePairingClient.forget() }
        if let desktop = currentDesktop {
            KeychainManager.shared.deleteToken(forDeviceId: desktop.deviceId)
        }
        UserDefaults.standard.removeObject(forKey: "saved_desktop")
        currentDesktop = nil
        stopHeartbeat()
        connectionState = .unpaired
        connectionRoute = .offline
    }

    public func startReconnection() {
        guard desktopConnectionAuthorized else { return }
        guard let desktop = currentDesktop else {
            connectionState = .unpaired
            connectionRoute = .offline
            return
        }

        if connectionState == .reconnecting || connectionState == .connectionFailed || connectionState == .disconnected {
            connectionState = .reconnecting
        } else if !connectionState.isConnected {
            connectionState = .connecting
        }
        updateRoute()

        checkHeartbeat { [weak self] isAlive in
            DispatchQueue.main.async {
                guard let self, self.desktopConnectionAuthorized, self.currentDesktop?.deviceId == desktop.deviceId else { return }
                if isAlive {
                    self.offlineAttemptCount = 0
                    self.nextReconnectAt = .distantPast
                    self.connectionState = self.currentDesktop?.remote == true ? .connectedRemote : .connectedLocal
                    self.updateRoute()
                    self.startHeartbeat()
                    self.processNextQueueItem()
                } else {
                    self.offlineAttemptCount += 1
                    let backoff = Self.reconnectInterval(forAttempt: self.offlineAttemptCount)
                    self.nextReconnectAt = Date().addingTimeInterval(backoff)
                    self.connectionState = .pairedOffline
                    self.updateRoute()
                    self.startHeartbeat()
                }
            }
        }
    }

    public static func reconnectInterval(forAttempt attempt: Int) -> TimeInterval {
        switch attempt {
        case ...1: return 5.0
        case 2: return 10.0
        default: return 15.0
        }
    }

    public func checkHeartbeat(completion: @escaping (Bool) -> Void) {
        let executeOnMain = { [weak self] in
            guard let self else {
                completion(false)
                return
            }
            guard self.desktopConnectionAuthorized, self.currentDesktop != nil else {
                completion(false)
                return
            }
            if self.expireDisconnectedSession && CompanionReconnectSession.expired(since: self.lastDesktopContact) {
                self.desktopConnectionAuthorized = false
                self.needsReconnectVerification = true
                completion(false)
                return
            }
            let revision = self.authorizationRevision
            if self.currentDesktop?.remote == true {
                self.heartbeatCompletions.append(completion)
                guard !self.heartbeatChecking else { return }
                self.heartbeatChecking = true
                Task {
                    let result = await RemotePairingClient.heartbeatWithTelemetry()
                    await MainActor.run {
                        let authorized = self.desktopConnectionAuthorized && revision == self.authorizationRevision
                        if authorized && result.alive { self.lastDesktopContact = .now }
                        if authorized, let tel = result.telemetry {
                            RemoteTelemetryStore.shared.ingestRawDictionary(tel, rttMs: result.rttMs)
                        }
                        self.heartbeatChecking = false
                        let completions = self.heartbeatCompletions
                        self.heartbeatCompletions.removeAll()
                        for callback in completions {
                            callback(authorized && result.alive)
                        }
                    }
                }
                return
            }
            guard let desktop = self.currentDesktop,
                  let url = URL(string: "\(desktop.endpoint)/api/v1/session/heartbeat") else {
                completion(false)
                return
            }

            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.setValue("Bearer \(desktop.token)", forHTTPHeaderField: "Authorization")

            self.urlSession.dataTask(with: request) { data, response, _ in
                DispatchQueue.main.async {
                    guard self.desktopConnectionAuthorized && revision == self.authorizationRevision else {
                        completion(false)
                        return
                    }
                    let alive = (response as? HTTPURLResponse)?.statusCode == 200
                    if alive {
                        self.lastDesktopContact = .now
                        if let data, let telemetry = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                            Task { @MainActor in RemoteTelemetryStore.shared.ingestRawDictionary(telemetry) }
                        }
                    }
                    completion(alive)
                }
            }.resume()
        }

        if Thread.isMainThread {
            executeOnMain()
        } else {
            DispatchQueue.main.async(execute: executeOnMain)
        }
    }

    private func startHeartbeat() {
        stopHeartbeat()
        DispatchQueue.main.async {
            guard self.desktopConnectionAuthorized, self.currentDesktop != nil else { return }
            self.heartbeatTimer?.invalidate()
            self.heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
                guard let self else { return }
                if self.connectionState == .pairedOffline, Date() < self.nextReconnectAt {
                    return
                }
                self.checkHeartbeat { alive in
                    DispatchQueue.main.async {
                        guard self.desktopConnectionAuthorized, self.currentDesktop != nil else { return }
                        if !alive {
                            if self.connectionState.isConnected {
                                self.connectionState = .reconnecting
                            } else if self.connectionState == .connecting || self.connectionState == .reconnecting || self.connectionState == .connectionFailed {
                                self.offlineAttemptCount += 1
                                self.nextReconnectAt = Date().addingTimeInterval(Self.reconnectInterval(forAttempt: self.offlineAttemptCount))
                                self.connectionState = .pairedOffline
                            } else if self.connectionState == .pairedOffline {
                                self.offlineAttemptCount += 1
                                self.nextReconnectAt = Date().addingTimeInterval(Self.reconnectInterval(forAttempt: self.offlineAttemptCount))
                            }
                            self.updateRoute()
                        } else {
                            self.offlineAttemptCount = 0
                            self.nextReconnectAt = .distantPast
                            if !self.connectionState.isConnected {
                                self.connectionState = self.currentDesktop?.remote == true ? .connectedRemote : .connectedLocal
                                self.updateRoute()
                                self.processNextQueueItem()
                            }
                        }
                    }
                }
            }
        }
    }

    private func stopHeartbeat() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
    }

    @MainActor public func startRemoteGeneration() {
        guard !generationRunning, currentDesktop?.remote == true, connectionState.isConnected else { return }
        let transfers = uploadQueue.filter { $0.status == .uploadedAndVerified }.compactMap { verifiedTransfers[$0.id] }
        guard !transfers.isEmpty else {
            generationMessage = "Transfer photos before starting generation."
            return
        }
        generationRunning = true
        generationProgress = 0
        generationMessage = "Submitting to desktop…"
        generationTask = Task { @MainActor in
            defer { generationRunning = false }
            do {
                let id = try await RemotePairingClient.startGeneration(transfers: transfers)
                while !Task.isCancelled {
                    let status = try await RemotePairingClient.jobStatus(id: id)
                    try Task.checkCancellation()
                    generationProgress = min(1, max(0, (status["progressPercent"] as? Double ?? 0) / 100))
                    let state = status["state"] as? String ?? "unknown"
                    generationMessage = "Desktop generation: \(Int(generationProgress * 100))%"
                    if state == "completed" {
                        generationMessage = "Completed. Open the result on the desktop."
                        return
                    }
                    if state == "failed" || state == "unknown" {
                        generationMessage = status["error"] as? String ?? "Progress unavailable. Check the desktop."
                        return
                    }
                    try await Task.sleep(nanoseconds: 3_000_000_000)
                }
            } catch is CancellationError {
            } catch {
                generationMessage = error.localizedDescription + " Check the desktop before starting another job."
            }
        }
    }

    // MARK: - Queue & Upload

    public static func isTransientTransferError(_ error: Error?, statusCode: Int? = nil) -> Bool {
        if let statusCode {
            if [400, 401, 403, 413, 415, 422].contains(statusCode) {
                return false
            }
            if [408, 429, 502, 503, 504].contains(statusCode) {
                return true
            }
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet,
                 .networkConnectionLost,
                 .timedOut,
                 .cannotFindHost,
                 .cannotConnectToHost,
                 .dnsLookupFailed,
                 .internationalRoamingOff,
                 .dataNotAllowed:
                return true
            default:
                break
            }
        }
        let message = (error?.localizedDescription ?? "").lowercased()
        let permanentMarkers = [
            "invalid", "format", "png", "jpeg", "webp", "exceeds",
            "up to 32", "too large", "checksum", "mismatch", "unsupported",
            "pair", "unauthorized", "forbidden", "rejected"
        ]
        if permanentMarkers.contains(where: { message.contains($0) }) {
            return false
        }
        let transientMarkers = [
            "offline", "timeout", "timed out", "connection", "network",
            "closed", "reset", "lost", "unavailable", "did not respond",
            "signal", "channel", "unreachable", "suspended"
        ]
        return transientMarkers.contains(where: { message.contains($0) }) || statusCode == nil && error != nil && message.isEmpty
    }

    private func removeTemporaryFileIfOwned(_ url: URL) {
        let tempPath = FileManager.default.temporaryDirectory.standardizedFileURL.path
        let filePath = url.standardizedFileURL.path
        guard filePath.hasPrefix(tempPath) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    @MainActor public func beginNewBatch() {
        guard remoteUploadID == nil,
              activeLocalUploadID == nil,
              !generationRunning,
              !uploadQueue.contains(where: { $0.status == .uploading }) else { return }
        for item in uploadQueue {
            removeTemporaryFileIfOwned(item.localFileURL)
        }
        uploadQueue.removeAll()
        verifiedTransfers.removeAll()
        isQueuePaused = false
        generationMessage = ""
        generationProgress = 0
    }

    public func enqueuePhoto(
        fileURL: URL,
        filename: String,
        metadata: CapturedFrameMetadata?,
        uploadMetadata: UploadImageMetadata? = nil,
        saveToLibrary: Bool = false
    ) {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let digest = SHA256.hash(data: data)
        let sha256String = digest.compactMap { String(format: "%02x", $0) }.joined()

        DispatchQueue.main.async {
            let initialStatus: TransferItemStatus = self.isQueuePaused
                ? .paused
                : (self.connectionState.isConnected ? .pending : .waitingForConnection)
            let item = TransferQueueItem(
                localFileURL: fileURL,
                filename: filename,
                checksumSha256: sha256String,
                status: initialStatus,
                metadata: metadata,
                uploadMetadata: uploadMetadata,
                saveToLibrary: saveToLibrary
            )
            self.uploadQueue.append(item)
            if !self.isQueuePaused {
                self.processNextQueueItem()
            }
        }
    }

    @MainActor public func controlTransfer(_ id: String, _ action: String) async {
        guard let initialIndex = uploadQueue.firstIndex(where: { $0.id == id }) else { return }
        let state = uploadQueue[initialIndex].status
        guard state != .importing && state != .uploadedAndVerified && state != .cancelled else { return }

        if remoteUploadID == id && currentDesktop?.remote == true {
            var applied = false
            do {
                applied = try await RemotePairingClient.controlUpload(id, action)
            } catch {
                if let idx = uploadQueue.firstIndex(where: { $0.id == id }), action != "cancel" {
                    uploadQueue[idx].errorMessage = error.localizedDescription
                }
            }
            guard let index = uploadQueue.firstIndex(where: { $0.id == id }),
                  ![TransferItemStatus.importing, .cancelled, .uploadedAndVerified].contains(uploadQueue[index].status) else {
                return
            }
            if action == "cancel" {
                uploadQueue[index].status = .cancelled
                uploadQueue[index].errorMessage = nil
                uploadQueue[index].progress = 0
                remoteUploadID = nil
            } else if applied {
                if action == "pause" {
                    uploadQueue[index].status = .paused
                } else if action == "resume" {
                    isQueuePaused = false
                    uploadQueue[index].status = .uploading
                }
            }
        } else if activeLocalUploadID == id {
            let task = activeLocalUploadTask
            activeLocalUploadTask = nil
            activeLocalUploadID = nil
            uploadQueue[initialIndex].status = action == "cancel" ? .cancelled : .paused
            uploadQueue[initialIndex].progress = 0
            uploadQueue[initialIndex].errorMessage = nil
            task?.cancel()
        } else {
            switch action {
            case "cancel":
                uploadQueue[initialIndex].status = .cancelled
                uploadQueue[initialIndex].progress = 0
                uploadQueue[initialIndex].errorMessage = nil
            case "pause":
                uploadQueue[initialIndex].status = .paused
            case "resume":
                isQueuePaused = false
                uploadQueue[initialIndex].status = connectionState.isConnected ? .pending : .waitingForConnection
                uploadQueue[initialIndex].errorMessage = nil
            default:
                break
            }
        }

        if action != "pause" && !isQueuePaused {
            processNextQueueItem()
        }
    }

    @MainActor public func pauseQueue() async {
        isQueuePaused = true
        for index in uploadQueue.indices {
            let status = uploadQueue[index].status
            if status == .pending || status == .waitingForConnection {
                uploadQueue[index].status = .paused
            }
        }
        if let activeRemote = remoteUploadID {
            await controlTransfer(activeRemote, "pause")
        }
        if let activeLocal = activeLocalUploadID {
            await controlTransfer(activeLocal, "pause")
        }
    }

    @MainActor public func resumeQueue() async {
        isQueuePaused = false
        if let activeRemote = remoteUploadID,
           let idx = uploadQueue.firstIndex(where: { $0.id == activeRemote }),
           uploadQueue[idx].status == .paused {
            await controlTransfer(activeRemote, "resume")
        }
        for index in uploadQueue.indices where uploadQueue[index].status == .paused {
            if uploadQueue[index].id == remoteUploadID { continue }
            uploadQueue[index].status = connectionState.isConnected ? .pending : .waitingForConnection
            uploadQueue[index].errorMessage = nil
        }
        processNextQueueItem()
    }

    @MainActor public func removeTransfer(_ id: String) async {
        if remoteUploadID == id || activeLocalUploadID == id {
            await controlTransfer(id, "cancel")
        }
        if let index = uploadQueue.firstIndex(where: { $0.id == id }) {
            let removed = uploadQueue.remove(at: index)
            removeTemporaryFileIfOwned(removed.localFileURL)
        }
        verifiedTransfers.removeValue(forKey: id)
        if !uploadQueue.contains(where: { [.pending, .waitingForConnection, .uploading, .paused].contains($0.status) }) {
            isQueuePaused = false
        }
        if !isQueuePaused {
            processNextQueueItem()
        }
    }

    @MainActor public func retryTransfer(_ id: String) {
        guard let index = uploadQueue.firstIndex(where: { $0.id == id }) else { return }
        guard uploadQueue[index].status == .failed || uploadQueue[index].status == .cancelled else { return }
        uploadQueue[index].status = connectionState.isConnected ? .pending : .waitingForConnection
        uploadQueue[index].errorMessage = nil
        uploadQueue[index].progress = 0
        isQueuePaused = false
        processNextQueueItem()
    }

    @MainActor public func retryFailedTransfers() {
        var didReset = false
        for index in uploadQueue.indices where uploadQueue[index].status == .failed {
            uploadQueue[index].status = connectionState.isConnected ? .pending : .waitingForConnection
            uploadQueue[index].errorMessage = nil
            uploadQueue[index].progress = 0
            didReset = true
        }
        if didReset {
            isQueuePaused = false
            processNextQueueItem()
        }
    }

    @MainActor public func cancelAllTransfers() async {
        let activeRemote = remoteUploadID
        let activeLocal = activeLocalUploadID
        isQueuePaused = false
        for index in uploadQueue.indices
        where uploadQueue[index].id != activeRemote
            && uploadQueue[index].id != activeLocal
            && [.pending, .waitingForConnection, .paused, .failed].contains(uploadQueue[index].status) {
            uploadQueue[index].status = .cancelled
            uploadQueue[index].progress = 0
            uploadQueue[index].errorMessage = nil
        }
        if let activeRemote { await controlTransfer(activeRemote, "cancel") }
        if let activeLocal { await controlTransfer(activeLocal, "cancel") }
    }

    @MainActor public func clearQueue() async {
        await cancelAllTransfers()
        for item in uploadQueue {
            removeTemporaryFileIfOwned(item.localFileURL)
        }
        uploadQueue.removeAll()
        verifiedTransfers.removeAll()
        isQueuePaused = false
        if !generationRunning {
            generationMessage = ""
            generationProgress = 0
        }
    }

    public func processNextQueueItem() {
        if isQueuePaused || !desktopConnectionAuthorized { return }
        if remoteUploadID != nil || activeLocalUploadID != nil { return }
        guard connectionState.isConnected,
              let desktop = currentDesktop,
              let index = uploadQueue.firstIndex(where: { $0.status == .pending || $0.status == .waitingForConnection }) else {
            return
        }

        uploadQueue[index].status = .uploading
        uploadQueue[index].errorMessage = nil
        let item = uploadQueue[index]

        if desktop.remote == true {
            remoteUploadID = item.id
            Task {
                await MainActor.run {
                    PeerTransport.shared.onUpload = { [weak self] id, stage, progress in
                        guard let self,
                              let index = self.uploadQueue.firstIndex(where: { $0.id == id }),
                              self.uploadQueue[index].status != .cancelled else { return }
                        if stage == "importing" { self.uploadQueue[index].status = .importing }
                        self.uploadQueue[index].progress = max(0, min(1, progress / 100))
                    }
                }
                var failureError: Error?
                var transfer: String?
                do {
                    let bytes = try Data(contentsOf: item.localFileURL)
                    transfer = try await RemotePairingClient.upload(
                        data: bytes,
                        name: item.filename,
                        uploadId: item.id,
                        metadata: item.uploadMetadata,
                        saveToLibrary: item.saveToLibrary
                    )
                } catch {
                    failureError = error
                }
                let completedTransfer = transfer
                let completedError = failureError
                await MainActor.run {
                    if self.remoteUploadID == item.id { self.remoteUploadID = nil }
                    guard self.currentDesktop?.deviceId == desktop.deviceId else { return }
                    guard let i = self.uploadQueue.firstIndex(where: { $0.id == item.id }) else {
                        if !self.isQueuePaused {
                            self.processNextQueueItem()
                        }
                        return
                    }
                    if let transfer = completedTransfer, !item.saveToLibrary {
                        self.verifiedTransfers[item.id] = transfer
                    }
                    if self.uploadQueue[i].status == .cancelled || self.uploadQueue[i].status == .paused {
                        self.uploadQueue[i].errorMessage = nil
                        if !self.isQueuePaused {
                            self.processNextQueueItem()
                        }
                        return
                    }
                    if let completedError {
                        if !self.desktopConnectionAuthorized || Self.isTransientTransferError(completedError) {
                            self.uploadQueue[i].status = .waitingForConnection
                            self.uploadQueue[i].progress = 0
                            self.uploadQueue[i].errorMessage = nil
                            if self.connectionState.isConnected {
                                self.connectionState = .reconnecting
                                self.updateRoute()
                            }
                            self.startReconnection()
                            return
                        } else {
                            self.uploadQueue[i].status = .failed
                            self.uploadQueue[i].progress = 0
                            self.uploadQueue[i].errorMessage = completedError.localizedDescription
                        }
                    } else {
                        self.uploadQueue[i].status = .uploadedAndVerified
                        self.uploadQueue[i].progress = 1.0
                        self.uploadQueue[i].errorMessage = nil
                    }
                    if !self.isQueuePaused {
                        self.processNextQueueItem()
                    }
                }
            }
            return
        }

        if item.saveToLibrary {
            uploadQueue[index].status = .failed
            uploadQueue[index].errorMessage = "Pair with the current Genie3D desktop to upload to the Library."
            processNextQueueItem()
            return
        }

        guard let fileData = try? Data(contentsOf: item.localFileURL),
              let url = URL(string: "\(desktop.endpoint)/api/v1/capture-sessions/default/images") else {
            uploadQueue[index].status = .failed
            uploadQueue[index].errorMessage = "Failed to read file or construct URL"
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(desktop.token)", forHTTPHeaderField: "Authorization")
        let ext = item.localFileURL.pathExtension.lowercased()
        request.setValue(
            ext == "png" ? "image/png" : ext == "webp" ? "image/webp" : "image/jpeg",
            forHTTPHeaderField: "Content-Type"
        )
        request.setValue(item.filename, forHTTPHeaderField: "x-genie-filename")
        request.setValue(item.checksumSha256, forHTTPHeaderField: "x-genie-checksum-sha256")
        request.setValue(item.id, forHTTPHeaderField: "x-genie-photo-id")
        if let meta = item.uploadMetadata {
            request.setValue(meta.uploadMode.rawValue, forHTTPHeaderField: "x-genie-upload-mode")
            if let metaData = try? JSONSerialization.data(withJSONObject: meta.dictionaryRepresentation()),
               let metaJSON = String(data: metaData, encoding: .utf8) {
                request.setValue(metaJSON, forHTTPHeaderField: "x-genie-image-metadata")
            }
        }

        let task = urlSession.uploadTask(with: request, from: fileData) { [weak self] _, response, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if self.activeLocalUploadID == item.id {
                    self.activeLocalUploadID = nil
                    self.activeLocalUploadTask = nil
                }
                guard let currentIndex = self.uploadQueue.firstIndex(where: { $0.id == item.id }) else {
                    if !self.isQueuePaused {
                        self.processNextQueueItem()
                    }
                    return
                }
                if self.uploadQueue[currentIndex].status == .cancelled || self.uploadQueue[currentIndex].status == .paused {
                    self.uploadQueue[currentIndex].errorMessage = nil
                    if !self.isQueuePaused {
                        self.processNextQueueItem()
                    }
                    return
                }

                let statusCode = (response as? HTTPURLResponse)?.statusCode
                if let statusCode, (200...299).contains(statusCode) {
                    self.uploadQueue[currentIndex].status = .uploadedAndVerified
                    self.uploadQueue[currentIndex].progress = 1.0
                    self.uploadQueue[currentIndex].errorMessage = nil
                    if !self.isQueuePaused {
                        self.processNextQueueItem()
                    }
                } else if Self.isTransientTransferError(error, statusCode: statusCode) {
                    self.uploadQueue[currentIndex].status = .waitingForConnection
                    self.uploadQueue[currentIndex].progress = 0
                    self.uploadQueue[currentIndex].errorMessage = nil
                    if self.connectionState.isConnected {
                        self.connectionState = .reconnecting
                        self.updateRoute()
                    }
                    self.startReconnection()
                } else {
                    self.uploadQueue[currentIndex].status = .failed
                    self.uploadQueue[currentIndex].errorMessage = error?.localizedDescription ?? "Server rejected image"
                    if !self.isQueuePaused {
                        self.processNextQueueItem()
                    }
                }
            }
        }
        activeLocalUploadID = item.id
        activeLocalUploadTask = task
        task.resume()
    }

    #if DEBUG
    @MainActor public func seedDebugQueueForUITests() {
        guard uploadQueue.isEmpty else { return }
        uploadQueue = [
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
    #endif
}
