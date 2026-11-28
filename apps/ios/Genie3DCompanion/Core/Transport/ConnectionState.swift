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
        self == .connectedLocal || self == .connectedRemote
    }

    /// Maps `.connectionFailed` and `.disconnected` into recoverable offline semantics
    /// matching PWA `ConnectionStateMachine`, so UI and auto-reconnect never get stuck.
    public var isRecoverableOffline: Bool {
        switch self {
        case .pairedOffline, .reconnecting, .connectionFailed, .disconnected:
            return true
        default:
            return false
        }
    }

    public var userDisplayLabel: String {
        switch self {
        case .unpaired: return "Not Paired"
        case .pairing: return "Pairing"
        case .pairedOffline, .connectionFailed, .disconnected: return "Offline"
        case .connecting, .authenticating: return "Connecting"
        case .reconnecting: return "Reconnecting"
        case .connectedLocal: return "Local Wi-Fi"
        case .connectedRemote: return "Remote Connected"
        }
    }
}

public enum ConnectionRoute: String, Codable, Equatable, Sendable {
    case directP2P = "Direct P2P"
    case lanHTTPS = "LAN HTTPS"
    case encryptedRelay = "Encrypted Relay"
    case directLAN = "Local Wi-Fi"
    case offline = "Offline"

    public var isEncrypted: Bool {
        self != .directLAN && self != .offline
    }

    public var symbolName: String {
        switch self {
        case .directP2P: return "bolt.horizontal.circle.fill"
        case .lanHTTPS: return "lock.shield.fill"
        case .encryptedRelay: return "network.badge.shield.half.filled"
        case .directLAN: return "wifi"
        case .offline: return "wifi.slash"
        }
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

    public init(
        deviceId: String,
        name: String,
        endpoint: String,
        fingerprint: String,
        token: String,
        pairedAt: Date = Date(),
        remote: Bool? = nil
    ) {
        self.deviceId = deviceId
        self.name = name
        self.endpoint = endpoint
        self.fingerprint = fingerprint
        self.token = token
        self.pairedAt = pairedAt
        self.remote = remote
    }
}
