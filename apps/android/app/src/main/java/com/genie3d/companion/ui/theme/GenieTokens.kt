package com.genie3d.companion.ui.theme

import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/**
 * Unified Genie3D design tokens synced with `packages/design-tokens/tokens.json`
 * and desktop `globals.css`, `WorkspaceShell.css`, `OmniboxBorder.tsx`, and `Viewport3D.tsx`.
 */
object GenieTokens {
    // Background surfaces
    val BgBase: Color = Color(0xFF07070E)
    val BgPanel: Color = Color(0xFF0E0E1A)
    val BgHub: Color = Color(0xFF13151E)
    val BgElevated: Color = Color(0xFF1A2231)
    val BgGlass: Color = Color(0xB80E0E1A)
    val BgSmokedGlass: Color = Color(0xC7060914)
    val BgHover: Color = Color(0x143B82F6)
    val ThumbnailBackdrop: Color = Color(0xFF929292)

    // Popup glass surface
    val PopupBackdrop: Color = Color(0x3303050C)
    val PopupGlassTop: Color = Color(0xC71A2231)
    val PopupGlassBottom: Color = Color(0xB80A0F1A)
    val PopupBorder: Color = Color(0x33D2E1FF)
    val PopupHighlight: Color = Color(0x14FFFFFF)

    // Borders
    val BorderSubtle: Color = Color(0x2E3B82F6)
    val BorderFocus: Color = Color(0xFF3B82F6)
    val BorderBright: Color = Color(0x733B82F6)
    val BorderHoverPreview: Color = Color(0x17FFFFFF)
    val OmniboxNeutral: Color = Color(0x579CA3B5)

    // Text hierarchy
    val TextPrimary: Color = Color(0xFFF8FAFC)
    val TextSecondary: Color = Color(0xFFE2E8F0)
    val TextMuted: Color = Color(0xFF64748B)
    val TextInverse: Color = Color(0xFF07070E)
    val TextDim: Color = Color(0xFF334155)
    val TextTitlebar: Color = Color(0xFFA8B8CC)

    // Brand accents
    val AccentBlue: Color = Color(0xFF3B82F6)
    val AccentBlueHover: Color = Color(0xFF2563EB)
    val AccentBlueLight: Color = Color(0xFF60A5FA)
    val AccentBlueSoft: Color = Color(0xFF93C5FD)
    val AccentViolet: Color = Color(0xFF7C3AED)
    val AccentVioletLight: Color = Color(0xFFA78BFA)

    // Expressive omnibox border stops
    val OmniboxCyan: Color = Color(0xFF8DDCF5)
    val OmniboxSweepHighlight: Color = Color(0xFFE5F4FF)
    val OmniboxSweepViolet: Color = Color(0xFFC4B5FD)
    val MiniPlayerProgress: Color = Color(0xFF6C88CE)

    // Semantic status
    val StatusOnline: Color = Color(0xFF10B981)
    val StatusOffline: Color = Color(0xFF64748B)
    val StatusConnecting: Color = Color(0xFFF59E0B)
    val StatusError: Color = Color(0xFFEF4444)

    // 3D studio viewport
    val ViewportBgCenter: Color = Color(0xFF0A0A18)
    val ViewportBgEdge: Color = Color(0xFF050508)
    val ViewportGridCell: Color = Color(0xFF1E293B)
    val ViewportGridSection: Color = Color(0xFF3B82F6)

    object Radii {
        val Sm: Dp = 8.dp
        val Row: Dp = 11.dp
        val Drawer: Dp = 12.dp
        val Md: Dp = 14.dp
        val Popup: Dp = 16.dp
        val Lg: Dp = 20.dp
        val Omnibox: Dp = 22.dp
        val Modal: Dp = 24.dp
        val Pill: Dp = 9999.dp
        val Full: Dp = 9999.dp
    }

    object Spacing {
        val Xs: Dp = 4.dp
        val Sm: Dp = 8.dp
        val Md: Dp = 16.dp
        val Lg: Dp = 24.dp
        val Xl: Dp = 32.dp
    }

    object Blur {
        val Glass: Dp = 20.dp
        val Popup: Dp = 24.dp
        val Halo: Dp = 5.dp
    }

    val MinTouchTarget: Dp = 48.dp
    val DrawerWidth: Dp = 288.dp
    val OmniboxMaxWidth: Dp = 640.dp

    val OmniboxAmbientStops: List<Color> = listOf(
        AccentBlueLight,
        AccentVioletLight,
        OmniboxCyan,
        AccentVioletLight,
        AccentBlueLight,
    )

    val OmniboxSweepStops: List<Color> = listOf(
        Color.Transparent,
        AccentBlueLight.copy(alpha = 0.45f),
        OmniboxSweepViolet,
        OmniboxSweepHighlight,
        Color.Transparent,
    )

    val PopupGlassBrush: Brush = Brush.linearGradient(
        colors = listOf(PopupGlassTop, PopupGlassBottom),
    )

    val AccentGradientBrush: Brush = Brush.linearGradient(
        colors = listOf(AccentBlueLight, AccentVioletLight),
    )
}
