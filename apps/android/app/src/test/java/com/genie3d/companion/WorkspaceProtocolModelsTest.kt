package com.genie3d.companion

import com.genie3d.companion.core.model.PhotoUploadQuality
import com.genie3d.companion.core.model.Preview3DMetadata
import com.genie3d.companion.core.model.PreviewEditPayload
import com.genie3d.companion.core.model.PreviewEditState
import com.genie3d.companion.core.model.PreviewLightingPreset
import com.genie3d.companion.core.model.PreviewMaterialPreset
import com.genie3d.companion.core.model.UploadCompressionMetadata
import com.genie3d.companion.core.model.WorkspaceDocument
import com.genie3d.companion.core.model.WorkspaceMediaKind
import com.genie3d.companion.core.model.WorkspaceMediaListReply
import com.genie3d.companion.core.model.WorkspaceProjectsReply
import com.genie3d.companion.core.network.RemotePairingClient
import com.genie3d.companion.core.storage.KeystoreHelper
import com.google.gson.Gson
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class WorkspaceProtocolModelsTest {
    private val gson = Gson()

    @Test
    fun deserializeWorkspaceDocument_withPreview3dAndEditState() {
        val sha = "b".repeat(64)
        val json = """
            {
              "protocol": 1,
              "revision": "rev-42",
              "project": "Rover Wheel",
              "mode": "multi",
              "stage": "Result",
              "prompt": "mechanical wheel hub",
              "inputs": [
                {"id": "in-1", "name": "front.jpg", "selected": true, "role": "staged", "order": 0, "preview": "asset-1"}
              ],
              "fields": [
                {"id": "model", "label": "Model", "value": "hunyuan21", "options": [{"id": "hunyuan21", "label": "Hunyuan 2.1"}]}
              ],
              "actions": [
                {"id": "export_glb", "label": "Export GLB", "enabled": true}
              ],
              "notice": "Ready",
              "busy": false,
              "preview3d": {
                "id": "mesh_v3",
                "revision": 7,
                "sha256": "$sha",
                "size": 102400,
                "triangles": 18400,
                "format": "glb",
                "maxEdgePx": 1024,
                "editState": {
                  "pitchDeg": 15.0,
                  "yawDeg": -90.0,
                  "rollDeg": 0.0,
                  "autoLeveled": true,
                  "textures": false,
                  "wireframe": true,
                  "spin": true,
                  "lighting": "dramatic",
                  "materialPreset": "clay",
                  "tintHex": "#60A5FA"
                }
              }
            }
        """.trimIndent()

        val doc = gson.fromJson(json, WorkspaceDocument::class.java)
        assertEquals(1, doc.protocol)
        assertEquals("rev-42", doc.revision)
        assertEquals("Rover Wheel", doc.project)
        assertNotNull(doc.preview3d)
        val p3d = doc.preview3d!!
        assertTrue(p3d.isValid())
        assertEquals("mesh_v3", p3d.id)
        assertEquals(18400, p3d.triangles)
        assertEquals(15.0, p3d.editState.pitchDeg, 0.001)
        assertEquals(-90.0, p3d.editState.yawDeg, 0.001)
        assertTrue(p3d.editState.autoLeveled)
        assertFalse(p3d.editState.textures)
        assertTrue(p3d.editState.wireframe)
        assertTrue(p3d.editState.spin)
        assertEquals(PreviewLightingPreset.DRAMATIC, p3d.editState.lighting)
        assertEquals(PreviewMaterialPreset.CLAY, p3d.editState.materialPreset)
        assertEquals("#60A5FA", p3d.editState.tintHex)
    }

    @Test
    fun deserializeWorkspaceProjectsAndMediaListReplies() {
        val projectsJson = """
            {
              "projects": [
                {"id": "p1", "name": "Helmet", "updatedAt": "2026-11-26T10:00:00Z", "photoCount": 14, "stage": "Result", "mode": "multi", "hasPreview3d": true, "isActive": true}
              ],
              "total": 5,
              "offset": 0,
              "limit": 20,
              "hasMore": false
            }
        """.trimIndent()
        val projectsReply = gson.fromJson(projectsJson, WorkspaceProjectsReply::class.java)
        assertEquals(1, projectsReply.projects.size)
        assertEquals("Helmet", projectsReply.projects[0].name)
        assertEquals(true, projectsReply.projects[0].hasPreview3d)
        assertEquals(5, projectsReply.total)

        val mediaJson = """
            {
              "items": [
                {"id": "m1", "name": "angle_01.jpg", "kind": "image", "createdAt": "2026-11-26T10:05:00Z", "size": 215000, "selected": true},
                {"id": "m2", "name": "mesh.glb", "kind": "mesh", "createdAt": "2026-11-26T10:06:00Z"}
              ],
              "total": 2,
              "offset": 0,
              "limit": 20,
              "hasMore": false
            }
        """.trimIndent()
        val mediaReply = gson.fromJson(mediaJson, WorkspaceMediaListReply::class.java)
        assertEquals(2, mediaReply.items.size)
        assertEquals(WorkspaceMediaKind.IMAGE, mediaReply.items[0].mediaKind)
        assertEquals(WorkspaceMediaKind.MESH, mediaReply.items[1].mediaKind)
    }

    @Test
    fun previewEditPayload_serializesCommandJsonAndAppliesOptimistically() {
        val rotatePayload = PreviewEditPayload.RotateY(90.0)
        val cmdMap = PreviewEditPayload.buildWorkspaceCommandMap(
            payload = rotatePayload,
            revision = "rev-9",
            operationId = "op-123",
            selectedIds = listOf("in-1")
        )
        assertEquals("workspace_action", cmdMap["type"])
        assertEquals("preview_edit", cmdMap["action"])
        assertEquals("rev-9", cmdMap["revision"])
        assertEquals("op-123", cmdMap["operationId"])

        val innerJson = JSONObject(cmdMap["value"] as String)
        assertEquals("rotate_y", innerJson.getString("op"))
        assertEquals(90.0, innerJson.getDouble("degrees"), 0.001)

        val initial = PreviewEditState()
        val rotated = rotatePayload.applyOptimistically(initial)
        assertEquals(90.0, rotated.yawDeg, 0.001)

        val materialPayload = PreviewEditPayload.SetMaterial(PreviewMaterialPreset.GLOSS, "#A78BFA")
        val styled = materialPayload.applyOptimistically(rotated)
        assertEquals(PreviewMaterialPreset.GLOSS, styled.materialPreset)
        assertEquals("#A78BFA", styled.tintHex)
        val materialWire = JSONObject(materialPayload.toWireJsonString(gson))
        assertEquals("set_material", materialWire.getString("op"))
        assertEquals("gloss", materialWire.getString("materialPreset"))
        assertEquals("#A78BFA", materialWire.getString("tintHex"))

        val reset = PreviewEditPayload.ResetOrientation.applyOptimistically(styled)
        assertEquals(0.0, reset.yawDeg, 0.001)
        assertFalse(reset.autoLeveled)
    }

    @Test
    fun preview3dMetadataValidation_enforcesSizeShaAndBounds() {
        val valid = Preview3DMetadata(
            id = "mesh",
            revision = 1,
            sha256 = "c".repeat(64),
            size = 3_670_016,
            triangles = 15000
        )
        assertTrue(valid.isValid())
        assertFalse(valid.copy(size = 3_670_017).isValid())
        assertFalse(valid.copy(sha256 = "invalid").isValid())
        assertFalse(valid.copy(editState = PreviewEditState(pitchDeg = 361.0)).isValid())
        assertFalse(valid.copy(editState = PreviewEditState(tintHex = "blue")).isValid())
    }

    @Test
    fun uploadCompressionMetadata_andKeystorePhotoQualityPreference() {
        val meta = UploadCompressionMetadata(
            uploadMode = PhotoUploadQuality.COMPRESSED_1600.wireValue,
            originalWidth = 4032,
            originalHeight = 3024,
            originalBytes = 6_400_000L,
            encodedWidth = 1600,
            encodedHeight = 1200,
            encodedBytes = 240_000L,
            exifBaked = true
        )
        val payload = RemotePairingClient.attachCompressionMetadata(JSONObject().put("action", "upload"), meta)
        assertEquals("compressed", payload.getString("uploadMode"))
        assertEquals(4032, payload.getInt("originalWidth"))
        assertEquals(3024, payload.getInt("originalHeight"))
        assertEquals(6_400_000L, payload.getLong("originalBytes"))
        assertEquals(1600, payload.getInt("encodedWidth"))
        assertEquals(1200, payload.getInt("encodedHeight"))
        assertEquals(240_000L, payload.getLong("encodedBytes"))
        assertTrue(payload.getBoolean("exifBaked"))

        val untagged = RemotePairingClient.attachCompressionMetadata(JSONObject(), null)
        assertNull(untagged.opt("uploadMode"))

        val helper = KeystoreHelper(RuntimeEnvironment.getApplication())
        assertEquals(PhotoUploadQuality.COMPRESSED_1600, helper.loadPhotoUploadQuality())
        helper.savePhotoUploadQuality(PhotoUploadQuality.ORIGINAL)
        assertEquals(PhotoUploadQuality.ORIGINAL, helper.loadPhotoUploadQuality())
    }
}
