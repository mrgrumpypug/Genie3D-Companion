import Foundation
import CryptoKit

public struct RemotePairingRecord: Codable {
    let service: String
    let deviceId: String
    let deviceToken: String
    let privateKey: String
    let desktopPublicKey: String
}

// Wire format matches packages/pairing-client/client.ts; secret record stays in Keychain.
public enum RemotePairingClient {
    private static let storageID = "genie-remote-v2"
    static var configuredService: String { Bundle.main.object(forInfoDictionaryKey: "GeniePairingServiceURL") as? String ?? "" }
    static func load() -> RemotePairingRecord? {
        guard let text = KeychainManager.shared.loadToken(forDeviceId: storageID), let data = text.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(RemotePairingRecord.self, from: data)
    }
    private static let peerStorageID = "genie-peer-v1"
    private static let knownStorageID = "genie-known-computer-v1"
    private static func peerRecord() -> [String: Any]? {
        guard let text = KeychainManager.shared.loadToken(forDeviceId: peerStorageID), let data = text.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
    static func knownComputer() -> [String: Any]? {
        if let record = peerRecord(),
           let service = record["service"] as? String,
           let desktopPublicKey = record["desktopPublicKey"] as? String {
            var known: [String: Any] = ["service": service, "desktopPublicKey": desktopPublicKey]
            if let tlsPin = record["tlsPin"] as? String, !tlsPin.isEmpty { known["tlsPin"] = tlsPin }
            return known
        }
        guard let text = KeychainManager.shared.loadToken(forDeviceId: knownStorageID), let data = text.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
    static func forget() {
        KeychainManager.shared.deleteToken(forDeviceId: storageID)
        KeychainManager.shared.deleteToken(forDeviceId: peerStorageID)
        Task { @MainActor in _ = try? await PeerTransport.shared.execute(["action": "forget"]) }
    }
    private static func error(_ message: String) -> NSError { NSError(domain: "GeniePairing", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    private static let legacyTransportEnabled = false
    private static func request(_ service: String, _ path: String, _ token: String = "", _ body: [String: Any]? = nil, _ method: String? = nil) async throws -> [String: Any] {
        guard legacyTransportEnabled else { throw error("Relay transports are disabled. Pair directly with your computer again.") }
        guard let base = URL(string: service), base.scheme == "https", base.host != nil, base.user == nil, base.password == nil,
              base.query == nil, base.fragment == nil, base.path.isEmpty || base.path == "/", let url = URL(string: service.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path) else { throw error("Hosted pairing URL is not configured.") }
        var req = URLRequest(url: url); req.timeoutInterval = 15
        req.httpMethod = method ?? (body == nil ? "GET" : "POST")
        if !token.isEmpty { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body = body { req.setValue("application/json", forHTTPHeaderField: "Content-Type"); req.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, response) = try await URLSession.shared.data(for: req)
        let result = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw error(result["error"] as? String ?? "Pairing service unavailable.") }
        return result
    }
    static func pair(code: String, onNumber: @escaping (String) -> Void) async throws -> PairedDesktop {
        let record = try await pairPeer(code: code, onNumber: onNumber)
        return PairedDesktop(deviceId: record["deviceId"] as? String ?? "", name: "Genie3D Desktop", endpoint: record["service"] as? String ?? "", fingerprint: record["desktopPublicKey"] as? String ?? "", token: "", remote: true)
    }
    private static func pairLegacy(code: String, onNumber: @escaping (String) -> Void) async throws -> PairedDesktop {
        if configuredService.isEmpty {
            let record = try await pairPeer(code: code, onNumber: onNumber)
            return PairedDesktop(deviceId: record["deviceId"] as? String ?? "", name: "Genie3D Desktop", endpoint: record["service"] as? String ?? "", fingerprint: record["desktopPublicKey"] as? String ?? "", token: "", remote: true)
        }
        let own = P256.KeyAgreement.PrivateKey()
        let reply = try await request(configuredService, "/v2/requests", "", ["code": code, "deviceName": "Companion iOS", "publicKey": own.publicKey.x963Representation.base64EncodedString()])
        guard let id = reply["requestId"] as? String, let token = reply["deviceToken"] as? String,
              let peer = reply["desktopPublicKey"] as? String, let expiry = reply["expiresAt"] as? Double,
              let publicData = Data(base64Encoded: peer) else { throw error("Invalid pairing response.") }
        let shared = try own.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PublicKey(x963Representation: publicData))
        var sasData = shared.withUnsafeBytes { Data($0) }; sasData.append(Data("genie3d-v2:sas:\(id)".utf8))
        let digest = Array(SHA256.hash(data: sasData))
        let n = (UInt32(digest[0]) << 24) | (UInt32(digest[1]) << 16) | (UInt32(digest[2]) << 8) | UInt32(digest[3])
        let number = String(format: "%06u", n % 1000000)
        await MainActor.run { onNumber(number) }
        while Date().timeIntervalSince1970 * 1000 < expiry {
            try Task.checkCancellation()
            let state = try await request(configuredService, "/v2/requests/\(id)", token)
            if state["status"] as? String == "approved" {
                let record = RemotePairingRecord(service: configuredService, deviceId: id, deviceToken: token, privateKey: own.rawRepresentation.base64EncodedString(), desktopPublicKey: peer)
                let encoded = try JSONEncoder().encode(record)
                guard KeychainManager.shared.saveToken(String(decoding: encoded, as: UTF8.self), forDeviceId: storageID) else { throw error("Could not remember paired device securely.") }
                return PairedDesktop(deviceId: id, name: "Genie3D Desktop", endpoint: configuredService, fingerprint: peer, token: "", remote: true)
            }
            if state["status"] as? String != "pending" { throw error("Desktop declined pairing.") }
            try await Task.sleep(nanoseconds: 1_500_000_000)
        }
        throw error("Pairing code expired.")
    }
    @MainActor private static func pairPeer(code: String, onNumber: @escaping (String) -> Void) async throws -> [String: Any] {
        PeerTransport.shared.onNumber = onNumber
        defer { PeerTransport.shared.onNumber = nil }
        var payload: [String: Any] = ["action": "pair", "code": code]
        if let known = knownComputer() { payload["known"] = known }
        let record = try await PeerTransport.shared.execute(payload)
        let service = record["service"] as? String ?? ""
        guard (service.hasPrefix("direct:https://") || service == "peer://genie3d-v1"), record["identity"] != nil, record["deviceId"] is String, record["desktopPublicKey"] is String else { throw error("Invalid peer identity.") }
        let text = String(decoding: try JSONSerialization.data(withJSONObject: record), as: UTF8.self)
        guard KeychainManager.shared.saveToken(text, forDeviceId: peerStorageID) else { throw error("Could not securely remember this phone.") }
        if service.hasPrefix("direct:https://") {
            var known: [String: Any] = [
                "service": service,
                "desktopPublicKey": record["desktopPublicKey"] as? String ?? ""
            ]
            if let tlsPin = record["tlsPin"] as? String, !tlsPin.isEmpty { known["tlsPin"] = tlsPin }
            if let knownData = try? JSONSerialization.data(withJSONObject: known) {
                _ = KeychainManager.shared.saveToken(String(decoding: knownData, as: UTF8.self), forDeviceId: knownStorageID)
            }
        }
        return record
    }
    private static func peerCommand(_ value: [String: Any]) async throws -> [String: Any] {
        guard let record = peerRecord() else { throw error("Pair this phone again.") }
        return try await PeerTransport.shared.execute(["action": "command", "record": record, "command": value])
    }
    static func download(_ file: WorkspaceDownload) async throws -> Data {
        guard let record = peerRecord() else { throw error("Secure Companion pairing is required.") }
        let metadata = try JSONSerialization.jsonObject(with: JSONEncoder().encode(file))
        let reply = try await PeerTransport.shared.execute(["action": "download", "record": record, "download": metadata])
        guard let text = reply["bytes"] as? String, let data = Data(base64Encoded: text), data.count == file.size else { throw error("The downloaded GLB is incomplete.") }
        return data
    }
    static func workspace(_ value: [String: Any]) async throws -> [String: Any] {
        guard let record = peerRecord() else { throw error("Pair with Companion 2.0 to synchronize the workspace.") }
        return try await PeerTransport.shared.execute(["action": "workspace", "record": record, "command": value])
    }
    static func heartbeat() async -> Bool {
        if peerRecord() != nil { let reply = try? await peerCommand(["type": "ping", "directOnly": true]); return reply?["connected"] as? Bool == true }
        guard let record = load(), let reply = try? await command(record, ["type": "ping", "directOnly": true]) else { return false }
        return reply["connected"] as? Bool == true
    }
    private static func cryptKey(_ record: RemotePairingRecord, _ direction: String) throws -> SymmetricKey {
        guard let own = Data(base64Encoded: record.privateKey), let peer = Data(base64Encoded: record.desktopPublicKey) else { throw error("Invalid remembered pairing.") }
        let shared = try P256.KeyAgreement.PrivateKey(rawRepresentation: own).sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PublicKey(x963Representation: peer))
        return shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(record.deviceId.utf8), sharedInfo: Data("genie3d-v2:\(direction)".utf8), outputByteCount: 32)
    }
    @discardableResult
    private static func command(_ record: RemotePairingRecord, _ value: [String: Any]) async throws -> [String: Any] {
        let id = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let aad = Data("genie3d-v2:\(record.deviceId):\(id):request".utf8)
        var timestamped = value; timestamped["sentAt"] = Int64(Date().timeIntervalSince1970 * 1000)
        let packed = try AES.GCM.seal(JSONSerialization.data(withJSONObject: timestamped), using: cryptKey(record, "request"), authenticating: aad)
        guard let payload = packed.combined else { throw error("Could not encrypt transfer.") }
        let path = "/v2/devices/\(record.deviceId)/messages"
        _ = try await request(record.service, path, record.deviceToken, ["id": id, "payload": payload.base64EncodedString()])
        let deadline = Date().addingTimeInterval(value["type"] as? String == "ping" ? 15 : 90)
        while Date() < deadline {
            let reply = try await request(record.service, "\(path)/\(id)", record.deviceToken)
            if let text = reply["payload"] as? String, let encrypted = Data(base64Encoded: text) {
                let decoded = try AES.GCM.open(AES.GCM.SealedBox(combined: encrypted), using: cryptKey(record, "response"), authenticating: Data("genie3d-v2:\(record.deviceId):\(id):response".utf8))
                let result = try JSONSerialization.jsonObject(with: decoded) as? [String: Any]
                _ = try await request(record.service, "\(path)/\(id)", record.deviceToken, nil, "DELETE")
                if let failure = result?["error"] as? String { throw error(failure) }
                guard let result = result else { throw error("Invalid desktop response.") }
                return result
            }
            try await Task.sleep(nanoseconds: 750_000_000)
        }
        throw error("Desktop did not respond. Keep Genie 3D open and try again.")
    }
    static func startGeneration(transfers: [String]) async throws -> String {
        let result: [String: Any]
        if peerRecord() != nil { result = try await peerCommand(["type": "start_generation", "transfers": transfers]) }
        else { guard let record = load() else { throw error("Pair this phone again.") }; result = try await command(record, ["type": "start_generation", "transfers": transfers]) }
        guard let id = result["jobId"] as? String, !id.isEmpty else { throw error("Desktop did not confirm a generation job.") }
        return id
    }
    static func jobStatus(id: String) async throws -> [String: Any] {
        if peerRecord() != nil { return try await peerCommand(["type": "job_status", "jobId": id]) }
        guard let record = load() else { throw error("Pair this phone again.") }
        return try await command(record, ["type": "job_status", "jobId": id])
    }
    static func controlUpload(_ id: String, _ action: String) async throws -> Bool {
        guard let record = peerRecord() else { throw error("Pair with Companion 2.0 for transfer controls.") }
        let reply = try await PeerTransport.shared.execute(["action": "upload_control", "record": record, "uploadId": id, "control": action])
        return reply["applied"] as? Bool == true
    }
    static func upload(data: Data, name: String, uploadId: String = UUID().uuidString) async throws -> String {
        if let record = peerRecord() {
            guard !data.isEmpty, data.count <= 32 * 1024 * 1024 else { throw error("Image must be at most 32 MiB.") }
            let receipt = try await PeerTransport.shared.execute(["action": "upload", "uploadId": uploadId, "record": record, "bytes": data.base64EncodedString(), "name": name])
            guard let transfer = receipt["transfer"] as? String else { throw error("Desktop did not verify this photo.") }; return transfer
        }
        guard let record = load() else { throw error("Pair this phone again.") }
        guard !data.isEmpty, data.count <= 32 * 1024 * 1024 else { throw error("Image must be at most 32 MiB.") }
        let transfer = UUID().uuidString
        let digest = Data(SHA256.hash(data: data)).base64EncodedString()
        _ = try await command(record, ["type": "begin", "transfer": transfer, "name": name, "mime": "image/jpeg", "size": data.count, "digest": digest])
        for offset in stride(from: 0, to: data.count, by: 393216) {
            try await command(record, ["type": "chunk", "transfer": transfer, "offset": offset, "bytes": data.subdata(in: offset..<min(offset + 393216, data.count)).base64EncodedString()])
        }
        let receipt = try await command(record, ["type": "finish", "transfer": transfer])
        guard receipt["stored"] as? Bool == true, receipt["transfer"] as? String == transfer else { throw error("Desktop did not confirm this photo.") }
        return transfer
    }
}
