package com.genie3d.companion.ui.features.settings

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.OptIn
import androidx.camera.core.CameraSelector
import androidx.camera.core.ExperimentalGetImage
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.QrCodeScanner
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.genie3d.companion.ui.theme.GenieTokens
import com.genie3d.companion.ui.theme.ObsidianGlassCard
import com.genie3d.companion.ui.theme.minTouchTarget
import com.google.mlkit.vision.barcode.BarcodeScannerOptions
import com.google.mlkit.vision.barcode.BarcodeScanning
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.common.InputImage
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

private val SHORT_CODE_REGEX = Regex("^[A-Za-z0-9]{4}-[A-Za-z0-9]{4}$")
private val EMBEDDED_CODE_REGEX = Regex("(?:^|[?&#])code=([A-Za-z0-9-]{4,32})")

internal fun parseScannedPairingCode(rawValue: String?): String? {
    val trimmed = rawValue?.trim()?.take(2048) ?: return null
    if (trimmed.isEmpty()) return null
    if (trimmed.startsWith("https://", ignoreCase = true)) {
        val hasFragmentOrCode = trimmed.contains("#") || EMBEDDED_CODE_REGEX.containsMatchIn(trimmed)
        if (hasFragmentOrCode) {
            return trimmed
        }
    }
    EMBEDDED_CODE_REGEX.find(trimmed)?.groupValues?.getOrNull(1)?.let { extracted ->
        val clean = extracted.trim().uppercase()
        if (clean.length >= 8) return clean
    }
    val upper = trimmed.uppercase()
    if (SHORT_CODE_REGEX.matches(upper) || upper.length >= 8) {
        return upper
    }
    return null
}

@kotlin.OptIn(ExperimentalMaterial3Api::class)
@Composable
fun QrScannerSheet(
    onCodeScanned: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val latestOnCodeScanned by rememberUpdatedState(onCodeScanned)

    var hasCameraPermission by remember {
        mutableStateOf(
            ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) ==
                PackageManager.PERMISSION_GRANTED
        )
    }
    var permissionRequested by rememberSaveable { mutableStateOf(false) }
    var scannerError by remember { mutableStateOf<String?>(null) }

    val permissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestPermission()
    ) { granted ->
        permissionRequested = true
        hasCameraPermission = granted
    }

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
        if (!hasCameraPermission && !permissionRequested) {
            permissionRequested = true
            permissionLauncher.launch(Manifest.permission.CAMERA)
        }
    }

    val analysisExecutor = remember { Executors.newSingleThreadExecutor() }
    val barcodeScanner = remember {
        val options = BarcodeScannerOptions.Builder()
            .setBarcodeFormats(Barcode.FORMAT_QR_CODE)
            .build()
        BarcodeScanning.getClient(options)
    }
    val imageAnalysis = remember {
        ImageAnalysis.Builder()
            .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
            .build()
    }
    val previewView = remember(context) {
        PreviewView(context).apply {
            implementationMode = PreviewView.ImplementationMode.COMPATIBLE
            scaleType = PreviewView.ScaleType.FILL_CENTER
        }
    }
    val hasDetected = remember { AtomicBoolean(false) }
    var boundProvider by remember { mutableStateOf<ProcessCameraProvider?>(null) }

    fun releaseScannerResources() {
        runCatching { imageAnalysis.clearAnalyzer() }
        runCatching { boundProvider?.unbindAll() }
        runCatching { barcodeScanner.close() }
    }

    DisposableEffect(hasCameraPermission, lifecycleOwner) {
        if (!hasCameraPermission) {
            onDispose { }
        } else {
            var disposed = false
            val mainExecutor = ContextCompat.getMainExecutor(context)
            val providerFuture = ProcessCameraProvider.getInstance(context)

            @OptIn(ExperimentalGetImage::class)
            fun attachAnalyzer() {
                imageAnalysis.setAnalyzer(analysisExecutor) { imageProxy ->
                    if (hasDetected.get() || disposed) {
                        imageProxy.close()
                        return@setAnalyzer
                    }
                    val mediaImage = imageProxy.image
                    if (mediaImage == null) {
                        imageProxy.close()
                        return@setAnalyzer
                    }
                    val inputImage = InputImage.fromMediaImage(
                        mediaImage,
                        imageProxy.imageInfo.rotationDegrees,
                    )
                    barcodeScanner.process(inputImage)
                        .addOnSuccessListener { barcodes ->
                            if (hasDetected.get() || disposed) return@addOnSuccessListener
                            for (barcode in barcodes) {
                                val parsed = parseScannedPairingCode(barcode.rawValue)
                                if (parsed != null && hasDetected.compareAndSet(false, true)) {
                                    mainExecutor.execute {
                                        releaseScannerResources()
                                        latestOnCodeScanned(parsed)
                                    }
                                    break
                                }
                            }
                        }
                        .addOnCompleteListener {
                            imageProxy.close()
                        }
                }
            }

            providerFuture.addListener(
                {
                    if (disposed) return@addListener
                    try {
                        val provider = providerFuture.get()
                        boundProvider = provider
                        val preview = Preview.Builder().build().also {
                            it.surfaceProvider = previewView.surfaceProvider
                        }
                        attachAnalyzer()
                        provider.unbindAll()
                        provider.bindToLifecycle(
                            lifecycleOwner,
                            CameraSelector.DEFAULT_BACK_CAMERA,
                            preview,
                            imageAnalysis,
                        )
                        scannerError = null
                    } catch (error: Exception) {
                        scannerError = error.message ?: "Could not start QR camera."
                    }
                },
                mainExecutor,
            )

            onDispose {
                disposed = true
                runCatching { imageAnalysis.clearAnalyzer() }
                runCatching { boundProvider?.unbindAll() }
            }
        }
    }

    DisposableEffect(Unit) {
        onDispose {
            releaseScannerResources()
            analysisExecutor.shutdown()
        }
    }

    ModalBottomSheet(
        onDismissRequest = {
            releaseScannerResources()
            onDismiss()
        },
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
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Icon(
                        imageVector = Icons.Default.QrCodeScanner,
                        contentDescription = null,
                        tint = GenieTokens.AccentBlueLight,
                    )
                    Text(
                        text = "Scan Desktop QR",
                        style = MaterialTheme.typography.titleLarge,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
                IconButton(
                    onClick = {
                        releaseScannerResources()
                        onDismiss()
                    },
                    modifier = Modifier.minTouchTarget(),
                ) {
                    Icon(Icons.Default.Close, contentDescription = "Close scanner")
                }
            }

            if (!hasCameraPermission) {
                ObsidianGlassCard(modifier = Modifier.fillMaxWidth()) {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Text(
                            text = "Camera permission is required to scan the desktop pairing QR code.",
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
                    }
                }
            } else {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .aspectRatio(1f)
                        .clip(RoundedCornerShape(GenieTokens.Radii.Lg))
                        .background(GenieTokens.BgBase)
                        .border(1.dp, GenieTokens.PopupBorder, RoundedCornerShape(GenieTokens.Radii.Lg)),
                ) {
                    AndroidView(
                        factory = { previewView },
                        modifier = Modifier.fillMaxSize(),
                    )
                    QrReticleOverlay(modifier = Modifier.fillMaxSize())
                    Surface(
                        shape = RoundedCornerShape(GenieTokens.Radii.Pill),
                        color = GenieTokens.BgSmokedGlass,
                        border = BorderStroke(1.dp, GenieTokens.PopupBorder),
                        modifier = Modifier
                            .align(Alignment.BottomCenter)
                            .padding(12.dp),
                    ) {
                        Text(
                            text = scannerError ?: "Align the Genie3D Desktop QR code inside the frame",
                            style = MaterialTheme.typography.labelMedium,
                            color = if (scannerError != null) GenieTokens.StatusError else GenieTokens.TextSecondary,
                            modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp),
                        )
                    }
                }
            }

            Spacer(modifier = Modifier.height(16.dp))
        }
    }
}

@Composable
private fun QrReticleOverlay(modifier: Modifier = Modifier) {
    Canvas(modifier = modifier) {
        val frameSize = size.minDimension * 0.62f
        val left = (size.width - frameSize) / 2f
        val top = (size.height - frameSize) / 2f
        val right = left + frameSize
        val bottom = top + frameSize
        val cornerLen = 28.dp.toPx()
        val strokeWidth = 3.5.dp.toPx()
        val color = GenieTokens.AccentBlueLight

        // Top-left
        drawLine(color, Offset(left, top), Offset(left + cornerLen, top), strokeWidth, StrokeCap.Round)
        drawLine(color, Offset(left, top), Offset(left, top + cornerLen), strokeWidth, StrokeCap.Round)
        // Top-right
        drawLine(color, Offset(right - cornerLen, top), Offset(right, top), strokeWidth, StrokeCap.Round)
        drawLine(color, Offset(right, top), Offset(right, top + cornerLen), strokeWidth, StrokeCap.Round)
        // Bottom-left
        drawLine(color, Offset(left, bottom - cornerLen), Offset(left, bottom), strokeWidth, StrokeCap.Round)
        drawLine(color, Offset(left, bottom), Offset(left + cornerLen, bottom), strokeWidth, StrokeCap.Round)
        // Bottom-right
        drawLine(color, Offset(right, bottom - cornerLen), Offset(right, bottom), strokeWidth, StrokeCap.Round)
        drawLine(color, Offset(right - cornerLen, bottom), Offset(right, bottom), strokeWidth, StrokeCap.Round)
    }
}
