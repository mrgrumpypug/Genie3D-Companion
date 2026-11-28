package com.genie3d.companion.ui.theme

import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.animation.core.tween
import androidx.compose.material3.MotionScheme

object GenieMotion {
    val ExpressiveScheme: MotionScheme = MotionScheme.expressive()

    const val DrawerDurationMs: Int = 260
    const val TransitionDurationMs: Int = 220
    const val OmniboxOrbitDurationMs: Int = 18_000
    const val OmniboxBreatheDurationMs: Int = 5_600
    const val OmniboxWakeDurationMs: Int = 2_400

    val DrawerEasing: CubicBezierEasing = CubicBezierEasing(0.2f, 0.8f, 0.2f, 1f)
    val StandardEasing: CubicBezierEasing = CubicBezierEasing(0.4f, 0f, 0.2f, 1f)

    fun <T> defaultSpatialSpec(): FiniteAnimationSpec<T> = ExpressiveScheme.defaultSpatialSpec()

    fun <T> fastSpatialSpec(): FiniteAnimationSpec<T> = ExpressiveScheme.fastSpatialSpec()

    fun <T> slowSpatialSpec(): FiniteAnimationSpec<T> = ExpressiveScheme.slowSpatialSpec()

    fun <T> defaultEffectsSpec(): FiniteAnimationSpec<T> = ExpressiveScheme.defaultEffectsSpec()

    fun <T> fastEffectsSpec(): FiniteAnimationSpec<T> = ExpressiveScheme.fastEffectsSpec()

    fun <T> slowEffectsSpec(): FiniteAnimationSpec<T> = ExpressiveScheme.slowEffectsSpec()

    fun <T> drawerTween(): FiniteAnimationSpec<T> = tween(
        durationMillis = DrawerDurationMs,
        easing = DrawerEasing,
    )

    fun <T> standardTween(): FiniteAnimationSpec<T> = tween(
        durationMillis = TransitionDurationMs,
        easing = StandardEasing,
    )
}
