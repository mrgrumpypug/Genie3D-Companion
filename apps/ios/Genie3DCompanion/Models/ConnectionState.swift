import Foundation

public enum ConnectionState: String, Codable, Equatable {
    case unpaired = "Unpaired"
    case pairing = "Pairing"
    case pairedOffline = "Paired / Offline"
    case connecting = "Connecting"
    case authenticating = "Authenticating"
    case connectedLocal = "Connected Local"
    case connectedRemote = "Connected Remote"
    case reconnecting = "Reconnecting"
    case connectionFailed = "Connection Failed"
    case disconnected = "Disconnected"
    
    public var isConnected: Bool {
        return self == .connectedLocal || self == .connectedRemote
    }
}

public struct PairedDesktop: Codable, Identifiable, Equatable {
    public var id: String { deviceId }
    public let deviceId: String
    public var name: String
    public var endpoint: String
    public let fingerprint: String
    public let token: String
    public let pairedAt: Date
    public let remote: Bool?
    
    public init(deviceId: String, name: String, endpoint: String, fingerprint: String, token: String, pairedAt: Date = Date(), remote: Bool? = nil) {
        self.deviceId = deviceId
        self.name = name
        self.endpoint = endpoint
        self.fingerprint = fingerprint
        self.token = token
        self.pairedAt = pairedAt
        self.remote = remote
    }
}
