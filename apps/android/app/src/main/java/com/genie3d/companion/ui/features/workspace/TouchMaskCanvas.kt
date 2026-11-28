package com.genie3d.companion.ui.features.workspace

import android.graphics.BitmapFactory
import android.util.Base64
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateCentroid
import androidx.compose.foundation.gestures.calculateCentroidSize
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.genie3d.companion.core.model.WorkspaceInput
import com.genie3d.companion.ui.theme.GenieTokens
import org.json.JSONArray
import org.json.JSONObject

private enum class MaskToolMode(val label: String) {
    SMART("Smart"),
    ADD("Add"),
    ERASE("Erase"),
}

private data class LocalMaskStroke(
    val points: List<Offset>,
    val erase: Boolean,
    val radius: Float,
)

@Composable
fun TouchMaskCanvas(
    input: WorkspaceInput,
    revision: String,
    enabled: Boolean,
    hasUndoAction: Boolean,
    onSendMaskStroke: (JSONObject) -> Unit,
    onUndoDesktopAction: (() -> Unit)? = null,
    onDone: () -> Unit = {},
    modifier: Modifier = Modifier,
) {
    val imageBitmap = remember(input.previewData) {
        try {
            input.previewData
                ?.substringAfter(',')
                ?.let { Base64.decode(it, Base64.DEFAULT) }
                ?.let { BitmapFactory.decodeByteArray(it, 0, it.size)?.asImageBitmap() }
        } catch (_: Exception) {
            null
        }
    } ?: return

    var toolMode by remember { mutableStateOf(MaskToolMode.ADD) }
    var zoom by remember(input.id) { mutableFloatStateOf(1f) }
    var panOffset by remember(input.id) { mutableStateOf(Offset.Zero) }
    var localStrokes by remember(input.id, revision) { mutableStateOf<List<LocalMaskStroke>>(emptyList()) }
    var liveStrokePoints by remember { mutableStateOf<List<Offset>>(emptyList()) }

    val currentEnabled by rememberUpdatedState(enabled)
    val currentToolMode by rememberUpdatedState(toolMode)
    val currentOnSendMaskStroke by rememberUpdatedState(onSendMaskStroke)

    val aspect = remember(imageBitmap) {
        if (imageBitmap.height > 0) {
            imageBitmap.width.toFloat() / imageBitmap.height.toFloat()
        } else {
            1f
        }
    }

    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(aspect.coerceIn(0.5f, 2.2f))
                .clip(RoundedCornerShape(GenieTokens.Radii.Lg))
                .background(GenieTokens.ViewportBgEdge)
                .clipToBounds()
                .pointerInput(revision, input.id) {
                    awaitEachGesture {
                        val firstDown = awaitFirstDown(requireUnconsumed = false)
                        val activeStroke = mutableListOf<Offset>()
                        var isMultiTouch = false
                        var lastCentroid: Offset? = null
                        var lastSpan = 0f
                        var pendingInitialPos: Offset? = firstDown.position

                        fun toNormalizedPoint(screenPos: Offset): Offset {
                            val w = size.width.toFloat().coerceAtLeast(1f)
                            val h = size.height.toFloat().coerceAtLeast(1f)
                            val cx = w / 2f
                            val cy = h / 2f
                            val imgX = ((screenPos.x - cx - panOffset.x) / zoom + cx) / w
                            val imgY = ((screenPos.y - cy - panOffset.y) / zoom + cy) / h
                            return Offset(imgX.coerceIn(0f, 1f), imgY.coerceIn(0f, 1f))
                        }

                        fun recordPoint(screenPos: Offset) {
                            if (!currentEnabled || activeStroke.size >= 128) return
                            val norm = toNormalizedPoint(screenPos)
                            val prev = activeStroke.lastOrNull()
                            if (prev == null || (norm - prev).getDistance() >= 0.004f) {
                                activeStroke.add(norm)
                                liveStrokePoints = activeStroke.toList()
                            }
                        }

                        while (true) {
                            val event = awaitPointerEvent()
                            val pressed = event.changes.filter { it.pressed }
                            if (pressed.isEmpty()) {
                                break
                            }
                            if (pressed.size >= 2) {
                                if (!isMultiTouch) {
                                    isMultiTouch = true
                                    pendingInitialPos = null
                                    activeStroke.clear()
                                    liveStrokePoints = emptyList()
                                    lastCentroid = null
                                    lastSpan = 0f
                                }
                                val centroid = event.calculateCentroid(useCurrent = true)
                                val span = event.calculateCentroidSize(useCurrent = true)
                                if (lastCentroid != null && lastSpan > 0f && span > 0f) {
                                    val zoomScale = span / lastSpan
                                    val nextZoom = (zoom * zoomScale).coerceIn(1f, 4f)
                                    val panDelta = centroid - lastCentroid
                                    val maxPanX = (size.width * (nextZoom - 1f)) / 2f
                                    val maxPanY = (size.height * (nextZoom - 1f)) / 2f
                                    zoom = nextZoom
                                    panOffset = if (nextZoom <= 1.01f) {
                                        Offset.Zero
                                    } else {
                                        Offset(
                                            x = (panOffset.x + panDelta.x).coerceIn(-maxPanX, maxPanX),
                                            y = (panOffset.y + panDelta.y).coerceIn(-maxPanY, maxPanY),
                                        )
                                    }
                                }
                                lastCentroid = centroid
                                lastSpan = span
                                event.changes.forEach { it.consume() }
                            } else if (!isMultiTouch) {
                                val change = pressed.first()
                                pendingInitialPos?.let { start ->
                                    recordPoint(start)
                                    pendingInitialPos = null
                                }
                                recordPoint(change.position)
                                change.consume()
                            }
                        }

                        if (!isMultiTouch && currentEnabled) {
                            pendingInitialPos?.let { start ->
                                recordPoint(start)
                            }
                            if (activeStroke.isNotEmpty()) {
                                val activeMode = currentToolMode
                                val isErase = activeMode == MaskToolMode.ERASE
                                val radius = when (activeMode) {
                                    MaskToolMode.SMART -> 0.045f
                                    MaskToolMode.ADD -> 0.035f
                                    MaskToolMode.ERASE -> 0.040f
                                }
                                val finishedStroke = LocalMaskStroke(
                                    points = activeStroke.toList(),
                                    erase = isErase,
                                    radius = radius,
                                )
                                localStrokes = localStrokes + finishedStroke
                                val pointsJson = JSONArray()
                                finishedStroke.points.take(128).forEach { pt ->
                                    pointsJson.put(
                                        JSONObject()
                                            .put("x", pt.x.toDouble())
                                            .put("y", pt.y.toDouble())
                                    )
                                }
                                currentOnSendMaskStroke(
                                    JSONObject()
                                        .put("points", pointsJson)
                                        .put("erase", finishedStroke.erase)
                                        .put("radius", finishedStroke.radius.toDouble())
                                )
                            }
                        }
                        liveStrokePoints = emptyList()
                    }
                },
        ) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer(
                        scaleX = zoom,
                        scaleY = zoom,
                        translationX = panOffset.x,
                        translationY = panOffset.y,
                    ),
            ) {
                Image(
                    bitmap = imageBitmap,
                    contentDescription = "Mask refinement canvas",
                    contentScale = ContentScale.Fit,
                    modifier = Modifier.fillMaxSize(),
                )
                Canvas(modifier = Modifier.fillMaxSize()) {
                    fun drawMaskStroke(stroke: LocalMaskStroke) {
                        if (stroke.points.isEmpty()) return
                        val strokePx = (stroke.radius * size.minDimension * 2f).coerceAtLeast(6f)
                        val strokeColor = if (stroke.erase) {
                            GenieTokens.StatusError.copy(alpha = 0.55f)
                        } else {
                            GenieTokens.AccentBlueLight.copy(alpha = 0.55f)
                        }
                        if (stroke.points.size == 1) {
                            val pt = stroke.points.first()
                            drawCircle(
                                color = strokeColor,
                                radius = strokePx / 2f,
                                center = Offset(pt.x * size.width, pt.y * size.height),
                            )
                        } else {
                            val path = Path().apply {
                                val first = stroke.points.first()
                                moveTo(first.x * size.width, first.y * size.height)
                                for (i in 1 until stroke.points.size) {
                                    val pt = stroke.points[i]
                                    lineTo(pt.x * size.width, pt.y * size.height)
                                }
                            }
                            drawPath(
                                path = path,
                                color = strokeColor,
                                style = Stroke(
                                    width = strokePx,
                                    cap = StrokeCap.Round,
                                    join = StrokeJoin.Round,
                                ),
                            )
                        }
                    }

                    localStrokes.forEach { drawMaskStroke(it) }
                    if (liveStrokePoints.isNotEmpty()) {
                        drawMaskStroke(
                            LocalMaskStroke(
                                points = liveStrokePoints,
                                erase = toolMode == MaskToolMode.ERASE,
                                radius = when (toolMode) {
                                    MaskToolMode.SMART -> 0.045f
                                    MaskToolMode.ADD -> 0.035f
                                    MaskToolMode.ERASE -> 0.040f
                                },
                            )
                        )
                    }
                }
            }

            if (zoom > 1.01f) {
                Surface(
                    onClick = {
                        zoom = 1f
                        panOffset = Offset.Zero
                    },
                    shape = RoundedCornerShape(GenieTokens.Radii.Pill),
                    color = GenieTokens.BgSmokedGlass,
                    border = BorderStroke(1.dp, GenieTokens.PopupBorder),
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(10.dp),
                ) {
                    Text(
                        text = "${String.format("%.1f", zoom)}× Reset",
                        style = MaterialTheme.typography.labelSmall,
                        color = GenieTokens.TextPrimary,
                        modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
                    )
                }
            }

            // Floating 48.dp glass pill bar: Smart, Add, Erase, Undo, Done
            Surface(
                shape = CircleShape,
                color = GenieTokens.BgSmokedGlass,
                border = BorderStroke(1.dp, GenieTokens.PopupBorder),
                shadowElevation = 12.dp,
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .padding(horizontal = 10.dp, vertical = 10.dp)
                    .heightIn(min = 48.dp),
            ) {
                Row(
                    modifier = Modifier
                        .horizontalScroll(rememberScrollState())
                        .padding(horizontal = 8.dp, vertical = 4.dp),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    MaskPillButton(
                        label = MaskToolMode.SMART.label,
                        selected = toolMode == MaskToolMode.SMART,
                        enabled = enabled,
                        onClick = { toolMode = MaskToolMode.SMART },
                    )
                    MaskPillButton(
                        label = MaskToolMode.ADD.label,
                        selected = toolMode == MaskToolMode.ADD,
                        enabled = enabled,
                        onClick = { toolMode = MaskToolMode.ADD },
                    )
                    MaskPillButton(
                        label = MaskToolMode.ERASE.label,
                        selected = toolMode == MaskToolMode.ERASE,
                        enabled = enabled,
                        onClick = { toolMode = MaskToolMode.ERASE },
                    )
                    MaskPillButton(
                        label = "Undo",
                        selected = false,
                        enabled = enabled && (localStrokes.isNotEmpty() || hasUndoAction),
                        onClick = {
                            if (localStrokes.isNotEmpty()) {
                                localStrokes = localStrokes.dropLast(1)
                            }
                            if (hasUndoAction) {
                                onUndoDesktopAction?.invoke()
                            }
                        },
                    )
                    MaskPillButton(
                        label = "Done",
                        selected = false,
                        enabled = true,
                        accent = true,
                        onClick = {
                            zoom = 1f
                            panOffset = Offset.Zero
                            onDone()
                        },
                    )
                }
            }
        }

        Text(
            text = "1 finger paints mask · 2 fingers pinch zoom & pan",
            style = MaterialTheme.typography.bodySmall,
            color = GenieTokens.TextMuted,
        )
    }
}

@Composable
private fun MaskPillButton(
    label: String,
    selected: Boolean,
    enabled: Boolean,
    accent: Boolean = false,
    onClick: () -> Unit,
) {
    val bgColor = when {
        selected -> GenieTokens.AccentBlue.copy(alpha = 0.28f)
        accent -> GenieTokens.AccentViolet.copy(alpha = 0.28f)
        else -> Color.Transparent
    }
    val borderColor = when {
        selected -> GenieTokens.BorderFocus
        accent -> GenieTokens.AccentVioletLight.copy(alpha = 0.7f)
        else -> Color.Transparent
    }
    Surface(
        onClick = onClick,
        enabled = enabled,
        shape = CircleShape,
        color = bgColor,
        border = if (borderColor != Color.Transparent) BorderStroke(1.dp, borderColor) else null,
        modifier = Modifier.heightIn(min = 40.dp),
    ) {
        Box(
            modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = label,
                style = MaterialTheme.typography.labelLarge,
                fontWeight = if (selected || accent) FontWeight.SemiBold else FontWeight.Medium,
                color = if (enabled) GenieTokens.TextPrimary else GenieTokens.TextMuted,
            )
        }
    }
}
