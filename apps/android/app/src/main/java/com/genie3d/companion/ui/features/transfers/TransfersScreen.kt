package com.genie3d.companion.ui.features.transfers

import androidx.compose.foundation.BorderStroke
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
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Cancel
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Compress
import androidx.compose.material.icons.filled.ErrorOutline
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.Photo
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.WifiOff
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.genie3d.companion.core.model.ConnectionState
import com.genie3d.companion.core.model.PhotoUploadQuality
import com.genie3d.companion.core.model.TransferItem
import com.genie3d.companion.core.model.TransferStatus
import com.genie3d.companion.core.model.UploadCompressionMetadata
import com.genie3d.companion.ui.theme.GenieTokens
import com.genie3d.companion.ui.theme.ObsidianGlassCard
import kotlin.math.roundToInt

@Composable
fun TransfersScreen(
    uploadQueue: List<TransferItem>,
    connectionState: ConnectionState,
    onRetryFailed: () -> Unit,
    onControlTransfer: (id: String, action: String) -> Unit,
    onCancelAll: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val hasFailed = remember(uploadQueue) {
        uploadQueue.any { it.status == TransferStatus.FAILED }
    }
    val hasWaitingForConnection = remember(uploadQueue) {
        uploadQueue.any { it.status == TransferStatus.WAITING_FOR_CONNECTION }
    }
    val hasActiveTransfers = remember(uploadQueue) {
        uploadQueue.any {
            it.status == TransferStatus.PENDING ||
                it.status == TransferStatus.WAITING_FOR_CONNECTION ||
                it.status == TransferStatus.UPLOADING ||
                it.status == TransferStatus.PAUSED ||
                it.status == TransferStatus.IMPORTING
        }
    }

    Column(
        modifier = modifier
            .fillMaxSize()
            .padding(horizontal = 16.dp, vertical = 14.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = "Activity",
                    style = MaterialTheme.typography.headlineMedium,
                    fontWeight = FontWeight.Bold,
                    color = GenieTokens.TextPrimary,
                )
                Text(
                    text = "${uploadQueue.size} transfer${if (uploadQueue.size == 1) "" else "s"} · ${connectionState.displayName}",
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
                if (hasFailed) {
                    OutlinedButton(
                        onClick = onRetryFailed,
                        contentPadding = PaddingValues(horizontal = 10.dp, vertical = 8.dp),
                        modifier = Modifier.heightIn(min = GenieTokens.MinTouchTarget),
                    ) {
                        Icon(Icons.Default.Refresh, contentDescription = null, modifier = Modifier.size(16.dp))
                        Spacer(modifier = Modifier.width(4.dp))
                        Text("Retry", maxLines = 1)
                    }
                }
                if (hasActiveTransfers) {
                    TextButton(
                        onClick = onCancelAll,
                        colors = ButtonDefaults.textButtonColors(contentColor = GenieTokens.StatusError),
                        modifier = Modifier.heightIn(min = GenieTokens.MinTouchTarget),
                    ) {
                        Text("Cancel All", maxLines = 1)
                    }
                }
            }
        }

        if (hasWaitingForConnection || (!connectionState.isConnected && hasActiveTransfers)) {
            ObsidianGlassCard(
                modifier = Modifier.fillMaxWidth(),
                borderColor = GenieTokens.StatusConnecting.copy(alpha = 0.65f),
                containerColor = GenieTokens.StatusConnecting.copy(alpha = 0.10f),
                contentPadding = PaddingValues(12.dp),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    LoadingIndicator(
                        color = GenieTokens.StatusConnecting,
                        modifier = Modifier.size(26.dp),
                    )
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = "Waiting for connection — auto-resumes when online",
                            style = MaterialTheme.typography.labelLarge,
                            fontWeight = FontWeight.SemiBold,
                            color = GenieTokens.TextPrimary,
                        )
                        Text(
                            text = "Queued photos stay safe and will upload automatically as soon as your desktop tunnel reconnects.",
                            style = MaterialTheme.typography.bodySmall,
                            color = GenieTokens.TextSecondary,
                        )
                    }
                }
            }
        }

        if (uploadQueue.isEmpty()) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f),
                contentAlignment = Alignment.Center,
            ) {
                ObsidianGlassCard(modifier = Modifier.fillMaxWidth()) {
                    Column(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Icon(
                            imageVector = Icons.Default.Photo,
                            contentDescription = null,
                            tint = GenieTokens.TextMuted,
                            modifier = Modifier.size(28.dp),
                        )
                        Text(
                            text = "No transfers in queue",
                            style = MaterialTheme.typography.titleSmall,
                            color = GenieTokens.TextPrimary,
                        )
                        Text(
                            text = "Captured or staged photos will appear here with upload progress and compression stats.",
                            style = MaterialTheme.typography.bodySmall,
                            color = GenieTokens.TextMuted,
                        )
                    }
                }
            }
        } else {
            LazyColumn(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f),
                verticalArrangement = Arrangement.spacedBy(10.dp),
                contentPadding = PaddingValues(bottom = 24.dp),
            ) {
                items(uploadQueue, key = { it.id }) { item ->
                    TransferItemCard(
                        item = item,
                        onControlTransfer = onControlTransfer,
                    )
                }
            }
        }
    }
}

@Composable
private fun TransferItemCard(
    item: TransferItem,
    onControlTransfer: (id: String, action: String) -> Unit,
) {
    val statusColor = when (item.status) {
        TransferStatus.UPLOADED_AND_VERIFIED -> GenieTokens.StatusOnline
        TransferStatus.WAITING_FOR_CONNECTION, TransferStatus.PAUSED -> GenieTokens.StatusConnecting
        TransferStatus.UPLOADING, TransferStatus.IMPORTING, TransferStatus.PENDING -> GenieTokens.AccentBlueLight
        TransferStatus.FAILED -> GenieTokens.StatusError
        TransferStatus.CANCELLED -> GenieTokens.TextMuted
    }

    val statusLabel = when (item.status) {
        TransferStatus.PENDING -> "Queued"
        TransferStatus.WAITING_FOR_CONNECTION -> "Waiting for connection — auto-resumes when online"
        TransferStatus.UPLOADING -> "Uploading · ${(item.progress.coerceIn(0f, 1f) * 100f).roundToInt()}%"
        TransferStatus.PAUSED -> "Paused"
        TransferStatus.CANCELLED -> "Cancelled"
        TransferStatus.IMPORTING -> "Importing on desktop…"
        TransferStatus.UPLOADED_AND_VERIFIED -> if (item.saveToLibrary) "Saved to Library" else "Uploaded & Verified"
        TransferStatus.FAILED -> "Failed"
    }

    val canPauseResume = item.status in listOf(
        TransferStatus.PENDING,
        TransferStatus.WAITING_FOR_CONNECTION,
        TransferStatus.UPLOADING,
        TransferStatus.PAUSED,
    )
    val canCancel = item.status in listOf(
        TransferStatus.PENDING,
        TransferStatus.WAITING_FOR_CONNECTION,
        TransferStatus.UPLOADING,
        TransferStatus.PAUSED,
        TransferStatus.FAILED,
    )

    ObsidianGlassCard(
        modifier = Modifier.fillMaxWidth(),
        borderColor = if (item.status == TransferStatus.FAILED) GenieTokens.StatusError.copy(alpha = 0.6f) else GenieTokens.BorderSubtle,
        contentPadding = PaddingValues(14.dp),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                when (item.status) {
                    TransferStatus.UPLOADED_AND_VERIFIED -> Icon(
                        imageVector = Icons.Default.CheckCircle,
                        contentDescription = null,
                        tint = GenieTokens.StatusOnline,
                        modifier = Modifier.size(24.dp),
                    )
                    TransferStatus.WAITING_FOR_CONNECTION -> Icon(
                        imageVector = Icons.Default.WifiOff,
                        contentDescription = null,
                        tint = GenieTokens.StatusConnecting,
                        modifier = Modifier.size(24.dp),
                    )
                    TransferStatus.FAILED -> Icon(
                        imageVector = Icons.Default.ErrorOutline,
                        contentDescription = null,
                        tint = GenieTokens.StatusError,
                        modifier = Modifier.size(24.dp),
                    )
                    TransferStatus.UPLOADING, TransferStatus.IMPORTING -> LoadingIndicator(
                        progress = { item.progress.coerceIn(0f, 1f) },
                        color = GenieTokens.AccentBlueLight,
                        modifier = Modifier.size(26.dp),
                    )
                    else -> Icon(
                        imageVector = Icons.Default.Photo,
                        contentDescription = null,
                        tint = statusColor,
                        modifier = Modifier.size(24.dp),
                    )
                }

                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(
                        text = item.filename,
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.SemiBold,
                        color = GenieTokens.TextPrimary,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = statusLabel,
                        style = MaterialTheme.typography.bodySmall,
                        color = statusColor,
                    )
                }
            }

            item.compressionMetadata?.let { meta ->
                CompressionStatsPill(meta = meta)
            }

            if (item.status == TransferStatus.UPLOADING || item.status == TransferStatus.IMPORTING) {
                LinearProgressIndicator(
                    progress = { item.progress.coerceIn(0f, 1f) },
                    color = GenieTokens.MiniPlayerProgress,
                    trackColor = GenieTokens.BgElevated,
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(5.dp)
                        .clip(CircleShape),
                )
            } else if (item.status == TransferStatus.WAITING_FOR_CONNECTION) {
                LinearProgressIndicator(
                    color = GenieTokens.StatusConnecting,
                    trackColor = GenieTokens.BgElevated,
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(4.dp)
                        .clip(CircleShape),
                )
            }

            item.errorMessage?.takeIf { it.isNotBlank() }?.let { err ->
                Text(
                    text = err,
                    style = MaterialTheme.typography.bodySmall,
                    color = GenieTokens.StatusError,
                )
            }

            if (canPauseResume || canCancel) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.End,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (canPauseResume) {
                        val isPaused = item.status == TransferStatus.PAUSED
                        TextButton(
                            onClick = {
                                onControlTransfer(item.id, if (isPaused) "resume" else "pause")
                            },
                            modifier = Modifier.heightIn(min = GenieTokens.MinTouchTarget),
                        ) {
                            Icon(
                                imageVector = if (isPaused) Icons.Default.PlayArrow else Icons.Default.Pause,
                                contentDescription = null,
                                modifier = Modifier.size(16.dp),
                            )
                            Spacer(modifier = Modifier.width(4.dp))
                            Text(if (isPaused) "Resume" else "Pause")
                        }
                    }
                    if (canCancel) {
                        TextButton(
                            onClick = { onControlTransfer(item.id, "cancel") },
                            colors = ButtonDefaults.textButtonColors(contentColor = GenieTokens.StatusError),
                            modifier = Modifier.heightIn(min = GenieTokens.MinTouchTarget),
                        ) {
                            Icon(
                                imageVector = Icons.Default.Cancel,
                                contentDescription = null,
                                modifier = Modifier.size(16.dp),
                            )
                            Spacer(modifier = Modifier.width(4.dp))
                            Text("Cancel")
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun CompressionStatsPill(meta: UploadCompressionMetadata) {
    val isCompressed = meta.uploadMode == PhotoUploadQuality.COMPRESSED_1600.wireValue
    val ratioLabel = if (meta.originalBytes > 0L && meta.encodedBytes < meta.originalBytes) {
        val savedPct = (((meta.originalBytes - meta.encodedBytes).toDouble() / meta.originalBytes.toDouble()) * 100.0).roundToInt()
        " · -$savedPct%"
    } else {
        ""
    }
    val text = if (isCompressed) {
        "${meta.encodedWidth}×${meta.encodedHeight} · ${formatSize(meta.encodedBytes)} (from ${formatSize(meta.originalBytes)}$ratioLabel)"
    } else {
        "Original ${meta.encodedWidth}×${meta.encodedHeight} · ${formatSize(meta.encodedBytes)}"
    }

    Surface(
        shape = RoundedCornerShape(GenieTokens.Radii.Pill),
        color = if (isCompressed) GenieTokens.AccentBlue.copy(alpha = 0.14f) else GenieTokens.BgElevated,
        border = BorderStroke(1.dp, GenieTokens.BorderSubtle),
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Icon(
                imageVector = Icons.Default.Compress,
                contentDescription = null,
                tint = if (isCompressed) GenieTokens.AccentBlueLight else GenieTokens.TextMuted,
                modifier = Modifier.size(14.dp),
            )
            Text(
                text = text,
                style = MaterialTheme.typography.labelSmall,
                color = GenieTokens.TextSecondary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

private fun formatSize(bytes: Long): String {
    if (bytes < 1024L) return "$bytes B"
    val kb = bytes / 1024.0
    if (kb < 1024.0) return String.format("%.0f KB", kb)
    val mb = kb / 1024.0
    return String.format("%.1f MB", mb)
}
