package com.genie3d.companion.ui.adaptive

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CameraAlt
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Upload
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.NavigationRailItemDefaults
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuiteDefaults
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuiteScaffold
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuiteType
import androidx.compose.material3.windowsizeclass.ExperimentalMaterial3WindowSizeClassApi
import androidx.compose.material3.windowsizeclass.WindowWidthSizeClass
import androidx.compose.material3.windowsizeclass.calculateWindowSizeClass
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.genie3d.companion.core.model.TransferItem
import com.genie3d.companion.core.network.QueueReconnectPolicy
import com.genie3d.companion.ui.theme.GenieTokens

enum class CompanionDestination(
    val label: String,
    val icon: ImageVector,
) {
    WORKSPACE("Workspace", Icons.Default.Home),
    CAPTURE("Capture", Icons.Default.CameraAlt),
    PROJECTS("Projects", Icons.Default.Folder),
    ACTIVITY("Activity", Icons.Default.Upload),
    SETTINGS("Settings", Icons.Default.Settings),
}

private tailrec fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}

@OptIn(ExperimentalMaterial3WindowSizeClassApi::class)
@Composable
fun AdaptiveCompanionShell(
    selectedDestination: CompanionDestination,
    onSelectDestination: (CompanionDestination) -> Unit,
    uploadQueue: List<TransferItem>,
    snackbarHostState: SnackbarHostState,
    modifier: Modifier = Modifier,
    miniPlayer: @Composable (isCompact: Boolean) -> Unit = {},
    content: @Composable (isCompact: Boolean) -> Unit,
) {
    val context = LocalContext.current
    val activity = remember(context) { context.findActivity() }
    val isCompact = if (activity != null) {
        calculateWindowSizeClass(activity).widthSizeClass == WindowWidthSizeClass.Compact
    } else {
        LocalConfiguration.current.screenWidthDp < 600
    }

    val activeQueueCount = remember(uploadQueue) {
        QueueReconnectPolicy.activeQueueBadgeCount(uploadQueue)
    }

    val suiteColors = NavigationSuiteDefaults.colors(
        navigationBarContainerColor = GenieTokens.BgPanel,
        navigationBarContentColor = GenieTokens.TextPrimary,
        navigationRailContainerColor = GenieTokens.BgPanel,
        navigationRailContentColor = GenieTokens.TextPrimary,
    )

    val itemColors = NavigationSuiteDefaults.itemColors(
        navigationBarItemColors = NavigationBarItemDefaults.colors(
            selectedIconColor = GenieTokens.AccentBlueLight,
            selectedTextColor = GenieTokens.TextPrimary,
            indicatorColor = GenieTokens.AccentBlue.copy(alpha = 0.22f),
            unselectedIconColor = GenieTokens.TextMuted,
            unselectedTextColor = GenieTokens.TextMuted,
        ),
        navigationRailItemColors = NavigationRailItemDefaults.colors(
            selectedIconColor = GenieTokens.AccentBlueLight,
            selectedTextColor = GenieTokens.TextPrimary,
            indicatorColor = GenieTokens.AccentBlue.copy(alpha = 0.22f),
            unselectedIconColor = GenieTokens.TextMuted,
            unselectedTextColor = GenieTokens.TextMuted,
        ),
    )

    NavigationSuiteScaffold(
        navigationSuiteItems = {
            CompanionDestination.entries.forEach { destination ->
                item(
                    selected = selectedDestination == destination,
                    onClick = { onSelectDestination(destination) },
                    icon = {
                        if (destination == CompanionDestination.ACTIVITY && activeQueueCount > 0) {
                            BadgedBox(
                                badge = {
                                    Badge(
                                        containerColor = GenieTokens.AccentBlue,
                                        contentColor = GenieTokens.TextPrimary,
                                    ) {
                                        Text("$activeQueueCount")
                                    }
                                },
                            ) {
                                Icon(
                                    imageVector = destination.icon,
                                    contentDescription = destination.label,
                                )
                            }
                        } else {
                            Icon(
                                imageVector = destination.icon,
                                contentDescription = destination.label,
                            )
                        }
                    },
                    label = {
                        Text(
                            text = destination.label,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    },
                    alwaysShowLabel = true,
                    colors = itemColors,
                )
            }
        },
        layoutType = if (isCompact) {
            NavigationSuiteType.NavigationBar
        } else {
            NavigationSuiteType.NavigationRail
        },
        navigationSuiteColors = suiteColors,
        containerColor = GenieTokens.BgBase,
        contentColor = GenieTokens.TextPrimary,
        modifier = modifier.fillMaxSize(),
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(GenieTokens.BgBase)
                .windowInsetsPadding(WindowInsets.safeDrawing),
        ) {
            Column(modifier = Modifier.fillMaxSize()) {
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxWidth(),
                ) {
                    content(isCompact)
                }

                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(
                            horizontal = if (isCompact) 12.dp else 16.dp,
                            vertical = 6.dp,
                        ),
                    contentAlignment = if (isCompact) Alignment.Center else Alignment.CenterStart,
                ) {
                    miniPlayer(isCompact)
                }
            }

            SnackbarHost(
                hostState = snackbarHostState,
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .padding(horizontal = 16.dp, vertical = 12.dp),
            )
        }
    }
}
