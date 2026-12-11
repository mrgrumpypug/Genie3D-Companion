package com.genie3d.companion.ui.features.settings

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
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
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Computer
import androidx.compose.material.icons.filled.ExpandLess
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.LinkOff
import androidx.compose.material.icons.filled.QrCodeScanner
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material.icons.filled.WarningAmber
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.RadioButtonDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.genie3d.companion.core.model.ConnectionState
import com.genie3d.companion.core.model.PairedDesktop
import com.genie3d.companion.core.model.PhotoUploadQuality
import com.genie3d.companion.core.storage.KeystoreHelper
import com.genie3d.companion.ui.DeviceLock
import com.genie3d.companion.ui.theme.GenieMonoCodeStyle
import com.genie3d.companion.ui.theme.GenieTokens
import com.genie3d.companion.ui.theme.ObsidianGlassCard
import com.genie3d.companion.ui.theme.minTouchTarget

@Composable
fun SettingsScreen(
    connectionState: ConnectionState,
    currentDesktop: PairedDesktop?,
    keystoreHelper: KeystoreHelper,
    onPairRequested: (code: String, onError: (String) -> Unit) -> Unit,
    onUnpair: () -> Unit,
    onReconnect: () -> Unit,
    modifier: Modifier = Modifier,
    deviceLock: DeviceLock? = null,
) {
    var pairingCode by rememberSaveable { mutableStateOf("") }
    var pairingBusy by remember { mutableStateOf(false) }
    var pairingError by remember { mutableStateOf<String?>(null) }
    var showQrScanner by rememberSaveable { mutableStateOf(false) }
    var advancedExpanded by rememberSaveable { mutableStateOf(false) }
    var selectedQuality by remember { mutableStateOf(keystoreHelper.loadPhotoUploadQuality()) }

    // Clear busy spinner once desktop becomes paired.
    LaunchedEffect(currentDesktop?.deviceId) {
        if (currentDesktop != null) {
            pairingBusy = false
            pairingError = null
        }
    }

    fun submitPairing(rawCode: String) {
        val cleaned = rawCode.trim()
        if (cleaned.length < 8 || pairingBusy) return
        pairingBusy = true
        pairingError = null
        onPairRequested(cleaned) { err ->
            pairingBusy = false
            pairingError = err
        }
    }

    Column(
        modifier = modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp, vertical = 14.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Text(
            text = "Settings",
            style = MaterialTheme.typography.headlineMedium,
            fontWeight = FontWeight.Bold,
            color = GenieTokens.TextPrimary,
        )

        if (currentDesktop != null) {
            ObsidianGlassCard(
                modifier = Modifier.fillMaxWidth(),
                borderColor = if (connectionState.isConnected) GenieTokens.BorderFocus else GenieTokens.BorderSubtle,
            ) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                            modifier = Modifier.weight(1f),
                        ) {
                            Icon(
                                imageVector = Icons.Default.Computer,
                                contentDescription = null,
                                tint = GenieTokens.AccentBlueLight,
                            )
                            Column {
                                Text(
                                    text = currentDesktop.name,
                                    style = MaterialTheme.typography.titleMedium,
                                    fontWeight = FontWeight.SemiBold,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = if (currentDesktop.remote) "Encrypted Peer Tunnel" else "Direct LAN HTTPS",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = GenieTokens.TextMuted,
                                )
                            }
                        }

                        StatusPill(connectionState = connectionState)
                    }

                    Text(
                        text = currentDesktop.endpoint,
                        style = MaterialTheme.typography.bodySmall,
                        color = GenieTokens.TextSecondary,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        OutlinedButton(
                            onClick = onReconnect,
                            border = BorderStroke(1.dp, GenieTokens.BorderFocus),
                            modifier = Modifier
                                .weight(1f)
                                .heightIn(min = GenieTokens.MinTouchTarget),
                        ) {
                            Icon(Icons.Default.Refresh, contentDescription = null, modifier = Modifier.size(18.dp))
                            Spacer(modifier = Modifier.width(6.dp))
                            Text("Reconnect")
                        }

                        Button(
                            onClick = onUnpair,
                            colors = ButtonDefaults.buttonColors(
                                containerColor = GenieTokens.StatusError.copy(alpha = 0.18f),
                                contentColor = GenieTokens.StatusError,
                            ),
                            border = BorderStroke(1.dp, GenieTokens.StatusError.copy(alpha = 0.6f)),
                            modifier = Modifier
                                .weight(1f)
                                .heightIn(min = GenieTokens.MinTouchTarget),
                        ) {
                            Icon(Icons.Default.LinkOff, contentDescription = null, modifier = Modifier.size(18.dp))
                            Spacer(modifier = Modifier.width(6.dp))
                            Text("Unpair")
                        }
                    }
                }
            }
        } else {
            ObsidianGlassCard(modifier = Modifier.fillMaxWidth()) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(
                        text = "Pair with Genie3D Desktop",
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.SemiBold,
                    )
                    Text(
                        text = "Scan the pairing QR code on your computer or enter the pairing code shown in Genie Link.",
                        style = MaterialTheme.typography.bodySmall,
                        color = GenieTokens.TextSecondary,
                    )

                    Button(
                        onClick = { showQrScanner = true },
                        enabled = !pairingBusy,
                        colors = ButtonDefaults.buttonColors(
                            containerColor = GenieTokens.AccentBlue,
                            contentColor = GenieTokens.TextPrimary,
                        ),
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = GenieTokens.MinTouchTarget),
                    ) {
                        Icon(Icons.Default.QrCodeScanner, contentDescription = null, modifier = Modifier.size(20.dp))
                        Spacer(modifier = Modifier.width(8.dp))
                        Text("Scan Desktop QR")
                    }

                    HorizontalDivider(color = GenieTokens.BorderSubtle)

                    OutlinedTextField(
                        value = pairingCode,
                        onValueChange = { raw ->
                            val trimmed = raw.take(2048)
                            pairingCode = if (trimmed.startsWith("https://", ignoreCase = true)) {
                                trimmed
                            } else {
                                trimmed.uppercase()
                            }
                            pairingError = null
                        },
                        label = { Text("Pairing Code (XXXX-XXXX) or QR Link") },
                        enabled = !pairingBusy,
                        singleLine = true,
                        textStyle = GenieMonoCodeStyle.copy(
                            textAlign = TextAlign.Center,
                            fontWeight = FontWeight.Bold,
                        ),
                        modifier = Modifier.fillMaxWidth(),
                    )

                    Button(
                        onClick = { submitPairing(pairingCode) },
                        enabled = !pairingBusy && pairingCode.trim().length >= 8,
                        colors = ButtonDefaults.buttonColors(
                            containerColor = GenieTokens.AccentViolet,
                            contentColor = GenieTokens.TextPrimary,
                        ),
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = GenieTokens.MinTouchTarget),
                    ) {
                        if (pairingBusy) {
                            LoadingIndicator(
                                color = GenieTokens.TextPrimary,
                                modifier = Modifier.size(22.dp),
                            )
                            Spacer(modifier = Modifier.width(10.dp))
                            Text("Waiting for desktop approval…")
                        } else {
                            Text("Pair Desktop")
                        }
                    }

                    pairingError?.let { err ->
                        Surface(
                            shape = RoundedCornerShape(GenieTokens.Radii.Row),
                            color = GenieTokens.StatusError.copy(alpha = 0.16f),
                            border = BorderStroke(1.dp, GenieTokens.StatusError),
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Text(
                                text = err,
                                style = MaterialTheme.typography.bodySmall,
                                color = GenieTokens.TextPrimary,
                                modifier = Modifier.padding(12.dp),
                            )
                        }
                    }
                }
            }
        }

        if (deviceLock != null) {
            ObsidianGlassCard(modifier = Modifier.fillMaxWidth()) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Device lock", style = MaterialTheme.typography.titleMedium)
                    if (deviceLock.enabled) {
                        Text("Companion locks when you leave it.")
                        Button(onClick = deviceLock::lock) { Text("Lock now") }
                        OutlinedButton(onClick = deviceLock::turnOff) { Text("Turn off device lock") }
                    } else {
                        Text("Use your device’s screen lock to open Companion.")
                        Button(onClick = deviceLock::verify, enabled = !deviceLock.authenticating) {
                            Text("Set up device lock")
                        }
                    }
                    deviceLock.feedback?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
                }
            }
        }

        // Buried collapsed Advanced -> Upload & Bandwidth -> Photo Upload Quality
        ObsidianGlassCard(
            modifier = Modifier.fillMaxWidth(),
            containerColor = GenieTokens.BgPanel,
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = GenieTokens.MinTouchTarget)
                        .clip(RoundedCornerShape(GenieTokens.Radii.Row))
                        .clickable { advancedExpanded = !advancedExpanded }
                        .padding(horizontal = 4.dp, vertical = 6.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Icon(
                            imageVector = Icons.Default.Tune,
                            contentDescription = null,
                            tint = GenieTokens.TextSecondary,
                        )
                        Column {
                            Text(
                                text = "Advanced",
                                style = MaterialTheme.typography.titleSmall,
                                fontWeight = FontWeight.SemiBold,
                                color = GenieTokens.TextPrimary,
                            )
                            Text(
                                text = "Upload & Bandwidth",
                                style = MaterialTheme.typography.bodySmall,
                                color = GenieTokens.TextMuted,
                            )
                        }
                    }
                    Icon(
                        imageVector = if (advancedExpanded) Icons.Default.ExpandLess else Icons.Default.ExpandMore,
                        contentDescription = if (advancedExpanded) "Collapse Advanced" else "Expand Advanced",
                        tint = GenieTokens.TextSecondary,
                    )
                }

                AnimatedVisibility(visible = advancedExpanded) {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        HorizontalDivider(color = GenieTokens.BorderSubtle)

                        Text(
                            text = "Upload & Bandwidth",
                            style = MaterialTheme.typography.labelLarge,
                            color = GenieTokens.AccentBlueLight,
                            fontWeight = FontWeight.SemiBold,
                        )
                        Text(
                            text = "Photo Upload Quality",
                            style = MaterialTheme.typography.titleSmall,
                            color = GenieTokens.TextPrimary,
                        )

                        QualityOptionRow(
                            selected = selectedQuality == PhotoUploadQuality.COMPRESSED_1600,
                            title = "Fast Optimized (1600px) — Recommended",
                            subtitle = "Downscales to 1600px max edge with baked EXIF orientation (JPEG q=82) for ~15–35x faster uploads while retaining detail for reconstruction and Fusion.",
                            warning = null,
                            onSelect = {
                                selectedQuality = PhotoUploadQuality.COMPRESSED_1600
                                keystoreHelper.savePhotoUploadQuality(PhotoUploadQuality.COMPRESSED_1600)
                            },
                        )

                        QualityOptionRow(
                            selected = selectedQuality == PhotoUploadQuality.ORIGINAL,
                            title = "Original Quality (Full Resolution)",
                            subtitle = "Uploads full-resolution camera files unmodified.",
                            warning = "Cellular & relay bandwidth warning: Original files can be 10–40x larger, significantly increasing upload time and mobile data usage over tunnels.",
                            onSelect = {
                                selectedQuality = PhotoUploadQuality.ORIGINAL
                                keystoreHelper.savePhotoUploadQuality(PhotoUploadQuality.ORIGINAL)
                            },
                        )
                    }
                }
            }
        }

        Spacer(modifier = Modifier.height(24.dp))
    }

    if (showQrScanner) {
        QrScannerSheet(
            onCodeScanned = { code ->
                showQrScanner = false
                pairingCode = code
                submitPairing(code)
            },
            onDismiss = { showQrScanner = false },
        )
    }
}

@Composable
private fun StatusPill(connectionState: ConnectionState) {
    val dotColor = when {
        connectionState.isConnected -> GenieTokens.StatusOnline
        connectionState == ConnectionState.CONNECTING ||
            connectionState == ConnectionState.AUTHENTICATING ||
            connectionState == ConnectionState.RECONNECTING ||
            connectionState == ConnectionState.PAIRING -> GenieTokens.StatusConnecting
        connectionState == ConnectionState.CONNECTION_FAILED -> GenieTokens.StatusError
        else -> GenieTokens.StatusOffline
    }
    Surface(
        shape = RoundedCornerShape(GenieTokens.Radii.Pill),
        color = dotColor.copy(alpha = 0.16f),
        border = BorderStroke(1.dp, dotColor.copy(alpha = 0.55f)),
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(8.dp)
                    .clip(CircleShape)
                    .background(dotColor),
            )
            Text(
                text = connectionState.displayName,
                style = MaterialTheme.typography.labelSmall,
                color = GenieTokens.TextPrimary,
                maxLines = 1,
            )
        }
    }
}

@Composable
private fun QualityOptionRow(
    selected: Boolean,
    title: String,
    subtitle: String,
    warning: String?,
    onSelect: () -> Unit,
) {
    val borderColor = if (selected) GenieTokens.AccentBlueLight else GenieTokens.BorderSubtle
    val containerColor = if (selected) GenieTokens.AccentBlue.copy(alpha = 0.12f) else GenieTokens.BgHub
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .minTouchTarget()
            .clip(RoundedCornerShape(GenieTokens.Radii.Row))
            .background(containerColor)
            .border(1.dp, borderColor, RoundedCornerShape(GenieTokens.Radii.Row))
            .clickable(role = Role.RadioButton, onClick = onSelect)
            .padding(12.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        RadioButton(
            selected = selected,
            onClick = null,
            colors = RadioButtonDefaults.colors(
                selectedColor = GenieTokens.AccentBlueLight,
                unselectedColor = GenieTokens.TextMuted,
            ),
        )
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(
                text = title,
                style = MaterialTheme.typography.labelLarge,
                fontWeight = FontWeight.SemiBold,
                color = GenieTokens.TextPrimary,
            )
            Text(
                text = subtitle,
                style = MaterialTheme.typography.bodySmall,
                color = GenieTokens.TextSecondary,
            )
            if (warning != null) {
                Row(
                    verticalAlignment = Alignment.Top,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    modifier = Modifier.padding(top = 2.dp),
                ) {
                    Icon(
                        imageVector = Icons.Default.WarningAmber,
                        contentDescription = null,
                        tint = GenieTokens.StatusConnecting,
                        modifier = Modifier.size(16.dp),
                    )
                    Text(
                        text = warning,
                        style = MaterialTheme.typography.bodySmall,
                        color = GenieTokens.StatusConnecting,
                    )
                }
            }
        }
    }
}
