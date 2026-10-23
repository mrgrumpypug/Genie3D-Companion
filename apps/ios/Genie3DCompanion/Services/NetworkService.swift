import Foundation
import CryptoKit

public final class NetworkService: ObservableObject {
    public static let shared = NetworkService()
    
    @Published public var connectionState: ConnectionState = .unpaired
    @Published public var currentDesktop: PairedDesktop?
    @Published public var uploadQueue: [TransferQueueItem] = []
    
    @Published public var generationMessage = ""
    @Published public var generationProgress = 0.0
    @Published public var generationRunning = false
    private var verifiedTransfers: [String: String] = [:]
    private var generationTask: Task<Void, Never>?
    private var heartbeatChecking = false
    private var heartbeatTimer: Timer?
    private let urlSession: URLSession
    
    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15.0
        config.timeoutIntervalForResource = 300.0
        self.urlSession = URLSession(configuration: config)
        loadSavedDesktop()
    }
    
    private func loadSavedDesktop() {
        if let data = UserDefaults.standard.data(forKey: "saved_desktop"),
           let desktop = try? JSONDecoder().decode(PairedDesktop.self, from: data) {
            self.currentDesktop = desktop
            self.connectionState = .pairedOffline
            startReconnection()
        }
    }
    
    public func saveDesktop(_ desktop: PairedDesktop) {
        self.currentDesktop = desktop
        if let encoded = try? JSONEncoder().encode(desktop) {
            UserDefaults.standard.set(encoded, forKey: "saved_desktop")
        }
        _ = KeychainManager.shared.saveToken(desktop.token, forDeviceId: desktop.deviceId)
        self.connectionState = .pairedOffline
        startReconnection()
    }
    
    public func forgetDesktop() {
        generationTask?.cancel(); generationTask = nil
        verifiedTransfers.removeAll(); generationRunning = false; generationMessage = ""
        if currentDesktop?.remote == true { RemotePairingClient.forget() }
        if let desktop = currentDesktop {
            KeychainManager.shared.deleteToken(forDeviceId: desktop.deviceId)
        }
        UserDefaults.standard.removeObject(forKey: "saved_desktop")
        currentDesktop = nil
        stopHeartbeat()
        connectionState = .unpaired
    }
    
    public func startReconnection() {
        guard let desktop = currentDesktop else {
            connectionState = .unpaired
            return
        }
        
        connectionState = .connecting
        checkHeartbeat { [weak self] isAlive in
            DispatchQueue.main.async {
                guard let self = self, self.currentDesktop?.deviceId == desktop.deviceId else { return }
                if isAlive {
                    self.connectionState = self.currentDesktop?.remote == true ? .connectedRemote : .connectedLocal
                    self.startHeartbeat()
                    self.processNextQueueItem()
                } else {
                    self.connectionState = .pairedOffline
                    if self.currentDesktop?.remote == true { self.startHeartbeat() }
                }
            }
        }
    }
    
    public func checkHeartbeat(completion: @escaping (Bool) -> Void) {
        if currentDesktop?.remote == true {
            guard !heartbeatChecking else { return }
            heartbeatChecking = true
            Task { let alive = await RemotePairingClient.heartbeat(); await MainActor.run { self.heartbeatChecking = false; completion(alive) } }
            return
        }
        guard let desktop = currentDesktop,
              let url = URL(string: "\(desktop.endpoint)/api/v1/session/heartbeat") else {
            completion(false)
            return
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(desktop.token)", forHTTPHeaderField: "Authorization")
        
        urlSession.dataTask(with: request) { _, response, error in
            if let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 {
                completion(true)
            } else {
                completion(false)
            }
        }.resume()
    }
    
    private func startHeartbeat() {
        stopHeartbeat()
        DispatchQueue.main.async {
            self.heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
                self?.checkHeartbeat { alive in
                    DispatchQueue.main.async {
                        guard let self = self else { return }
                        if !alive {
                            if self.connectionState.isConnected {
                                self.connectionState = .reconnecting
                            } else if self.connectionState == .reconnecting {
                                self.connectionState = .pairedOffline
                                if self.currentDesktop?.remote != true { self.stopHeartbeat() }
                            }
                        } else {
                            if self.connectionState == .reconnecting || (self.currentDesktop?.remote == true && self.connectionState == .pairedOffline) {
                                self.connectionState = self.currentDesktop?.remote == true ? .connectedRemote : .connectedLocal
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
        guard !transfers.isEmpty else { generationMessage = "Transfer photos before starting generation."; return }
        generationRunning = true; generationProgress = 0; generationMessage = "Submitting to desktop…"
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
                    if state == "completed" { generationMessage = "Completed. Open the result on the desktop."; return }
                    if state == "failed" || state == "unknown" { generationMessage = status["error"] as? String ?? "Progress unavailable. Check the desktop."; return }
                    try await Task.sleep(nanoseconds: 3_000_000_000)
                }
            } catch is CancellationError { }
            catch { generationMessage = error.localizedDescription + " Check the desktop before starting another job." }
        }
    }

    // MARK: - Queue & Upload

    @MainActor public func beginNewBatch() {
        guard !generationRunning, !uploadQueue.contains(where: { $0.status == .uploading }) else { return }
        uploadQueue.removeAll(); verifiedTransfers.removeAll()
        generationMessage = ""; generationProgress = 0
    }
    
    public func enqueuePhoto(fileURL: URL, filename: String, metadata: CapturedFrameMetadata?) {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let digest = SHA256.hash(data: data)
        let sha256String = digest.compactMap { String(format: "%02x", $0) }.joined()
        
        let item = TransferQueueItem(
            localFileURL: fileURL,
            filename: filename,
            checksumSha256: sha256String,
            status: .pending,
            metadata: metadata
        )
        
        DispatchQueue.main.async {
            self.uploadQueue.append(item)
            self.processNextQueueItem()
        }
    }
    
    public func processNextQueueItem() {
        if currentDesktop?.remote == true && uploadQueue.contains(where: { $0.status == .uploading }) { return }
        guard connectionState.isConnected,
              let desktop = currentDesktop,
              let index = uploadQueue.firstIndex(where: { $0.status == .pending }) else {
            return
        }
        
        uploadQueue[index].status = .uploading
        let item = uploadQueue[index]

        if desktop.remote == true {
            Task {
                var failure: String?
                var transfer: String?
                do { transfer = try await RemotePairingClient.upload(data: Data(contentsOf: item.localFileURL), name: item.filename) }
                catch { failure = error.localizedDescription }
                let completedTransfer = transfer
                let completedFailure = failure
                await MainActor.run {
                    guard self.currentDesktop?.deviceId == desktop.deviceId else { return }
                    guard let i = self.uploadQueue.firstIndex(where: { $0.id == item.id }) else { return }
                    if let transfer = completedTransfer { self.verifiedTransfers[item.id] = transfer }
                    self.uploadQueue[i].status = completedFailure == nil ? .uploadedAndVerified : .failed
                    self.uploadQueue[i].progress = completedFailure == nil ? 1.0 : 0
                    self.uploadQueue[i].errorMessage = completedFailure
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
        request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        request.setValue(item.filename, forHTTPHeaderField: "x-genie-filename")
        request.setValue(item.checksumSha256, forHTTPHeaderField: "x-genie-checksum-sha256")
        request.setValue(item.id, forHTTPHeaderField: "x-genie-photo-id")
        
        let task = urlSession.uploadTask(with: request, from: fileData) { [weak self] _, response, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard let currentIndex = self.uploadQueue.firstIndex(where: { $0.id == item.id }) else { return }
                
                if let httpResp = response as? HTTPURLResponse, (200...299).contains(httpResp.statusCode) {
                    self.uploadQueue[currentIndex].status = .uploadedAndVerified
                    self.uploadQueue[currentIndex].progress = 1.0
                } else {
                    self.uploadQueue[currentIndex].status = .failed
                    self.uploadQueue[currentIndex].errorMessage = error?.localizedDescription ?? "Server rejected image"
                }
                self.processNextQueueItem()
            }
        }
        task.resume()
    }
}
