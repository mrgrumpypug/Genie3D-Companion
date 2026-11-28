import Foundation
import Security
import CryptoKit

// A per-request trust scope; never installs a CA or changes WKWebView TLS policy.
final class PinnedHTTPS: NSObject, URLSessionTaskDelegate {
    private let pin: String
    private init(pin: String) { self.pin = pin }
    private static func failure(_ message: String) -> NSError {
        NSError(domain: "GeniePinnedHTTPS", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    static func request(_ value: [String: Any]) async throws -> [String: Any] {
        guard let raw = value["url"] as? String, let url = URL(string: raw), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil, url.path == "/companion/v1",
              let pin = value["pin"] as? String, pin.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil,
              let body = value["body"] as? [String: Any], let op = body["op"] as? String,
              ["pair", "status", "cancel", "command"].contains(op) else {
            throw failure("Invalid private connection request.")
        }
        let encoded = try JSONSerialization.data(withJSONObject: body)
        guard encoded.count <= 1_048_576 else { throw failure("Connection request is too large.") }
        let policy = PinnedHTTPS(pin: pin)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 40
        configuration.timeoutIntervalForResource = 45
        let session = URLSession(configuration: configuration, delegate: policy, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = encoded
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (stream, response) = try await session.bytes(for: request)
        var data = Data()
        for try await byte in stream {
            try Task.checkCancellation()
            guard data.count < 1_048_576 else { throw failure("Computer returned an oversized response.") }
            data.append(byte)
        }
        guard let result = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw failure("Invalid computer response.")
        }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw failure(result["error"] as? String ?? "Computer rejected this request.")
        }
        return result
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let certificate = SecTrustGetCertificateAtIndex(trust, 0) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        let digest = SHA256.hash(data: SecCertificateCopyData(certificate) as Data).map { String(format: "%02x", $0) }.joined()
        guard digest == pin else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        guard SecTrustSetPolicies(trust, SecPolicyCreateBasicX509()) == errSecSuccess,
              SecTrustSetAnchorCertificates(trust, [certificate] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
