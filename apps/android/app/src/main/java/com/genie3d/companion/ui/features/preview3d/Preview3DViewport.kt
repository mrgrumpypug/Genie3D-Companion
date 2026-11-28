package com.genie3d.companion.ui.features.preview3d

import android.annotation.SuppressLint
import android.view.Choreographer
import android.view.MotionEvent
import android.view.TextureView
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.DesktopWindows
import androidx.compose.material.icons.filled.GridOn
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.Layers
import androidx.compose.material.icons.filled.LightMode
import androidx.compose.material.icons.filled.Palette
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Rotate90DegreesCcw
import androidx.compose.material.icons.filled.RotateRight
import androidx.compose.material.icons.filled.ThreeDRotation
import androidx.compose.material.icons.filled.ViewInAr
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.FloatingToolbarDefaults
import androidx.compose.material3.HorizontalFloatingToolbar
import androidx.compose.material3.Icon
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import com.genie3d.companion.core.media.Preview3DCache
import com.genie3d.companion.core.model.Preview3DMetadata
import com.genie3d.companion.core.model.PreviewEditPayload
import com.genie3d.companion.core.model.PreviewEditState
import com.genie3d.companion.core.model.PreviewLightingPreset
import com.genie3d.companion.core.model.PreviewMaterialPreset
import com.genie3d.companion.core.network.DesktopWorkspaceService
import com.genie3d.companion.ui.theme.GenieTokens
import com.genie3d.companion.ui.theme.PopupGlassSurface
import com.genie3d.companion.ui.theme.StudioViewportBackdrop
import com.genie3d.companion.ui.theme.minTouchTarget
import com.google.android.filament.Colors
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.IndirectLight
import com.google.android.filament.LightManager
import com.google.android.filament.View as FilamentView
import com.google.android.filament.android.UiHelper
import com.google.android.filament.gltfio.AssetLoader
import com.google.android.filament.gltfio.FilamentAsset
import com.google.android.filament.gltfio.ResourceLoader
import com.google.android.filament.gltfio.UbershaderProvider
import com.google.android.filament.utils.Float3
import com.google.android.filament.utils.ModelViewer
import com.google.android.filament.utils.Utils
import com.google.android.filament.utils.max
import com.google.android.filament.utils.rotation
import com.google.android.filament.utils.scale
import com.google.android.filament.utils.translation
import com.google.android.filament.utils.transpose
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.max

private enum class ActivePreviewSheet {
    ORIENT,
    LIGHTING,
    FINISH,
}

private val STUDIO_CENTER_POINT = Float3(0.0f, 0.0f, -4.0f)
private val TINT_SWATCHES = listOf(
    null to "None",
    "#F8FAFC" to "Chalk",
    "#60A5FA" to "Azure",
    "#A78BFA" to "Violet",
    "#10B981" to "Jade",
    "#F59E0B" to "Amber",
    "#F472B6" to "Rose",
)

private class FilamentPreviewController(
    val textureView: TextureView,
    val engine: Engine,
    val uiHelper: UiHelper,
    val modelViewer: ModelViewer,
    private val overlayMaterialProvider: UbershaderProvider,
    private val overlayAssetLoader: AssetLoader,
    private val overlayResourceLoader: ResourceLoader,
    private val fillLightEntity: Int,
    private val rimLightEntity: Int,
) {
    var gridAsset: FilamentAsset? = null
    var wireframeAsset: FilamentAsset? = null
    var indirectLight: IndirectLight? = null
    var loadedBytes: ByteArray? = null
    var loadedSha: String? = null
    var materialOverridden: Boolean = false
    var texturesDisabledApplied: Boolean = false
    var appliedMaterialPreset: PreviewMaterialPreset = PreviewMaterialPreset.ORIGINAL
    var appliedTintHex: String? = null
    var appliedWireframeKey: String? = null
    var appliedLighting: PreviewLightingPreset? = null
    var attachedOnce: Boolean = false
    var cleanedUp: Boolean = false
    var modelViewerDestroyed: Boolean = false
    var spinAngleDeg: Float = 0f
    var lastFrameTimeNanos: Long = 0L

    fun loadGrid() {
        if (cleanedUp || gridAsset != null) return
        val gridBuffer = GlbLinesBuilder.buildFloorGridGlb(
            halfExtent = 1.5f,
            step = 0.25f,
            yOffset = -0.5f,
            cellColorHex = 0x1E293B,
            centerColorHex = 0x3B82F6,
        )
        val asset = overlayAssetLoader.createAsset(gridBuffer) ?: return
        overlayResourceLoader.loadResources(asset)
        asset.releaseSourceData()
        modelViewer.scene.addEntities(asset.entities)
        val tm = engine.transformManager
        val rootInstance = tm.getInstance(asset.root)
        if (rootInstance != 0) {
            tm.setTransform(rootInstance, transpose(translation(STUDIO_CENTER_POINT)).toFloatArray())
        }
        gridAsset = asset
    }

    fun loadModel(bytes: ByteArray, sha: String) {
        if (cleanedUp || modelViewerDestroyed) return
        destroyWireframe()
        loadedBytes = bytes
        loadedSha = sha
        materialOverridden = false
        texturesDisabledApplied = false
        appliedMaterialPreset = PreviewMaterialPreset.ORIGINAL
        appliedTintHex = null
        appliedWireframeKey = null

        val direct = ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.LITTLE_ENDIAN)
        direct.put(bytes)
        direct.rewind()

        modelViewer.loadModelGlb(direct)
        modelViewer.transformToUnitCube(STUDIO_CENTER_POINT)
    }

    fun applyTransform(editState: PreviewEditState, extraSpinDeg: Float) {
        if (cleanedUp) return
        val asset = modelViewer.asset ?: return
        val tm = engine.transformManager

        val center = asset.boundingBox.center.let { Float3(it[0], it[1], it[2]) }
        val halfExtent = asset.boundingBox.halfExtent.let { Float3(it[0], it[1], it[2]) }
        val maxExtent = max(2.0f * max(halfExtent), 1e-4f)
        val scaleFactor = 2.0f / maxExtent

        val yaw = (editState.yawDeg.toFloat() + extraSpinDeg)
        val pitch = editState.pitchDeg.toFloat()
        val roll = editState.rollDeg.toFloat()

        val rotMat = rotation(Float3(0f, 1f, 0f), yaw) *
            rotation(Float3(1f, 0f, 0f), pitch) *
            rotation(Float3(0f, 0f, 1f), roll)

        val transform = translation(STUDIO_CENTER_POINT) *
            rotMat *
            scale(Float3(scaleFactor)) *
            translation(-center)

        val matrixArray = transpose(transform).toFloatArray()
        val modelInst = tm.getInstance(asset.root)
        if (modelInst != 0) {
            tm.setTransform(modelInst, matrixArray)
        }
        wireframeAsset?.let { wf ->
            val wfInst = tm.getInstance(wf.root)
            if (wfInst != 0) {
                tm.setTransform(wfInst, matrixArray)
            }
        }
    }

    fun syncWireframe(enabled: Boolean) {
        if (cleanedUp) return
        val asset = modelViewer.asset
        val bytes = loadedBytes
        val sha = loadedSha
        if (!enabled || asset == null || bytes == null || sha == null) {
            destroyWireframe()
            appliedWireframeKey = null
            return
        }
        if (wireframeAsset != null && appliedWireframeKey == sha) {
            return
        }
        destroyWireframe()
        val bb = asset.boundingBox
        val bbMin = floatArrayOf(
            bb.center[0] - bb.halfExtent[0],
            bb.center[1] - bb.halfExtent[1],
            bb.center[2] - bb.halfExtent[2],
        )
        val bbMax = floatArrayOf(
            bb.center[0] + bb.halfExtent[0],
            bb.center[1] + bb.halfExtent[1],
            bb.center[2] + bb.halfExtent[2],
        )
        val wfBuffer = GlbLinesBuilder.buildWireframeGlb(
            sourceGlbBytes = bytes,
            colorHex = 0x60A5FA,
            fallbackMin = bbMin,
            fallbackMax = bbMax,
        ) ?: return
        val wfAsset = overlayAssetLoader.createAsset(wfBuffer) ?: return
        overlayResourceLoader.loadResources(wfAsset)
        wfAsset.releaseSourceData()
        modelViewer.scene.addEntities(wfAsset.entities)
        wireframeAsset = wfAsset
        appliedWireframeKey = sha
    }

    fun applyLightingPreset(preset: PreviewLightingPreset) {
        if (cleanedUp || appliedLighting == preset) return
        appliedLighting = preset
        val lm = engine.lightManager
        val keyInst = lm.getInstance(modelViewer.light)
        val fillInst = lm.getInstance(fillLightEntity)
        val rimInst = lm.getInstance(rimLightEntity)

        val (keyTemp, keyIntensity, keyDir, fillIntensity, rimIntensity, iblIntensity) = when (preset) {
            PreviewLightingPreset.STUDIO -> LightingSpec(
                keyTempK = 5_800f,
                keyIntensity = 95_000f,
                keyDir = Float3(0.45f, -0.82f, -0.55f),
                fillIntensity = 38_000f,
                rimIntensity = 48_000f,
                iblIntensity = 28_000f,
            )
            PreviewLightingPreset.SOFT -> LightingSpec(
                keyTempK = 6_500f,
                keyIntensity = 65_000f,
                keyDir = Float3(0.25f, -0.90f, -0.45f),
                fillIntensity = 52_000f,
                rimIntensity = 34_000f,
                iblIntensity = 46_000f,
            )
            PreviewLightingPreset.DRAMATIC -> LightingSpec(
                keyTempK = 4_800f,
                keyIntensity = 135_000f,
                keyDir = Float3(0.75f, -0.55f, -0.35f),
                fillIntensity = 14_000f,
                rimIntensity = 65_000f,
                iblIntensity = 12_000f,
            )
        }

        if (keyInst != 0) {
            val (r, g, b) = Colors.cct(keyTemp)
            lm.setColor(keyInst, r, g, b)
            lm.setIntensity(keyInst, keyIntensity)
            lm.setDirection(keyInst, keyDir.x, keyDir.y, keyDir.z)
        }
        if (fillInst != 0) {
            lm.setIntensity(fillInst, fillIntensity)
        }
        if (rimInst != 0) {
            lm.setIntensity(rimInst, rimIntensity)
        }

        indirectLight?.let { prev ->
            modelViewer.scene.indirectLight = null
            engine.destroyIndirectLight(prev)
            indirectLight = null
        }

        // Neutral 3-band spherical harmonics environment irradiance (27 floats = 9 RGB triplets).
        val sh = floatArrayOf(
            0.34f, 0.36f, 0.42f,
            0.04f, 0.05f, 0.08f,
            0.02f, 0.02f, 0.03f,
            0.02f, 0.02f, 0.04f,
            0.00f, 0.00f, 0.00f,
            0.01f, 0.01f, 0.02f,
            0.02f, 0.02f, 0.03f,
            0.00f, 0.00f, 0.00f,
            0.02f, 0.02f, 0.03f,
        )
        val ibl = IndirectLight.Builder()
            .irradiance(3, sh)
            .intensity(iblIntensity)
            .build(engine)
        modelViewer.scene.indirectLight = ibl
        indirectLight = ibl
    }

    fun applyMaterialOverrides(editState: PreviewEditState) {
        if (cleanedUp || modelViewerDestroyed) return
        val bytes = loadedBytes ?: return
        val sha = loadedSha ?: return

        val needsCustomMaterial = !editState.textures ||
            editState.materialPreset != PreviewMaterialPreset.ORIGINAL ||
            editState.tintHex != null

        val needsReloadToRestore = materialOverridden && (
            !needsCustomMaterial ||
                (texturesDisabledApplied && editState.textures) ||
                (appliedMaterialPreset != PreviewMaterialPreset.ORIGINAL && editState.materialPreset != appliedMaterialPreset) ||
                (appliedTintHex != null && editState.tintHex == null)
            )

        if (needsReloadToRestore) {
            // Reload original GLB from RAM to restore untouched PBR texture slots and factors.
            loadModel(bytes, sha)
            syncWireframe(editState.wireframe)
            applyTransform(editState, if (editState.spin) spinAngleDeg else 0f)
        }

        if (!needsCustomMaterial) {
            return
        }

        if (materialOverridden &&
            texturesDisabledApplied == !editState.textures &&
            appliedMaterialPreset == editState.materialPreset &&
            appliedTintHex == editState.tintHex
        ) {
            return
        }

        val asset = modelViewer.asset ?: return
        materialOverridden = true
        texturesDisabledApplied = !editState.textures
        appliedMaterialPreset = editState.materialPreset
        appliedTintHex = editState.tintHex
        val tintRgb = GlbLinesBuilder.parseHexColorToLinearRgb(editState.tintHex)
        val instances = asset.instance.materialInstances
        for (mi in instances) {
            val mat = mi.material
            if (!editState.textures) {
                if (mat.hasParameter("baseColorIndex")) mi.setParameter("baseColorIndex", -1)
                if (mat.hasParameter("normalIndex")) mi.setParameter("normalIndex", -1)
                if (mat.hasParameter("metallicRoughnessIndex")) mi.setParameter("metallicRoughnessIndex", -1)
            }

            when (editState.materialPreset) {
                PreviewMaterialPreset.ORIGINAL -> {
                    if (tintRgb != null && mat.hasParameter("baseColorFactor")) {
                        mi.setParameter("baseColorFactor", tintRgb[0], tintRgb[1], tintRgb[2], 1.0f)
                    }
                }
                PreviewMaterialPreset.CLAY -> {
                    val rgb = tintRgb ?: floatArrayOf(0.58f, 0.50f, 0.43f)
                    if (mat.hasParameter("baseColorFactor")) {
                        mi.setParameter("baseColorFactor", rgb[0], rgb[1], rgb[2], 1.0f)
                    }
                    if (mat.hasParameter("roughnessFactor")) mi.setParameter("roughnessFactor", 0.86f)
                    if (mat.hasParameter("metallicFactor")) mi.setParameter("metallicFactor", 0.0f)
                }
                PreviewMaterialPreset.MATTE -> {
                    val rgb = tintRgb ?: floatArrayOf(0.70f, 0.72f, 0.76f)
                    if (mat.hasParameter("baseColorFactor")) {
                        mi.setParameter("baseColorFactor", rgb[0], rgb[1], rgb[2], 1.0f)
                    }
                    if (mat.hasParameter("roughnessFactor")) mi.setParameter("roughnessFactor", 0.94f)
                    if (mat.hasParameter("metallicFactor")) mi.setParameter("metallicFactor", 0.0f)
                }
                PreviewMaterialPreset.GLOSS -> {
                    val rgb = tintRgb ?: floatArrayOf(0.84f, 0.88f, 0.95f)
                    if (mat.hasParameter("baseColorFactor")) {
                        mi.setParameter("baseColorFactor", rgb[0], rgb[1], rgb[2], 1.0f)
                    }
                    if (mat.hasParameter("roughnessFactor")) mi.setParameter("roughnessFactor", 0.14f)
                    if (mat.hasParameter("metallicFactor")) mi.setParameter("metallicFactor", 0.12f)
                }
            }
        }
    }

    private fun destroyWireframe() {
        wireframeAsset?.let { wf ->
            modelViewer.scene.removeEntities(wf.entities)
            overlayAssetLoader.destroyAsset(wf)
            wireframeAsset = null
        }
    }

    fun cleanupBeforeEngineDestroy() {
        if (cleanedUp) return
        cleanedUp = true

        destroyWireframe()
        gridAsset?.let { grid ->
            modelViewer.scene.removeEntities(grid.entities)
            overlayAssetLoader.destroyAsset(grid)
            gridAsset = null
        }

        indirectLight?.let { ibl ->
            modelViewer.scene.indirectLight = null
            engine.destroyIndirectLight(ibl)
            indirectLight = null
        }

        modelViewer.scene.removeEntity(fillLightEntity)
        engine.destroyEntity(fillLightEntity)
        EntityManager.get().destroy(fillLightEntity)

        modelViewer.scene.removeEntity(rimLightEntity)
        engine.destroyEntity(rimLightEntity)
        EntityManager.get().destroy(rimLightEntity)

        overlayAssetLoader.destroy()
        overlayMaterialProvider.destroyMaterials()
        overlayMaterialProvider.destroy()
        overlayResourceLoader.destroy()
    }

    fun destroyModelViewerIfUnattached() {
        if (!cleanedUp) {
            cleanupBeforeEngineDestroy()
        }
        if (!attachedOnce && !modelViewerDestroyed) {
            modelViewerDestroyed = true
            runCatching { modelViewer.destroy() }
        }
    }
}

private data class LightingSpec(
    val keyTempK: Float,
    val keyIntensity: Float,
    val keyDir: Float3,
    val fillIntensity: Float,
    val rimIntensity: Float,
    val iblIntensity: Float,
)

@SuppressLint("ClickableViewAccessibility")
@OptIn(ExperimentalMaterial3ExpressiveApi::class, ExperimentalMaterial3Api::class)
@Composable
fun Preview3DViewport(
    preview3d: Preview3DMetadata?,
    optimisticEditState: PreviewEditState?,
    preview3DCache: Preview3DCache,
    onSendPreviewEdit: (PreviewEditPayload) -> Unit,
    onContinueOnDesktop: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val effectiveEditState = remember(optimisticEditState, preview3d) {
        (optimisticEditState ?: preview3d?.editState ?: PreviewEditState()).sanitized()
    }
    val latestEditState by rememberUpdatedState(effectiveEditState)

    var loadedBytes by remember { mutableStateOf<ByteArray?>(null) }
    var loadedSha by remember { mutableStateOf<String?>(null) }
    var isCacheHit by remember { mutableStateOf(false) }
    var isLoading by remember { mutableStateOf(false) }
    var loadError by remember { mutableStateOf<String?>(null) }
    var retryNonce by remember { mutableIntStateOf(0) }
    var activeSheet by remember { mutableStateOf<ActivePreviewSheet?>(null) }
    var controller by remember { mutableStateOf<FilamentPreviewController?>(null) }

    LaunchedEffect(preview3d?.sha256, preview3d?.size, retryNonce) {
        val meta = preview3d
        if (meta == null) {
            loadedBytes = null
            loadedSha = null
            loadError = null
            isLoading = false
            return@LaunchedEffect
        }
        if (!meta.isValid()) {
            loadError = "Invalid 3D preview metadata."
            isLoading = false
            return@LaunchedEffect
        }
        if (loadedSha == meta.sha256 && loadedBytes != null) {
            loadError = null
            isLoading = false
            return@LaunchedEffect
        }

        isLoading = true
        loadError = null
        try {
            val cachedAlready = withContext(Dispatchers.IO) {
                preview3DCache.contains(meta.sha256)
            }
            val bytes = DesktopWorkspaceService.fetchPreview3dBytes(meta, preview3DCache)
            loadedBytes = bytes
            loadedSha = meta.sha256
            isCacheHit = cachedAlready
            loadError = null
        } catch (error: Exception) {
            loadError = error.message ?: "Could not load 3D preview."
        } finally {
            isLoading = false
        }
    }

    LaunchedEffect(controller, loadedBytes, loadedSha) {
        val ctrl = controller ?: return@LaunchedEffect
        val bytes = loadedBytes
        val sha = loadedSha
        if (bytes != null && sha != null) {
            ctrl.loadModel(bytes, sha)
            ctrl.applyLightingPreset(latestEditState.lighting)
            ctrl.applyMaterialOverrides(latestEditState)
            ctrl.syncWireframe(latestEditState.wireframe)
            ctrl.applyTransform(latestEditState, if (latestEditState.spin) ctrl.spinAngleDeg else 0f)
        } else {
            ctrl.modelViewer.destroyModel()
            ctrl.syncWireframe(false)
            ctrl.loadedBytes = null
            ctrl.loadedSha = null
            ctrl.materialOverridden = false
            ctrl.texturesDisabledApplied = false
            ctrl.appliedMaterialPreset = PreviewMaterialPreset.ORIGINAL
            ctrl.appliedTintHex = null
        }
    }

    LaunchedEffect(controller, effectiveEditState, loadedSha) {
        val ctrl = controller ?: return@LaunchedEffect
        if (!effectiveEditState.spin) {
            ctrl.spinAngleDeg = 0f
        }
        ctrl.applyLightingPreset(effectiveEditState.lighting)
        ctrl.applyMaterialOverrides(effectiveEditState)
        ctrl.syncWireframe(effectiveEditState.wireframe)
        ctrl.applyTransform(effectiveEditState, if (effectiveEditState.spin) ctrl.spinAngleDeg else 0f)
    }

    DisposableEffect(controller) {
        val ctrl = controller
        val choreographer = Choreographer.getInstance()
        val frameCallback = object : Choreographer.FrameCallback {
            override fun doFrame(frameTimeNanos: Long) {
                if (ctrl == null || ctrl.cleanedUp || ctrl.modelViewerDestroyed) return
                val state = latestEditState
                if (state.spin && ctrl.modelViewer.asset != null) {
                    val prevNanos = ctrl.lastFrameTimeNanos
                    if (prevNanos > 0L) {
                        val dtSec = ((frameTimeNanos - prevNanos).coerceIn(0L, 100_000_000L)) / 1_000_000_000.0f
                        ctrl.spinAngleDeg = (ctrl.spinAngleDeg + dtSec * 36.0f) % 360.0f
                    }
                    ctrl.applyTransform(state, ctrl.spinAngleDeg)
                }
                ctrl.lastFrameTimeNanos = frameTimeNanos
                runCatching { ctrl.modelViewer.render(frameTimeNanos) }
                choreographer.postFrameCallback(this)
            }
        }
        if (ctrl != null) {
            choreographer.postFrameCallback(frameCallback)
        }
        onDispose {
            choreographer.removeFrameCallback(frameCallback)
            ctrl?.destroyModelViewerIfUnattached()
        }
    }

    StudioViewportBackdrop(
        modifier = modifier
            .clip(RoundedCornerShape(GenieTokens.Radii.Lg))
            .border(1.dp, GenieTokens.BorderSubtle, RoundedCornerShape(GenieTokens.Radii.Lg)),
    ) {
        AndroidView(
            modifier = Modifier.fillMaxSize(),
            factory = { context ->
                Utils.init()
                val tv = TextureView(context)
                val engine = Engine.create()
                val uiHelper = UiHelper(UiHelper.ContextErrorPolicy.DONT_CHECK).apply {
                    isOpaque = false
                }

                // Register our cleanup listener BEFORE ModelViewer so our entities/assets
                // are destroyed while Engine/Scene are still alive, and ModelViewer.destroy()
                // runs cleanly once right afterward.
                var holderRef: FilamentPreviewController? = null
                tv.addOnAttachStateChangeListener(object : android.view.View.OnAttachStateChangeListener {
                    override fun onViewAttachedToWindow(v: android.view.View) {
                        holderRef?.attachedOnce = true
                    }

                    override fun onViewDetachedFromWindow(v: android.view.View) {
                        holderRef?.cleanupBeforeEngineDestroy()
                        holderRef?.modelViewerDestroyed = true
                    }
                })

                val mv = ModelViewer(tv, engine, uiHelper)
                mv.view.blendMode = FilamentView.BlendMode.TRANSLUCENT
                mv.scene.skybox = null
                mv.renderer.clearOptions = mv.renderer.clearOptions.apply {
                    clear = true
                    clearColor = doubleArrayOf(0.0, 0.0, 0.0, 0.0)
                }

                val overlayProvider = UbershaderProvider(engine)
                val overlayLoader = AssetLoader(engine, overlayProvider, EntityManager.get())
                val overlayResources = ResourceLoader(engine)

                val fillLight = EntityManager.get().create()
                LightManager.Builder(LightManager.Type.POINT)
                    .color(0.75f, 0.85f, 1.0f)
                    .intensity(38_000f)
                    .position(-3.0f, 2.0f, -1.5f)
                    .falloff(14.0f)
                    .build(engine, fillLight)
                mv.scene.addEntity(fillLight)

                val rimLight = EntityManager.get().create()
                LightManager.Builder(LightManager.Type.POINT)
                    .color(0.68f, 0.62f, 1.0f)
                    .intensity(48_000f)
                    .position(2.5f, 2.5f, -6.5f)
                    .falloff(14.0f)
                    .build(engine, rimLight)
                mv.scene.addEntity(rimLight)

                val created = FilamentPreviewController(
                    textureView = tv,
                    engine = engine,
                    uiHelper = uiHelper,
                    modelViewer = mv,
                    overlayMaterialProvider = overlayProvider,
                    overlayAssetLoader = overlayLoader,
                    overlayResourceLoader = overlayResources,
                    fillLightEntity = fillLight,
                    rimLightEntity = rimLight,
                ).apply {
                    loadGrid()
                    applyLightingPreset(latestEditState.lighting)
                }
                holderRef = created
                controller = created

                tv.setOnTouchListener { v, event ->
                    when (event.actionMasked) {
                        MotionEvent.ACTION_DOWN, MotionEvent.ACTION_POINTER_DOWN ->
                            v.parent?.requestDisallowInterceptTouchEvent(true)
                        MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL ->
                            v.parent?.requestDisallowInterceptTouchEvent(false)
                    }
                    mv.onTouch(v, event)
                }

                tv
            },
            onRelease = {
                controller?.destroyModelViewerIfUnattached()
                controller = null
            },
        )

        // Top HUD status pills
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .align(Alignment.TopCenter)
                .padding(12.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Surface(
                shape = RoundedCornerShape(GenieTokens.Radii.Pill),
                color = GenieTokens.BgSmokedGlass,
                border = BorderStroke(1.dp, GenieTokens.PopupBorder),
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Icon(
                        imageVector = Icons.Default.ViewInAr,
                        contentDescription = null,
                        tint = GenieTokens.AccentBlueLight,
                        modifier = Modifier.size(15.dp),
                    )
                    Text(
                        text = if (preview3d != null) {
                            val trisK = preview3d.triangles / 1000f
                            val trisLabel = if (preview3d.triangles >= 1000) {
                                String.format("%.1fk tris", trisK)
                            } else {
                                "${preview3d.triangles} tris"
                            }
                            if (isCacheHit) "3D · $trisLabel · Cached" else "3D · $trisLabel"
                        } else {
                            "3D Studio Viewport"
                        },
                        style = MaterialTheme.typography.labelSmall,
                        color = GenieTokens.TextPrimary,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }

            if (preview3d != null && effectiveEditState.spin) {
                Surface(
                    shape = RoundedCornerShape(GenieTokens.Radii.Pill),
                    color = GenieTokens.AccentBlue.copy(alpha = 0.22f),
                    border = BorderStroke(1.dp, GenieTokens.AccentBlueLight.copy(alpha = 0.5f)),
                ) {
                    Text(
                        text = "Spinning",
                        style = MaterialTheme.typography.labelSmall,
                        color = GenieTokens.AccentBlueSoft,
                        modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp),
                    )
                }
            }
        }

        // Loading / Empty / Error overlays
        if (isLoading) {
            PopupGlassSurface(
                modifier = Modifier.align(Alignment.Center),
                contentPadding = PaddingValues(horizontal = 20.dp, vertical = 14.dp),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    LoadingIndicator(
                        color = GenieTokens.AccentBlueLight,
                        modifier = Modifier.size(28.dp),
                    )
                    Text(
                        text = "Loading compact 3D preview…",
                        style = MaterialTheme.typography.bodyMedium,
                        color = GenieTokens.TextPrimary,
                    )
                }
            }
        } else if (loadError != null) {
            PopupGlassSurface(
                modifier = Modifier
                    .align(Alignment.Center)
                    .padding(horizontal = 24.dp),
            ) {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Text(
                        text = loadError ?: "Preview unavailable",
                        style = MaterialTheme.typography.bodyMedium,
                        color = GenieTokens.StatusError,
                    )
                    OutlinedButton(
                        onClick = { retryNonce++ },
                        modifier = Modifier.heightIn(min = GenieTokens.MinTouchTarget),
                    ) {
                        Icon(Icons.Default.Refresh, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(modifier = Modifier.width(6.dp))
                        Text("Retry Preview")
                    }
                }
            }
        } else if (preview3d == null) {
            PopupGlassSurface(
                modifier = Modifier
                    .align(Alignment.Center)
                    .padding(horizontal = 24.dp),
            ) {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Icon(
                        imageVector = Icons.Default.ThreeDRotation,
                        contentDescription = null,
                        tint = GenieTokens.AccentBlueLight,
                        modifier = Modifier.size(28.dp),
                    )
                    Text(
                        text = "Generate or open a 3D result to inspect it here.",
                        style = MaterialTheme.typography.bodySmall,
                        color = GenieTokens.TextSecondary,
                    )
                }
            }
        }

        // Bottom M3 Expressive Light-Edit Floating Toolbar
        Box(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                .padding(horizontal = 10.dp, vertical = 10.dp),
            contentAlignment = Alignment.Center,
        ) {
            HorizontalFloatingToolbar(
                expanded = true,
                colors = FloatingToolbarDefaults.standardFloatingToolbarColors(
                    toolbarContainerColor = GenieTokens.BgSmokedGlass,
                    toolbarContentColor = GenieTokens.TextPrimary,
                ),
                shape = RoundedCornerShape(GenieTokens.Radii.Pill),
                contentPadding = PaddingValues(horizontal = 8.dp, vertical = 4.dp),
                modifier = Modifier
                    .border(1.dp, GenieTokens.PopupBorder, RoundedCornerShape(GenieTokens.Radii.Pill)),
            ) {
                Row(
                    modifier = Modifier.horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    PreviewToolbarPill(
                        label = "Orient",
                        icon = Icons.Default.ThreeDRotation,
                        selected = activeSheet == ActivePreviewSheet.ORIENT,
                        enabled = preview3d != null,
                        onClick = { activeSheet = ActivePreviewSheet.ORIENT },
                    )
                    PreviewToolbarPill(
                        label = "Spin",
                        icon = Icons.Default.RotateRight,
                        selected = effectiveEditState.spin,
                        enabled = preview3d != null,
                        onClick = { onSendPreviewEdit(PreviewEditPayload.ToggleSpin()) },
                    )
                    PreviewToolbarPill(
                        label = "Textures",
                        icon = Icons.Default.Image,
                        selected = effectiveEditState.textures,
                        enabled = preview3d != null,
                        onClick = { onSendPreviewEdit(PreviewEditPayload.ToggleTextures()) },
                    )
                    PreviewToolbarPill(
                        label = "Wireframe",
                        icon = Icons.Default.GridOn,
                        selected = effectiveEditState.wireframe,
                        enabled = preview3d != null,
                        onClick = { onSendPreviewEdit(PreviewEditPayload.ToggleWireframe()) },
                    )
                    PreviewToolbarPill(
                        label = "Lighting",
                        icon = Icons.Default.LightMode,
                        selected = activeSheet == ActivePreviewSheet.LIGHTING,
                        enabled = preview3d != null,
                        onClick = { activeSheet = ActivePreviewSheet.LIGHTING },
                    )
                    PreviewToolbarPill(
                        label = "Finish",
                        icon = Icons.Default.Palette,
                        selected = activeSheet == ActivePreviewSheet.FINISH,
                        enabled = preview3d != null,
                        onClick = { activeSheet = ActivePreviewSheet.FINISH },
                    )
                    PreviewToolbarPill(
                        label = "Continue on Desktop",
                        icon = Icons.Default.DesktopWindows,
                        selected = false,
                        enabled = true,
                        accented = true,
                        onClick = onContinueOnDesktop,
                    )
                }
            }
        }
    }

    // Light-Edit Sheets (Orient / Lighting / Finish)
    activeSheet?.let { sheet ->
        val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
        ModalBottomSheet(
            onDismissRequest = { activeSheet = null },
            sheetState = sheetState,
            containerColor = GenieTokens.BgPanel,
            contentColor = GenieTokens.TextPrimary,
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 20.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                when (sheet) {
                    ActivePreviewSheet.ORIENT -> {
                        Text(
                            text = "Orient Model",
                            style = MaterialTheme.typography.titleLarge,
                            fontWeight = FontWeight.SemiBold,
                        )
                        Text(
                            text = "Pitch ${effectiveEditState.pitchDeg.toInt()}° · Yaw ${effectiveEditState.yawDeg.toInt()}° · Roll ${effectiveEditState.rollDeg.toInt()}°",
                            style = MaterialTheme.typography.bodySmall,
                            color = GenieTokens.TextMuted,
                        )
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            OutlinedButton(
                                onClick = { onSendPreviewEdit(PreviewEditPayload.RotateX(-15.0)) },
                                modifier = Modifier
                                    .weight(1f)
                                    .heightIn(min = GenieTokens.MinTouchTarget),
                            ) { Text("Pitch -15°") }
                            OutlinedButton(
                                onClick = { onSendPreviewEdit(PreviewEditPayload.RotateX(15.0)) },
                                modifier = Modifier
                                    .weight(1f)
                                    .heightIn(min = GenieTokens.MinTouchTarget),
                            ) { Text("Pitch +15°") }
                        }
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            OutlinedButton(
                                onClick = { onSendPreviewEdit(PreviewEditPayload.RotateY(-90.0)) },
                                modifier = Modifier
                                    .weight(1f)
                                    .heightIn(min = GenieTokens.MinTouchTarget),
                            ) { Text("Yaw -90°") }
                            OutlinedButton(
                                onClick = { onSendPreviewEdit(PreviewEditPayload.RotateY(90.0)) },
                                modifier = Modifier
                                    .weight(1f)
                                    .heightIn(min = GenieTokens.MinTouchTarget),
                            ) { Text("Yaw +90°") }
                        }
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            OutlinedButton(
                                onClick = { onSendPreviewEdit(PreviewEditPayload.RotateZ(90.0)) },
                                modifier = Modifier
                                    .weight(1f)
                                    .heightIn(min = GenieTokens.MinTouchTarget),
                            ) {
                                Icon(Icons.Default.Rotate90DegreesCcw, contentDescription = null, modifier = Modifier.size(16.dp))
                                Spacer(modifier = Modifier.width(6.dp))
                                Text("Roll 90°")
                            }
                            Button(
                                onClick = { onSendPreviewEdit(PreviewEditPayload.AutoLevel) },
                                colors = ButtonDefaults.buttonColors(containerColor = GenieTokens.AccentBlue),
                                modifier = Modifier
                                    .weight(1f)
                                    .heightIn(min = GenieTokens.MinTouchTarget),
                            ) {
                                Icon(Icons.Default.AutoAwesome, contentDescription = null, modifier = Modifier.size(16.dp))
                                Spacer(modifier = Modifier.width(6.dp))
                                Text("Auto-Level")
                            }
                        }
                        TextButton(
                            onClick = { onSendPreviewEdit(PreviewEditPayload.ResetOrientation) },
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(min = GenieTokens.MinTouchTarget),
                        ) {
                            Text("Reset Orientation", color = GenieTokens.AccentBlueLight)
                        }
                    }

                    ActivePreviewSheet.LIGHTING -> {
                        Text(
                            text = "Studio Lighting",
                            style = MaterialTheme.typography.titleLarge,
                            fontWeight = FontWeight.SemiBold,
                        )
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            PreviewLightingPreset.entries.forEach { preset ->
                                FilterChip(
                                    selected = effectiveEditState.lighting == preset,
                                    onClick = {
                                        onSendPreviewEdit(PreviewEditPayload.SetLighting(preset))
                                    },
                                    label = { Text(preset.label) },
                                    leadingIcon = if (effectiveEditState.lighting == preset) {
                                        { Icon(Icons.Default.Check, contentDescription = null, modifier = Modifier.size(16.dp)) }
                                    } else null,
                                    colors = FilterChipDefaults.filterChipColors(
                                        selectedContainerColor = GenieTokens.AccentBlue.copy(alpha = 0.25f),
                                        selectedLabelColor = GenieTokens.TextPrimary,
                                    ),
                                    modifier = Modifier
                                        .weight(1f)
                                        .heightIn(min = GenieTokens.MinTouchTarget),
                                )
                            }
                        }
                    }

                    ActivePreviewSheet.FINISH -> {
                        Text(
                            text = "Surface Finish & Tint",
                            style = MaterialTheme.typography.titleLarge,
                            fontWeight = FontWeight.SemiBold,
                        )
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            PreviewMaterialPreset.entries.forEach { preset ->
                                FilterChip(
                                    selected = effectiveEditState.materialPreset == preset,
                                    onClick = {
                                        onSendPreviewEdit(
                                            PreviewEditPayload.SetMaterial(
                                                materialPreset = preset,
                                                tintHex = effectiveEditState.tintHex,
                                            )
                                        )
                                    },
                                    label = { Text(preset.label) },
                                    leadingIcon = if (effectiveEditState.materialPreset == preset) {
                                        { Icon(Icons.Default.Layers, contentDescription = null, modifier = Modifier.size(16.dp)) }
                                    } else null,
                                    colors = FilterChipDefaults.filterChipColors(
                                        selectedContainerColor = GenieTokens.AccentViolet.copy(alpha = 0.28f),
                                        selectedLabelColor = GenieTokens.TextPrimary,
                                    ),
                                    modifier = Modifier.heightIn(min = GenieTokens.MinTouchTarget),
                                )
                            }
                        }
                        Text(
                            text = "Tint Overlay",
                            style = MaterialTheme.typography.labelLarge,
                            color = GenieTokens.TextSecondary,
                        )
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            TINT_SWATCHES.forEach { (hex, label) ->
                                val isSelected = effectiveEditState.tintHex.equals(hex, ignoreCase = true) ||
                                    (hex == null && effectiveEditState.tintHex == null)
                                val swatchColor = if (hex != null) {
                                    Color(android.graphics.Color.parseColor(hex))
                                } else {
                                    GenieTokens.BgElevated
                                }
                                Column(
                                    horizontalAlignment = Alignment.CenterHorizontally,
                                    verticalArrangement = Arrangement.spacedBy(4.dp),
                                ) {
                                    Box(
                                        modifier = Modifier
                                            .minTouchTarget()
                                            .clip(CircleShape)
                                            .background(swatchColor, CircleShape)
                                            .border(
                                                width = if (isSelected) 2.5.dp else 1.dp,
                                                color = if (isSelected) GenieTokens.AccentBlueLight else GenieTokens.PopupBorder,
                                                shape = CircleShape,
                                            )
                                            .clickable {
                                                onSendPreviewEdit(
                                                    PreviewEditPayload.SetMaterial(
                                                        materialPreset = effectiveEditState.materialPreset,
                                                        tintHex = hex,
                                                    )
                                                )
                                            },
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        if (isSelected) {
                                            Icon(
                                                imageVector = Icons.Default.Check,
                                                contentDescription = label,
                                                tint = if (hex == "#F8FAFC") GenieTokens.TextInverse else GenieTokens.TextPrimary,
                                                modifier = Modifier.size(18.dp),
                                            )
                                        }
                                    }
                                    Text(
                                        text = label,
                                        style = MaterialTheme.typography.labelSmall,
                                        color = GenieTokens.TextMuted,
                                    )
                                }
                            }
                        }
                    }
                }
                Spacer(modifier = Modifier.height(16.dp))
            }
        }
    }
}

@Composable
private fun PreviewToolbarPill(
    label: String,
    icon: ImageVector,
    selected: Boolean,
    enabled: Boolean,
    onClick: () -> Unit,
    accented: Boolean = false,
) {
    val containerColor = when {
        accented -> GenieTokens.AccentViolet.copy(alpha = 0.28f)
        selected -> GenieTokens.AccentBlue.copy(alpha = 0.30f)
        else -> GenieTokens.BgElevated.copy(alpha = 0.72f)
    }
    val borderColor = when {
        accented -> GenieTokens.AccentVioletLight.copy(alpha = 0.65f)
        selected -> GenieTokens.AccentBlueLight
        else -> GenieTokens.BorderSubtle
    }
    val contentColor = when {
        !enabled -> GenieTokens.TextMuted.copy(alpha = 0.55f)
        accented -> GenieTokens.AccentVioletLight
        selected -> GenieTokens.TextPrimary
        else -> GenieTokens.TextSecondary
    }

    Surface(
        onClick = onClick,
        enabled = enabled,
        shape = RoundedCornerShape(GenieTokens.Radii.Pill),
        color = containerColor,
        border = BorderStroke(1.dp, borderColor),
        modifier = Modifier.heightIn(min = GenieTokens.MinTouchTarget),
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 12.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Icon(
                imageVector = icon,
                contentDescription = null,
                tint = contentColor,
                modifier = Modifier.size(17.dp),
            )
            Text(
                text = label,
                style = MaterialTheme.typography.labelMedium,
                fontWeight = if (selected || accented) FontWeight.SemiBold else FontWeight.Medium,
                color = contentColor,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}
