import Foundation
import Combine

@MainActor
public final class RemoteTelemetryStore: ObservableObject {
    public static let shared = RemoteTelemetryStore()

    @Published public private(set) var latest: RemoteTelemetrySnapshot?
    @Published public private(set) var lastUpdatedAt: Date?
    @Published public private(set) var rttMs: Int?
    @Published public private(set) var lastPreviewReady: TelemetryPreviewReady?

    public var onWorkspaceRevisionChanged: ((String) -> Void)?
    public var onPreviewReady: ((TelemetryPreviewReady) -> Void)?

    private var lastObservedWorkspaceRev: String = ""

    private init() {}

    public func ingest(telemetry: RemoteTelemetrySnapshot, rttMs: Int? = nil) {
        self.latest = telemetry
        self.lastUpdatedAt = Date()
        if let rttMs {
            self.rttMs = rttMs
        }
        if let ready = telemetry.previewReady, ready.sha256 != lastPreviewReady?.sha256 {
            self.lastPreviewReady = ready
            onPreviewReady?(ready)
        }
        if !telemetry.workspaceRev.isEmpty && telemetry.workspaceRev != lastObservedWorkspaceRev {
            lastObservedWorkspaceRev = telemetry.workspaceRev
            onWorkspaceRevisionChanged?(telemetry.workspaceRev)
        }
    }

    public func ingestRawDictionary(_ dict: [String: Any], rttMs: Int? = nil) {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let decoded = try? JSONDecoder().decode(RemoteTelemetrySnapshot.self, from: data) else {
            return
        }
        ingest(telemetry: decoded, rttMs: rttMs)
    }

    public func ingestPush(topic: String, payload: [String: Any]) {
        if topic == "telemetry" {
            ingestRawDictionary(payload)
        } else if topic == "preview_ready",
                  let readyObj = payload["previewReady"] as? [String: Any],
                  let data = try? JSONSerialization.data(withJSONObject: readyObj),
                  let ready = try? JSONDecoder().decode(TelemetryPreviewReady.self, from: data) {
            if ready.sha256 != lastPreviewReady?.sha256 {
                lastPreviewReady = ready
                onPreviewReady?(ready)
            }
        } else if topic == "workspace_delta",
                  let rev = payload["workspaceRev"] as? String,
                  !rev.isEmpty,
                  rev != lastObservedWorkspaceRev {
            lastObservedWorkspaceRev = rev
            onWorkspaceRevisionChanged?(rev)
        }
    }

    public func markWorkspaceRevision(_ rev: String) {
        lastObservedWorkspaceRev = rev
    }

    public func reset() {
        latest = nil
        lastUpdatedAt = nil
        rttMs = nil
        lastPreviewReady = nil
        lastObservedWorkspaceRev = ""
    }
}
