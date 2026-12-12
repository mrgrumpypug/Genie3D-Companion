package com.genie3d.companion.ui.theme

import android.animation.ValueAnimator
import android.graphics.Matrix
import android.graphics.Shader
import android.graphics.SweepGradient
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.MaterialExpressiveTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ShaderBrush
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun Genie3DTheme(content: @Composable () -> Unit) {
    MaterialExpressiveTheme(
        colorScheme = GenieDarkColorScheme,
        motionScheme = GenieMotion.ExpressiveScheme,
        shapes = GenieShapes,
        typography = GenieTypography,
        content = content,
    )
}

fun Modifier.minTouchTarget(): Modifier = defaultMinSize(
    minWidth = GenieTokens.MinTouchTarget,
    minHeight = GenieTokens.MinTouchTarget,
)

/**
 * Mirrors desktop `OmniboxBorder.tsx` + `omniboxBorder.css`:
 * neutral `rgba(156,163,181,0.34)` outline when idle, and an animated conic sweep
 * (`#60A5FA -> #A78BFA -> #8DDCF5 -> #A78BFA -> #60A5FA`) with soft halo when active.
 */
fun Modifier.omniboxExpressiveBorder(
    isActive: Boolean,
    cornerRadius: Dp = GenieTokens.Radii.Omnibox,
    strokeWidth: Dp = 1.5.dp,
): Modifier = composed {
    val animatorsEnabled = remember { ValueAnimator.areAnimatorsEnabled() }
    val (effectiveAngle, effectiveAlpha) = if (isActive && animatorsEnabled) {
        val transition = rememberInfiniteTransition(label = "omniboxExpressiveBorder")
        val orbitAngle by transition.animateFloat(
            initialValue = 0f,
            targetValue = 360f,
            animationSpec = infiniteRepeatable(
                animation = tween(
                    durationMillis = GenieMotion.OmniboxOrbitDurationMs,
                    easing = LinearEasing,
                ),
                repeatMode = RepeatMode.Restart,
            ),
            label = "omniboxOrbitAngle",
        )
        val breatheAlpha by transition.animateFloat(
            initialValue = 0.50f,
            targetValue = 0.88f,
            animationSpec = infiniteRepeatable(
                animation = tween(
                    durationMillis = GenieMotion.OmniboxBreatheDurationMs / 2,
                    easing = FastOutSlowInEasing,
                ),
                repeatMode = RepeatMode.Reverse,
            ),
            label = "omniboxBreatheAlpha",
        )
        orbitAngle to breatheAlpha
    } else if (isActive) {
        35f to 0.80f
    } else {
        0f to 0f
    }

    val colorInts = remember { GenieTokens.OmniboxAmbientStops.map { it.toArgb() }.toIntArray() }

    drawWithCache {
        val strokePx = strokeWidth.toPx()
        val inset = strokePx / 2f
        val rectTopLeft = Offset(inset, inset)
        val rectSize = Size(
            width = (size.width - strokePx).coerceAtLeast(0f),
            height = (size.height - strokePx).coerceAtLeast(0f),
        )
        val radiusPx = (cornerRadius.toPx() - inset).coerceAtLeast(0f)
        val corner = CornerRadius(radiusPx, radiusPx)
        val strokeStyle = Stroke(width = strokePx)
        val haloStrokeStyle = Stroke(width = strokePx * 3f)

        val sweepBrush = object : ShaderBrush() {
            override fun createShader(size: Size): Shader {
                val cx = size.width / 2f
                val cy = size.height / 2f
                val shader = SweepGradient(cx, cy, colorInts, null)
                val matrix = Matrix().apply { setRotate(effectiveAngle, cx, cy) }
                shader.setLocalMatrix(matrix)
                return shader
            }
        }

        onDrawWithContent {
            drawContent()
            if (!isActive) {
                drawRoundRect(
                    color = GenieTokens.OmniboxNeutral,
                    topLeft = rectTopLeft,
                    size = rectSize,
                    cornerRadius = corner,
                    style = strokeStyle,
                )
            } else {
                drawRoundRect(
                    brush = sweepBrush,
                    topLeft = rectTopLeft,
                    size = rectSize,
                    cornerRadius = corner,
                    alpha = effectiveAlpha * 0.22f,
                    style = haloStrokeStyle,
                )
                drawRoundRect(
                    brush = sweepBrush,
                    topLeft = rectTopLeft,
                    size = rectSize,
                    cornerRadius = corner,
                    alpha = effectiveAlpha,
                    style = strokeStyle,
                )
            }
        }
    }
}

@Composable
fun OmniboxBorderContainer(
    isActive: Boolean,
    modifier: Modifier = Modifier,
    cornerRadius: Dp = GenieTokens.Radii.Omnibox,
    containerColor: Color = GenieTokens.BgPanel,
    content: @Composable BoxScope.() -> Unit,
) {
    val shape = RoundedCornerShape(cornerRadius)
    Box(
        modifier = modifier
            .shadow(
                elevation = if (isActive) 14.dp else 8.dp,
                shape = shape,
                ambientColor = if (isActive) GenieTokens.AccentVioletLight else Color.Black,
                spotColor = if (isActive) GenieTokens.AccentBlueLight else Color.Black,
            )
            .clip(shape)
            .background(containerColor, shape)
            .omniboxExpressiveBorder(isActive = isActive, cornerRadius = cornerRadius),
        content = content,
    )
}

@Composable
fun ObsidianGlassCard(
    modifier: Modifier = Modifier,
    cornerRadius: Dp = GenieTokens.Radii.Lg,
    borderColor: Color = GenieTokens.BorderSubtle,
    containerColor: Color = GenieTokens.BgGlass,
    contentPadding: PaddingValues = PaddingValues(GenieTokens.Spacing.Md),
    content: @Composable ColumnScope.() -> Unit,
) {
    val shape = RoundedCornerShape(cornerRadius)
    Surface(
        modifier = modifier,
        shape = shape,
        color = containerColor,
        contentColor = GenieTokens.TextPrimary,
        border = BorderStroke(1.dp, borderColor),
    ) {
        CompositionLocalProvider(LocalContentColor provides GenieTokens.TextPrimary) {
            Column(
                modifier = Modifier.padding(contentPadding),
                content = content,
            )
        }
    }
}

@Composable
fun PopupGlassSurface(
    modifier: Modifier = Modifier,
    cornerRadius: Dp = GenieTokens.Radii.Popup,
    contentPadding: PaddingValues = PaddingValues(GenieTokens.Spacing.Md),
    content: @Composable ColumnScope.() -> Unit,
) {
    val shape = RoundedCornerShape(cornerRadius)
    Box(
        modifier = modifier
            .shadow(
                elevation = 16.dp,
                shape = shape,
                ambientColor = Color.Black,
                spotColor = Color.Black,
            )
            .clip(shape)
            .background(brush = GenieTokens.PopupGlassBrush, shape = shape)
            .border(1.dp, GenieTokens.PopupBorder, shape)
            .drawWithCache {
                val inset = 0.5.dp.toPx()
                val highlightWidth = (size.width - inset * 2f).coerceAtLeast(0f)
                val highlightBrush = Brush.horizontalGradient(
                    colors = listOf(
                        Color.Transparent,
                        GenieTokens.PopupHighlight,
                        Color.Transparent,
                    ),
                )
                onDrawWithContent {
                    drawContent()
                    drawLine(
                        brush = highlightBrush,
                        start = Offset(inset, inset),
                        end = Offset(inset + highlightWidth, inset),
                        strokeWidth = 1.dp.toPx(),
                    )
                }
            },
    ) {
        CompositionLocalProvider(LocalContentColor provides GenieTokens.TextPrimary) {
            Column(
                modifier = Modifier.padding(contentPadding),
                content = content,
            )
        }
    }
}

@Composable
fun StudioViewportBackdrop(
    modifier: Modifier = Modifier,
    content: @Composable BoxScope.() -> Unit,
) {
    Box(
        modifier = modifier.background(
            brush = Brush.radialGradient(
                colors = listOf(
                    GenieTokens.ViewportBgCenter,
                    GenieTokens.ViewportBgEdge,
                ),
            ),
        ),
        content = content,
    )
}
