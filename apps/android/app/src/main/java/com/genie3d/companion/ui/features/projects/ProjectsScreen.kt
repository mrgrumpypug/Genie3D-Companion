package com.genie3d.companion.ui.features.projects

import android.graphics.BitmapFactory
import android.util.Base64
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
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
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.AddCircleOutline
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.FolderOpen
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.ViewInAr
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.adaptive.ExperimentalMaterial3AdaptiveApi
import androidx.compose.material3.adaptive.layout.AnimatedPane
import androidx.compose.material3.adaptive.layout.ListDetailPaneScaffold
import androidx.compose.material3.adaptive.layout.ListDetailPaneScaffoldRole
import androidx.compose.material3.adaptive.navigation.rememberListDetailPaneScaffoldNavigator
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.genie3d.companion.core.model.ProjectSummary
import com.genie3d.companion.core.model.WorkspaceDocument
import com.genie3d.companion.core.model.WorkspaceMediaItem
import com.genie3d.companion.core.model.WorkspaceMediaKind
import com.genie3d.companion.ui.theme.GenieTokens
import com.genie3d.companion.ui.theme.ObsidianGlassCard
import com.genie3d.companion.ui.theme.minTouchTarget
import kotlinx.coroutines.launch

private val MEDIA_FILTERS = listOf(
    "all" to "All",
    "image" to "Images",
    "mesh" to "3D Meshes",
    "concept" to "Concepts",
)

private val NEW_PROJECT_MODES = listOf(
    "auto" to "Auto",
    "single" to "Single Image",
    "multi" to "Multi-View",
    "fusion" to "Fusion",
)

@OptIn(ExperimentalMaterial3AdaptiveApi::class, ExperimentalMaterial3Api::class)
@Composable
fun ProjectsScreen(
    workspace: WorkspaceDocument?,
    projects: List<ProjectSummary>,
    mediaItems: List<WorkspaceMediaItem>,
    isCompact: Boolean,
    onRefreshProjects: () -> Unit,
    onOpenProject: (String) -> Unit,
    onCreateProject: (name: String?, mode: String?) -> Unit,
    onFetchMedia: (kind: String, query: String?) -> Unit,
    onStageMedia: (WorkspaceMediaItem) -> Unit,
    modifier: Modifier = Modifier,
    mediaOnly: Boolean = false,
) {
    var selectedMediaKind by rememberSaveable { mutableStateOf("all") }
    var mediaSearchQuery by rememberSaveable { mutableStateOf("") }
    var showNewProjectDialog by rememberSaveable { mutableStateOf(false) }
    var compactSelectedProjectId by rememberSaveable { mutableStateOf<String?>(null) }

    val scope = rememberCoroutineScope()
    val navigator = rememberListDetailPaneScaffoldNavigator<String>()

    val filteredMedia = remember(mediaItems, selectedMediaKind, mediaSearchQuery) {
        val q = mediaSearchQuery.trim()
        mediaItems.filter { item ->
            val kindOk = selectedMediaKind == "all" || item.kind.equals(selectedMediaKind, ignoreCase = true)
            val queryOk = q.isEmpty() || item.name.contains(q, ignoreCase = true)
            kindOk && queryOk
        }
    }

    val listContent: @Composable (onSelectProject: (ProjectSummary) -> Unit, onSelectMedia: (WorkspaceMediaItem) -> Unit) -> Unit =
        { onSelectProject, onSelectMedia ->
            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(horizontal = 16.dp, vertical = 14.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                item(key = "header") {
                    ProjectsHeaderBar(
                        onRefresh = {
                            onRefreshProjects()
                            onFetchMedia(selectedMediaKind, mediaSearchQuery.trim().ifEmpty { null })
                        },
                        onNewProject = { showNewProjectDialog = true },
                    )
                }

                workspace?.let { activeDoc ->
                    item(key = "active_workspace") {
                        ActiveWorkspaceCard(
                            workspace = activeDoc,
                            onOpenWorkspace = {
                                val activeProj = projects.firstOrNull { it.isActive == true }
                                if (activeProj != null) {
                                    onOpenProject(activeProj.id)
                                }
                            },
                        )
                    }
                }

                if (!mediaOnly) {
                    item(key = "projects_section_title") {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(
                                text = "Desktop Projects (${projects.size})",
                                style = MaterialTheme.typography.titleMedium,
                                fontWeight = FontWeight.SemiBold,
                                color = GenieTokens.TextPrimary,
                            )
                        }
                    }

                    if (projects.isEmpty()) {
                        item(key = "projects_empty") {
                            ObsidianGlassCard(modifier = Modifier.fillMaxWidth()) {
                                Text(
                                    text = "No synced desktop projects yet. Connect to your desktop or create a new project.",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = GenieTokens.TextMuted,
                                )
                            }
                        }
                    } else {
                        items(projects, key = { "proj_${it.id}" }) { project ->
                            ProjectSummaryRow(
                                project = project,
                                onClick = { onSelectProject(project) },
                                onOpen = { onOpenProject(project.id) },
                            )
                        }
                    }

                }
                item(key = "media_section_header") {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Spacer(modifier = Modifier.height(4.dp))
                        Text(
                            text = "Desktop Media Library",
                            style = MaterialTheme.typography.titleMedium,
                            fontWeight = FontWeight.SemiBold,
                            color = GenieTokens.TextPrimary,
                        )

                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            MEDIA_FILTERS.forEach { (kind, label) ->
                                FilterChip(
                                    selected = selectedMediaKind == kind,
                                    onClick = {
                                        selectedMediaKind = kind
                                        onFetchMedia(kind, mediaSearchQuery.trim().ifEmpty { null })
                                    },
                                    label = { Text(label, maxLines = 1) },
                                    colors = FilterChipDefaults.filterChipColors(
                                        selectedContainerColor = GenieTokens.AccentBlue.copy(alpha = 0.25f),
                                        selectedLabelColor = GenieTokens.TextPrimary,
                                    ),
                                    modifier = Modifier.heightIn(min = GenieTokens.MinTouchTarget),
                                )
                            }
                        }

                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            OutlinedTextField(
                                value = mediaSearchQuery,
                                onValueChange = { mediaSearchQuery = it },
                                placeholder = { Text("Search desktop media…") },
                                leadingIcon = { Icon(Icons.Default.Search, contentDescription = null) },
                                singleLine = true,
                                modifier = Modifier.weight(1f),
                            )
                            OutlinedButton(
                                onClick = {
                                    onFetchMedia(
                                        selectedMediaKind,
                                        mediaSearchQuery.trim().ifEmpty { null },
                                    )
                                },
                                modifier = Modifier.heightIn(min = GenieTokens.MinTouchTarget),
                            ) {
                                Text("Find")
                            }
                        }
                    }
                }

                if (filteredMedia.isEmpty()) {
                    item(key = "media_empty") {
                        ObsidianGlassCard(modifier = Modifier.fillMaxWidth()) {
                            Text(
                                text = "No matching desktop media items.",
                                style = MaterialTheme.typography.bodySmall,
                                color = GenieTokens.TextMuted,
                            )
                        }
                    }
                } else {
                    items(filteredMedia, key = { "media_${it.id}" }) { item ->
                        MediaItemRow(
                            item = item,
                            onSelect = { onSelectMedia(item) },
                            onStage = { onStageMedia(item) },
                        )
                    }
                }

                item(key = "bottom_spacer") {
                    Spacer(modifier = Modifier.height(32.dp))
                }
            }
        }

    if (isCompact) {
        Box(modifier = modifier.fillMaxSize()) {
            listContent(
                { project -> compactSelectedProjectId = project.id },
                { item -> onStageMedia(item) },
            )
        }

        compactSelectedProjectId?.let { projId ->
            val project = projects.firstOrNull { it.id == projId }
            if (project != null) {
                val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
                ModalBottomSheet(
                    onDismissRequest = { compactSelectedProjectId = null },
                    sheetState = sheetState,
                    containerColor = GenieTokens.BgPanel,
                    contentColor = GenieTokens.TextPrimary,
                ) {
                    ProjectDetailPanel(
                        project = project,
                        workspace = workspace,
                        onOpenProject = {
                            compactSelectedProjectId = null
                            onOpenProject(project.id)
                        },
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 20.dp, vertical = 8.dp),
                    )
                    Spacer(modifier = Modifier.height(20.dp))
                }
            }
        }
    } else {
        ListDetailPaneScaffold(
            directive = navigator.scaffoldDirective,
            scaffoldState = navigator.scaffoldState,
            modifier = modifier.fillMaxSize(),
            listPane = {
                AnimatedPane {
                    listContent(
                        { project ->
                            scope.launch {
                                navigator.navigateTo(ListDetailPaneScaffoldRole.Detail, "project:${project.id}")
                            }
                        },
                        { item ->
                            scope.launch {
                                navigator.navigateTo(ListDetailPaneScaffoldRole.Detail, "media:${item.id}")
                            }
                        },
                    )
                }
            },
            detailPane = {
                AnimatedPane {
                    val selectedKey = navigator.currentDestination?.contentKey
                    val selectedProject = if (selectedKey?.startsWith("project:") == true) {
                        val id = selectedKey.removePrefix("project:")
                        projects.firstOrNull { it.id == id }
                    } else null
                    val selectedMedia = if (selectedKey?.startsWith("media:") == true) {
                        val id = selectedKey.removePrefix("media:")
                        mediaItems.firstOrNull { it.id == id }
                    } else null

                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .padding(16.dp),
                    ) {
                        when {
                            selectedProject != null -> {
                                ProjectDetailPanel(
                                    project = selectedProject,
                                    workspace = workspace,
                                    onOpenProject = { onOpenProject(selectedProject.id) },
                                    modifier = Modifier.fillMaxWidth(),
                                )
                            }
                            selectedMedia != null -> {
                                MediaDetailPanel(
                                    item = selectedMedia,
                                    onStageMedia = { onStageMedia(selectedMedia) },
                                    modifier = Modifier.fillMaxWidth(),
                                )
                            }
                            else -> {
                                val fallbackProject = projects.firstOrNull { it.isActive == true } ?: projects.firstOrNull()
                                if (fallbackProject != null) {
                                    ProjectDetailPanel(
                                        project = fallbackProject,
                                        workspace = workspace,
                                        onOpenProject = { onOpenProject(fallbackProject.id) },
                                        modifier = Modifier.fillMaxWidth(),
                                    )
                                } else {
                                    ObsidianGlassCard(modifier = Modifier.fillMaxWidth()) {
                                        Text(
                                            text = "Select a project or media item to inspect details.",
                                            style = MaterialTheme.typography.bodyMedium,
                                            color = GenieTokens.TextSecondary,
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            },
        )
    }

    if (showNewProjectDialog) {
        NewProjectDialog(
            onDismiss = { showNewProjectDialog = false },
            onCreate = { name, mode ->
                showNewProjectDialog = false
                onCreateProject(name, mode)
            },
        )
    }
}

@Composable
private fun ProjectsHeaderBar(
    onRefresh: () -> Unit,
    onNewProject: () -> Unit,
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = "Projects",
            style = MaterialTheme.typography.headlineMedium,
            fontWeight = FontWeight.Bold,
            color = GenieTokens.TextPrimary,
            modifier = Modifier.weight(1f),
        )
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            IconButton(
                onClick = onRefresh,
                modifier = Modifier.minTouchTarget(),
            ) {
                Icon(
                    imageVector = Icons.Default.Refresh,
                    contentDescription = "Refresh projects and media",
                    tint = GenieTokens.TextSecondary,
                )
            }
            Button(
                onClick = onNewProject,
                colors = ButtonDefaults.buttonColors(
                    containerColor = GenieTokens.AccentBlue,
                    contentColor = GenieTokens.TextPrimary,
                ),
                contentPadding = PaddingValues(horizontal = 14.dp, vertical = 10.dp),
                modifier = Modifier.heightIn(min = GenieTokens.MinTouchTarget),
            ) {
                Icon(Icons.Default.Add, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(modifier = Modifier.width(6.dp))
                Text("New Project", maxLines = 1)
            }
        }
    }
}

@Composable
private fun ActiveWorkspaceCard(
    workspace: WorkspaceDocument,
    onOpenWorkspace: () -> Unit,
) {
    ObsidianGlassCard(
        modifier = Modifier.fillMaxWidth(),
        borderColor = GenieTokens.BorderFocus,
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = "Active on Desktop",
                    style = MaterialTheme.typography.labelMedium,
                    color = GenieTokens.AccentBlueLight,
                    fontWeight = FontWeight.SemiBold,
                )
                Surface(
                    shape = RoundedCornerShape(GenieTokens.Radii.Pill),
                    color = GenieTokens.AccentBlue.copy(alpha = 0.2f),
                ) {
                    Text(
                        text = "${workspace.mode} · ${workspace.stage}",
                        style = MaterialTheme.typography.labelSmall,
                        color = GenieTokens.TextPrimary,
                        modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
                    )
                }
            }
            Text(
                text = workspace.project.ifBlank { "Untitled Project" },
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (workspace.inputs.isNotEmpty()) {
                Text(
                    text = "${workspace.inputs.count { it.selected }} selected of ${workspace.inputs.size} staged inputs",
                    style = MaterialTheme.typography.bodySmall,
                    color = GenieTokens.TextMuted,
                )
            }
        }
    }
}

@Composable
private fun ProjectSummaryRow(
    project: ProjectSummary,
    onClick: () -> Unit,
    onOpen: () -> Unit,
) {
    val isActive = project.isActive == true
    ObsidianGlassCard(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick),
        borderColor = if (isActive) GenieTokens.AccentBlueLight else GenieTokens.BorderSubtle,
        contentPadding = PaddingValues(14.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(44.dp)
                    .clip(RoundedCornerShape(GenieTokens.Radii.Row))
                    .background(GenieTokens.BgElevated),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = if (isActive) Icons.Default.FolderOpen else Icons.Default.Folder,
                    contentDescription = null,
                    tint = if (isActive) GenieTokens.AccentBlueLight else GenieTokens.TextSecondary,
                )
            }

            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Text(
                        text = project.name.ifBlank { project.id },
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    if (isActive) {
                        Icon(
                            imageVector = Icons.Default.CheckCircle,
                            contentDescription = "Active",
                            tint = GenieTokens.StatusOnline,
                            modifier = Modifier.size(16.dp),
                        )
                    }
                }
                val metaParts = buildList {
                    add("${project.photoCount} photos")
                    project.mode?.takeIf { it.isNotBlank() }?.let { add(it) }
                    project.stage?.takeIf { it.isNotBlank() }?.let { add(it) }
                    if (project.hasPreview3d == true) add("3D ready")
                }
                Text(
                    text = metaParts.joinToString(" · "),
                    style = MaterialTheme.typography.bodySmall,
                    color = GenieTokens.TextMuted,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            OutlinedButton(
                onClick = onOpen,
                contentPadding = PaddingValues(horizontal = 12.dp, vertical = 8.dp),
                modifier = Modifier.heightIn(min = GenieTokens.MinTouchTarget),
            ) {
                Text("Open", maxLines = 1)
            }
        }
    }
}

@Composable
private fun MediaItemRow(
    item: WorkspaceMediaItem,
    onSelect: () -> Unit,
    onStage: () -> Unit,
) {
    val thumbBitmap = remember(item.previewData) { decodeBase64Thumbnail(item.previewData) }
    val kindIcon = when (item.mediaKind) {
        WorkspaceMediaKind.MESH -> Icons.Default.ViewInAr
        WorkspaceMediaKind.CONCEPT -> Icons.Default.AutoAwesome
        else -> Icons.Default.Image
    }

    ObsidianGlassCard(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onSelect),
        contentPadding = PaddingValues(12.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(48.dp)
                    .clip(RoundedCornerShape(GenieTokens.Radii.Sm))
                    .background(GenieTokens.BgElevated)
                    .border(1.dp, GenieTokens.BorderSubtle, RoundedCornerShape(GenieTokens.Radii.Sm)),
                contentAlignment = Alignment.Center,
            ) {
                if (thumbBitmap != null) {
                    Image(
                        bitmap = thumbBitmap,
                        contentDescription = item.name,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize(),
                    )
                } else {
                    Icon(
                        imageVector = kindIcon,
                        contentDescription = null,
                        tint = GenieTokens.AccentVioletLight,
                    )
                }
            }

            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    text = item.name,
                    style = MaterialTheme.typography.labelLarge,
                    color = GenieTokens.TextPrimary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                val sizeLabel = item.size?.let { formatBytesCompact(it) }
                Text(
                    text = listOfNotNull(item.kind.uppercase(), sizeLabel).joinToString(" · "),
                    style = MaterialTheme.typography.bodySmall,
                    color = GenieTokens.TextMuted,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            OutlinedButton(
                onClick = onStage,
                contentPadding = PaddingValues(horizontal = 10.dp, vertical = 8.dp),
                modifier = Modifier.heightIn(min = GenieTokens.MinTouchTarget),
            ) {
                Icon(Icons.Default.AddCircleOutline, contentDescription = null, modifier = Modifier.size(16.dp))
                Spacer(modifier = Modifier.width(4.dp))
                Text(if (item.selected == true) "Staged" else "Stage", maxLines = 1)
            }
        }
    }
}

@Composable
private fun ProjectDetailPanel(
    project: ProjectSummary,
    workspace: WorkspaceDocument?,
    onOpenProject: () -> Unit,
    modifier: Modifier = Modifier,
) {
    ObsidianGlassCard(modifier = modifier) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(
                text = project.name.ifBlank { project.id },
                style = MaterialTheme.typography.titleLarge,
                fontWeight = FontWeight.Bold,
            )
            Text(
                text = "Updated: ${project.updatedAt}",
                style = MaterialTheme.typography.bodySmall,
                color = GenieTokens.TextMuted,
            )
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                DetailStatChip("${project.photoCount} photos")
                project.mode?.let { DetailStatChip(it) }
                project.stage?.let { DetailStatChip(it) }
                if (project.hasPreview3d == true) DetailStatChip("3D Preview")
            }
            if (project.isActive == true && workspace != null) {
                Text(
                    text = "Currently active in desktop workspace (${workspace.inputs.size} inputs).",
                    style = MaterialTheme.typography.bodySmall,
                    color = GenieTokens.StatusOnline,
                )
            }
            Button(
                onClick = onOpenProject,
                colors = ButtonDefaults.buttonColors(containerColor = GenieTokens.AccentBlue),
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = GenieTokens.MinTouchTarget),
            ) {
                Icon(Icons.Default.FolderOpen, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(modifier = Modifier.width(8.dp))
                Text("Open Project in Workspace")
            }
        }
    }
}

@Composable
private fun MediaDetailPanel(
    item: WorkspaceMediaItem,
    onStageMedia: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val thumbBitmap = remember(item.previewData) { decodeBase64Thumbnail(item.previewData) }
    ObsidianGlassCard(modifier = modifier) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(
                text = item.name,
                style = MaterialTheme.typography.titleLarge,
                fontWeight = FontWeight.SemiBold,
            )
            if (thumbBitmap != null) {
                Image(
                    bitmap = thumbBitmap,
                    contentDescription = item.name,
                    contentScale = ContentScale.Fit,
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(180.dp)
                        .clip(RoundedCornerShape(GenieTokens.Radii.Md))
                        .background(GenieTokens.BgBase),
                )
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                DetailStatChip(item.kind.uppercase())
                item.size?.let { DetailStatChip(formatBytesCompact(it)) }
            }
            Text(
                text = "Created: ${item.createdAt}",
                style = MaterialTheme.typography.bodySmall,
                color = GenieTokens.TextMuted,
            )
            Button(
                onClick = onStageMedia,
                colors = ButtonDefaults.buttonColors(containerColor = GenieTokens.AccentBlue),
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = GenieTokens.MinTouchTarget),
            ) {
                Icon(Icons.Default.AddCircleOutline, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(modifier = Modifier.width(8.dp))
                Text("Stage to Active Workspace")
            }
        }
    }
}

@Composable
private fun DetailStatChip(text: String) {
    Surface(
        shape = RoundedCornerShape(GenieTokens.Radii.Pill),
        color = GenieTokens.BgElevated,
        border = BorderStroke(1.dp, GenieTokens.BorderSubtle),
    ) {
        Text(
            text = text,
            style = MaterialTheme.typography.labelSmall,
            color = GenieTokens.TextSecondary,
            modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp),
        )
    }
}

@Composable
private fun NewProjectDialog(
    onDismiss: () -> Unit,
    onCreate: (name: String?, mode: String?) -> Unit,
) {
    var name by rememberSaveable { mutableStateOf("") }
    var selectedMode by rememberSaveable { mutableStateOf("auto") }

    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = GenieTokens.BgPanel,
        titleContentColor = GenieTokens.TextPrimary,
        textContentColor = GenieTokens.TextSecondary,
        title = { Text("Create New Project") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedTextField(
                    value = name,
                    onValueChange = { name = it.take(128) },
                    label = { Text("Project Name (optional)") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                Text(
                    text = "Workflow Mode",
                    style = MaterialTheme.typography.labelLarge,
                    color = GenieTokens.TextPrimary,
                )
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    NEW_PROJECT_MODES.forEach { (modeId, label) ->
                        FilterChip(
                            selected = selectedMode == modeId,
                            onClick = { selectedMode = modeId },
                            label = { Text(label) },
                            modifier = Modifier.heightIn(min = GenieTokens.MinTouchTarget),
                        )
                    }
                }
            }
        },
        confirmButton = {
            Button(
                onClick = { onCreate(name.trim().ifEmpty { null }, selectedMode) },
                colors = ButtonDefaults.buttonColors(containerColor = GenieTokens.AccentBlue),
                modifier = Modifier.heightIn(min = GenieTokens.MinTouchTarget),
            ) {
                Text("Create")
            }
        },
        dismissButton = {
            TextButton(
                onClick = onDismiss,
                modifier = Modifier.heightIn(min = GenieTokens.MinTouchTarget),
            ) {
                Text("Cancel")
            }
        },
    )
}

private fun decodeBase64Thumbnail(dataUriOrB64: String?): androidx.compose.ui.graphics.ImageBitmap? {
    if (dataUriOrB64.isNullOrBlank()) return null
    return runCatching {
        val b64Part = dataUriOrB64.substringAfter("base64,", dataUriOrB64)
        val bytes = Base64.decode(b64Part, Base64.DEFAULT)
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap()
    }.getOrNull()
}

private fun formatBytesCompact(bytes: Long): String {
    if (bytes < 1024L) return "${bytes} B"
    val kb = bytes / 1024.0
    if (kb < 1024.0) return String.format("%.0f KB", kb)
    val mb = kb / 1024.0
    return String.format("%.1f MB", mb)
}
