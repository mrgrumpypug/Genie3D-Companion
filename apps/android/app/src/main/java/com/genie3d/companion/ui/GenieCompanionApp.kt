package com.genie3d.companion.ui

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHostState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import com.genie3d.companion.core.media.Preview3DCache
import com.genie3d.companion.core.model.TransferStatus
import com.genie3d.companion.core.model.WorkspaceMediaItem
import com.genie3d.companion.core.network.DesktopWorkspaceService
import com.genie3d.companion.core.network.NetworkService
import com.genie3d.companion.core.network.RemotePairingClient
import com.genie3d.companion.core.storage.KeystoreHelper
import com.genie3d.companion.ui.adaptive.AdaptiveCompanionShell
import com.genie3d.companion.ui.adaptive.CompanionDestination
import com.genie3d.companion.ui.features.capture.CaptureScreen
import com.genie3d.companion.ui.features.projects.ProjectsScreen
import com.genie3d.companion.ui.features.settings.SettingsScreen
import com.genie3d.companion.ui.features.transfers.TransfersScreen
import com.genie3d.companion.ui.features.workspace.DesktopWorkspaceContent
import com.genie3d.companion.ui.features.workspace.GenerationMiniPlayer
import com.genie3d.companion.ui.features.workspace.enqueueGalleryUris
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONObject

@Composable
fun GenieCompanionApp(
    keystoreHelper: KeystoreHelper? = null,
    onStartCapture: () -> Unit = {},
    deviceLock: DeviceLock? = null,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val snackbarHostState = remember { SnackbarHostState() }
    val saveableStateHolder = rememberSaveableStateHolder()

    val resolvedKeystoreHelper = remember(keystoreHelper, context) {
        keystoreHelper ?: KeystoreHelper(context.applicationContext)
    }
    val preview3DCache = remember(context) {
        Preview3DCache(context.applicationContext.cacheDir)
    }

    val networkService = NetworkService.shared
    val connectionState by networkService.connectionState.collectAsState()
    val currentDesktop by networkService.currentDesktop.collectAsState()
    val uploadQueue by networkService.uploadQueue.collectAsState()
    val generationMessage by networkService.generationMessage.collectAsState()
    val generationProgress by networkService.generationProgress.collectAsState()
    val generationRunning by networkService.generationRunning.collectAsState()

    val workspace by DesktopWorkspaceService.workspace.collectAsState()
    val projects by DesktopWorkspaceService.projects.collectAsState()
    val mediaItems by DesktopWorkspaceService.mediaItems.collectAsState()

    var selectedDestination by rememberSaveable { mutableStateOf(CompanionDestination.WORKSPACE) }

    val captureGalleryLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.GetMultipleContents()
    ) { uris ->
        if (uris.isEmpty()) return@rememberLauncherForActivityResult
        scope.launch {
            val errorMsg = enqueueGalleryUris(
                context = context,
                uris = uris,
                keystoreHelper = resolvedKeystoreHelper,
            )
            if (!errorMsg.isNullOrBlank()) {
                snackbarHostState.showSnackbar(errorMsg)
            }
        }
    }

    LaunchedEffect(Unit) {
        while (true) {
            DesktopWorkspaceService.refresh()
            delay(2500)
        }
    }

    LaunchedEffect(connectionState.isConnected, currentDesktop?.deviceId) {
        if (connectionState.isConnected) {
            DesktopWorkspaceService.refresh()
            launch {
                runCatching { DesktopWorkspaceService.fetchProjects() }
            }
            if (currentDesktop?.remote == true) {
                launch {
                    runCatching { DesktopWorkspaceService.fetchMediaList() }
                }
            }
        }
    }

    val stageMediaItem: (WorkspaceMediaItem) -> Unit = { item ->
        val selectOrInclude = workspace?.actions?.firstOrNull {
            it.id == "select:${item.id}" || it.id == "include:${item.id}"
        }
        if (selectOrInclude != null) {
            DesktopWorkspaceService.send(
                JSONObject()
                    .put("type", "workspace_action")
                    .put("action", selectOrInclude.id)
            )
        } else {
            DesktopWorkspaceService.send(
                JSONObject()
                    .put("type", "workspace_edit")
                    .put("field", "stage_received")
                    .put("value", item.id)
            )
        }
    }

    AdaptiveCompanionShell(
        selectedDestination = selectedDestination,
        onSelectDestination = { destination ->
            selectedDestination = destination
            if (destination == CompanionDestination.CAPTURE) {
                onStartCapture()
            }
        },
        uploadQueue = uploadQueue,
        snackbarHostState = snackbarHostState,
        miniPlayer = { isCompact ->
            GenerationMiniPlayer(
                workspace = workspace,
                uploadQueue = uploadQueue,
                generationRunning = generationRunning,
                generationProgress = generationProgress,
                generationMessage = generationMessage,
                isConnected = connectionState.isConnected,
                isCompact = isCompact,
                onWorkspaceAction = { actionId ->
                    DesktopWorkspaceService.send(
                        JSONObject()
                            .put("type", "workspace_action")
                            .put("action", actionId)
                    )
                },
                onControlTransfer = { id, action ->
                    networkService.controlTransfer(id, action)
                },
                onCancelAllTransfers = {
                    networkService.cancelAllTransfers()
                },
                onJumpToWorkspace = {
                    selectedDestination = CompanionDestination.WORKSPACE
                },
            )
        },
    ) { isCompact ->
        saveableStateHolder.SaveableStateProvider(selectedDestination) {
            when (selectedDestination) {
                CompanionDestination.WORKSPACE -> {
                    DesktopWorkspaceContent(
                        isCompact = isCompact,
                        keystoreHelper = resolvedKeystoreHelper,
                        preview3DCache = preview3DCache,
                        connectionState = connectionState,
                        currentDesktop = currentDesktop,
                        mediaItems = mediaItems,
                        onCapture = {
                            selectedDestination = CompanionDestination.CAPTURE
                            onStartCapture()
                        },
                        onNavigateToSettings = {
                            selectedDestination = CompanionDestination.SETTINGS
                        },
                        onFetchMedia = { kind, query ->
                            scope.launch {
                                runCatching {
                                    DesktopWorkspaceService.fetchMediaList(kind = kind, query = query)
                                }.onFailure { err ->
                                    snackbarHostState.showSnackbar(
                                        err.message ?: "Could not load desktop media."
                                    )
                                }
                            }
                        },
                        onStageMedia = stageMediaItem,
                    )
                }

                CompanionDestination.CAPTURE -> {
                    CaptureScreen(
                        photoCount = uploadQueue.count { it.status != TransferStatus.CANCELLED },
                        onPhotoCaptured = { file, frameMeta, compressionMeta ->
                            networkService.enqueuePhoto(
                                file = file,
                                filename = frameMeta.filename,
                                metadata = frameMeta,
                                compressionMetadata = compressionMeta,
                            )
                        },
                        onPickGallery = {
                            captureGalleryLauncher.launch("image/*")
                        },
                    )
                }

                CompanionDestination.PROJECTS -> {
                    ProjectsScreen(
                        workspace = workspace,
                        projects = projects,
                        mediaItems = mediaItems,
                        isCompact = isCompact,
                        onRefreshProjects = {
                            scope.launch {
                                runCatching { DesktopWorkspaceService.fetchProjects() }
                                    .onFailure { err ->
                                        snackbarHostState.showSnackbar(
                                            err.message ?: "Could not refresh projects."
                                        )
                                    }
                            }
                        },
                        onOpenProject = { projectId ->
                            scope.launch {
                                runCatching { DesktopWorkspaceService.openProject(projectId) }
                                    .onSuccess {
                                        selectedDestination = CompanionDestination.WORKSPACE
                                    }
                                    .onFailure { err ->
                                        snackbarHostState.showSnackbar(
                                            err.message ?: "Could not open project."
                                        )
                                    }
                            }
                        },
                        onCreateProject = { name, mode ->
                            scope.launch {
                                runCatching { DesktopWorkspaceService.createProject(name, mode) }
                                    .onSuccess {
                                        selectedDestination = CompanionDestination.WORKSPACE
                                    }
                                    .onFailure { err ->
                                        snackbarHostState.showSnackbar(
                                            err.message ?: "Could not create project."
                                        )
                                    }
                            }
                        },
                        onFetchMedia = { kind, query ->
                            scope.launch {
                                runCatching {
                                    DesktopWorkspaceService.fetchMediaList(kind = kind, query = query)
                                }.onFailure { err ->
                                    snackbarHostState.showSnackbar(
                                        err.message ?: "Could not load desktop media."
                                    )
                                }
                            }
                        },
                        onStageMedia = { item ->
                            stageMediaItem(item)
                            selectedDestination = CompanionDestination.WORKSPACE
                        },
                    )
                }

                CompanionDestination.ACTIVITY -> {
                    TransfersScreen(
                        uploadQueue = uploadQueue,
                        connectionState = connectionState,
                        onRetryFailed = { networkService.retryFailedTransfers() },
                        onControlTransfer = { id, action ->
                            networkService.controlTransfer(id, action)
                        },
                        onCancelAll = { networkService.cancelAllTransfers() },
                    )
                }

                CompanionDestination.SETTINGS -> {
                    SettingsScreen(
                        connectionState = connectionState,
                        deviceLock = deviceLock,
                        currentDesktop = currentDesktop,
                        keystoreHelper = resolvedKeystoreHelper,
                        onPairRequested = { code, onError ->
                            scope.launch {
                                try {
                                    val paired = RemotePairingClient.pair(code) { sasNumber ->
                                        scope.launch {
                                            snackbarHostState.showSnackbar(
                                                message = "Verify $sasNumber matches desktop, then approve there.",
                                                duration = SnackbarDuration.Long,
                                            )
                                        }
                                    }
                                    networkService.setDesktop(paired)
                                    runCatching { DesktopWorkspaceService.refresh() }
                                } catch (error: Exception) {
                                    onError(error.message ?: "Pairing failed.")
                                }
                            }
                        },
                        onUnpair = { networkService.setDesktop(null) },
                        onReconnect = { networkService.startConnection() },
                    )
                }
            }
        }
    }
}
