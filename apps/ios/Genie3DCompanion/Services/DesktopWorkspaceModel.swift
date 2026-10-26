import Foundation

struct WorkspaceInput: Decodable, Identifiable {
    let id: String; let name: String; let selected: Bool; let role: String; let order: Int
    let previewData: String?
    var imageData: Data? { guard let text = previewData, let comma = text.firstIndex(of: ",") else { return nil }; return Data(base64Encoded: String(text[text.index(after: comma)...])) }
}
struct WorkspaceOption: Decodable, Identifiable { let id: String; let label: String }
enum WorkspaceValue: Decodable {
    case text(String), number(Double), bool(Bool)
    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let boolean = try? value.decode(Bool.self) { self = .bool(boolean) }
        else if let number = try? value.decode(Double.self) { self = .number(number) }
        else { self = .text(try value.decode(String.self)) }
    }
    var isNumber: Bool { if case .number = self { return true }; return false }
    var raw: Any { switch self { case .text(let value): return value; case .number(let value): return value; case .bool(let value): return value } }
    var display: String { switch self { case .text(let value): return value; case .number(let value): return String(format: "%g", value); case .bool(let value): return value ? "On" : "Off" } }
}
struct WorkspaceField: Decodable, Identifiable { let id: String; let label: String; let value: WorkspaceValue; let options: [WorkspaceOption]?; let min: Double?; let max: Double?; let step: Double?; let readOnly: Bool? }
struct WorkspaceAction: Decodable, Identifiable { let id: String; let label: String; let enabled: Bool; let reason: String? }
struct WorkspaceJob: Decodable { let id: String; let state: String; let progress: Double?; let stage: String?; let error: String? }
struct WorkspaceDownload: Codable { let id: String; let name: String; let size: Int; let sha256: String }
struct WorkspaceDocument: Decodable {
    let revision: String; let project: String; let mode: String; let stage: String; let prompt: String
    let inputs: [WorkspaceInput]; let fields: [WorkspaceField]; let actions: [WorkspaceAction]; let notice: String; let busy: Bool; let download: WorkspaceDownload?; let job: WorkspaceJob?
}
private struct WorkspaceReply: Decodable { let workspace: WorkspaceDocument; let pending: Bool?; let conflict: Bool?; let message: String? }

@MainActor final class DesktopWorkspaceModel: ObservableObject {
    static let shared = DesktopWorkspaceModel()
    @Published var workspace: WorkspaceDocument?
    @Published var message = "Connect to your desktop to review its workspace."
    @Published var downloading = false
    @Published var pending = false
    @Published var synchronized = false
    private var epoch = 0
    private var refreshing = false
    private var deviceID = ""
    func refresh() async {
        let network = NetworkService.shared
        guard let desktop = network.currentDesktop else { workspace = nil; deviceID = ""; synchronized = false; message = "Pair with your Genie3D desktop to review its workspace."; return }
        guard desktop.remote == true else { synchronized = false; message = "This older pairing supports photo transfers. Pair with the current desktop to synchronize its workspace."; return }
        guard network.connectionState.isConnected else { synchronized = false; message = "Connection lost. Desktop work may still be running."; return }
        guard !pending && !refreshing && !downloading else { return }
        if deviceID != desktop.deviceId { workspace = nil; deviceID = desktop.deviceId }
        let token = epoch
        refreshing = true; defer { refreshing = false }
        do {
            let result = try await RemotePairingClient.workspace(["type": "workspace_get"])
            guard epoch == token, NetworkService.shared.currentDesktop?.deviceId == desktop.deviceId else { return }
            let reply = try JSONDecoder().decode(WorkspaceReply.self, from: JSONSerialization.data(withJSONObject: result))
            workspace = reply.workspace; synchronized = network.connectionState.isConnected; message = "Synchronized with desktop."
        } catch { synchronized = false; message = error.localizedDescription }
    }
    func download(_ file: WorkspaceDownload) async throws -> Data {
        guard !downloading else { throw NSError(domain: "GenieWorkspace", code: 1, userInfo: [NSLocalizedDescriptionKey: "A result is already downloading."]) }
        downloading = true; message = "Downloading and verifying GLB…"; defer { downloading = false }
        return try await RemotePairingClient.download(file)
    }
    func send(_ command: [String: Any]) async {
        guard let current = workspace, synchronized, !pending, NetworkService.shared.connectionState.isConnected else { return }
        let device = NetworkService.shared.currentDesktop?.deviceId
        epoch += 1
        pending = true; message = "Awaiting desktop acknowledgement…"; defer { pending = false }
        var request = command
        request["revision"] = command["revision"] ?? current.revision; request["operationId"] = UUID().uuidString
        request["selectedIds"] = current.inputs.filter { $0.selected }.map { $0.id }
        do {
            let result = try await RemotePairingClient.workspace(request)
            guard NetworkService.shared.currentDesktop?.deviceId == device else { return }
            let reply = try JSONDecoder().decode(WorkspaceReply.self, from: JSONSerialization.data(withJSONObject: result))
            workspace = reply.workspace
            message = reply.conflict == true ? (reply.message ?? "Desktop changed. Review before applying your edit again.") : reply.pending == true ? "Desktop accepted; operation is running." : "Desktop acknowledged."
        } catch { synchronized = false; message = "\(error.localizedDescription) Refresh before trying again; the request may have reached desktop." }
    }
}
