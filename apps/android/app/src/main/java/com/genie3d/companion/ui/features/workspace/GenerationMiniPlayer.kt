package com.genie3d.companion.ui.features.workspace

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ExpandLess
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.OpenInNew
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.genie3d.companion.core.model.TransferItem
import com.genie3d.companion.core.model.TransferStatus
import com.genie3d.companion.core.model.WorkspaceAction
import com.genie3d.companion.core.model.WorkspaceDocument
import com.genie3d.companion.core.network.QueueReconnectPolicy
import com.genie3d.companion.ui.theme.GenieTokens
import com.genie3d.companion.ui.theme.minTouchTarget
import kotlin.math.roundToInt

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun GenerationMiniPlayer(
    workspace: WorkspaceDocument?,
    uploadQueue: List<TransferItem>,
    generationRunning: Boolean,
    generationProgress: Float,
    generationMessage: String,
    isConnected: Boolean,
    isCompact: Boolean,
    onWorkspaceAction: (String) -> Unit,
    onControlTransfer: (id: String, action: String) -> Unit,
    onCancelAllTransfers: () -> Unit,
    onJumpToWorkspace: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val activeQueueCount = remember(uploadQueue) {
        QueueReconnectPolicy.activeQueueBadgeCount(uploadQueue)
    }
    val job = workspace?.job
    val shouldShow = job != null || activeQueueCount > 0 || generationRunning
    if (!shouldShow) return

    var expanded by rememberSaveable { mutableStateOf(false) }

    val actions = workspace?.actions.orEmpty()
    val pauseAction = remember(actions) {
        actions.firstOrNull { it.id in listOf("pause", "job:pause", "pause_job") }
    }
    val resumeAction = remember(actions) {
        actions.firstOrNull { it.id in listOf("resume", "job:resume", "resume_job", "play") }
    }
    val stopAction = remember(actions) {
        actions.firstOrNull { it.id in listOf("stop", "cancel", "job:stop", "job:cancel", "cancel_job") }
    }

    val activeUpload = remember(uploadQueue) {
        uploadQueue.firstOrNull {
            it.status == TransferStatus.UPLOADING || it.status == TransferStatus.IMPORTING
        } ?: uploadQueue.firstOrNull {
            it.status == TransferStatus.PAUSED || it.status == TransferStatus.PENDING || it.status == TransferStatus.WAITING_FOR_CONNECTION
        }
    }

    val title = when {
        job != null -> workspace?.project?.ifBlank { null } ?: "Desktop Generation"
        generationRunning -> workspace?.project?.ifBlank { null } ?: "Generation Running"
        activeUpload != null -> "Uploading ${activeQueueCount} item${if (activeQueueCount == 1) "" else "s"}"
        else -> "Workspace Activity"
    }

    val statusText = when {
        job != null -> job.stage?.ifBlank { null } ?: job.state
        generationRunning && generationMessage.isNotBlank() -> generationMessage
        activeUpload != null -> "${activeUpload.filename} · ${activeUpload.status.name.lowercase().replace('_', ' ')}"
        else -> "Syncing…"
    }

    val resolvedProgress: Float? = when {
        job?.progress != null -> job.progress.toFloat().coerceIn(0f, 1f)
        generationRunning -> generationProgress.coerceIn(0f, 1f)
        activeUpload != null && activeQueueCount > 0 -> {
            val activeItems = uploadQueue.filter {
                it.status == TransferStatus.UPLOADING ||
                    it.status == TransferStatus.IMPORTING ||
                    it.status == TransferStatus.PENDING ||
                    it.status == TransferStatus.WAITING_FOR_CONNECTION
            }
            if (activeItems.isNotEmpty()) {
                activeItems.map { it.progress.coerceIn(0f, 1f) }.average().toFloat()
            } else null
        }
        else -> null
    }

    val isPausedState = job?.state?.equals("paused", ignoreCase = true) == true ||
        activeUpload?.status == TransferStatus.PAUSED

    val playPauseAction: WorkspaceAction? = if (isPausedState) resumeAction else pauseAction

    Surface(
        shape = RoundedCornerShape(if (isCompact) GenieTokens.Radii.Omnibox else GenieTokens.Radii.Lg),
        color = GenieTokens.BgSmokedGlass,
        border = BorderStroke(1.dp, GenieTokens.PopupBorder),
        shadowElevation = 14.dp,
        modifier = modifier
            .then(
                if (isCompact) {
                    Modifier.fillMaxWidth()
                } else {
                    Modifier.widthIn(max = 360.dp).fillMaxWidth()
                }
            ),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clickable(onClick = onJumpToWorkspace)
                .padding(horizontal = 12.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                if (resolvedProgress != null) {
                    LoadingIndicator(
                        progress = { resolvedProgress },
                        color = GenieTokens.AccentBlueLight,
                        modifier = Modifier.size(28.dp),
                    )
                } else {
                    LoadingIndicator(
                        color = GenieTokens.AccentBlueLight,
                        modifier = Modifier.size(28.dp),
                    )
                }

                Column(modifier = Modifier.weight(1f)) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Text(
                            text = title,
                            style = MaterialTheme.typography.labelLarge,
                            fontWeight = FontWeight.SemiBold,
                            color = GenieTokens.TextPrimary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f, fill = false),
                        )
                        if (resolvedProgress != null) {
                            Text(
                                text = "${(resolvedProgress * 100f).roundToInt()}%",
                                style = MaterialTheme.typography.labelMedium,
                                color = GenieTokens.AccentBlueLight,
                                fontWeight = FontWeight.Bold,
                            )
                        }
                    }
                    Text(
                        text = if (!isConnected) "Offline · $statusText" else statusText,
                        style = MaterialTheme.typography.bodySmall,
                        color = if (!job?.error.isNullOrBlank()) GenieTokens.StatusError else GenieTokens.TextMuted,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }

                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    if (playPauseAction != null && isConnected) {
                        IconButton(
                            onClick = { onWorkspaceAction(playPauseAction.id) },
                            enabled = playPauseAction.enabled,
                            modifier = Modifier.minTouchTarget(),
                        ) {
                            Icon(
                                imageVector = if (isPausedState) Icons.Default.PlayArrow else Icons.Default.Pause,
                                contentDescription = playPauseAction.label,
                                tint = GenieTokens.TextPrimary,
                            )
                        }
                    } else if (activeUpload != null && activeUpload.status in listOf(
                            TransferStatus.UPLOADING,
                            TransferStatus.PAUSED,
                            TransferStatus.PENDING,
                        )
                    ) {
                        IconButton(
                            onClick = {
                                onControlTransfer(
                                    activeUpload.id,
                                    if (activeUpload.status == TransferStatus.PAUSED) "resume" else "pause",
                                )
                            },
                            modifier = Modifier.minTouchTarget(),
                        ) {
                            Icon(
                                imageVector = if (activeUpload.status == TransferStatus.PAUSED) {
                                    Icons.Default.PlayArrow
                                } else {
                                    Icons.Default.Pause
                                },
                                contentDescription = if (activeUpload.status == TransferStatus.PAUSED) "Resume" else "Pause",
                                tint = GenieTokens.TextPrimary,
                            )
                        }
                    }

                    if (stopAction != null && isConnected) {
                        IconButton(
                            onClick = { onWorkspaceAction(stopAction.id) },
                            enabled = stopAction.enabled,
                            modifier = Modifier.minTouchTarget(),
                        ) {
                            Icon(
                                imageVector = Icons.Default.Stop,
                                contentDescription = stopAction.label,
                                tint = GenieTokens.StatusError,
                            )
                        }
                    } else if (activeQueueCount > 0) {
                        IconButton(
                            onClick = onCancelAllTransfers,
                            modifier = Modifier.minTouchTarget(),
                        ) {
                            Icon(
                                imageVector = Icons.Default.Stop,
                                contentDescription = "Cancel queued transfers",
                                tint = GenieTokens.StatusError,
                            )
                        }
                    }

                    IconButton(
                        onClick = { expanded = !expanded },
                        modifier = Modifier.minTouchTarget(),
                    ) {
                        Icon(
                            imageVector = if (expanded) Icons.Default.ExpandMore else Icons.Default.ExpandLess,
                            contentDescription = if (expanded) "Collapse details" else "Expand details",
                            tint = GenieTokens.TextSecondary,
                        )
                    }
                }
            }

            if (resolvedProgress != null) {
                LinearProgressIndicator(
                    progress = { resolvedProgress },
                    color = GenieTokens.MiniPlayerProgress,
                    trackColor = GenieTokens.BgElevated,
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(4.dp)
                        .clip(CircleShape),
                )
            } else {
                LinearProgressIndicator(
                    color = GenieTokens.MiniPlayerProgress,
                    trackColor = GenieTokens.BgElevated,
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(4.dp)
                        .clip(CircleShape),
                )
            }
        }
    }

    if (expanded) {
        val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
        ModalBottomSheet(
            onDismissRequest = { expanded = false },
            sheetState = sheetState,
            containerColor = GenieTokens.BgPanel,
            contentColor = GenieTokens.TextPrimary,
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 10.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Text(
                    text = title,
                    style = MaterialTheme.typography.titleLarge,
                    fontWeight = FontWeight.SemiBold,
                    color = GenieTokens.TextPrimary,
                )

                if (job != null) {
                    Surface(
                        shape = RoundedCornerShape(GenieTokens.Radii.Row),
                        color = GenieTokens.BgHub,
                        border = BorderStroke(1.dp, GenieTokens.BorderSubtle),
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Column(
                            modifier = Modifier.padding(14.dp),
                            verticalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            Text(
                                text = "Job ${job.id} · ${job.state}",
                                style = MaterialTheme.typography.labelLarge,
                                color = GenieTokens.AccentBlueLight,
                            )
                            job.stage?.let {
                                Text(
                                    text = it,
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = GenieTokens.TextSecondary,
                                )
                            }
                            job.error?.let {
                                Text(
                                    text = it,
                                    style = MaterialTheme.typography.bodySmall,
                                    color = GenieTokens.StatusError,
                                )
                            }
                            job.progress?.let { pct ->
                                Text(
                                    text = "${(pct * 100.0).roundToInt()}% complete",
                                    style = MaterialTheme.typography.labelMedium,
                                    color = GenieTokens.TextPrimary,
                                )
                            }
                        }
                    }
                }

                if (activeQueueCount > 0) {
                    Surface(
                        shape = RoundedCornerShape(GenieTokens.Radii.Row),
                        color = GenieTokens.BgHub,
                        border = BorderStroke(1.dp, GenieTokens.BorderSubtle),
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Column(
                            modifier = Modifier.padding(14.dp),
                            verticalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            Text(
                                text = "Transfer Queue · $activeQueueCount active",
                                style = MaterialTheme.typography.labelLarge,
                                color = GenieTokens.TextPrimary,
                            )
                            activeUpload?.let {
                                Text(
                                    text = "${it.filename} (${it.status.name})",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = GenieTokens.TextMuted,
                                )
                            }
                        }
                    }
                }

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (playPauseAction != null && isConnected) {
                        OutlinedButton(
                            onClick = { onWorkspaceAction(playPauseAction.id) },
                            enabled = playPauseAction.enabled,
                            modifier = Modifier
                                .weight(1f)
                                .heightIn(min = GenieTokens.MinTouchTarget),
                        ) {
                            Icon(
                                imageVector = if (isPausedState) Icons.Default.PlayArrow else Icons.Default.Pause,
                                contentDescription = null,
                                modifier = Modifier.size(18.dp),
                            )
                            Spacer(modifier = Modifier.size(6.dp))
                            Text(playPauseAction.label)
                        }
                    }
                    if (stopAction != null && isConnected) {
                        OutlinedButton(
                            onClick = {
                                onWorkspaceAction(stopAction.id)
                                expanded = false
                            },
                            enabled = stopAction.enabled,
                            colors = ButtonDefaults.outlinedButtonColors(
                                contentColor = GenieTokens.StatusError,
                            ),
                            modifier = Modifier
                                .weight(1f)
                                .heightIn(min = GenieTokens.MinTouchTarget),
                        ) {
                            Icon(
                                imageVector = Icons.Default.Stop,
                                contentDescription = null,
                                modifier = Modifier.size(18.dp),
                            )
                            Spacer(modifier = Modifier.size(6.dp))
                            Text(stopAction.label)
                        }
                    }
                }

                Button(
                    onClick = {
                        expanded = false
                        onJumpToWorkspace()
                    },
                    colors = ButtonDefaults.buttonColors(
                        containerColor = GenieTokens.AccentBlue,
                        contentColor = GenieTokens.TextPrimary,
                    ),
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = GenieTokens.MinTouchTarget),
                ) {
                    Icon(
                        imageVector = Icons.Default.OpenInNew,
                        contentDescription = null,
                        modifier = Modifier.size(18.dp),
                    )
                    Spacer(modifier = Modifier.size(8.dp))
                    Text("Open Workspace")
                }

                Spacer(modifier = Modifier.height(16.dp))
            }
        }
    }
}
