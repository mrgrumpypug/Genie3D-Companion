package com.genie3d.companion.core.media

import com.genie3d.companion.core.model.CameraPose
import com.google.ar.core.Frame
import com.google.ar.core.Pose
import com.google.ar.core.TrackingState
import kotlin.math.abs
import kotlin.math.acos
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

interface OrbitScanCallback {
    fun onAutoCaptureTriggered(frame: Frame?, pose: CameraPose)
    fun onCoverageUpdated(coveredSectors: Set<Int>, totalSectors: Int)
    fun onTrackingStateChanged(isReady: Boolean, reason: String)
}

class OrbitScanTracker(private val callback: OrbitScanCallback) {
    var minDistanceDelta = 0.15f // 15 cm
    var minAngleDelta = (12.0 * Math.PI / 180.0).toFloat() // 12 degrees
    var maxVelocity = 0.4f // 0.4 m/s max to prevent motion blur

    val totalSectors = 36
    val coveredSectors = mutableSetOf<Int>()
    var isAutoShutterEnabled = true

    val progress: Float
        get() = (coveredSectors.size.toFloat() / totalSectors.toFloat()).coerceIn(0f, 1f)

    val isComplete: Boolean
        get() = coveredSectors.size >= totalSectors

    private var lastCapturedPose: Pose? = null
    private var lastTimestampNs: Long = 0
    private var previousTranslation: FloatArray? = null
    private var objectCenter: FloatArray? = null

    private var lastSensorYawRad: Float? = null
    private var lastSensorPitchRad: Float? = null
    private var lastSensorDistance: Float? = null

    fun reset() {
        lastCapturedPose = null
        lastTimestampNs = 0
        previousTranslation = null
        objectCenter = null
        lastSensorYawRad = null
        lastSensorPitchRad = null
        lastSensorDistance = null
        coveredSectors.clear()
    }

    fun recordDevicePose(yawRad: Float, pitchRad: Float, distance: Float = 1.0f): Boolean {
        callback.onTrackingStateChanged(true, "Sensor Orbit Tracking")
        var deg = Math.toDegrees(yawRad.toDouble()) % 360.0
        if (deg < 0.0) deg += 360.0
        val sector = ((deg / (360.0 / totalSectors)).toInt()) % totalSectors
        if (coveredSectors.add(sector)) {
            callback.onCoverageUpdated(coveredSectors.toSet(), totalSectors)
        }

        if (!isAutoShutterEnabled) return false

        val prevYaw = lastSensorYawRad
        val prevPitch = lastSensorPitchRad
        val prevDist = lastSensorDistance

        val shouldTrigger = if (prevYaw == null || prevPitch == null || prevDist == null) {
            true
        } else {
            val dYaw = shortestAngleRad(yawRad - prevYaw)
            val dPitch = abs(pitchRad - prevPitch)
            val angularDelta = sqrt(dYaw * dYaw + dPitch * dPitch)
            val distDelta = abs(distance - prevDist)
            angularDelta >= minAngleDelta || distDelta >= minDistanceDelta
        }

        if (shouldTrigger) {
            lastSensorYawRad = yawRad
            lastSensorPitchRad = pitchRad
            lastSensorDistance = distance

            val cosPitch = cos(pitchRad)
            val position = floatArrayOf(
                distance * cosPitch * cos(yawRad),
                distance * sin(pitchRad),
                distance * cosPitch * sin(yawRad)
            )
            val orientation = eulerToQuaternion(yawRad, pitchRad)
            val pose = CameraPose(
                position = position,
                orientation = orientation,
                isEstimated = true,
                trackingConfidence = "sensor"
            )
            callback.onAutoCaptureTriggered(null, pose)
            return true
        }
        return false
    }

    fun recordManualStep(): Int {
        val nextSector = (0 until totalSectors).firstOrNull { !coveredSectors.contains(it) }
        if (nextSector != null && coveredSectors.add(nextSector)) {
            callback.onCoverageUpdated(coveredSectors.toSet(), totalSectors)
        }
        return coveredSectors.size
    }

    fun onDrawFrame(frame: Frame) {
        val camera = frame.camera
        if (camera.trackingState != TrackingState.TRACKING) {
            callback.onTrackingStateChanged(false, "Tracking: ${camera.trackingState}")
            return
        }

        callback.onTrackingStateChanged(true, "Tracking Optimal")

        val currentPose = camera.pose
        val currentTranslation = currentPose.translation // [x, y, z]
        val currentRotation = currentPose.rotationQuaternion // [x, y, z, w]
        val currentTimestamp = frame.timestamp

        // Auto-estimate object center 1.0m ahead if not calibrated
        if (objectCenter == null) {
            val forward = currentPose.zAxis // negative z is forward in OpenGL/ARCore
            objectCenter = floatArrayOf(
                currentTranslation[0] - forward[0] * 1.0f,
                currentTranslation[1] - forward[1] * 1.0f,
                currentTranslation[2] - forward[2] * 1.0f
            )
        }

        // Velocity guard
        if (previousTranslation != null && lastTimestampNs > 0) {
            val dt = (currentTimestamp - lastTimestampNs) / 1_000_000_000.0f
            if (dt > 0.001f) {
                val dx = currentTranslation[0] - previousTranslation!![0]
                val dy = currentTranslation[1] - previousTranslation!![1]
                val dz = currentTranslation[2] - previousTranslation!![2]
                val speed = sqrt(dx * dx + dy * dy + dz * dz) / dt
                if (speed > maxVelocity) {
                    previousTranslation = currentTranslation
                    lastTimestampNs = currentTimestamp
                    return // Moving too fast, suppress shutter
                }
            }
        }
        previousTranslation = currentTranslation
        lastTimestampNs = currentTimestamp

        // Viewpoint sector calculation
        objectCenter?.let { center ->
            val rx = currentTranslation[0] - center[0]
            val rz = currentTranslation[2] - center[2]
            var deg = Math.toDegrees(atan2(rz.toDouble(), rx.toDouble())).toInt()
            if (deg < 0) deg += 360
            val sector = (deg / (360 / totalSectors)) % totalSectors
            if (coveredSectors.add(sector)) {
                callback.onCoverageUpdated(coveredSectors.toSet(), totalSectors)
            }
        }

        if (!isAutoShutterEnabled) return

        var shouldTrigger = false
        val last = lastCapturedPose
        if (last != null) {
            val dx = currentTranslation[0] - last.tx()
            val dy = currentTranslation[1] - last.ty()
            val dz = currentTranslation[2] - last.tz()
            val dist = sqrt(dx * dx + dy * dy + dz * dz)

            // Quaternion dot product
            val q1 = currentRotation
            val q2 = last.rotationQuaternion
            val dot = abs(q1[0] * q2[0] + q1[1] * q2[1] + q1[2] * q2[2] + q1[3] * q2[3])
            val angle = 2.0 * acos(min(1.0, dot.toDouble()))

            if (dist >= minDistanceDelta || angle >= minAngleDelta) {
                shouldTrigger = true
            }
        } else {
            shouldTrigger = true
        }

        if (shouldTrigger) {
            lastCapturedPose = currentPose
            val pose = CameraPose(
                position = currentTranslation,
                orientation = currentRotation,
                isEstimated = true,
                trackingConfidence = "high"
            )
            callback.onAutoCaptureTriggered(frame, pose)
        }
    }

    private fun shortestAngleRad(delta: Float): Float {
        var wrapped = delta % (2.0 * Math.PI).toFloat()
        if (wrapped > Math.PI) wrapped -= (2.0 * Math.PI).toFloat()
        if (wrapped < -Math.PI) wrapped += (2.0 * Math.PI).toFloat()
        return abs(wrapped)
    }

    private fun eulerToQuaternion(yawRad: Float, pitchRad: Float): FloatArray {
        val cy = cos(yawRad * 0.5f)
        val sy = sin(yawRad * 0.5f)
        val cp = cos(pitchRad * 0.5f)
        val sp = sin(pitchRad * 0.5f)
        return floatArrayOf(
            sp * cy, // qx
            sy * cp, // qy
            -sp * sy, // qz
            cp * cy  // qw
        )
    }
}
