package com.genie3d.companion.ar

import com.genie3d.companion.data.CameraPose
import com.google.ar.core.Camera
import com.google.ar.core.Frame
import com.google.ar.core.Pose
import com.google.ar.core.TrackingState
import kotlin.math.*

interface OrbitScanCallback {
    fun onAutoCaptureTriggered(frame: Frame, pose: CameraPose)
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

    private var lastCapturedPose: Pose? = null
    private var lastTimestampNs: Long = 0
    private var previousTranslation: FloatArray? = null
    private var objectCenter: FloatArray? = null

    fun reset() {
        lastCapturedPose = null
        lastTimestampNs = 0
        previousTranslation = null
        objectCenter = null
        coveredSectors.clear()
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
                callback.onCoverageUpdated(coveredSectors, totalSectors)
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
}
