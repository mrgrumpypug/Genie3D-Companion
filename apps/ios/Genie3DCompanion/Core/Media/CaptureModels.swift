import Foundation
import simd

public enum CaptureMode: String, Codable, Sendable {
    case manual
    case orbitScan = "orbit_scan"
    case turntable
}

public struct CameraPose: Codable, Sendable {
    public let position: [Float]     // [x, y, z]
    public let orientation: [Float]  // [qx, qy, qz, qw]
    public let isEstimated: Bool
    public let trackingConfidence: String

    public init(position: simd_float3, orientation: simd_quatf, isEstimated: Bool = true, confidence: String = "high") {
        self.position = [position.x, position.y, position.z]
        self.orientation = [orientation.vector.x, orientation.vector.y, orientation.vector.z, orientation.vector.w]
        self.isEstimated = isEstimated
        self.trackingConfidence = confidence
    }
}

public struct CameraIntrinsics: Codable, Sendable {
    public let focalLengthX: Float
    public let focalLengthY: Float
    public let principalPointX: Float
    public let principalPointY: Float

    public init(fx: Float, fy: Float, cx: Float, cy: Float) {
        self.focalLengthX = fx
        self.focalLengthY = fy
        self.principalPointX = cx
        self.principalPointY = cy
    }

    public func scaled(scaleX: Float, scaleY: Float) -> CameraIntrinsics {
        CameraIntrinsics(
            fx: focalLengthX * scaleX,
            fy: focalLengthY * scaleY,
            cx: principalPointX * scaleX,
            cy: principalPointY * scaleY
        )
    }
}

public struct CapturedFrameMetadata: Codable, Identifiable, Sendable {
    public var id: String { frameId }
    public let frameId: String
    public let filename: String
    public let timestampMs: Int64
    public let checksumSha256: String
    public let width: Int
    public let height: Int
    public let pose: CameraPose?
    public let intrinsics: CameraIntrinsics?
    public let laplacianVariance: Float?
    public let isBlurry: Bool
    public let uploadMode: UploadQualityMode?
    public let originalWidth: Int?
    public let originalHeight: Int?
    public let originalBytes: Int?
    public let encodedBytes: Int?
    public let exifBaked: Bool?

    public init(
        frameId: String = UUID().uuidString,
        filename: String,
        timestampMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        checksumSha256: String,
        width: Int,
        height: Int,
        pose: CameraPose? = nil,
        intrinsics: CameraIntrinsics? = nil,
        laplacianVariance: Float? = nil,
        isBlurry: Bool = false,
        uploadMode: UploadQualityMode? = nil,
        originalWidth: Int? = nil,
        originalHeight: Int? = nil,
        originalBytes: Int? = nil,
        encodedBytes: Int? = nil,
        exifBaked: Bool? = nil
    ) {
        self.frameId = frameId
        self.filename = filename
        self.timestampMs = timestampMs
        self.checksumSha256 = checksumSha256
        self.width = width
        self.height = height
        self.pose = pose
        self.intrinsics = intrinsics
        self.laplacianVariance = laplacianVariance
        self.isBlurry = isBlurry
        self.uploadMode = uploadMode
        self.originalWidth = originalWidth
        self.originalHeight = originalHeight
        self.originalBytes = originalBytes
        self.encodedBytes = encodedBytes
        self.exifBaked = exifBaked
    }
}

public enum TransferItemStatus: String, Codable, Sendable {
    case pending
    case waitingForConnection = "waiting_for_connection"
    case uploading
    case paused
    case cancelled
    case importing
    case uploadedAndVerified = "uploaded_and_verified"
    case failed

    public var displayLabel: String {
        switch self {
        case .pending: return "Queued"
        case .waitingForConnection: return "Waiting for connection"
        case .uploading: return "Uploading"
        case .paused: return "Paused"
        case .cancelled: return "Cancelled"
        case .importing: return "Importing on Desktop"
        case .uploadedAndVerified: return "Uploaded & Verified"
        case .failed: return "Failed"
        }
    }
}

public struct TransferQueueItem: Identifiable, Sendable {
    public let id: String
    public let localFileURL: URL
    public let filename: String
    public let checksumSha256: String
    public var status: TransferItemStatus
    public var progress: Double
    public var errorMessage: String?
    public let metadata: CapturedFrameMetadata?
    public let uploadMetadata: UploadImageMetadata?
    public let saveToLibrary: Bool

    public init(
        id: String = UUID().uuidString,
        localFileURL: URL,
        filename: String,
        checksumSha256: String,
        status: TransferItemStatus = .pending,
        progress: Double = 0.0,
        errorMessage: String? = nil,
        metadata: CapturedFrameMetadata? = nil,
        uploadMetadata: UploadImageMetadata? = nil,
        saveToLibrary: Bool = false
    ) {
        self.id = id
        self.localFileURL = localFileURL
        self.filename = filename
        self.checksumSha256 = checksumSha256
        self.status = status
        self.progress = progress
        self.errorMessage = errorMessage
        self.metadata = metadata
        self.uploadMetadata = uploadMetadata
        self.saveToLibrary = saveToLibrary
    }
}
