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

    @Published public var generationMessage = ""
    @Published public var generationProgress = 0.0
    @Published public var generationRunning = false

    private var remoteUploadID: String?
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
    private var lifecycleObservers: [NSObjectProtocol] = []

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15.0
        config.timeoutIntervalForResource = 300.0
        self.urlSession = URLSession(configuration: config)
        setupPathMonitor()
        setupLifecycleObservers()
        loadSavedDesktop()
    }

    deinit {
        pathMonitor.cancel()
        for observer in lifecycleObservers {
            NotificationCenter.default.removeObserver(observer)
        }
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

    private func setupLifecycleObservers() {
        let foreground = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleAppBecameActive()
        }
        let active = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleAppBecameActive()
        }
        lifecycleObservers = [foreground, active]
    }

    public func handleAppBecameActive() {
        guard currentDesktop != nil else { return }
        offlineAttemptCount = 0
        nextReconnectAt = .distantPast
        if !connectionState.isConnected {
            startReconnection()
        } else {
            // Immediate probe after iOS suspension to catch dropped sockets early.
            checkHeartbeat { [weak self] alive in
                DispatchQueue.main.async {
                    guard let self, self.currentDesktop != nil else { return }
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
            startReconnection()
        }
    }

    public func saveDesktop(_ desktop: PairedDesktop) {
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
        remoteUploadID = nil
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
                guard let self, self.currentDesktop?.deviceId == desktop.deviceId else { return }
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
            if self.currentDesktop?.remote == true {
                self.heartbeatCompletions.append(completion)
                guard !self.heartbeatChecking else { return }
                self.heartbeatChecking = true
                Task {
                    let alive = await RemotePairingClient.heartbeat()
                    await MainActor.run {
                        self.heartbeatChecking = false
                        let completions = self.heartbeatCompletions
                        self.heartbeatCompletions.removeAll()
                        for callback in completions {
                            callback(alive)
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

            self.urlSession.dataTask(with: request) { _, response, _ in
                if let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 {
                    completion(true)
                } else {
                    completion(false)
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
            guard self.currentDesktop != nil else { return }
            self.heartbeatTimer?.invalidate()
            self.heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
                guard let self else { return }
                if self.connectionState == .pairedOffline, Date() < self.nextReconnectAt {
                    return
                }
                self.checkHeartbeat { alive in
                    DispatchQueue.main.async {
                        guard self.currentDesktop != nil else { return }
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

    @MainActor public func beginNewBatch() {
        guard remoteUploadID == nil,
              !generationRunning,
              !uploadQueue.contains(where: { $0.status == .uploading }) else { return }
        uploadQueue.removeAll()
        verifiedTransfers.removeAll()
        generationMessage = ""
        generationProgress = 0
    }

    public func enqueuePhoto(
        fileURL: URL,
        filename: String,
        metadata: CapturedFrameMetadata?,
        uploadMetadata: UploadImageMetadata? = nil
    ) {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let digest = SHA256.hash(data: data)
        let sha256String = digest.compactMap { String(format: "%02x", $0) }.joined()

        DispatchQueue.main.async {
            let initialStatus: TransferItemStatus = self.connectionState.isConnected ? .pending : .waitingForConnection
            let item = TransferQueueItem(
                localFileURL: fileURL,
                filename: filename,
                checksumSha256: sha256String,
                status: initialStatus,
                metadata: metadata,
                uploadMetadata: uploadMetadata
            )
            self.uploadQueue.append(item)
            self.processNextQueueItem()
        }
    }

    @MainActor public func controlTransfer(_ id: String, _ action: String) async {
        guard let index = uploadQueue.firstIndex(where: { $0.id == id }), currentDesktop?.remote == true else { return }
        let state = uploadQueue[index].status
        guard state != .importing && state != .uploadedAndVerified && state != .cancelled else { return }
        if remoteUploadID == id {
            do {
                guard try await RemotePairingClient.controlUpload(id, action) else { return }
            } catch {
                uploadQueue[index].errorMessage = error.localizedDescription
                return
            }
            guard uploadQueue.indices.contains(index),
                  uploadQueue[index].id == id,
                  ![TransferItemStatus.importing, .cancelled, .uploadedAndVerified].contains(uploadQueue[index].status) else {
                return
            }
            uploadQueue[index].status = action == "cancel" ? .cancelled : action == "pause" ? .paused : .uploading
        } else {
            uploadQueue[index].status = action == "cancel" ? .cancelled : action == "pause" ? .paused : .pending
        }
        processNextQueueItem()
    }

    @MainActor public func cancelAllTransfers() async {
        let active = remoteUploadID
        for index in uploadQueue.indices
        where uploadQueue[index].id != active && [.pending, .waitingForConnection, .paused, .failed].contains(uploadQueue[index].status) {
            uploadQueue[index].status = .cancelled
        }
        if let active { await controlTransfer(active, "cancel") }
    }

    public func processNextQueueItem() {
        if currentDesktop?.remote == true && remoteUploadID != nil { return }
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
                        metadata: item.uploadMetadata
                    )
                } catch {
                    failureError = error
                }
                let completedTransfer = transfer
                let completedError = failureError
                await MainActor.run {
                    if self.remoteUploadID == item.id { self.remoteUploadID = nil }
                    guard self.currentDesktop?.deviceId == desktop.deviceId else { return }
                    guard let i = self.uploadQueue.firstIndex(where: { $0.id == item.id }) else { return }
                    if let transfer = completedTransfer {
                        self.verifiedTransfers[item.id] = transfer
                    }
                    if self.uploadQueue[i].status == .cancelled {
                        self.uploadQueue[i].errorMessage = nil
                        self.processNextQueueItem()
                        return
                    }
                    if let completedError {
                        if Self.isTransientTransferError(completedError) {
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
                    self.processNextQueueItem()
                }
            }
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
                guard let currentIndex = self.uploadQueue.firstIndex(where: { $0.id == item.id }) else { return }

                let statusCode = (response as? HTTPURLResponse)?.statusCode
                if let statusCode, (200...299).contains(statusCode) {
                    self.uploadQueue[currentIndex].status = .uploadedAndVerified
                    self.uploadQueue[currentIndex].progress = 1.0
                    self.uploadQueue[currentIndex].errorMessage = nil
                    self.processNextQueueItem()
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
                    self.processNextQueueItem()
                }
            }
        }
        task.resume()
    }
}
