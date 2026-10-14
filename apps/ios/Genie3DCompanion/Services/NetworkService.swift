import Foundation
import CryptoKit

public final class NetworkService: ObservableObject {
    public static let shared = NetworkService()
    
    @Published public var connectionState: ConnectionState = .unpaired
    @Published public var currentDesktop: PairedDesktop?
    @Published public var uploadQueue: [TransferQueueItem] = []
    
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
                guard let self = self else { return }
                if isAlive {
                    self.connectionState = .connectedLocal
                    self.startHeartbeat()
                    self.processNextQueueItem()
                } else {
                    self.connectionState = .pairedOffline
                }
            }
        }
    }
    
    public func checkHeartbeat(completion: @escaping (Bool) -> Void) {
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
                            if self.connectionState == .connectedLocal {
                                self.connectionState = .reconnecting
                            } else if self.connectionState == .reconnecting {
                                self.connectionState = .pairedOffline
                                self.stopHeartbeat()
                            }
                        } else {
                            if self.connectionState == .reconnecting {
                                self.connectionState = .connectedLocal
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
    
    // MARK: - Queue & Upload
    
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
        guard connectionState.isConnected,
              let desktop = currentDesktop,
              let index = uploadQueue.firstIndex(where: { $0.status == .pending }) else {
            return
        }
        
        uploadQueue[index].status = .uploading
        let item = uploadQueue[index]
        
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
