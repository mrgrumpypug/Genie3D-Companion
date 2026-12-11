import Foundation
import WebKit

// Internal transport only. Native SwiftUI and camera/AR interactions are preserved.
@MainActor final class PeerTransport: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let shared = PeerTransport()
    private var webView: WKWebView!
    private var ready = false
    private var locked = true
    private var lockRevision = 0
    private var startupError: String?
    private var httpsTasks: [String: Task<Void, Never>] = [:]
    private var previewStreams: [String: Data] = [:]
    var onUpload: ((String, String, Double) -> Void)?
    var onNumber: ((String) -> Void)?
    var onPush: ((String, [String: Any]) -> Void)?

    private override init() {
        super.init()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(self, name: "geniePeer")
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        guard let url = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "PeerAssets")
                ?? Bundle.main.url(forResource: "index", withExtension: "html") else {
            startupError = "The bundled peer engine is missing. Install the latest Companion build."
            return
        }
        webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let value = message.body as? [String: Any] else { return }
        if value["type"] as? String == "upload", let id = value["uploadId"] as? String {
            onUpload?(id, value["state"] as? String ?? "uploading", value["progress"] as? Double ?? 0)
            return
        }
        if value["type"] as? String == "ready" { ready = true }
        if value["type"] as? String == "sas", let number = value["number"] as? String { onNumber?(number) }
        if value["type"] as? String == "push", let topic = value["topic"] as? String, let data = value["data"] as? [String: Any] {
            onPush?(topic, data)
            return
        }
        if value["type"] as? String == "preview_chunk",
           let streamId = value["streamId"] as? String,
           let b64 = value["bytes"] as? String,
           let chunk = Data(base64Encoded: b64) {
            var buf = previewStreams[streamId] ?? Data()
            buf.append(chunk)
            previewStreams[streamId] = buf
            return
        }
        if value["type"] as? String == "https_cancel", let id = value["id"] as? String {
            httpsTasks.removeValue(forKey: id)?.cancel()
        }
        if value["type"] as? String == "https", let id = value["id"] as? String {
            guard !locked, httpsTasks.count < 16, httpsTasks[id] == nil else { return }
            httpsTasks[id] = Task { @MainActor in
                var result: [String: Any] = [:]
                var failure = ""
                do { result = try await PinnedHTTPS.request(value) } catch { failure = error.localizedDescription }
                self.httpsTasks.removeValue(forKey: id)
                _ = try? await self.webView.callAsyncJavaScript(
                    "window.geniePeer.resolveHttps(id, result, error)",
                    arguments: ["id": id, "result": result, "error": failure],
                    in: nil,
                    contentWorld: .page
                )
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        startupError = error.localizedDescription
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        startupError = error.localizedDescription
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        decisionHandler(navigationAction.request.url?.isFileURL == true ? .allow : .cancel)
    }

    func consumePreviewStream(_ streamId: String) -> Data? {
        previewStreams.removeValue(forKey: streamId)
    }

    func setLocked(_ value: Bool) {
        guard locked != value else { return }
        locked = value
        lockRevision += 1
        if value {
            for task in httpsTasks.values { task.cancel() }
            httpsTasks.removeAll()
            previewStreams.removeAll()
            if ready {
                webView.evaluateJavaScript("window.geniePeer.execute({action: 'lock'})", completionHandler: nil)
            }
        }
    }

    func execute(_ request: [String: Any]) async throws -> [String: Any] {
        let revision = lockRevision
        for _ in 0..<100 {
            if ready { break }
            if let failure = startupError {
                throw NSError(domain: "GeniePeer", code: 1, userInfo: [NSLocalizedDescriptionKey: failure])
            }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        guard (!locked && revision == lockRevision) || request["action"] as? String == "forget" else {
            throw NSError(domain: "GeniePeer", code: 4, userInfo: [NSLocalizedDescriptionKey: "Verify your device to reconnect."])
        }
        guard ready else {
            throw NSError(domain: "GeniePeer", code: 2, userInfo: [NSLocalizedDescriptionKey: "Peer engine did not start. Retry or reopen Companion."])
        }
        let response = try await webView.callAsyncJavaScript(
            "return await window.geniePeer.execute(request)",
            arguments: ["request": request],
            in: nil,
            contentWorld: .page
        )
        guard let result = response as? [String: Any] else {
            throw NSError(domain: "GeniePeer", code: 3, userInfo: [NSLocalizedDescriptionKey: "Invalid peer engine response."])
        }
        return result
    }
}
