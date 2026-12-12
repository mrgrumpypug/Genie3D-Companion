package com.genie3d.companion.ui.adaptive

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.Menu
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.ShowChart
import androidx.compose.material.icons.filled.Upload
import androidx.compose.material3.DrawerValue
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalDrawerSheet
import androidx.compose.material3.ModalNavigationDrawer
import androidx.compose.material3.NavigationDrawerItem
import androidx.compose.material3.PermanentDrawerSheet
import androidx.compose.material3.PermanentNavigationDrawer
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.rememberDrawerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch

enum class CompanionDestination(val label: String, val icon: ImageVector) {
    WORKSPACE("Workspace", Icons.Default.Home),
    MEDIA("Media Library", Icons.Default.Image),
    PROJECTS("Projects", Icons.Default.Folder),
    ACTIVITY("Activity", Icons.Default.ShowChart),
    SETTINGS("Settings", Icons.Default.Settings),
}

@Composable
fun AdaptiveCompanionShell(
    selectedDestination: CompanionDestination,
    onSelectDestination: (CompanionDestination) -> Unit,
    onUploadToLibrary: () -> Unit,
    snackbarHostState: SnackbarHostState,
    modifier: Modifier = Modifier,
    miniPlayer: @Composable (isCompact: Boolean) -> Unit = {},
    content: @Composable (isCompact: Boolean) -> Unit,
) {
    val isCompact = LocalConfiguration.current.screenWidthDp < 600
    val drawer = rememberDrawerState(DrawerValue.Closed)
    val scope = rememberCoroutineScope()
    val drawerEntries: @Composable () -> Unit = {
        Column(
            modifier = Modifier.verticalScroll(rememberScrollState()).padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Text("Genie3D", style = MaterialTheme.typography.titleLarge, modifier = Modifier.padding(12.dp))
            CompanionDestination.entries.forEach { destination ->
                NavigationDrawerItem(
                    label = { Text(destination.label) },
                    icon = { Icon(destination.icon, contentDescription = null) },
                    selected = selectedDestination == destination,
                    onClick = {
                        onSelectDestination(destination)
                        if (isCompact) scope.launch { drawer.close() }
                    },
                )
                if (destination == CompanionDestination.MEDIA) {
                    NavigationDrawerItem(
                        label = { Text("Upload to Library") },
                        icon = { Icon(Icons.Default.Upload, contentDescription = null) },
                        selected = false,
                        onClick = {
                            scope.launch {
                                if (isCompact) drawer.close()
                                onUploadToLibrary()
                            }
                        },
                    )
                }
            }
        }
    }
    val screen: @Composable () -> Unit = {
        Box(modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
            Column(Modifier.fillMaxSize()) {
                if (isCompact) {
                    Row(
                        Modifier.fillMaxWidth().padding(horizontal = 12.dp),
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        FilledTonalIconButton(onClick = { scope.launch { drawer.open() } }) {
                            Icon(Icons.Default.Menu, contentDescription = "Open sidebar")
                        }
                        Text(selectedDestination.label, style = MaterialTheme.typography.titleMedium)
                    }
                }
                Box(Modifier.weight(1f).fillMaxWidth()) { content(isCompact) }
                if (selectedDestination != CompanionDestination.ACTIVITY) {
                    Box(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp)) { miniPlayer(isCompact) }
                }
            }
            SnackbarHost(snackbarHostState, Modifier.align(Alignment.BottomCenter).padding(12.dp))
        }
    }
    if (isCompact) {
        ModalNavigationDrawer(drawerState = drawer, drawerContent = { ModalDrawerSheet(content = { drawerEntries() }) }, content = screen)
    } else {
        PermanentNavigationDrawer(drawerContent = { PermanentDrawerSheet(Modifier.width(250.dp)) { drawerEntries() } }, content = screen)
    }
}
