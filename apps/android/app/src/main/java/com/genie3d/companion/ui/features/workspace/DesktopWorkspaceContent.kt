package com.genie3d.companion.ui.features.workspace

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.FolderOpen
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.WifiOff
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.genie3d.companion.core.media.ImageCompressor
import com.genie3d.companion.core.media.ImageGeometry
import com.genie3d.companion.core.media.Preview3DCache
import com.genie3d.companion.core.model.CapturedFrameMetadata
import com.genie3d.companion.core.model.ConnectionState
import com.genie3d.companion.core.model.PairedDesktop
import com.genie3d.companion.core.model.WorkspaceDocument
import com.genie3d.companion.core.model.WorkspaceMediaItem
import com.genie3d.companion.core.network.DesktopWorkspaceService
import com.genie3d.companion.core.network.NetworkService
import com.genie3d.companion.core.network.RemotePairingClient
import com.genie3d.companion.core.storage.KeystoreHelper
import com.genie3d.companion.ui.features.preview3d.Preview3DViewport
import com.genie3d.companion.ui.theme.GenieTokens
import com.genie3d.companion.ui.theme.ObsidianGlassCard
import com.genie3d.companion.ui.theme.StudioViewportBackdrop
import com.genie3d.companion.ui.theme.minTouchTarget
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream

private const val MAX_RAW_PICK_BYTES = 33_554_432L
private const val MAX_UPLOAD_QUEUE_ITEMS = 20

internal suspend fun enqueueGalleryUris(
    context: Context,
    uris: List<Uri>,
    keystoreHelper: KeystoreHelper,
): String? = withContext(Dispatchers.IO) {
    val quality = keystoreHelper.loadPhotoUploadQuality()
    for (uri in uris.take(MAX_UPLOAD_QUEUE_ITEMS)) {
        if (NetworkService.shared.uploadQueue.value.size >= MAX_UPLOAD_QUEUE_ITEMS) {
            return@withContext "The queue supports up to $MAX_UPLOAD_QUEUE_ITEMS photos."
        }
        val rawFile = File.createTempFile("raw_gallery_", ".tmp", context.cacheDir)
        try {
            var totalBytes = 0L
            context.contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(rawFile).use { output ->
                    val buffer = ByteArray(8192)
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        totalBytes += count
                        require(totalBytes <= MAX_RAW_PICK_BYTES) { "Choose photos up to 32 MiB." }
                        output.write(buffer, 0, count)
                    }
                    output.flush()
                }
            } ?: error("Photo unavailable.")

            val prepared = ImageCompressor.prepareForUpload(
                sourceFile = rawFile,
                quality = quality,
                cacheDir = context.cacheDir,
            )
            val sha256 = NetworkService.shared.calculateSha256(prepared.file)
            val displayName = resolveDisplayFilename(
                context = context,
                uri = uri,
                fallbackExt = ImageGeometry.extensionForMime(prepared.mimeType),
            )
            val frameMeta = CapturedFrameMetadata(
                filename = displayName,
                checksumSha256 = sha256,
                width = prepared.metadata.encodedWidth,
                height = prepared.metadata.encodedHeight,
            )
            NetworkService.shared.enqueuePhoto(
                file = prepared.file,
                filename = displayName,
                metadata = frameMeta,
                compressionMetadata = prepared.metadata,
            )
        } catch (error: Exception) {
            return@withContext error.message ?: "Photo import failed."
        } finally {
            rawFile.delete()
        }
    }
    null
}

private fun resolveDisplayFilename(
    context: Context,
    uri: Uri,
    fallbackExt: String,
): String {
    var rawName: String? = null
    runCatching {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0) rawName = cursor.getString(idx)
            }
        }
    }
    val base = rawName
        ?.substringBeforeLast('.')
        ?.replace(Regex("[^a-zA-Z0-9._-]"), "_")
        ?.take(80)
        ?.ifBlank { null }
        ?: "photo_${System.currentTimeMillis()}"
    return if (base.endsWith(fallbackExt, ignoreCase = true)) base else "$base$fallbackExt"
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DesktopWorkspaceContent(
    isCompact: Boolean,
    keystoreHelper: KeystoreHelper,
    preview3DCache: Preview3DCache,
    connectionState: ConnectionState,
    currentDesktop: PairedDesktop?,
    mediaItems: List<WorkspaceMediaItem>,
    onCapture: () -> Unit,
    onNavigateToSettings: () -> Unit,
    onFetchMedia: (kind: String, query: String?) -> Unit,
    onStageMedia: (WorkspaceMediaItem) -> Unit,
    modifier: Modifier = Modifier,
) {
    val service = DesktopWorkspaceService
    val workspace by service.workspace.collectAsState()
    val optimisticEditState by service.optimisticEditState.collectAsState()
    val message by service.message.collectAsState()
    val pending by service.pending.collectAsState()
    val synced by service.synchronized.collectAsState()

    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    var prompt by rememberSaveable { mutableStateOf("") }
    var promptRevision by rememberSaveable { mutableStateOf("") }
    var dirty by rememberSaveable { mutableStateOf(false) }
    var showModelSheet by rememberSaveable { mutableStateOf(false) }
    var showMediaSheet by rememberSaveable { mutableStateOf(false) }
    var showDesktopContinueDialog by rememberSaveable { mutableStateOf(false) }
    var maskModeActive by rememberSaveable { mutableStateOf(true) }
    var importError by remember { mutableStateOf("") }
    var importingPhotos by remember { mutableStateOf(false) }

    var downloadedBytes by remember { mutableStateOf<ByteArray?>(null) }
    var downloading by remember { mutableStateOf(false) }
    var downloadMessage by remember { mutableStateOf("") }

    val saveFileLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.CreateDocument("model/gltf-binary")
    ) { uri ->
        val bytes = downloadedBytes
        if (uri == null || bytes == null) {
            downloadedBytes = null
            downloadMessage = "Save cancelled."
        } else {
            scope.launch {
                try {
                    withContext(Dispatchers.IO) {
                        (context.contentResolver.openOutputStream(uri)
                            ?: error("Phone location cannot be written.")).use { it.write(bytes) }
                    }
                    downloadMessage = "GLB saved to your chosen phone location."
                } catch (error: Exception) {
                    downloadMessage = error.message ?: "Could not save GLB."
                } finally {
                    downloadedBytes = null
                }
            }
        }
    }

    val galleryLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.GetMultipleContents()
    ) { uris ->
        if (uris.isEmpty()) return@rememberLauncherForActivityResult
        importError = ""
        importingPhotos = true
        scope.launch {
            try {
                val errorMsg = enqueueGalleryUris(
                    context = context,
                    uris = uris,
                    keystoreHelper = keystoreHelper,
                )
                if (!errorMsg.isNullOrBlank()) {
                    importError = errorMsg
                }
            } finally {
                importingPhotos = false
            }
        }
    }

    LaunchedEffect(workspace?.revision) {
        if (!dirty) {
            prompt = workspace?.prompt ?: ""
            promptRevision = workspace?.revision ?: ""
        }
    }

    val canEdit = synced && connectionState.isConnected && !pending && workspace?.busy != true

    val currentWorkspace = workspace
    val sendEdit: (String, Any) -> Unit = { fieldId, value ->
        currentWorkspace?.let { doc ->
            service.send(
                JSONObject()
                    .put("type", "workspace_edit")
                    .put("field", fieldId)
                    .put("value", value)
                    .put("revision", doc.revision)
            )
        }
    }
    val sendAction: (String) -> Unit = { actionId ->
        service.send(
            JSONObject()
                .put("type", "workspace_action")
                .put("action", actionId)
        )
    }

    if (isCompact) {
        Column(
            modifier = modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            WorkspaceHeaderBar(
                workspace = currentWorkspace,
                connectionState = connectionState,
                currentDesktop = currentDesktop,
                pending = pending,
                onRefresh = { scope.launch { service.refresh() } },
                onNavigateToSettings = onNavigateToSettings,
            )

            if (currentWorkspace == null) {
                EmptyWorkspaceBanner(
                    connectionState = connectionState,
                    currentDesktop = currentDesktop,
                    message = message,
                    onNavigateToSettings = onNavigateToSettings,
                )
            } else {
                val maskEnabled = currentWorkspace.actions.any { it.id == "mask_stroke" && it.enabled }
                val selectedInput = currentWorkspace.inputs.firstOrNull { it.selected }

                if (currentWorkspace.preview3d != null || currentWorkspace.stage == "Result") {
                    Preview3DViewport(
                        preview3d = currentWorkspace.preview3d,
                        optimisticEditState = optimisticEditState,
                        preview3DCache = preview3DCache,
                        onSendPreviewEdit = { payload -> service.sendPreviewEdit(payload) },
                        onContinueOnDesktop = { showDesktopContinueDialog = true },
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(330.dp),
                    )
                }

                if (maskEnabled && selectedInput != null && maskModeActive) {
                    val hasUndo = currentWorkspace.actions.any {
                        it.id in listOf("mask_undo", "undo_mask", "undo") && it.enabled
                    }
                    TouchMaskCanvas(
                        input = selectedInput,
                        revision = currentWorkspace.revision,
                        enabled = canEdit,
                        hasUndoAction = hasUndo,
                        onSendMaskStroke = { strokeValue ->
                            service.send(
                                JSONObject()
                                    .put("type", "workspace_action")
                                    .put("action", "mask_stroke")
                                    .put("revision", currentWorkspace.revision)
                                    .put("value", strokeValue)
                            )
                        },
                        onUndoDesktopAction = {
                            val undoId = currentWorkspace.actions.firstOrNull {
                                it.id in listOf("mask_undo", "undo_mask", "undo") && it.enabled
                            }?.id
                            if (undoId != null) sendAction(undoId)
                        },
                        onDone = { maskModeActive = false },
                    )
                } else if (maskEnabled && selectedInput != null && !maskModeActive) {
                    OutlinedButton(
                        onClick = { maskModeActive = true },
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = GenieTokens.MinTouchTarget),
                    ) {
                        Text("Open Touch Mask Editor")
                    }
                }

                if (dirty && prompt == currentWorkspace.prompt) {
                    SideEffect { dirty = false }
                }

                OmniboxCard(
                    workspace = currentWorkspace,
                    canEdit = canEdit,
                    prompt = prompt,
                    dirty = dirty,
                    promptConflict = dirty && promptRevision != currentWorkspace.revision,
                    onPromptChange = { next ->
                        if (!dirty) promptRevision = currentWorkspace.revision
                        dirty = true
                        prompt = next
                    },
                    onSavePrompt = {
                        service.send(
                            JSONObject()
                                .put("type", "workspace_edit")
                                .put("field", "prompt")
                                .put("value", prompt)
                                .put("revision", promptRevision.ifEmpty { currentWorkspace.revision })
                        )
                    },
                    onDiscardPrompt = {
                        prompt = currentWorkspace.prompt
                        promptRevision = currentWorkspace.revision
                        dirty = false
                    },
                    onTakePhoto = onCapture,
                    onPickGallery = { galleryLauncher.launch("image/*") },
                    onOpenDesktopMedia = {
                        showMediaSheet = true
                        onFetchMedia("all", null)
                    },
                    onOpenModelSheet = { showModelSheet = true },
                    onSendWorkspaceEdit = sendEdit,
                    onSendWorkspaceAction = sendAction,
                )

                WorkspaceStatusAndDownloadCards(
                    workspace = currentWorkspace,
                    canEdit = canEdit,
                    importingPhotos = importingPhotos,
                    importError = importError,
                    downloading = downloading,
                    hasPendingSave = downloadedBytes != null,
                    downloadMessage = downloadMessage,
                    syncMessage = if (pending) "Syncing with desktop…" else message,
                    onOpenSettingsSheet = { showModelSheet = true },
                    onDownloadGlb = { file ->
                        downloading = true
                        downloadMessage = ""
                        scope.launch {
                            try {
                                downloadedBytes = RemotePairingClient.download(file)
                                saveFileLauncher.launch(file.name)
                            } catch (error: Exception) {
                                downloadMessage = error.message ?: "Download failed."
                            } finally {
                                downloading = false
                            }
                        }
                    },
                )
            }

            Spacer(modifier = Modifier.height(72.dp))
        }
    } else {
        // Medium / Expanded Tablet Split-Pane Workspace
        Row(
            modifier = modifier
                .fillMaxSize()
                .padding(16.dp),
            horizontalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Column(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxHeight(),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                WorkspaceHeaderBar(
                    workspace = currentWorkspace,
                    connectionState = connectionState,
                    currentDesktop = currentDesktop,
                    pending = pending,
                    onRefresh = { scope.launch { service.refresh() } },
                    onNavigateToSettings = onNavigateToSettings,
                )

                if (currentWorkspace == null) {
                    Box(modifier = Modifier.weight(1f).fillMaxWidth()) {
                        EmptyWorkspaceBanner(
                            connectionState = connectionState,
                            currentDesktop = currentDesktop,
                            message = message,
                            onNavigateToSettings = onNavigateToSettings,
                        )
                    }
                } else {
                    val maskEnabled = currentWorkspace.actions.any { it.id == "mask_stroke" && it.enabled }
                    val selectedInput = currentWorkspace.inputs.firstOrNull { it.selected }

                    if (maskEnabled && selectedInput != null && maskModeActive) {
                        val hasUndo = currentWorkspace.actions.any {
                            it.id in listOf("mask_undo", "undo_mask", "undo") && it.enabled
                        }
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .fillMaxWidth()
                                .verticalScroll(rememberScrollState()),
                        ) {
                            TouchMaskCanvas(
                                input = selectedInput,
                                revision = currentWorkspace.revision,
                                enabled = canEdit,
                                hasUndoAction = hasUndo,
                                onSendMaskStroke = { strokeValue ->
                                    service.send(
                                        JSONObject()
                                            .put("type", "workspace_action")
                                            .put("action", "mask_stroke")
                                            .put("revision", currentWorkspace.revision)
                                            .put("value", strokeValue)
                                    )
                                },
                                onUndoDesktopAction = {
                                    val undoId = currentWorkspace.actions.firstOrNull {
                                        it.id in listOf("mask_undo", "undo_mask", "undo") && it.enabled
                                    }?.id
                                    if (undoId != null) sendAction(undoId)
                                },
                                onDone = { maskModeActive = false },
                            )
                        }
                    } else if (currentWorkspace.preview3d != null || currentWorkspace.stage == "Result") {
                        Preview3DViewport(
                            preview3d = currentWorkspace.preview3d,
                            optimisticEditState = optimisticEditState,
                            preview3DCache = preview3DCache,
                            onSendPreviewEdit = { payload -> service.sendPreviewEdit(payload) },
                            onContinueOnDesktop = { showDesktopContinueDialog = true },
                            modifier = Modifier
                                .weight(1f)
                                .fillMaxWidth(),
                        )
                    } else {
                        StudioViewportBackdrop(
                            modifier = Modifier
                                .weight(1f)
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(GenieTokens.Radii.Lg)),
                        ) {
                            Column(
                                modifier = Modifier
                                    .align(Alignment.Center)
                                    .padding(24.dp),
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                Text(
                                    text = currentWorkspace.project.ifEmpty { "Genie3D Studio" },
                                    style = MaterialTheme.typography.headlineSmall,
                                    color = GenieTokens.TextPrimary,
                                    fontWeight = FontWeight.SemiBold,
                                )
                                Text(
                                    text = "${currentWorkspace.mode} · ${currentWorkspace.stage}",
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = GenieTokens.TextMuted,
                                )
                                if (maskEnabled && selectedInput != null) {
                                    OutlinedButton(onClick = { maskModeActive = true }) {
                                        Text("Open Touch Mask Editor")
                                    }
                                }
                            }
                        }
                    }
                }
            }

            Column(
                modifier = Modifier
                    .width(380.dp)
                    .fillMaxHeight()
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                if (currentWorkspace != null) {
                    if (dirty && prompt == currentWorkspace.prompt) {
                        SideEffect { dirty = false }
                    }

                    OmniboxCard(
                        workspace = currentWorkspace,
                        canEdit = canEdit,
                        prompt = prompt,
                        dirty = dirty,
                        promptConflict = dirty && promptRevision != currentWorkspace.revision,
                        onPromptChange = { next ->
                            if (!dirty) promptRevision = currentWorkspace.revision
                            dirty = true
                            prompt = next
                        },
                        onSavePrompt = {
                            service.send(
                                JSONObject()
                                    .put("type", "workspace_edit")
                                    .put("field", "prompt")
                                    .put("value", prompt)
                                    .put("revision", promptRevision.ifEmpty { currentWorkspace.revision })
                            )
                        },
                        onDiscardPrompt = {
                            prompt = currentWorkspace.prompt
                            promptRevision = currentWorkspace.revision
                            dirty = false
                        },
                        onTakePhoto = onCapture,
                        onPickGallery = { galleryLauncher.launch("image/*") },
                        onOpenDesktopMedia = {
                            showMediaSheet = true
                            onFetchMedia("all", null)
                        },
                        onOpenModelSheet = { showModelSheet = true },
                        onSendWorkspaceEdit = sendEdit,
                        onSendWorkspaceAction = sendAction,
                    )

                    WorkspaceStatusAndDownloadCards(
                        workspace = currentWorkspace,
                        canEdit = canEdit,
                        importingPhotos = importingPhotos,
                        importError = importError,
                        downloading = downloading,
                        hasPendingSave = downloadedBytes != null,
                        downloadMessage = downloadMessage,
                        syncMessage = if (pending) "Syncing with desktop…" else message,
                        onOpenSettingsSheet = { showModelSheet = true },
                        onDownloadGlb = { file ->
                            downloading = true
                            downloadMessage = ""
                            scope.launch {
                                try {
                                    downloadedBytes = RemotePairingClient.download(file)
                                    saveFileLauncher.launch(file.name)
                                } catch (error: Exception) {
                                    downloadMessage = error.message ?: "Download failed."
                                } finally {
                                    downloading = false
                                }
                            }
                        },
                    )
                } else {
                    ObsidianGlassCard(modifier = Modifier.fillMaxWidth()) {
                        Text(
                            text = "Inspector",
                            style = MaterialTheme.typography.titleMedium,
                            color = GenieTokens.TextPrimary,
                        )
                        Spacer(modifier = Modifier.height(6.dp))
                        Text(
                            text = message,
                            style = MaterialTheme.typography.bodySmall,
                            color = GenieTokens.TextMuted,
                        )
                    }
                }
                Spacer(modifier = Modifier.height(72.dp))
            }
        }
    }

    if (showModelSheet && currentWorkspace != null) {
        ModelDrillDownSheet(
            workspace = currentWorkspace,
            canEdit = canEdit,
            onSelectField = { fieldId, value -> sendEdit(fieldId, value) },
            onDismiss = { showModelSheet = false },
        )
    }

    if (showMediaSheet) {
        val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
        ModalBottomSheet(
            onDismissRequest = { showMediaSheet = false },
            sheetState = sheetState,
            containerColor = GenieTokens.BgPanel,
            contentColor = GenieTokens.TextPrimary,
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = "Desktop Media Library",
                        style = MaterialTheme.typography.titleLarge,
                        fontWeight = FontWeight.SemiBold,
                        color = GenieTokens.TextPrimary,
                    )
                    IconButton(
                        onClick = { onFetchMedia("all", null) },
                        modifier = Modifier.minTouchTarget(),
                    ) {
                        Icon(
                            imageVector = Icons.Default.Refresh,
                            contentDescription = "Refresh desktop media",
                            tint = GenieTokens.AccentBlueLight,
                        )
                    }
                }
                if (mediaItems.isEmpty()) {
                    Text(
                        text = "No desktop media items listed yet. Generate or import assets on your desktop.",
                        style = MaterialTheme.typography.bodyMedium,
                        color = GenieTokens.TextMuted,
                        modifier = Modifier.padding(vertical = 16.dp),
                    )
                } else {
                    LazyColumn(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(max = 420.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        items(mediaItems, key = { it.id }) { item ->
                            Surface(
                                shape = RoundedCornerShape(GenieTokens.Radii.Row),
                                color = GenieTokens.BgHub,
                                border = BorderStroke(1.dp, GenieTokens.BorderSubtle),
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .heightIn(min = GenieTokens.MinTouchTarget),
                            ) {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 12.dp, vertical = 10.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    Icon(
                                        imageVector = Icons.Default.FolderOpen,
                                        contentDescription = null,
                                        tint = GenieTokens.AccentBlueLight,
                                    )
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(
                                            text = item.name,
                                            style = MaterialTheme.typography.bodyMedium,
                                            color = GenieTokens.TextPrimary,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        Text(
                                            text = item.kind,
                                            style = MaterialTheme.typography.bodySmall,
                                            color = GenieTokens.TextMuted,
                                        )
                                    }
                                    TextButton(
                                        onClick = {
                                            onStageMedia(item)
                                            showMediaSheet = false
                                        },
                                        enabled = canEdit,
                                        modifier = Modifier.minTouchTarget(),
                                    ) {
                                        Text("Stage", color = GenieTokens.AccentBlueLight)
                                    }
                                }
                            }
                        }
                    }
                }
                Spacer(modifier = Modifier.height(16.dp))
            }
        }
    }

    if (showDesktopContinueDialog) {
        AlertDialog(
            onDismissRequest = { showDesktopContinueDialog = false },
            containerColor = GenieTokens.BgPanel,
            titleContentColor = GenieTokens.TextPrimary,
            textContentColor = GenieTokens.TextSecondary,
            title = { Text("Continue on Genie3D Desktop") },
            text = {
                Text(
                    "Heavy 3D sculpting, boolean cutters, CADFit, and high-resolution exports run on your paired Genie3D Desktop. Light edits made here are already synced."
                )
            },
            confirmButton = {
                TextButton(onClick = { showDesktopContinueDialog = false }) {
                    Text("Got it", color = GenieTokens.AccentBlueLight)
                }
            },
        )
    }
}

@Composable
private fun WorkspaceHeaderBar(
    workspace: WorkspaceDocument?,
    connectionState: ConnectionState,
    currentDesktop: PairedDesktop?,
    pending: Boolean,
    onRefresh: () -> Unit,
    onNavigateToSettings: () -> Unit,
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = workspace?.project?.ifEmpty { "Untitled project" } ?: "Workspace",
                style = MaterialTheme.typography.titleLarge,
                fontWeight = FontWeight.Bold,
                color = GenieTokens.TextPrimary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = if (workspace != null) {
                    "${workspace.mode} · ${workspace.stage}"
                } else {
                    currentDesktop?.name ?: "No desktop paired"
                },
                style = MaterialTheme.typography.bodySmall,
                color = GenieTokens.TextMuted,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }

        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Surface(
                onClick = onNavigateToSettings,
                shape = CircleShape,
                color = GenieTokens.BgHub,
                border = BorderStroke(
                    1.dp,
                    if (connectionState.isConnected) GenieTokens.StatusOnline.copy(alpha = 0.5f) else GenieTokens.BorderSubtle,
                ),
                modifier = Modifier.heightIn(min = 40.dp),
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Icon(
                        imageVector = if (connectionState.isConnected) Icons.Default.CheckCircle else Icons.Default.WifiOff,
                        contentDescription = null,
                        tint = if (connectionState.isConnected) GenieTokens.StatusOnline else GenieTokens.StatusOffline,
                        modifier = Modifier.size(14.dp),
                    )
                    Text(
                        text = if (connectionState.isConnected) {
                            if (currentDesktop?.remote == true) "Relay/P2P" else "LAN"
                        } else {
                            "Offline"
                        },
                        style = MaterialTheme.typography.labelMedium,
                        color = GenieTokens.TextSecondary,
                    )
                }
            }

            IconButton(
                onClick = onRefresh,
                enabled = !pending,
                modifier = Modifier.minTouchTarget(),
            ) {
                if (pending) {
                    LoadingIndicator(
                        color = GenieTokens.AccentBlueLight,
                        modifier = Modifier.size(20.dp),
                    )
                } else {
                    Icon(
                        imageVector = Icons.Default.Refresh,
                        contentDescription = "Refresh workspace",
                        tint = GenieTokens.TextSecondary,
                    )
                }
            }
        }
    }
}

@Composable
private fun EmptyWorkspaceBanner(
    connectionState: ConnectionState,
    currentDesktop: PairedDesktop?,
    message: String,
    onNavigateToSettings: () -> Unit,
) {
    ObsidianGlassCard(modifier = Modifier.fillMaxWidth()) {
        if (connectionState.isConnected) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                LoadingIndicator(
                    color = GenieTokens.AccentBlueLight,
                    modifier = Modifier.size(28.dp),
                )
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = "Loading Desktop Workspace…",
                        style = MaterialTheme.typography.titleMedium,
                        color = GenieTokens.TextPrimary,
                    )
                    Text(
                        text = message,
                        style = MaterialTheme.typography.bodySmall,
                        color = GenieTokens.TextMuted,
                    )
                }
            }
        } else {
            Text(
                text = if (currentDesktop == null) {
                    "Pair with your Genie3D desktop to review the workspace, inspect 3D previews, and send photos."
                } else {
                    "Connection lost. Desktop work may still be running."
                },
                style = MaterialTheme.typography.bodyMedium,
                color = GenieTokens.TextSecondary,
            )
            Spacer(modifier = Modifier.height(10.dp))
            Button(
                onClick = onNavigateToSettings,
                colors = ButtonDefaults.buttonColors(
                    containerColor = GenieTokens.AccentBlue,
                    contentColor = GenieTokens.TextPrimary,
                ),
                modifier = Modifier.heightIn(min = GenieTokens.MinTouchTarget),
            ) {
                Text(if (currentDesktop == null) "Pair with Desktop" else "Open Connection Settings")
            }
        }
    }
}

@Composable
private fun WorkspaceStatusAndDownloadCards(
    workspace: WorkspaceDocument,
    canEdit: Boolean,
    importingPhotos: Boolean,
    importError: String,
    downloading: Boolean,
    hasPendingSave: Boolean,
    downloadMessage: String,
    syncMessage: String,
    onOpenSettingsSheet: () -> Unit,
    onDownloadGlb: (com.genie3d.companion.core.model.WorkspaceDownload) -> Unit,
) {
    if (importingPhotos) {
        ObsidianGlassCard(modifier = Modifier.fillMaxWidth()) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                LoadingIndicator(
                    color = GenieTokens.AccentBlueLight,
                    modifier = Modifier.size(24.dp),
                )
                Text(
                    text = "Optimizing and queuing photos…",
                    style = MaterialTheme.typography.bodyMedium,
                    color = GenieTokens.TextSecondary,
                )
            }
        }
    }

    if (importError.isNotEmpty()) {
        ObsidianGlassCard(
            borderColor = GenieTokens.StatusError.copy(alpha = 0.55f),
            modifier = Modifier.fillMaxWidth(),
        ) {
            Text(
                text = importError,
                style = MaterialTheme.typography.bodySmall,
                color = GenieTokens.StatusError,
            )
        }
    }

    if (workspace.stage != "Input" && workspace.fields.isNotEmpty()) {
        ObsidianGlassCard(modifier = Modifier.fillMaxWidth()) {
            val summaryFields = workspace.fields.filter {
                it.readOnly == true || it.id in listOf("model", "octree_resolution", "octree_res", "octreeResolution")
            }
            summaryFields.forEach { field ->
                val valueStr = field.value.takeIf { it.isJsonPrimitive }?.asJsonPrimitive?.asString ?: ""
                val displayValue = field.options?.firstOrNull { it.id == valueStr }?.label ?: valueStr
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 3.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Text(field.label, style = MaterialTheme.typography.bodySmall, color = GenieTokens.TextMuted)
                    Text(displayValue, style = MaterialTheme.typography.bodySmall, color = GenieTokens.TextSecondary)
                }
            }
            Spacer(modifier = Modifier.height(6.dp))
            TextButton(
                onClick = onOpenSettingsSheet,
                modifier = Modifier.minTouchTarget(),
            ) {
                Text(
                    text = if (workspace.stage == "Result") "Export Settings" else "Generation Settings",
                    color = GenieTokens.AccentBlueLight,
                )
            }
        }
    }

    workspace.download?.let { file ->
        ObsidianGlassCard(modifier = Modifier.fillMaxWidth()) {
            Text(
                text = "Download to Phone",
                style = MaterialTheme.typography.titleMedium,
                color = GenieTokens.TextPrimary,
            )
            Spacer(modifier = Modifier.height(4.dp))
            Text(
                text = "${file.name} · ${String.format("%.1f", file.size / 1048576.0)} MiB",
                style = MaterialTheme.typography.bodySmall,
                color = GenieTokens.TextMuted,
            )
            Spacer(modifier = Modifier.height(10.dp))
            OutlinedButton(
                onClick = { onDownloadGlb(file) },
                enabled = canEdit && !downloading && !hasPendingSave,
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = GenieTokens.MinTouchTarget),
            ) {
                if (downloading) {
                    LoadingIndicator(
                        color = GenieTokens.AccentBlueLight,
                        modifier = Modifier.size(18.dp),
                    )
                    Spacer(modifier = Modifier.width(8.dp))
                    Text("Downloading GLB…")
                } else {
                    Icon(
                        imageVector = Icons.Default.Download,
                        contentDescription = null,
                        modifier = Modifier.size(18.dp),
                    )
                    Spacer(modifier = Modifier.width(8.dp))
                    Text("Save GLB to Phone")
                }
            }
            if (downloadMessage.isNotEmpty()) {
                Spacer(modifier = Modifier.height(6.dp))
                Text(
                    text = downloadMessage,
                    style = MaterialTheme.typography.bodySmall,
                    color = GenieTokens.TextSecondary,
                )
            }
        }
    }

    if (workspace.notice.isNotEmpty()) {
        ObsidianGlassCard(modifier = Modifier.fillMaxWidth()) {
            Text(
                text = workspace.notice,
                style = MaterialTheme.typography.bodySmall,
                color = GenieTokens.TextSecondary,
            )
        }
    }

    Text(
        text = syncMessage,
        style = MaterialTheme.typography.bodySmall,
        color = GenieTokens.TextMuted,
    )
}
