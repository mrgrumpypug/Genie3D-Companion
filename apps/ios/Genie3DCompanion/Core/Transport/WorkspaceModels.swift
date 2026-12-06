import Foundation

public enum WorkspaceProtocolLimits {
    public static let snapshotMaxBytes = 32_768
    public static let preview3DMaxBytes = 3_670_016
    public static let preview3DDCChunkBytes = 24_576
    public static let preview3DRelayChunkBytes = 12_288
    public static let listDefaultLimit = 20
    public static let listMaxLimit = 40
}

public enum PreviewLightingPreset: String, Codable, CaseIterable, Sendable {
    case studio
    case soft
    case dramatic

    public var displayName: String {
        switch self {
        case .studio: return "Studio"
        case .soft: return "Soft"
        case .dramatic: return "Dramatic"
        }
    }
}

public enum PreviewMaterialPreset: String, Codable, CaseIterable, Sendable {
    case original
    case clay
    case matte
    case gloss

    public var displayName: String {
        switch self {
        case .original: return "Original"
        case .clay: return "Clay"
        case .matte: return "Matte"
        case .gloss: return "Gloss"
        }
    }
}

public struct PreviewEditState: Codable, Equatable, Sendable {
    public var pitchDeg: Double
    public var yawDeg: Double
    public var rollDeg: Double
    public var autoLeveled: Bool
    public var textures: Bool
    public var wireframe: Bool
    public var spin: Bool
    public var lighting: PreviewLightingPreset
    public var materialPreset: PreviewMaterialPreset
    public var tintHex: String?

    public init(
        pitchDeg: Double = 0,
        yawDeg: Double = 0,
        rollDeg: Double = 0,
        autoLeveled: Bool = false,
        textures: Bool = true,
        wireframe: Bool = false,
        spin: Bool = false,
        lighting: PreviewLightingPreset = .studio,
        materialPreset: PreviewMaterialPreset = .original,
        tintHex: String? = nil
    ) {
        self.pitchDeg = pitchDeg
        self.yawDeg = yawDeg
        self.rollDeg = rollDeg
        self.autoLeveled = autoLeveled
        self.textures = textures
        self.wireframe = wireframe
        self.spin = spin
        self.lighting = lighting
        self.materialPreset = materialPreset
        self.tintHex = tintHex
    }

    public static let defaultState = PreviewEditState()

    public var isValid: Bool {
        (-360.0...360.0).contains(pitchDeg)
            && (-360.0...360.0).contains(yawDeg)
            && (-360.0...360.0).contains(rollDeg)
            && (tintHex == nil || tintHex?.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil)
    }
}

public struct Preview3DFallbackRef: Codable, Equatable, Sendable {
    public let sha256: String
    public let size: Int
    public let triangles: Int
}

public struct Preview3DMetadata: Codable, Equatable, Sendable {
    public let id: String
    public let revision: Int
    public let sha256: String
    public let size: Int
    public let triangles: Int
    public let format: String
    public let gridSize: Int?
    public let cellPx: Int?
    public let hasNormals: Bool?
    public let fallbackGlb: Preview3DFallbackRef?
    public let maxEdgePx: Int?
    public let editState: PreviewEditState

    public init(
        id: String,
        revision: Int,
        sha256: String,
        size: Int,
        triangles: Int,
        format: String = "glb",
        gridSize: Int? = nil,
        cellPx: Int? = nil,
        hasNormals: Bool? = nil,
        fallbackGlb: Preview3DFallbackRef? = nil,
        maxEdgePx: Int? = nil,
        editState: PreviewEditState = .defaultState
    ) {
        self.id = id
        self.revision = revision
        self.sha256 = sha256
        self.size = size
        self.triangles = triangles
        self.format = format
        self.gridSize = gridSize
        self.cellPx = cellPx
        self.hasNormals = hasNormals
        self.fallbackGlb = fallbackGlb
        self.maxEdgePx = maxEdgePx
        self.editState = editState
    }

    public var isValid: Bool {
        !id.isEmpty
            && id.count <= 128
            && revision >= 0
            && sha256.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil
            && (1...WorkspaceProtocolLimits.preview3DMaxBytes).contains(size)
            && triangles >= 0
            && (format == "glb" || format == "octa_atlas_v1")
            && (gridSize == nil || (4...32).contains(gridSize ?? 0))
            && (cellPx == nil || (32...1024).contains(cellPx ?? 0))
            && (maxEdgePx == nil || (maxEdgePx ?? 0) > 0)
            && editState.isValid
    }
}

public struct HostHardwareTelemetry: Codable, Equatable, Sendable {
    public let headless: Bool
    public let cpuPct: Double
    public let ramUsedMb: Int
    public let ramTotalMb: Int
    public let gpuPct: Double?
    public let vramUsedMb: Int?
    public let vramTotalMb: Int?
    public let gpuName: String?
}

public struct TelemetryJobSnapshot: Codable, Equatable, Sendable {
    public let id: String
    public let state: String
    public let stage: String
    public let progress: Double
    public let step: Int?
    public let totalSteps: Int?
    public let etaSec: Int?
    public let error: String?
}

public struct TelemetryQueueSnapshot: Codable, Equatable, Sendable {
    public let pending: Int
    public let running: Int
}

public struct TelemetryPreviewReady: Codable, Equatable, Sendable {
    public let id: String
    public let sha256: String
    public let format: String
    public let size: Int
    public let revision: Int
    public let gridSize: Int?
    public let hasNormals: Bool?
}

public struct RemoteTelemetrySnapshot: Codable, Equatable, Sendable {
    public let ts: Int64
    public let workspaceRev: String
    public let sessionMode: String
    public let host: HostHardwareTelemetry
    public let job: TelemetryJobSnapshot?
    public let queue: TelemetryQueueSnapshot
    public let previewReady: TelemetryPreviewReady?
}

public enum PreviewEditPayload: Equatable, Sendable {
    case rotateX(degrees: Double)
    case rotateY(degrees: Double)
    case rotateZ(degrees: Double)
    case autoLevel
    case resetOrientation
    case toggleTextures(enabled: Bool? = nil)
    case toggleWireframe(enabled: Bool? = nil)
    case toggleSpin(enabled: Bool? = nil)
    case setLighting(PreviewLightingPreset)
    case setMaterial(PreviewMaterialPreset, tintHex: String? = nil)

    private struct WirePayload: Encodable {
        let op: String
        let degrees: Double?
        let enabled: Bool?
        let lighting: PreviewLightingPreset?
        let materialPreset: PreviewMaterialPreset?
        let tintHex: String?
    }

    public func jsonString() throws -> String {
        let wire: WirePayload
        switch self {
        case .rotateX(let degrees):
            wire = WirePayload(op: "rotate_x", degrees: Self.clampAngle(degrees), enabled: nil, lighting: nil, materialPreset: nil, tintHex: nil)
        case .rotateY(let degrees):
            wire = WirePayload(op: "rotate_y", degrees: Self.clampAngle(degrees), enabled: nil, lighting: nil, materialPreset: nil, tintHex: nil)
        case .rotateZ(let degrees):
            wire = WirePayload(op: "rotate_z", degrees: Self.clampAngle(degrees), enabled: nil, lighting: nil, materialPreset: nil, tintHex: nil)
        case .autoLevel:
            wire = WirePayload(op: "auto_level", degrees: nil, enabled: nil, lighting: nil, materialPreset: nil, tintHex: nil)
        case .resetOrientation:
            wire = WirePayload(op: "reset_orientation", degrees: nil, enabled: nil, lighting: nil, materialPreset: nil, tintHex: nil)
        case .toggleTextures(let enabled):
            wire = WirePayload(op: "toggle_textures", degrees: nil, enabled: enabled, lighting: nil, materialPreset: nil, tintHex: nil)
        case .toggleWireframe(let enabled):
            wire = WirePayload(op: "toggle_wireframe", degrees: nil, enabled: enabled, lighting: nil, materialPreset: nil, tintHex: nil)
        case .toggleSpin(let enabled):
            wire = WirePayload(op: "toggle_spin", degrees: nil, enabled: enabled, lighting: nil, materialPreset: nil, tintHex: nil)
        case .setLighting(let preset):
            wire = WirePayload(op: "set_lighting", degrees: nil, enabled: nil, lighting: preset, materialPreset: nil, tintHex: nil)
        case .setMaterial(let preset, let tintHex):
            let validTint = Self.validatedTintHex(tintHex)
            wire = WirePayload(op: "set_material", degrees: nil, enabled: nil, lighting: nil, materialPreset: preset, tintHex: validTint)
        }
        let data = try JSONEncoder().encode(wire)
        guard data.count <= 1024, let text = String(data: data, encoding: .utf8) else {
            throw NSError(domain: "GenieWorkspace", code: 2, userInfo: [NSLocalizedDescriptionKey: "Preview edit payload exceeds 1024 bytes."])
        }
        return text
    }

    public func applyingOptimistically(to state: PreviewEditState) -> PreviewEditState {
        var next = state
        switch self {
        case .rotateX(let degrees):
            next.pitchDeg = Self.wrapAngle(next.pitchDeg + degrees)
            next.autoLeveled = false
        case .rotateY(let degrees):
            next.yawDeg = Self.wrapAngle(next.yawDeg + degrees)
        case .rotateZ(let degrees):
            next.rollDeg = Self.wrapAngle(next.rollDeg + degrees)
            next.autoLeveled = false
        case .autoLevel:
            next.autoLeveled = true
        case .resetOrientation:
            next.pitchDeg = 0
            next.yawDeg = 0
            next.rollDeg = 0
            next.autoLeveled = false
        case .toggleTextures(let enabled):
            next.textures = enabled ?? !next.textures
        case .toggleWireframe(let enabled):
            next.wireframe = enabled ?? !next.wireframe
        case .toggleSpin(let enabled):
            next.spin = enabled ?? !next.spin
        case .setLighting(let preset):
            next.lighting = preset
        case .setMaterial(let preset, let tintHex):
            next.materialPreset = preset
            next.tintHex = Self.validatedTintHex(tintHex)
        }
        return next
    }

    private static func validatedTintHex(_ tintHex: String?) -> String? {
        tintHex.flatMap {
            $0.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil ? $0 : nil
        }
    }

    private static func clampAngle(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(360, max(-360, value))
    }

    private static func wrapAngle(_ value: Double) -> Double {
        var v = value.truncatingRemainder(dividingBy: 360)
        if v > 180 { v -= 360 }
        if v < -180 { v += 360 }
        return v
    }
}

public struct WorkspaceInput: Codable, Identifiable, Equatable {
    public let id: String
    public let name: String
    public let selected: Bool
    public let role: String
    public let order: Int
    public let preview: String?
    public let previewData: String?

    public var imageData: Data? {
        guard let text = previewData, let comma = text.firstIndex(of: ",") else { return nil }
        return Data(base64Encoded: String(text[text.index(after: comma)...]))
    }
}

public struct WorkspaceOption: Codable, Identifiable, Equatable {
    public let id: String
    public let label: String
}

public enum WorkspaceValue: Codable, Equatable {
    case text(String)
    case number(Double)
    case bool(Bool)

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let boolean = try? value.decode(Bool.self) { self = .bool(boolean) }
        else if let number = try? value.decode(Double.self) { self = .number(number) }
        else { self = .text(try value.decode(String.self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .text(let s): try container.encode(s)
        case .number(let d): try container.encode(d)
        case .bool(let b): try container.encode(b)
        }
    }

    public var isNumber: Bool {
        if case .number = self { return true }
        return false
    }

    public var raw: Any {
        switch self {
        case .text(let value): return value
        case .number(let value): return value
        case .bool(let value): return value
        }
    }

    public var display: String {
        switch self {
        case .text(let value): return value
        case .number(let value): return String(format: "%g", value)
        case .bool(let value): return value ? "On" : "Off"
        }
    }
}

public struct WorkspaceField: Codable, Identifiable, Equatable {
    public let id: String
    public let label: String
    public let value: WorkspaceValue
    public let options: [WorkspaceOption]?
    public let min: Double?
    public let max: Double?
    public let step: Double?
    public let readOnly: Bool?
}

public struct WorkspaceAction: Codable, Identifiable, Equatable {
    public let id: String
    public let label: String
    public let enabled: Bool
    public let reason: String?
}

public struct WorkspaceJob: Codable, Equatable {
    public let id: String
    public let state: String
    public let progress: Double?
    public let stage: String?
    public let error: String?
}

public struct WorkspaceDownload: Codable, Equatable {
    public let id: String
    public let name: String
    public let size: Int
    public let sha256: String
}

public struct WorkspaceDocument: Codable, Identifiable, Equatable {
    public var id: String { revision }
    public let `protocol`: Int?
    public let revision: String
    public let project: String
    public let mode: String
    public let stage: String
    public let prompt: String
    public let inputs: [WorkspaceInput]
    public let fields: [WorkspaceField]
    public let actions: [WorkspaceAction]
    public let notice: String
    public let busy: Bool
    public let download: WorkspaceDownload?
    public let job: WorkspaceJob?
    public let preview3d: Preview3DMetadata?
    public let sessionMode: String?
    public let telemetry: RemoteTelemetrySnapshot?
}

public struct WorkspaceReply: Codable, Equatable {
    public let workspace: WorkspaceDocument
    public let pending: Bool?
    public let conflict: Bool?
    public let message: String?
}

public struct WorkspaceProjectSummary: Codable, Identifiable, Equatable {
    public let id: String
    public let name: String
    public let updatedAt: String
    public let photoCount: Int
    public let stage: String?
    public let mode: String?
    public let hasPreview3d: Bool?
    public let isActive: Bool?
    public let thumbnailAsset: String?
}

public struct WorkspaceProjectsReply: Codable, Equatable {
    public let projects: [WorkspaceProjectSummary]
    public let total: Int
    public let offset: Int
    public let limit: Int
    public let hasMore: Bool
}

public enum WorkspaceMediaKind: String, Codable, CaseIterable, Sendable {
    case image
    case mesh
    case concept
}

public struct WorkspaceMediaItem: Codable, Identifiable, Equatable {
    public let id: String
    public let name: String
    public let kind: WorkspaceMediaKind
    public let createdAt: String
    public let size: Int?
    public let preview: String?
    public let previewData: String?
    public let selected: Bool?

    public var imageData: Data? {
        guard let text = previewData, let comma = text.firstIndex(of: ",") else { return nil }
        return Data(base64Encoded: String(text[text.index(after: comma)...]))
    }
}

public struct WorkspaceMediaListReply: Codable, Equatable {
    public let items: [WorkspaceMediaItem]
    public let total: Int
    public let offset: Int
    public let limit: Int
    public let hasMore: Bool
}
