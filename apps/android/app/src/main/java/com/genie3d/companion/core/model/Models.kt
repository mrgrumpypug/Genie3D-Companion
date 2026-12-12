package com.genie3d.companion.core.model

import com.google.gson.Gson
import com.google.gson.JsonElement
import com.google.gson.annotations.SerializedName
import java.io.File
import java.util.UUID

object WorkspaceProtocolConstants {
    const val PROTOCOL_VERSION = 1
    const val WORKSPACE_SNAPSHOT_MAX_BYTES = 32768
    const val PREVIEW_3D_MAX_BYTES = 3_670_016
    const val PREVIEW_3D_DC_CHUNK_BYTES = 24576
    const val PREVIEW_3D_RELAY_CHUNK_BYTES = 12288
    const val WORKSPACE_LIST_DEFAULT_LIMIT = 20
    const val WORKSPACE_LIST_MAX_LIMIT = 40
    val SHA256_HEX_REGEX = Regex("^[a-f0-9]{64}$")
    val HEX_COLOR_REGEX = Regex("^#[0-9a-fA-F]{6}$")
}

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
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is CameraPose) return false
        return position.contentEquals(other.position) &&
            orientation.contentEquals(other.orientation) &&
            isEstimated == other.isEstimated &&
            trackingConfidence == other.trackingConfidence
    }

    override fun hashCode(): Int {
        var result = position.contentHashCode()
        result = 31 * result + orientation.contentHashCode()
        result = 31 * result + isEstimated.hashCode()
        result = 31 * result + trackingConfidence.hashCode()
        return result
    }
}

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

enum class PhotoUploadQuality(val wireValue: String, val label: String) {
    COMPRESSED_1600("compressed", "Fast Optimized (1600px)"),
    ORIGINAL("original", "Original Quality (Full Resolution)");

    companion object {
        fun fromWireValue(value: String?): PhotoUploadQuality =
            entries.firstOrNull { it.wireValue == value } ?: COMPRESSED_1600
    }
}

data class UploadCompressionMetadata(
    val uploadMode: String,
    val originalWidth: Int,
    val originalHeight: Int,
    val originalBytes: Long,
    val encodedWidth: Int,
    val encodedHeight: Int,
    val encodedBytes: Long,
    val exifBaked: Boolean
)

enum class TransferStatus {
    PENDING,
    WAITING_FOR_CONNECTION,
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
    val metadata: CapturedFrameMetadata? = null,
    val compressionMetadata: UploadCompressionMetadata? = null,
    val saveToLibrary: Boolean = false,
)

data class ProjectSummary(
    val id: String,
    val name: String,
    val updatedAt: String,
    val photoCount: Int,
    val stage: String? = null,
    val mode: String? = null,
    val hasPreview3d: Boolean? = null,
    val isActive: Boolean? = null,
    val thumbnailAsset: String? = null
)

data class WorkspaceProjectsReply(
    val projects: List<ProjectSummary> = emptyList(),
    val total: Int = 0,
    val offset: Int = 0,
    val limit: Int = WorkspaceProtocolConstants.WORKSPACE_LIST_DEFAULT_LIMIT,
    val hasMore: Boolean = false
)

enum class WorkspaceMediaKind(val wireValue: String) {
    @SerializedName("image")
    IMAGE("image"),
    @SerializedName("mesh")
    MESH("mesh"),
    @SerializedName("concept")
    CONCEPT("concept");

    companion object {
        fun fromWireValue(value: String?): WorkspaceMediaKind? =
            entries.firstOrNull { it.wireValue == value }
    }
}

data class WorkspaceMediaItem(
    val id: String,
    val name: String,
    val kind: String,
    val createdAt: String,
    val size: Long? = null,
    val preview: String? = null,
    val previewData: String? = null,
    val selected: Boolean? = null
) {
    val mediaKind: WorkspaceMediaKind?
        get() = WorkspaceMediaKind.fromWireValue(kind)
}

data class WorkspaceMediaListReply(
    val items: List<WorkspaceMediaItem> = emptyList(),
    val total: Int = 0,
    val offset: Int = 0,
    val limit: Int = WorkspaceProtocolConstants.WORKSPACE_LIST_DEFAULT_LIMIT,
    val hasMore: Boolean = false
)

enum class PreviewLightingPreset(val wireValue: String, val label: String) {
    @SerializedName("studio")
    STUDIO("studio", "Studio"),
    @SerializedName("soft")
    SOFT("soft", "Soft"),
    @SerializedName("dramatic")
    DRAMATIC("dramatic", "Dramatic");

    companion object {
        fun fromWireValue(value: String?): PreviewLightingPreset =
            entries.firstOrNull { it.wireValue == value } ?: STUDIO
    }
}

enum class PreviewMaterialPreset(val wireValue: String, val label: String) {
    @SerializedName("original")
    ORIGINAL("original", "Original"),
    @SerializedName("clay")
    CLAY("clay", "Clay"),
    @SerializedName("matte")
    MATTE("matte", "Matte"),
    @SerializedName("gloss")
    GLOSS("gloss", "Gloss");

    companion object {
        fun fromWireValue(value: String?): PreviewMaterialPreset =
            entries.firstOrNull { it.wireValue == value } ?: ORIGINAL
    }
}

data class PreviewEditState(
    val pitchDeg: Double = 0.0,
    val yawDeg: Double = 0.0,
    val rollDeg: Double = 0.0,
    val autoLeveled: Boolean = false,
    val textures: Boolean = true,
    val wireframe: Boolean = false,
    val spin: Boolean = false,
    val lighting: PreviewLightingPreset = PreviewLightingPreset.STUDIO,
    val materialPreset: PreviewMaterialPreset = PreviewMaterialPreset.ORIGINAL,
    val tintHex: String? = null
) {
    fun isValid(): Boolean {
        val safeLighting: PreviewLightingPreset? = lighting
        val safeMaterial: PreviewMaterialPreset? = materialPreset
        return pitchDeg.isFinite() && pitchDeg in -360.0..360.0 &&
            yawDeg.isFinite() && yawDeg in -360.0..360.0 &&
            rollDeg.isFinite() && rollDeg in -360.0..360.0 &&
            safeLighting != null &&
            safeMaterial != null &&
            (tintHex == null || WorkspaceProtocolConstants.HEX_COLOR_REGEX.matches(tintHex))
    }

    fun sanitized(): PreviewEditState {
        val safeLighting: PreviewLightingPreset? = lighting
        val safeMaterial: PreviewMaterialPreset? = materialPreset
        return PreviewEditState(
            pitchDeg = if (pitchDeg.isFinite()) pitchDeg.coerceIn(-360.0, 360.0) else 0.0,
            yawDeg = if (yawDeg.isFinite()) yawDeg.coerceIn(-360.0, 360.0) else 0.0,
            rollDeg = if (rollDeg.isFinite()) rollDeg.coerceIn(-360.0, 360.0) else 0.0,
            autoLeveled = autoLeveled,
            textures = textures,
            wireframe = wireframe,
            spin = spin,
            lighting = safeLighting ?: PreviewLightingPreset.STUDIO,
            materialPreset = safeMaterial ?: PreviewMaterialPreset.ORIGINAL,
            tintHex = tintHex?.takeIf { WorkspaceProtocolConstants.HEX_COLOR_REGEX.matches(it) }
        )
    }
}

data class Preview3DMetadata(
    val id: String,
    val revision: Int,
    val sha256: String,
    val size: Int,
    val triangles: Int,
    val format: String = "glb",
    val maxEdgePx: Int? = null,
    val editState: PreviewEditState = PreviewEditState()
) {
    fun isValid(): Boolean =
        id.isNotEmpty() && id.length <= 128 &&
            revision >= 0 &&
            WorkspaceProtocolConstants.SHA256_HEX_REGEX.matches(sha256) &&
            size in 1..WorkspaceProtocolConstants.PREVIEW_3D_MAX_BYTES &&
            triangles >= 0 &&
            format == "glb" &&
            (maxEdgePx == null || maxEdgePx > 0) &&
            editState.isValid()
}

enum class PreviewEditOp(val wireValue: String) {
    @SerializedName("rotate_x")
    ROTATE_X("rotate_x"),
    @SerializedName("rotate_y")
    ROTATE_Y("rotate_y"),
    @SerializedName("rotate_z")
    ROTATE_Z("rotate_z"),
    @SerializedName("auto_level")
    AUTO_LEVEL("auto_level"),
    @SerializedName("reset_orientation")
    RESET_ORIENTATION("reset_orientation"),
    @SerializedName("toggle_textures")
    TOGGLE_TEXTURES("toggle_textures"),
    @SerializedName("toggle_wireframe")
    TOGGLE_WIREFRAME("toggle_wireframe"),
    @SerializedName("toggle_spin")
    TOGGLE_SPIN("toggle_spin"),
    @SerializedName("set_lighting")
    SET_LIGHTING("set_lighting"),
    @SerializedName("set_material")
    SET_MATERIAL("set_material");

    companion object {
        fun fromWireValue(value: String?): PreviewEditOp? =
            entries.firstOrNull { it.wireValue == value }
    }
}

sealed class PreviewEditPayload {
    abstract val op: PreviewEditOp

    data class RotateX(val degrees: Double) : PreviewEditPayload() {
        override val op: PreviewEditOp = PreviewEditOp.ROTATE_X
    }

    data class RotateY(val degrees: Double) : PreviewEditPayload() {
        override val op: PreviewEditOp = PreviewEditOp.ROTATE_Y
    }

    data class RotateZ(val degrees: Double) : PreviewEditPayload() {
        override val op: PreviewEditOp = PreviewEditOp.ROTATE_Z
    }

    data object AutoLevel : PreviewEditPayload() {
        override val op: PreviewEditOp = PreviewEditOp.AUTO_LEVEL
    }

    data object ResetOrientation : PreviewEditPayload() {
        override val op: PreviewEditOp = PreviewEditOp.RESET_ORIENTATION
    }

    data class ToggleTextures(val enabled: Boolean? = null) : PreviewEditPayload() {
        override val op: PreviewEditOp = PreviewEditOp.TOGGLE_TEXTURES
    }

    data class ToggleWireframe(val enabled: Boolean? = null) : PreviewEditPayload() {
        override val op: PreviewEditOp = PreviewEditOp.TOGGLE_WIREFRAME
    }

    data class ToggleSpin(val enabled: Boolean? = null) : PreviewEditPayload() {
        override val op: PreviewEditOp = PreviewEditOp.TOGGLE_SPIN
    }

    data class SetLighting(val lighting: PreviewLightingPreset) : PreviewEditPayload() {
        override val op: PreviewEditOp = PreviewEditOp.SET_LIGHTING
    }

    data class SetMaterial(
        val materialPreset: PreviewMaterialPreset,
        val tintHex: String? = null
    ) : PreviewEditPayload() {
        override val op: PreviewEditOp = PreviewEditOp.SET_MATERIAL
    }

    fun toWireMap(): Map<String, Any?> = when (this) {
        is RotateX -> mapOf("op" to op.wireValue, "degrees" to clampEditDegrees(degrees))
        is RotateY -> mapOf("op" to op.wireValue, "degrees" to clampEditDegrees(degrees))
        is RotateZ -> mapOf("op" to op.wireValue, "degrees" to clampEditDegrees(degrees))
        AutoLevel -> mapOf("op" to op.wireValue)
        ResetOrientation -> mapOf("op" to op.wireValue)
        is ToggleTextures -> buildMap {
            put("op", op.wireValue)
            if (enabled != null) put("enabled", enabled)
        }
        is ToggleWireframe -> buildMap {
            put("op", op.wireValue)
            if (enabled != null) put("enabled", enabled)
        }
        is ToggleSpin -> buildMap {
            put("op", op.wireValue)
            if (enabled != null) put("enabled", enabled)
        }
        is SetLighting -> mapOf("op" to op.wireValue, "lighting" to lighting.wireValue)
        is SetMaterial -> buildMap {
            put("op", op.wireValue)
            put("materialPreset", materialPreset.wireValue)
            val validTint = tintHex?.takeIf { WorkspaceProtocolConstants.HEX_COLOR_REGEX.matches(it) }
            if (validTint != null) put("tintHex", validTint)
        }
    }

    fun toWireJsonString(gson: Gson = Gson()): String = gson.toJson(toWireMap())

    fun applyOptimistically(current: PreviewEditState): PreviewEditState {
        val base = current.sanitized()
        return when (this) {
            is RotateX -> base.copy(pitchDeg = wrapSignedAngle(base.pitchDeg + degrees))
            is RotateY -> base.copy(yawDeg = wrapSignedAngle(base.yawDeg + degrees))
            is RotateZ -> base.copy(rollDeg = wrapSignedAngle(base.rollDeg + degrees))
            AutoLevel -> base.copy(pitchDeg = 0.0, rollDeg = 0.0, autoLeveled = true)
            ResetOrientation -> base.copy(pitchDeg = 0.0, yawDeg = 0.0, rollDeg = 0.0, autoLeveled = false)
            is ToggleTextures -> base.copy(textures = enabled ?: !base.textures)
            is ToggleWireframe -> base.copy(wireframe = enabled ?: !base.wireframe)
            is ToggleSpin -> base.copy(spin = enabled ?: !base.spin)
            is SetLighting -> base.copy(lighting = lighting)
            is SetMaterial -> base.copy(
                materialPreset = materialPreset,
                tintHex = tintHex?.takeIf { WorkspaceProtocolConstants.HEX_COLOR_REGEX.matches(it) }
            )
        }
    }

    companion object {
        private fun clampEditDegrees(value: Double): Double =
            if (value.isFinite()) value.coerceIn(-360.0, 360.0) else 0.0

        private fun wrapSignedAngle(value: Double): Double {
            if (!value.isFinite()) return 0.0
            var wrapped = value % 360.0
            if (wrapped > 180.0) wrapped -= 360.0
            if (wrapped < -180.0) wrapped += 360.0
            return wrapped
        }

        fun buildWorkspaceCommandMap(
            payload: PreviewEditPayload,
            revision: String,
            operationId: String = UUID.randomUUID().toString(),
            selectedIds: List<String> = emptyList(),
            gson: Gson = Gson()
        ): Map<String, Any?> = mapOf(
            "type" to "workspace_action",
            "action" to "preview_edit",
            "value" to payload.toWireJsonString(gson),
            "revision" to revision,
            "operationId" to operationId,
            "selectedIds" to selectedIds
        )
    }
}

data class WorkspaceInput(
    val id: String,
    val name: String,
    val selected: Boolean,
    val role: String,
    val order: Int,
    val preview: String? = null,
    val previewData: String? = null
)

data class WorkspaceOption(
    val id: String,
    val label: String
)

data class WorkspaceField(
    val id: String,
    val label: String,
    val value: JsonElement,
    val options: List<WorkspaceOption>? = null,
    val min: Double? = null,
    val max: Double? = null,
    val step: Double? = null,
    val readOnly: Boolean? = null
)

data class WorkspaceAction(
    val id: String,
    val label: String,
    val enabled: Boolean,
    val reason: String? = null
)

data class WorkspaceJob(
    val id: String,
    val state: String,
    val progress: Double? = null,
    val stage: String? = null,
    val error: String? = null
)

data class WorkspaceDownload(
    val id: String,
    val name: String,
    val size: Int,
    val sha256: String
)

data class WorkspaceDocument(
    val protocol: Int = WorkspaceProtocolConstants.PROTOCOL_VERSION,
    val revision: String,
    val project: String,
    val mode: String,
    val stage: String,
    val prompt: String,
    val inputs: List<WorkspaceInput> = emptyList(),
    val fields: List<WorkspaceField> = emptyList(),
    val actions: List<WorkspaceAction> = emptyList(),
    val notice: String = "",
    val busy: Boolean = false,
    val download: WorkspaceDownload? = null,
    val job: WorkspaceJob? = null,
    val preview3d: Preview3DMetadata? = null
)
