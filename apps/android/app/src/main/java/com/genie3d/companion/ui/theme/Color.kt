package com.genie3d.companion.ui.theme

import androidx.compose.material3.ColorScheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.ui.graphics.Color

// Backwards-compatible color aliases referenced by pre-M5 UI modules
val BgPrimary: Color = GenieTokens.BgBase
val BgSecondary: Color = GenieTokens.BgPanel
val BgSurface: Color = GenieTokens.BgElevated
val AccentBlue: Color = GenieTokens.AccentBlue
val AccentViolet: Color = GenieTokens.AccentViolet
val StatusGreen: Color = GenieTokens.StatusOnline
val StatusYellow: Color = GenieTokens.StatusConnecting
val StatusRed: Color = GenieTokens.StatusError

val GenieDarkColorScheme: ColorScheme = darkColorScheme(
    primary = GenieTokens.AccentBlue,
    onPrimary = GenieTokens.TextPrimary,
    primaryContainer = Color(0xFF1D3B6E),
    onPrimaryContainer = GenieTokens.AccentBlueSoft,
    secondary = GenieTokens.AccentVioletLight,
    onSecondary = GenieTokens.TextInverse,
    secondaryContainer = Color(0xFF2E1E59),
    onSecondaryContainer = GenieTokens.OmniboxSweepViolet,
    tertiary = GenieTokens.OmniboxCyan,
    onTertiary = GenieTokens.TextInverse,
    tertiaryContainer = GenieTokens.BgElevated,
    onTertiaryContainer = GenieTokens.OmniboxSweepHighlight,
    background = GenieTokens.BgBase,
    onBackground = GenieTokens.TextPrimary,
    surface = GenieTokens.BgPanel,
    onSurface = GenieTokens.TextPrimary,
    surfaceVariant = GenieTokens.BgElevated,
    onSurfaceVariant = GenieTokens.TextSecondary,
    surfaceContainerLowest = GenieTokens.ViewportBgEdge,
    surfaceContainerLow = GenieTokens.BgPanel,
    surfaceContainer = GenieTokens.BgHub,
    surfaceContainerHigh = GenieTokens.BgElevated,
    surfaceContainerHighest = Color(0xFF232C3F),
    outline = GenieTokens.BorderBright,
    outlineVariant = GenieTokens.BorderSubtle,
    error = GenieTokens.StatusError,
    onError = GenieTokens.TextPrimary,
    errorContainer = Color(0xFF450A0A),
    onErrorContainer = Color(0xFFFECACA),
    scrim = GenieTokens.PopupBackdrop,
)
