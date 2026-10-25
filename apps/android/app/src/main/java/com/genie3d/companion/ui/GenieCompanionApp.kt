package com.genie3d.companion.ui

import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.genie3d.companion.data.*
import com.genie3d.companion.network.NetworkService
import com.genie3d.companion.network.RemotePairingClient
import kotlinx.coroutines.launch
import com.genie3d.companion.ui.theme.*

@Composable
fun GenieCompanionApp(onStartCapture: () -> Unit) {
    LaunchedEffect(Unit) { while (true) { com.genie3d.companion.network.DesktopWorkspaceService.refresh(); kotlinx.coroutines.delay(2500) } }
    var selectedTab by remember { mutableIntStateOf(0) }
    val networkService = NetworkService.shared
    val connectionState by networkService.connectionState.collectAsState()
    val desktop by networkService.currentDesktop.collectAsState()
    val queue by networkService.uploadQueue.collectAsState()
    val generationMessage by networkService.generationMessage.collectAsState()
    val generationProgress by networkService.generationProgress.collectAsState()
    val generationRunning by networkService.generationRunning.collectAsState()

    Scaffold(
        bottomBar = {
            NavigationBar(containerColor = BgSecondary) {
                NavigationBarItem(
                    selected = selectedTab == 0,
                    onClick = { selectedTab = 0 },
                    icon = { Icon(Icons.Default.Home, contentDescription = "Home") },
                    label = { Text("Home") },
                    colors = NavigationBarItemDefaults.colors(selectedIconColor = AccentBlue)
                )
                NavigationBarItem(
                    selected = selectedTab == 1,
                    onClick = {
                        selectedTab = 1
                        onStartCapture()
                    },
                    icon = { Icon(Icons.Default.CameraAlt, contentDescription = "Capture") },
                    label = { Text("Capture") },
                    colors = NavigationBarItemDefaults.colors(selectedIconColor = AccentBlue)
                )
                NavigationBarItem(
                    selected = selectedTab == 2,
                    onClick = { selectedTab = 2 },
                    icon = { Icon(Icons.Default.Folder, contentDescription = "Projects") },
                    label = { Text("Projects") },
                    colors = NavigationBarItemDefaults.colors(selectedIconColor = AccentBlue)
                )
                NavigationBarItem(
                    selected = selectedTab == 3,
                    onClick = { selectedTab = 3 },
                    icon = {
                        BadgedBox(badge = {
                            val count = queue.count { it.status == TransferStatus.PENDING }
                            if (count > 0) {
                                Badge { Text("$count") }
                            }
                        }) {
                            Icon(Icons.Default.Upload, contentDescription = "Transfers")
                        }
                    },
                    label = { Text("Transfers") },
                    colors = NavigationBarItemDefaults.colors(selectedIconColor = AccentBlue)
                )
                NavigationBarItem(
                    selected = selectedTab == 4,
                    onClick = { selectedTab = 4 },
                    icon = { Icon(Icons.Default.Settings, contentDescription = "Settings") },
                    label = { Text("Settings") },
                    colors = NavigationBarItemDefaults.colors(selectedIconColor = AccentBlue)
                )
            }
        }
    ) { innerPadding ->
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(BgPrimary)
                .padding(innerPadding)
        ) {
            when (selectedTab) {
                0 -> HomeScreen(
                    connectionState = connectionState,
                    desktop = desktop,
                    queueCount = queue.size,
                    onNavigateToCapture = { selectedTab = 1; onStartCapture() },
                    onNavigateToSettings = { selectedTab = 4 }
                )
                1 -> CaptureScreen(onPhotoCaptured = { file ->
                    networkService.enqueuePhoto(file, file.name, null)
                })
                2 -> ProjectsScreen(onOpenWorkspace = { selectedTab = 0 })
                3 -> TransfersScreen(
                    queue = queue,
                    desktop = desktop,
                    connectionState = connectionState,
                    generationMessage = generationMessage,
                    generationProgress = generationProgress,
                    generationRunning = generationRunning,
                    onStartGeneration = { selectedTab = 0 },
                    onNewBatch = { networkService.beginNewBatch() },
                    onRetryFailed = { networkService.retryFailedTransfers() }
                )
                4 -> SettingsScreen(
                    desktop = desktop,
                    connectionState = connectionState,
                    onUnpair = { networkService.setDesktop(null) },
                    onPair = { url, token ->
                        val dev = PairedDesktop("android-" + System.currentTimeMillis(), "Genie3D Desktop", url, "verified", token)
                        networkService.setDesktop(dev)
                    }
                )
            }
        }
    }
}

@Composable
fun HomeScreen(
    connectionState: ConnectionState,
    desktop: PairedDesktop?,
    queueCount: Int,
    onNavigateToCapture: () -> Unit,
    onNavigateToSettings: () -> Unit
) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp)
    ) {
        // Connection card
        Card(
            colors = CardDefaults.cardColors(containerColor = BgSecondary),
            shape = RoundedCornerShape(12.dp),
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text("DESKTOP CONNECTION", fontSize = 11.sp, fontWeight = FontWeight.Bold, color = Color.Gray)
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Box(
                            modifier = Modifier
                                .size(8.dp)
                                .clip(CircleShape)
                                .background(if (connectionState.isConnected) StatusGreen else Color.Gray)
                        )
                        Text(connectionState.displayName, fontSize = 12.sp, color = Color.White)
                    }
                }
                if (desktop != null) {
                    Text(desktop.name, fontSize = 18.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
                    Text(desktop.endpoint, fontSize = 12.sp, color = Color.Gray)
                } else {
                    Text("No Desktop Paired", fontSize = 16.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
                    Text("Scan the QR code displayed on Genie3D desktop to pair.", fontSize = 12.sp, color = Color.Gray)
                    Button(
                        onClick = onNavigateToSettings,
                        modifier = Modifier.fillMaxWidth(),
                        colors = ButtonDefaults.buttonColors(containerColor = AccentBlue)
                    ) {
                        Text("Pair with Desktop")
                    }
                }
            }
        }

        DesktopWorkspaceContent(onCapture = onNavigateToCapture)

        // Quick Queue Card
        Card(
            colors = CardDefaults.cardColors(containerColor = BgSecondary),
            shape = RoundedCornerShape(12.dp),
            modifier = Modifier.fillMaxWidth()
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(16.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column {
                    Text("TRANSFER QUEUE", fontSize = 11.sp, fontWeight = FontWeight.Bold, color = Color.Gray)
                    Text("$queueCount items in queue", fontSize = 14.sp, color = Color.White)
                }
                Icon(Icons.Default.ChevronRight, contentDescription = null, tint = Color.Gray)
            }
        }
    }
}

@Composable
fun CaptureScreen(onPhotoCaptured: (java.io.File) -> Unit) {
    var photoCount by remember { mutableIntStateOf(0) }
    var autoShutterOn by remember { mutableStateOf(true) }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Color.Black)
    ) {
        // Status header
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(16.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            Box(
                modifier = Modifier
                    .clip(RoundedCornerShape(8.dp))
                    .background(Color.Black.copy(alpha = 0.6f))
                    .padding(horizontal = 12.dp, vertical = 6.dp)
            ) {
                Text("ARCore Tracking Ready", fontSize = 12.sp, color = StatusGreen)
            }
            Box(
                modifier = Modifier
                    .clip(RoundedCornerShape(8.dp))
                    .background(Color.Black.copy(alpha = 0.6f))
                    .padding(horizontal = 12.dp, vertical = 6.dp)
            ) {
                Text("$photoCount photos", fontSize = 12.sp, color = Color.White, fontWeight = FontWeight.Bold)
            }
        }

        // Controls
        Column(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .padding(bottom = 32.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            Row(
                horizontalArrangement = Arrangement.spacedBy(32.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                // Auto shutter toggle
                IconButton(
                    onClick = { autoShutterOn = !autoShutterOn },
                    modifier = Modifier
                        .size(54.dp)
                        .clip(CircleShape)
                        .background(Color.Black.copy(alpha = 0.6f))
                ) {
                    Icon(
                        if (autoShutterOn) Icons.Default.FlashAuto else Icons.Default.FlashOff,
                        contentDescription = "Auto Shutter",
                        tint = if (autoShutterOn) Color.Yellow else Color.Gray
                    )
                }

                // Shutter button
                Box(
                    modifier = Modifier
                        .size(76.dp)
                        .clip(CircleShape)
                        .background(
                            Brush.linearGradient(listOf(AccentBlue, AccentViolet))
                        ),
                    contentAlignment = Alignment.Center
                ) {
                    Box(
                        modifier = Modifier
                            .size(64.dp)
                            .clip(CircleShape)
                            .background(Color.White.copy(alpha = 0.9f))
                    )
                }

                // Reset
                IconButton(
                    onClick = { photoCount = 0 },
                    modifier = Modifier
                        .size(54.dp)
                        .clip(CircleShape)
                        .background(Color.Black.copy(alpha = 0.6f))
                ) {
                    Icon(Icons.Default.Refresh, contentDescription = "Reset", tint = Color.White)
                }
            }
        }
    }
}

@Composable
fun TransfersScreen(
    queue: List<TransferItem>,
    desktop: PairedDesktop?,
    connectionState: ConnectionState,
    generationMessage: String,
    generationProgress: Float,
    generationRunning: Boolean,
    onStartGeneration: () -> Unit,
    onNewBatch: () -> Unit,
    onRetryFailed: () -> Unit
) {
    val hasVerified = queue.any { it.status == TransferStatus.UPLOADED_AND_VERIFIED }
    val hasFailed = queue.any { it.status == TransferStatus.FAILED }
    val hasUploading = queue.any { it.status in listOf(TransferStatus.UPLOADING, TransferStatus.PAUSED, TransferStatus.IMPORTING) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            Text("Transfers", fontSize = 22.sp, fontWeight = FontWeight.Bold, color = Color.White)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                TextButton(
                    onClick = onNewBatch,
                    enabled = !generationRunning && !hasUploading && queue.isNotEmpty()
                ) {
                    Text("New Batch")
                }
                TextButton(
                    onClick = onRetryFailed,
                    enabled = hasFailed
                ) {
                    Text("Retry Failed")
                }
            }
        }

        if (desktop?.remote == true) { TextButton(onClick = { NetworkService.shared.cancelAllTransfers() }) { Text("Cancel all transfers") } }
        if (desktop?.remote == true && hasVerified) {
            Card(
                colors = CardDefaults.cardColors(containerColor = BgSecondary),
                shape = RoundedCornerShape(12.dp),
                modifier = Modifier.fillMaxWidth()
            ) {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Desktop Generation", fontWeight = FontWeight.Bold, color = Color.White)
                    Button(
                        onClick = onStartGeneration,
                        enabled = !generationRunning && connectionState.isConnected && hasVerified,
                        colors = ButtonDefaults.buttonColors(containerColor = AccentBlue),
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Text("Review staged inputs on Home")
                    }
                    if (generationMessage.isNotEmpty()) {
                        Text(generationMessage, fontSize = 12.sp, color = Color.White)
                    }
                    if (generationRunning) {
                        LinearProgressIndicator(
                            progress = { generationProgress },
                            modifier = Modifier.fillMaxWidth(),
                            color = AccentBlue
                        )
                    }
                }
            }
        }

        if (queue.isEmpty()) {
            Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text("No transfers in queue", color = Color.Gray)
            }
        } else {
            LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                items(queue) { item ->
                    Card(
                        colors = CardDefaults.cardColors(containerColor = BgSecondary),
                        shape = RoundedCornerShape(8.dp),
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp)
                        ) {
                            Icon(Icons.Default.Photo, contentDescription = null, tint = AccentBlue)
                            Column(modifier = Modifier.weight(1f)) {
                                Text(item.filename, fontSize = 14.sp, color = Color.White, fontWeight = FontWeight.Medium)
                            if (desktop?.remote == true && item.status in listOf(TransferStatus.PENDING, TransferStatus.UPLOADING, TransferStatus.PAUSED, TransferStatus.FAILED)) {
                                Row {
                                    if (item.status != TransferStatus.FAILED) TextButton(onClick = { NetworkService.shared.controlTransfer(item.id, if (item.status == TransferStatus.PAUSED) "resume" else "pause") }) { Text(if (item.status == TransferStatus.PAUSED) "Resume" else "Pause") }
                                    TextButton(onClick = { NetworkService.shared.controlTransfer(item.id, "cancel") }) { Text("Cancel") }
                                }
                            }
                                item.errorMessage?.let {
                                    Text(it, fontSize = 11.sp, color = StatusRed)
                                }
                                Text(item.status.name, fontSize = 11.sp, color = Color.Gray)
                            }
                            if (item.status == TransferStatus.UPLOADING || item.status == TransferStatus.IMPORTING) {
                                Column { CircularProgressIndicator(progress = { item.progress }, modifier = Modifier.size(24.dp)); Text("${(item.progress * 100).toInt()}%", fontSize = 11.sp) }
                            }
                            if (item.status == TransferStatus.UPLOADED_AND_VERIFIED) {
                                Icon(Icons.Default.CheckCircle, contentDescription = null, tint = StatusGreen)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
fun ProjectsScreen(onOpenWorkspace: () -> Unit) {
    val workspace by com.genie3d.companion.network.DesktopWorkspaceService.workspace.collectAsState()
    val synchronized by com.genie3d.companion.network.DesktopWorkspaceService.synchronized.collectAsState()
    Column(Modifier.fillMaxSize().padding(16.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("Projects", style = MaterialTheme.typography.titleLarge)
        Card(Modifier.fillMaxWidth()) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text("Current desktop project", style = MaterialTheme.typography.titleMedium)
                workspace?.let { current ->
                    Text(current.project.ifEmpty { "Untitled project" })
                    Text("${current.mode} · ${current.stage}")
                    Text(if (synchronized) "Synchronized with desktop." else "Last known state. Reconnect to synchronize.")
                    current.inputs.filter { it.role == "result" }.forEach { Text(it.name + if (it.selected) " · Selected" else "") }
                } ?: Text("Connect to synchronize the current desktop workspace.")
                Button(onClick = onOpenWorkspace) { Text("Open workspace") }
            }
        }
    }
}

@Composable
fun SettingsScreen(
    desktop: PairedDesktop?,
    connectionState: ConnectionState,
    onUnpair: () -> Unit,
    onPair: (String, String) -> Unit
) {
    var endpoint by remember { mutableStateOf("") }
    var token by remember { mutableStateOf("") }
    var pairingCode by remember { mutableStateOf("") }
    var pairingMessage by remember { mutableStateOf("") }
    var pairingBusy by remember { mutableStateOf(false) }
    val pairingScope = rememberCoroutineScope()

    Column(modifier = Modifier.fillMaxSize().padding(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Text("Settings", fontSize = 22.sp, fontWeight = FontWeight.Bold, color = Color.White)
        if (desktop != null) {
            Card(colors = CardDefaults.cardColors(containerColor = BgSecondary), modifier = Modifier.fillMaxWidth()) {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Paired Desktop", fontWeight = FontWeight.Bold, color = Color.White)
                    Text("Endpoint: ${desktop.endpoint}", color = Color.Gray, fontSize = 12.sp)
                    Text("Status: ${connectionState.displayName}", color = AccentBlue, fontSize = 12.sp)
                    Button(
                        onClick = onUnpair,
                        colors = ButtonDefaults.buttonColors(containerColor = StatusRed),
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Text("Unpair Device")
                    }
                }
            }
        } else {
            Card(colors = CardDefaults.cardColors(containerColor = BgSecondary), modifier = Modifier.fillMaxWidth()) {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Pair with Genie3D Desktop", fontWeight = FontWeight.Bold, color = Color.White)
                    Text("Scan the QR code in Genie3D on your computer, or enter the pairing code for a known computer.", fontSize = 12.sp, color = Color.Gray)
                    OutlinedTextField(
                        value = pairingCode,
                        onValueChange = { value ->
                            val trimmed = value.take(2048)
                            pairingCode = if (trimmed.startsWith("https://")) trimmed else trimmed.uppercase()
                        },
                        label = { Text("XXXX-XXXX OR QR LINK") },
                        enabled = !pairingBusy,
                        singleLine = true,
                        textStyle = androidx.compose.ui.text.TextStyle(
                            fontSize = 28.sp,
                            fontWeight = FontWeight.Bold,
                            textAlign = TextAlign.Center
                        ),
                        modifier = Modifier.fillMaxWidth()
                    )
                    Button(
                        enabled = !pairingBusy && pairingCode.length >= 8,
                        modifier = Modifier.fillMaxWidth(),
                        onClick = {
                            pairingBusy = true
                            pairingScope.launch {
                                try {
                                    val paired = RemotePairingClient.pair(pairingCode) { number ->
                                        pairingMessage = "Check $number matches the desktop, then approve there."
                                    }
                                    NetworkService.shared.setDesktop(paired)
                                    pairingMessage = "Paired"
                                } catch (failure: Exception) {
                                    pairingMessage = failure.message ?: "Pairing failed"
                                } finally {
                                    pairingBusy = false
                                }
                            }
                        }
                    ) {
                        Text(if (pairingBusy) "Waiting for desktop approval…" else "Pair")
                    }
                    if (pairingMessage.isNotEmpty()) Text(pairingMessage, color = Color.White)
                    HorizontalDivider()
                    Text("Existing local connection", fontWeight = FontWeight.Bold, color = Color.White)
                    OutlinedTextField(
                        value = endpoint,
                        onValueChange = { endpoint = it },
                        label = { Text("http://192.168.1.50:8000") },
                        modifier = Modifier.fillMaxWidth()
                    )
                    OutlinedTextField(
                        value = token,
                        onValueChange = { token = it },
                        label = { Text("Pairing Token") },
                        modifier = Modifier.fillMaxWidth()
                    )
                    Button(
                        onClick = { if (endpoint.isNotEmpty() && token.isNotEmpty()) onPair(endpoint, token) },
                        colors = ButtonDefaults.buttonColors(containerColor = AccentBlue),
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Text("Connect")
                    }
                }
            }
        }
    }
}
