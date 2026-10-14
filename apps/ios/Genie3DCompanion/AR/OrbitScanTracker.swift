import Foundation
import ARKit
import simd

public protocol OrbitScanDelegate: AnyObject {
    func orbitScanDidTriggerAutoCapture(frame: ARFrame, pose: CameraPose, intrinsics: CameraIntrinsics)
    func orbitScanDidUpdateCoverage(coveredAngles: Set<Int>, totalSectors: Int)
    func orbitScanTrackingStateChanged(isTrackingReady: Bool, reason: String)
}

public final class OrbitScanTracker: NSObject, ARSessionDelegate, ObservableObject {
    public weak var delegate: OrbitScanDelegate?
    
    // Configuration thresholds
    public var minDistanceDelta: Float = 0.15 // 15 cm displacement
    public var minAngleDelta: Float = 12.0 * (.pi / 180.0) // 12 degrees rotation
    public var maxVelocityThreshold: Float = 0.4 // Max 0.4 m/s to prevent motion blur
    
    // 36 sectors of 10 degrees each
    public let totalSectors: Int = 36
    @Published public private(set) var coveredSectors: Set<Int> = []
    @Published public private(set) var isAutoShutterEnabled: Bool = true
    @Published public private(set) var objectCenter: simd_float3?
    
    private var lastCapturedPosition: simd_float3?
    private var lastCapturedOrientation: simd_quatf?
    private var lastTimestamp: TimeInterval = 0
    private var previousPosition: simd_float3?
    private var isCalibrated: Bool = false
    
    public override init() {
        super.init()
    }
    
    public func resetSession() {
        lastCapturedPosition = nil
        lastCapturedOrientation = nil
        objectCenter = nil
        coveredSectors.removeAll()
        isCalibrated = false
    }
    
    public func setAutoShutter(enabled: Bool) {
        self.isAutoShutterEnabled = enabled
    }
    
    public func calibrateObjectCenter(at raycastPoint: simd_float3) {
        self.objectCenter = raycastPoint
        self.isCalibrated = true
    }
    
    // MARK: - ARSessionDelegate
    
    public func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let camera = frame.camera
        
        guard camera.trackingState == .normal else {
            let reason: String
            switch camera.trackingState {
            case .notAvailable:
                reason = "AR Tracking unavailable"
            case .limited(let lim):
                switch lim {
                case .initializing: reason = "Initializing tracking..."
                case .excessiveMotion: reason = "Too fast — slow down"
                case .insufficientFeatures: reason = "Point camera at textured surface"
                case .relocalizing: reason = "Relocalizing..."
                @unknown default: reason = "Tracking limited"
                }
            case .normal:
                reason = "Ready"
            }
            delegate?.orbitScanTrackingStateChanged(isTrackingReady: false, reason: reason)
            return
        }
        
        delegate?.orbitScanTrackingStateChanged(isTrackingReady: true, reason: "Tracking Optimal")
        
        let transform = camera.transform
        let currentPos = simd_make_float3(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z)
        let currentRot = simd_quatf(transform)
        let currentTime = frame.timestamp
        
        // Auto-estimate object center if not explicitly calibrated (1.0 meter in front of camera at start)
        if objectCenter == nil {
            let forward = -simd_make_float3(transform.columns.2.x, transform.columns.2.y, transform.columns.2.z)
            objectCenter = currentPos + simd_normalize(forward) * 1.0
        }
        
        // Calculate device velocity to prevent shutter during rapid swinging
        if let prevPos = previousPosition, lastTimestamp > 0 {
            let dt = Float(currentTime - lastTimestamp)
            if dt > 0.001 {
                let speed = simd_distance(currentPos, prevPos) / dt
                if speed > maxVelocityThreshold {
                    previousPosition = currentPos
                    lastTimestamp = currentTime
                    return // Device moving too fast, hold shutter to avoid blur
                }
            }
        }
        previousPosition = currentPos
        lastTimestamp = currentTime
        
        // Compute coverage angle relative to estimated object center
        if let center = objectCenter {
            let relativeVec = currentPos - center
            let azimuth = atan2(relativeVec.z, relativeVec.x) // -pi to pi
            var degrees = Int(azimuth * (180.0 / .pi))
            if degrees < 0 { degrees += 360 }
            let sectorIndex = (degrees / (360 / totalSectors)) % totalSectors
            
            if !coveredSectors.contains(sectorIndex) {
                coveredSectors.insert(sectorIndex)
                delegate?.orbitScanDidUpdateCoverage(coveredAngles: coveredSectors, totalSectors: totalSectors)
            }
        }
        
        // Auto-shutter delta motion evaluation
        guard isAutoShutterEnabled else { return }
        
        var shouldTrigger = false
        if let lastPos = lastCapturedPosition, let lastRot = lastCapturedOrientation {
            let displacement = simd_distance(currentPos, lastPos)
            let angleChange = 2.0 * acos(min(1.0, abs(simd_dot(currentRot, lastRot))))
            
            if displacement >= minDistanceDelta || angleChange >= minAngleDelta {
                shouldTrigger = true
            }
        } else {
            // First frame in orbit
            shouldTrigger = true
        }
        
        if shouldTrigger {
            lastCapturedPosition = currentPos
            lastCapturedOrientation = currentRot
            
            let intrinsicsMatrix = camera.intrinsics
            let intrinsics = CameraIntrinsics(
                fx: intrinsicsMatrix[0, 0],
                fy: intrinsicsMatrix[1, 1],
                cx: intrinsicsMatrix[2, 0],
                cy: intrinsicsMatrix[2, 1]
            )
            let pose = CameraPose(position: currentPos, orientation: currentRot, isEstimated: true, confidence: "high")
            
            delegate?.orbitScanDidTriggerAutoCapture(frame: frame, pose: pose, intrinsics: intrinsics)
        }
    }
}
