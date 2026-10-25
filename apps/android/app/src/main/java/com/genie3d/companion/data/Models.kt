package com.genie3d.companion.data

import java.io.File
import java.util.UUID

enum class ConnectionState(val displayName: String) {
    UNPAIRED("Unpaired"),
    PAIRING("Pairing"),
    PAIRED_OFFLINE("Paired / Offline"),
    CONNECTING("Connecting"),
    AUTHENTICATING("Authenticating"),
    CONNECTED_LOCAL("Connected Local"),
    CONNECTED_REMOTE("Connected Remote"),
    RECONNECTING("Reconnecting"),
    CONNECTION_FAILED("Connection Failed"),
    DISCONNECTED("Disconnected");

    val isConnected: Boolean
        get() = this == CONNECTED_LOCAL || this == CONNECTED_REMOTE
}

data class PairedDesktop(
    val deviceId: String,
    val name: String,
    val endpoint: String,
    val fingerprint: String,
    val token: String,
    val pairedAtMs: Long = System.currentTimeMillis(),
    val remote: Boolean = false
)

data class CameraPose(
    val position: FloatArray,    // [x, y, z]
    val orientation: FloatArray, // [qx, qy, qz, qw]
    val isEstimated: Boolean = true,
    val trackingConfidence: String = "high"
)

data class CameraIntrinsics(
    val focalLengthX: Float,
    val focalLengthY: Float,
    val principalPointX: Float,
    val principalPointY: Float
)

data class CapturedFrameMetadata(
    val frameId: String = UUID.randomUUID().toString(),
    val filename: String,
    val timestampMs: Long = System.currentTimeMillis(),
    val checksumSha256: String,
    val width: Int,
    val height: Int,
    val pose: CameraPose? = null,
    val intrinsics: CameraIntrinsics? = null
)

enum class TransferStatus {
    PENDING,
    UPLOADING,
    PAUSED,
    CANCELLED,
    IMPORTING,
    UPLOADED_AND_VERIFIED,
    FAILED
}

data class TransferItem(
    val id: String = UUID.randomUUID().toString(),
    val localFile: File,
    val filename: String,
    val checksumSha256: String,
    var status: TransferStatus = TransferStatus.PENDING,
    var progress: Float = 0f,
    var errorMessage: String? = null,
    val metadata: CapturedFrameMetadata? = null
)

data class ProjectSummary(
    val id: String,
    val name: String,
    val updatedAt: String,
    val photoCount: Int
)
