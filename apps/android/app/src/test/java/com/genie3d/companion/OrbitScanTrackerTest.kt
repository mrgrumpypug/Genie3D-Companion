package com.genie3d.companion

import com.genie3d.companion.core.media.OrbitScanCallback
import com.genie3d.companion.core.media.OrbitScanTracker
import com.genie3d.companion.core.model.CameraPose
import com.google.ar.core.Frame
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class OrbitScanTrackerTest {
    @Test
    fun minimumSpacingRejection_suppressesSmallAngleAndDistanceMovements() {
        var captureCount = 0
        var lastPose: CameraPose? = null
        val tracker = OrbitScanTracker(object : OrbitScanCallback {
            override fun onAutoCaptureTriggered(frame: Frame?, pose: CameraPose) {
                captureCount++
                lastPose = pose
            }

            override fun onCoverageUpdated(coveredSectors: Set<Int>, totalSectors: Int) = Unit
            override fun onTrackingStateChanged(isReady: Boolean, reason: String) = Unit
        })

        // Initial pose triggers capture
        assertTrue(tracker.recordDevicePose(yawRad = 0f, pitchRad = 0f, distance = 1.0f))
        assertEquals(1, captureCount)
        assertEquals("sensor", lastPose?.trackingConfidence)

        // 2-degree yaw step (< 12 deg) and 2cm distance step (< 15cm) should be rejected
        val smallYaw = Math.toRadians(2.0).toFloat()
        assertFalse(tracker.recordDevicePose(yawRad = smallYaw, pitchRad = 0f, distance = 1.02f))
        assertEquals(1, captureCount)

        // 15-degree yaw step (>= 12 deg) triggers second capture
        val largeYaw = Math.toRadians(15.0).toFloat()
        assertTrue(tracker.recordDevicePose(yawRad = largeYaw, pitchRad = 0f, distance = 1.02f))
        assertEquals(2, captureCount)

        // 20cm radial distance step (>= 15cm) triggers third capture even with same angle
        assertTrue(tracker.recordDevicePose(yawRad = largeYaw, pitchRad = 0f, distance = 1.22f))
        assertEquals(3, captureCount)
    }

    @Test
    fun coverage36Sectors_progressAndCompletionAndReset() {
        var latestCoveredCount = 0
        var captures = 0
        val tracker = OrbitScanTracker(object : OrbitScanCallback {
            override fun onAutoCaptureTriggered(frame: Frame?, pose: CameraPose) {
                captures++
            }

            override fun onCoverageUpdated(coveredSectors: Set<Int>, totalSectors: Int) {
                latestCoveredCount = coveredSectors.size
            }

            override fun onTrackingStateChanged(isReady: Boolean, reason: String) = Unit
        })

        assertEquals(36, tracker.totalSectors)
        assertEquals(0f, tracker.progress, 0.0001f)
        assertFalse(tracker.isComplete)

        // Cover 30 sectors via sensor yaw sweep (every 10 degrees)
        for (i in 0 until 30) {
            val yaw = Math.toRadians(i * 10.0 + 1.0).toFloat()
            tracker.recordDevicePose(yawRad = yaw, pitchRad = 0f, distance = 1.0f)
        }
        assertEquals(30, latestCoveredCount)
        assertEquals(30f / 36f, tracker.progress, 0.001f)
        assertFalse(tracker.isComplete)

        // Finish remaining 6 sectors via manual steps
        for (i in 0 until 6) {
            tracker.recordManualStep()
        }
        assertEquals(36, tracker.coveredSectors.size)
        assertEquals(1f, tracker.progress, 0.0001f)
        assertTrue(tracker.isComplete)
        // 10° steps with 12° minAngleDelta trigger every 2nd step across 30 steps -> 15 captures
        assertEquals(15, captures)

        // Reset clears coverage and allows re-triggering at 0 deg
        tracker.reset()
        assertEquals(0, tracker.coveredSectors.size)
        assertEquals(0f, tracker.progress, 0.0001f)
        assertFalse(tracker.isComplete)
        assertTrue(tracker.recordDevicePose(yawRad = 0f, pitchRad = 0f, distance = 1.0f))
    }
}
