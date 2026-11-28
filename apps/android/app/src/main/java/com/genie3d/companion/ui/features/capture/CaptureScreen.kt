package com.genie3d.companion.ui.features.capture

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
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
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CameraAlt
import androidx.compose.material.icons.filled.Cameraswitch
import androidx.compose.material.icons.filled.FlashAuto
import androidx.compose.material.icons.filled.FlashOff
import androidx.compose.material.icons.filled.PhotoLibrary
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ButtonGroup
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.ToggleButton
import androidx.compose.material3.ToggleButtonDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.genie3d.companion.core.media.ImageCompressor
import com.genie3d.companion.core.media.ImageGeometry
import com.genie3d.companion.core.media.OrbitScanCallback
import com.genie3d.companion.core.media.OrbitScanTracker
import com.genie3d.companion.core.model.CameraPose
import com.genie3d.companion.core.model.CapturedFrameMetadata
import com.genie3d.companion.core.model.UploadCompressionMetadata
import com.genie3d.companion.core.network.NetworkService
import com.genie3d.companion.core.storage.KeystoreHelper
import com.genie3d.companion.ui.theme.GenieTokens
import com.genie3d.companion.ui.theme.ObsidianGlassCard
import com.genie3d.companion.ui.theme.minTouchTarget
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.util.concurrent.Executors

private enum class CaptureMode(val label: String) {
    ORBIT("Orbit"),
    SINGLE("Single"),
    TURNTABLE("Turntable"),
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun CaptureScreen(
    photoCount: Int,
    onPhotoCaptured: (File, CapturedFrameMetadata, UploadCompressionMetadata?) -> Unit,
    onPickGallery: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val scope = rememberCoroutineScope()

    var hasCameraPermission by remember {
        mutableStateOf(
            ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) ==
                PackageManager.PERMISSION_GRANTED
        )
    }
    var permissionRequestedOnce by rememberSaveable { mutableStateOf(false) }

    val permissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestPermission()
    ) { granted ->
        permissionRequestedOnce = true
        hasCameraPermission = granted
    }

    // Re-check permission whenever returning from system App Settings.
    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                hasCameraPermission = ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.CAMERA,
                ) == PackageManager.PERMISSION_GRANTED
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose {
            lifecycleOwner.lifecycle.removeObserver(observer)
        }
    }

    LaunchedEffect(Unit) {
        if (!hasCameraPermission && !permissionRequestedOnce) {
            permissionRequestedOnce = true
            permissionLauncher.launch(Manifest.permission.CAMERA)
        }
    }

    var captureMode by rememberSaveable { mutableStateOf(CaptureMode.ORBIT) }
    var useFrontCamera by rememberSaveable { mutableStateOf(false) }
    var autoShutterOn by rememberSaveable { mutableStateOf(false) }
    var isCapturing by remember { mutableStateOf(false) }
    var captureError by remember { mutableStateOf<String?>(null) }
    var cameraBindError by remember { mutableStateOf<String?>(null) }
    var trackingStatus by remember { mutableStateOf("Ready to capture") }
    var coveredSectors by remember { mutableStateOf<Set<Int>>(emptySet()) }
    var lastPose by remember { mutableStateOf<CameraPose?>(null) }

    val cameraExecutor = remember { Executors.newSingleThreadExecutor() }
    val imageCapture = remember {
        ImageCapture.Builder()
            .setCaptureMode(ImageCapture.CAPTURE_MODE_MAXIMIZE_QUALITY)
            .build()
    }
    val previewView = remember(context) {
        PreviewView(context).apply {
            implementationMode = PreviewView.ImplementationMode.COMPATIBLE
            scaleType = PreviewView.ScaleType.FILL_CENTER
        }
    }
    var boundCameraProvider by remember { mutableStateOf<ProcessCameraProvider?>(null) }

    val latestOnPhotoCaptured by rememberUpdatedState(onPhotoCaptured)
    val latestCaptureMode by rememberUpdatedState(captureMode)

    fun triggerCapture(explicitPose: CameraPose? = lastPose) {
        if (!hasCameraPermission || isCapturing) return
        isCapturing = true
        captureError = null

        val rawFile = runCatching {
            File.createTempFile("cam_raw_", ".jpg", context.cacheDir)
        }.getOrElse { err ->
            isCapturing = false
            captureError = err.message ?: "Could not allocate temp capture file."
            return
        }

        val outputOptions = ImageCapture.OutputFileOptions.Builder(rawFile).build()
        imageCapture.takePicture(
            outputOptions,
            cameraExecutor,
            object : ImageCapture.OnImageSavedCallback {
                override fun onImageSaved(outputFileResults: ImageCapture.OutputFileResults) {
                    var launchRegistered = false
                    try {
                        val job = scope.launch {
                            var preparedFile: File? = null
                            var handedOffToQueue = false
                            try {
                                val quality = KeystoreHelper(context.applicationContext).loadPhotoUploadQuality()
                                val prepared = withContext(Dispatchers.IO) {
                                    try {
                                        ImageCompressor.prepareForUpload(
                                            sourceFile = rawFile,
                                            quality = quality,
                                            cacheDir = context.cacheDir,
                                        )
                                    } finally {
                                        rawFile.delete()
                                    }
                                }
                                preparedFile = prepared.file
                                val sha256 = withContext(Dispatchers.IO) {
                                    NetworkService.shared.calculateSha256(prepared.file)
                                }
                                val ext = ImageGeometry.extensionForMime(prepared.mimeType)
                                val filename = "capture_${System.currentTimeMillis()}$ext"
                                val frameMeta = CapturedFrameMetadata(
                                    filename = filename,
                                    checksumSha256 = sha256,
                                    width = prepared.metadata.encodedWidth,
                                    height = prepared.metadata.encodedHeight,
                                    pose = explicitPose,
                                )
                                latestOnPhotoCaptured(prepared.file, frameMeta, prepared.metadata)
                                handedOffToQueue = true
                            } catch (cancelled: CancellationException) {
                                throw cancelled
                            } catch (error: Exception) {
                                captureError = error.message ?: "Failed to process captured photo."
                            } finally {
                                withContext(NonCancellable) {
                                    rawFile.delete()
                                    if (!handedOffToQueue) {
                                        preparedFile?.delete()
                                    }
                                    isCapturing = false
                                }
                            }
                        }
                        job.invokeOnCompletion { cause ->
                            if (cause != null) {
                                rawFile.delete()
                                isCapturing = false
                            }
                        }
                        launchRegistered = true
                    } finally {
                        if (!launchRegistered) {
                            rawFile.delete()
                            isCapturing = false
                        }
                    }
                }

                override fun onError(exception: ImageCaptureException) {
                    rawFile.delete()
                    scope.launch(Dispatchers.Main) {
                        isCapturing = false
                        captureError = exception.message ?: "Camera capture failed."
                    }
                }
            },
        )
    }

    val orbitTracker = remember {
        OrbitScanTracker(
            callback = object : OrbitScanCallback {
                override fun onAutoCaptureTriggered(frame: com.google.ar.core.Frame?, pose: CameraPose) {
                    lastPose = pose
                    if (latestCaptureMode == CaptureMode.ORBIT && autoShutterOn && !isCapturing) {
                        triggerCapture(pose)
                    }
                }

                override fun onCoverageUpdated(coveredSectorsArg: Set<Int>, totalSectors: Int) {
                    coveredSectors = coveredSectorsArg
                }

                override fun onTrackingStateChanged(isReady: Boolean, reason: String) {
                    trackingStatus = reason
                }
            }
        ).apply {
            isAutoShutterEnabled = false
        }
    }

    LaunchedEffect(captureMode, autoShutterOn) {
        orbitTracker.isAutoShutterEnabled = (captureMode == CaptureMode.ORBIT && autoShutterOn)
    }

    // Bind CameraX lifecycle when camera permission is granted or lens changes.
    DisposableEffect(hasCameraPermission, useFrontCamera, lifecycleOwner) {
        if (!hasCameraPermission) {
            onDispose { }
        } else {
            var disposed = false
            val providerFuture = ProcessCameraProvider.getInstance(context)
            providerFuture.addListener(
                {
                    if (disposed) return@addListener
                    try {
                        val provider = providerFuture.get()
                        boundCameraProvider = provider
                        val selector = if (useFrontCamera) {
                            CameraSelector.DEFAULT_FRONT_CAMERA
                        } else {
                            CameraSelector.DEFAULT_BACK_CAMERA
                        }
                        val preview = Preview.Builder().build().also {
                            it.surfaceProvider = previewView.surfaceProvider
                        }
                        provider.unbindAll()
                        provider.bindToLifecycle(lifecycleOwner, selector, preview, imageCapture)
                        cameraBindError = null
                    } catch (error: Exception) {
                        cameraBindError = error.message ?: "Camera unavailable on this device."
                    }
                },
                ContextCompat.getMainExecutor(context),
            )
            onDispose {
                disposed = true
                runCatching { boundCameraProvider?.unbindAll() }
            }
        }
    }

    // Shutdown single-thread capture executor when CaptureScreen leaves composition permanently.
    DisposableEffect(Unit) {
        onDispose {
            runCatching { boundCameraProvider?.unbindAll() }
            cameraExecutor.shutdown()
        }
    }

    // SensorManager rotation-vector pose tracker for Orbit / Turntable HUD.
    DisposableEffect(hasCameraPermission, captureMode) {
        if (!hasCameraPermission || captureMode == CaptureMode.SINGLE) {
            onDispose { }
        } else {
            val sensorManager = context.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
            val rotationSensor = sensorManager?.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)
            if (sensorManager == null || rotationSensor == null) {
                trackingStatus = "Manual Orbit Mode"
                onDispose { }
            } else {
                val rotMatrix = FloatArray(9)
                val orientation = FloatArray(3)
                val listener = object : SensorEventListener {
                    override fun onSensorChanged(event: SensorEvent) {
                        SensorManager.getRotationMatrixFromVector(rotMatrix, event.values)
                        SensorManager.getOrientation(rotMatrix, orientation)
                        val yawRad = orientation[0]
                        val pitchRad = orientation[1]
                        orbitTracker.recordDevicePose(yawRad = yawRad, pitchRad = pitchRad)
                    }

                    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
                }
                sensorManager.registerListener(listener, rotationSensor, SensorManager.SENSOR_DELAY_UI)
                onDispose {
                    sensorManager.unregisterListener(listener)
                }
            }
        }
    }

    Box(
        modifier = modifier
            .fillMaxSize()
            .background(GenieTokens.BgBase),
    ) {
        if (!hasCameraPermission) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(20.dp),
                contentAlignment = Alignment.Center,
            ) {
                ObsidianGlassCard(modifier = Modifier.fillMaxWidth()) {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Icon(
                                imageVector = Icons.Default.CameraAlt,
                                contentDescription = null,
                                tint = GenieTokens.AccentBlueLight,
                            )
                            Text(
                                text = "Camera Access Required",
                                style = MaterialTheme.typography.titleMedium,
                                fontWeight = FontWeight.SemiBold,
                            )
                        }
                        Text(
                            text = "Grant camera permission to shoot 3D orbit sets directly in Genie3D, or pick existing photos from your gallery.",
                            style = MaterialTheme.typography.bodyMedium,
                            color = GenieTokens.TextSecondary,
                        )
                        Button(
                            onClick = { permissionLauncher.launch(Manifest.permission.CAMERA) },
                            colors = ButtonDefaults.buttonColors(containerColor = GenieTokens.AccentBlue),
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(min = GenieTokens.MinTouchTarget),
                        ) {
                            Text("Grant Camera Permission")
                        }
                        OutlinedButton(
                            onClick = {
                                val intent = Intent(
                                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                    Uri.fromParts("package", context.packageName, null),
                                )
                                context.startActivity(intent)
                            },
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(min = GenieTokens.MinTouchTarget),
                        ) {
                            Icon(Icons.Default.Settings, contentDescription = null, modifier = Modifier.size(18.dp))
                            Spacer(modifier = Modifier.width(8.dp))
                            Text("Open App Settings")
                        }
                        OutlinedButton(
                            onClick = onPickGallery,
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(min = GenieTokens.MinTouchTarget),
                        ) {
                            Icon(Icons.Default.PhotoLibrary, contentDescription = null, modifier = Modifier.size(18.dp))
                            Spacer(modifier = Modifier.width(8.dp))
                            Text("Pick from Gallery")
                        }
                    }
                }
            }
            return@Box
        }

        // CameraX Preview
        AndroidView(
            factory = { previewView },
            modifier = Modifier.fillMaxSize(),
        )

        // Orbit 36-sector HUD ring
        if (captureMode != CaptureMode.SINGLE) {
            Box(
                modifier = Modifier
                    .align(Alignment.Center)
                    .size(220.dp),
                contentAlignment = Alignment.Center,
            ) {
                OrbitSectorRingHud(
                    coveredSectors = coveredSectors,
                    totalSectors = orbitTracker.totalSectors,
                    modifier = Modifier.fillMaxSize(),
                )
                Surface(
                    shape = RoundedCornerShape(GenieTokens.Radii.Pill),
                    color = GenieTokens.BgSmokedGlass,
                    border = BorderStroke(1.dp, GenieTokens.PopupBorder),
                ) {
                    Text(
                        text = "${coveredSectors.size}/${orbitTracker.totalSectors} sectors",
                        style = MaterialTheme.typography.labelSmall,
                        color = GenieTokens.TextSecondary,
                        modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp),
                    )
                }
            }
        }

        // Top HUD Status + Mode Selector
        Column(
            modifier = Modifier
                .align(Alignment.TopCenter)
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Surface(
                    shape = RoundedCornerShape(GenieTokens.Radii.Pill),
                    color = GenieTokens.BgSmokedGlass,
                    border = BorderStroke(1.dp, GenieTokens.PopupBorder),
                    modifier = Modifier.weight(1f, fill = false),
                ) {
                    Text(
                        text = cameraBindError ?: trackingStatus,
                        style = MaterialTheme.typography.labelMedium,
                        color = if (cameraBindError != null) GenieTokens.StatusError else GenieTokens.StatusOnline,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 7.dp),
                    )
                }
                Spacer(modifier = Modifier.width(8.dp))
                Surface(
                    shape = RoundedCornerShape(GenieTokens.Radii.Pill),
                    color = GenieTokens.BgSmokedGlass,
                    border = BorderStroke(1.dp, GenieTokens.PopupBorder),
                ) {
                    Text(
                        text = "$photoCount photos",
                        style = MaterialTheme.typography.labelMedium,
                        fontWeight = FontWeight.Bold,
                        color = GenieTokens.TextPrimary,
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 7.dp),
                    )
                }
            }

            // Expressive ButtonGroup mode selector
            ButtonGroup(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                CaptureMode.entries.forEach { mode ->
                    val interactionSource = remember(mode) { MutableInteractionSource() }
                    ToggleButton(
                        checked = captureMode == mode,
                        onCheckedChange = { checked ->
                            if (checked) captureMode = mode
                        },
                        interactionSource = interactionSource,
                        colors = ToggleButtonDefaults.toggleButtonColors(
                            containerColor = GenieTokens.BgSmokedGlass,
                            contentColor = GenieTokens.TextSecondary,
                            checkedContainerColor = GenieTokens.AccentBlue,
                            checkedContentColor = GenieTokens.TextPrimary,
                        ),
                        border = BorderStroke(
                            1.dp,
                            if (captureMode == mode) GenieTokens.AccentBlueLight else GenieTokens.PopupBorder,
                        ),
                        contentPadding = PaddingValues(horizontal = 10.dp, vertical = 10.dp),
                        modifier = Modifier
                            .weight(1f)
                            .animateWidth(interactionSource)
                            .heightIn(min = GenieTokens.MinTouchTarget),
                    ) {
                        Text(
                            text = mode.label,
                            style = MaterialTheme.typography.labelMedium,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }

            captureError?.let { err ->
                Surface(
                    shape = RoundedCornerShape(GenieTokens.Radii.Row),
                    color = GenieTokens.StatusError.copy(alpha = 0.20f),
                    border = BorderStroke(1.dp, GenieTokens.StatusError),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Text(
                        text = err,
                        style = MaterialTheme.typography.bodySmall,
                        color = GenieTokens.TextPrimary,
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
                    )
                }
            }
        }

        // Bottom Camera Controls
        Surface(
            shape = RoundedCornerShape(GenieTokens.Radii.Modal),
            color = GenieTokens.BgSmokedGlass,
            border = BorderStroke(1.dp, GenieTokens.PopupBorder),
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 14.dp),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 12.dp, vertical = 10.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                OutlinedButton(
                    onClick = onPickGallery,
                    border = BorderStroke(1.dp, GenieTokens.PopupBorder),
                    contentPadding = PaddingValues(horizontal = 12.dp, vertical = 10.dp),
                    modifier = Modifier.heightIn(min = GenieTokens.MinTouchTarget),
                ) {
                    Icon(
                        imageVector = Icons.Default.PhotoLibrary,
                        contentDescription = null,
                        modifier = Modifier.size(18.dp),
                    )
                    Spacer(modifier = Modifier.width(6.dp))
                    Text("Gallery", maxLines = 1)
                }

                // 76.dp Shutter Ring
                Box(
                    modifier = Modifier
                        .size(76.dp)
                        .clip(CircleShape)
                        .background(GenieTokens.AccentGradientBrush)
                        .border(2.dp, GenieTokens.TextPrimary.copy(alpha = 0.5f), CircleShape)
                        .clickable(enabled = !isCapturing && cameraBindError == null) {
                            orbitTracker.recordManualStep()
                            triggerCapture(lastPose)
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    if (isCapturing) {
                        LoadingIndicator(
                            color = GenieTokens.TextPrimary,
                            modifier = Modifier.size(34.dp),
                        )
                    } else {
                        Box(
                            modifier = Modifier
                                .size(60.dp)
                                .clip(CircleShape)
                                .background(GenieTokens.TextPrimary.copy(alpha = 0.94f)),
                        )
                    }
                }

                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    if (captureMode == CaptureMode.ORBIT) {
                        IconButton(
                            onClick = { autoShutterOn = !autoShutterOn },
                            modifier = Modifier
                                .minTouchTarget()
                                .clip(CircleShape)
                                .background(
                                    if (autoShutterOn) GenieTokens.AccentBlue.copy(alpha = 0.28f)
                                    else GenieTokens.BgElevated.copy(alpha = 0.7f)
                                ),
                        ) {
                            Icon(
                                imageVector = if (autoShutterOn) Icons.Default.FlashAuto else Icons.Default.FlashOff,
                                contentDescription = if (autoShutterOn) "Disable auto-shutter" else "Enable auto-shutter",
                                tint = if (autoShutterOn) GenieTokens.AccentBlueLight else GenieTokens.TextSecondary,
                            )
                        }
                        IconButton(
                            onClick = {
                                orbitTracker.reset()
                                coveredSectors = emptySet()
                            },
                            modifier = Modifier
                                .minTouchTarget()
                                .clip(CircleShape)
                                .background(GenieTokens.BgElevated.copy(alpha = 0.7f)),
                        ) {
                            Icon(
                                imageVector = Icons.Default.Refresh,
                                contentDescription = "Reset orbit coverage",
                                tint = GenieTokens.TextSecondary,
                            )
                        }
                    }

                    IconButton(
                        onClick = { useFrontCamera = !useFrontCamera },
                        modifier = Modifier
                            .minTouchTarget()
                            .clip(CircleShape)
                            .background(GenieTokens.BgElevated.copy(alpha = 0.7f)),
                    ) {
                        Icon(
                            imageVector = Icons.Default.Cameraswitch,
                            contentDescription = "Switch camera lens",
                            tint = GenieTokens.TextPrimary,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun OrbitSectorRingHud(
    coveredSectors: Set<Int>,
    totalSectors: Int,
    modifier: Modifier = Modifier,
) {
    Canvas(modifier = modifier) {
        val strokePx = 6.dp.toPx()
        val inset = strokePx / 2f
        val arcSize = Size(size.width - strokePx, size.height - strokePx)
        val topLeft = Offset(inset, inset)
        val sectorSweep = 360f / totalSectors.coerceAtLeast(1)
        val gapDeg = 3f

        for (sector in 0 until totalSectors) {
            val startAngle = -90f + sector * sectorSweep + gapDeg / 2f
            val sweep = (sectorSweep - gapDeg).coerceAtLeast(1f)
            val isCovered = coveredSectors.contains(sector)
            drawArc(
                color = if (isCovered) GenieTokens.AccentBlueLight else GenieTokens.ViewportGridCell.copy(alpha = 0.65f),
                startAngle = startAngle,
                sweepAngle = sweep,
                useCenter = false,
                topLeft = topLeft,
                size = arcSize,
                style = Stroke(width = strokePx, cap = StrokeCap.Round),
            )
        }
    }
}
