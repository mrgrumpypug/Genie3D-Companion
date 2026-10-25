import Foundation
import simd

public enum CaptureMode: String, Codable {
    case manual
    case orbitScan = "orbit_scan"
    case turntable
}

public struct CameraPose: Codable {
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

public struct CameraIntrinsics: Codable {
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
}

public struct CapturedFrameMetadata: Codable, Identifiable {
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
        isBlurry: Bool = false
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
    }
}

public enum TransferItemStatus: String, Codable {
    case pending
    case uploading
    case paused
    case cancelled
    case importing
    case uploadedAndVerified = "uploaded_and_verified"
    case failed
}

public struct TransferQueueItem: Identifiable {
    public let id: String
    public let localFileURL: URL
    public let filename: String
    public let checksumSha256: String
    public var status: TransferItemStatus
    public var progress: Double
    public var errorMessage: String?
    public let metadata: CapturedFrameMetadata?
    
    public init(
        id: String = UUID().uuidString,
        localFileURL: URL,
        filename: String,
        checksumSha256: String,
        status: TransferItemStatus = .pending,
        progress: Double = 0.0,
        errorMessage: String? = nil,
        metadata: CapturedFrameMetadata? = nil
    ) {
        self.id = id
        self.localFileURL = localFileURL
        self.filename = filename
        self.checksumSha256 = checksumSha256
        self.status = status
        self.progress = progress
        self.errorMessage = errorMessage
        self.metadata = metadata
    }
}
