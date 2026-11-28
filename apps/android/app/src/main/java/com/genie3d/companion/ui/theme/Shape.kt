package com.genie3d.companion.ui.theme

import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Shapes

object GenieShapeTokens {
    val Sm: RoundedCornerShape = RoundedCornerShape(GenieTokens.Radii.Sm)
    val Row: RoundedCornerShape = RoundedCornerShape(GenieTokens.Radii.Row)
    val Drawer: RoundedCornerShape = RoundedCornerShape(GenieTokens.Radii.Drawer)
    val Md: RoundedCornerShape = RoundedCornerShape(GenieTokens.Radii.Md)
    val Popup: RoundedCornerShape = RoundedCornerShape(GenieTokens.Radii.Popup)
    val Lg: RoundedCornerShape = RoundedCornerShape(GenieTokens.Radii.Lg)
    val Omnibox: RoundedCornerShape = RoundedCornerShape(GenieTokens.Radii.Omnibox)
    val Modal: RoundedCornerShape = RoundedCornerShape(GenieTokens.Radii.Modal)
    val Pill = CircleShape
}

val GenieShapes: Shapes = Shapes(
    extraSmall = GenieShapeTokens.Sm,
    small = GenieShapeTokens.Row,
    medium = GenieShapeTokens.Popup,
    large = GenieShapeTokens.Omnibox,
    extraLarge = GenieShapeTokens.Modal,
)
