package com.genie3d.companion.ui.features.workspace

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
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.ArrowUpward
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.CameraAlt
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.FolderOpen
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.PhotoLibrary
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.genie3d.companion.core.model.WorkspaceAction
import com.genie3d.companion.core.model.WorkspaceDocument
import com.genie3d.companion.core.model.WorkspaceInput
import com.genie3d.companion.ui.theme.GenieTokens
import com.genie3d.companion.ui.theme.OmniboxBorderContainer
import com.genie3d.companion.ui.theme.minTouchTarget

private data class PromptSuggestion(
    val chipLabel: String,
    val promptText: String,
)

private val PROMPT_SUGGESTIONS = listOf(
    PromptSuggestion(
        chipLabel = "Stylized Clay Panda",
        promptText = "Panda with a hat, miniature figurine, stylized clay 3D render",
    ),
    PromptSuggestion(
        chipLabel = "Emerald Sea Turtle",
        promptText = "Cartoon animated sea turtle, emerald shell, stylized 3D asset",
    ),
    PromptSuggestion(
        chipLabel = "Cyberpunk Robot Cat",
        promptText = "Cyberpunk robotic cat, glowing neon visor, hard-surface 3D asset",
    ),
    PromptSuggestion(
        chipLabel = "Medieval Castle",
        promptText = "Low-poly medieval castle on a floating island, game prop",
    ),
    PromptSuggestion(
        chipLabel = "Crystal Dragon",
        promptText = "Majestic crystal dragon statue perched on obsidian rock, 3D sculpture",
    ),
    PromptSuggestion(
        chipLabel = "Brass Compass",
        promptText = "Vintage brass pocket compass with intricate engravings, antique prop",
    ),
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun OmniboxCard(
    workspace: WorkspaceDocument,
    canEdit: Boolean,
    prompt: String,
    dirty: Boolean,
    promptConflict: Boolean,
    onPromptChange: (String) -> Unit,
    onSavePrompt: () -> Unit,
    onDiscardPrompt: () -> Unit,
    onTakePhoto: () -> Unit,
    onPickGallery: () -> Unit,
    onOpenDesktopMedia: () -> Unit,
    onOpenModelSheet: () -> Unit,
    onSendWorkspaceEdit: (field: String, value: Any) -> Unit,
    onSendWorkspaceAction: (actionId: String) -> Unit,
    modifier: Modifier = Modifier,
) {
    var isFocused by remember { mutableStateOf(false) }
    var showAttachSheet by rememberSaveable { mutableStateOf(false) }
    var autoLaunchMode by rememberSaveable { mutableStateOf(true) }
    var receivedExpanded by rememberSaveable { mutableStateOf(false) }
    var showMoreActions by rememberSaveable { mutableStateOf(false) }

    val stagedInputs = remember(workspace.inputs) {
        workspace.inputs.filter { it.role != "received" }
    }
    val receivedInputs = remember(workspace.inputs) {
        workspace.inputs.filter { it.role == "received" }
    }
    val actions = remember(workspace.actions) {
        workspace.actions.filter {
            it.id != "mask_stroke" &&
                !it.id.startsWith("select:") &&
                !it.id.startsWith("include:") &&
                !it.id.startsWith("remove:")
        }
    }
    val primaryAction = actions.firstOrNull()
    val secondaryActions = if (actions.size > 1) actions.drop(1) else emptyList()

    val modelField = remember(workspace.fields) {
        workspace.fields.firstOrNull { it.id == "model" }
    }
    val modelLabel = remember(modelField) {
        val raw = modelField?.value?.let {
            if (it.isJsonPrimitive) it.asJsonPrimitive.asString else it.toString()
        } ?: "Model"
        modelField?.options?.firstOrNull { it.id == raw }?.label ?: raw
    }

    val batchField = remember(workspace.fields) {
        workspace.fields.firstOrNull { it.id == "batch_mode" }
    }
    val isBatchSelected = remember(batchField) {
        batchField?.value?.takeIf { it.isJsonPrimitive && it.asJsonPrimitive.isBoolean }
            ?.asBoolean == true
    }

    val isComposerActive = isFocused || workspace.busy || workspace.job != null

    OmniboxBorderContainer(
        isActive = isComposerActive,
        cornerRadius = GenieTokens.Radii.Omnibox,
        containerColor = GenieTokens.BgPanel,
        modifier = modifier
            .widthIn(max = GenieTokens.OmniboxMaxWidth)
            .fillMaxWidth(),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(GenieTokens.Spacing.Md),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            if (stagedInputs.isNotEmpty()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    stagedInputs.forEach { input ->
                        StagedInputStripTile(
                            input = input,
                            workspace = workspace,
                            enabled = canEdit && !dirty,
                            onSendWorkspaceAction = onSendWorkspaceAction,
                        )
                    }
                }
            }

            if (receivedInputs.isNotEmpty()) {
                Surface(
                    onClick = { receivedExpanded = !receivedExpanded },
                    shape = RoundedCornerShape(GenieTokens.Radii.Row),
                    color = GenieTokens.BgElevated,
                    border = BorderStroke(1.dp, GenieTokens.BorderSubtle),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = GenieTokens.MinTouchTarget)
                            .padding(horizontal = 12.dp, vertical = 8.dp),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = "Received photos · not staged (${receivedInputs.size})",
                            style = MaterialTheme.typography.labelLarge,
                            color = GenieTokens.TextSecondary,
                        )
                        Text(
                            text = if (receivedExpanded) "Hide" else "Review",
                            style = MaterialTheme.typography.labelMedium,
                            color = GenieTokens.AccentBlueLight,
                        )
                    }
                }
                if (receivedExpanded) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        receivedInputs.forEach { input ->
                            ReceivedInputCard(
                                input = input,
                                canStage = canEdit && !dirty && workspace.stage == "Input",
                                onStage = {
                                    onSendWorkspaceEdit("stage_received", input.id)
                                },
                            )
                        }
                    }
                }
            }

            if (workspace.stage == "Input") {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    PROMPT_SUGGESTIONS.forEach { suggestion ->
                        Surface(
                            onClick = { onPromptChange(suggestion.promptText) },
                            shape = RoundedCornerShape(GenieTokens.Radii.Pill),
                            color = GenieTokens.BgHub,
                            border = BorderStroke(1.dp, GenieTokens.BorderSubtle),
                        ) {
                            Row(
                                modifier = Modifier
                                    .heightIn(min = 38.dp)
                                    .padding(horizontal = 12.dp, vertical = 6.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Icon(
                                    imageVector = Icons.Default.AutoAwesome,
                                    contentDescription = null,
                                    tint = GenieTokens.AccentVioletLight,
                                    modifier = Modifier.size(14.dp),
                                )
                                Text(
                                    text = suggestion.chipLabel,
                                    style = MaterialTheme.typography.labelMedium,
                                    color = GenieTokens.TextSecondary,
                                    maxLines = 1,
                                )
                            }
                        }
                    }
                }

                OutlinedTextField(
                    value = prompt,
                    onValueChange = { onPromptChange(it.take(4000)) },
                    placeholder = {
                        Text(
                            text = "Describe your 3D model or attach photos…",
                            color = GenieTokens.TextMuted,
                        )
                    },
                    minLines = 2,
                    maxLines = 4,
                    shape = RoundedCornerShape(GenieTokens.Radii.Md),
                    colors = OutlinedTextFieldDefaults.colors(
                        focusedContainerColor = GenieTokens.BgHub,
                        unfocusedContainerColor = GenieTokens.BgHub,
                        focusedBorderColor = GenieTokens.BorderFocus,
                        unfocusedBorderColor = GenieTokens.BorderSubtle,
                        focusedTextColor = GenieTokens.TextPrimary,
                        unfocusedTextColor = GenieTokens.TextPrimary,
                        cursorColor = GenieTokens.AccentBlueLight,
                    ),
                    modifier = Modifier
                        .fillMaxWidth()
                        .onFocusChanged { isFocused = it.isFocused },
                )

                if (dirty) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = if (promptConflict) {
                                "Desktop changed. Review your draft."
                            } else {
                                "Unsaved prompt draft"
                            },
                            style = MaterialTheme.typography.bodySmall,
                            color = if (promptConflict) {
                                GenieTokens.StatusConnecting
                            } else {
                                GenieTokens.TextMuted
                            },
                            modifier = Modifier.weight(1f),
                        )
                        Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                            TextButton(
                                onClick = onDiscardPrompt,
                                modifier = Modifier.minTouchTarget(),
                            ) {
                                Text("Discard", color = GenieTokens.TextMuted)
                            }
                            TextButton(
                                onClick = onSavePrompt,
                                enabled = canEdit,
                                modifier = Modifier.minTouchTarget(),
                            ) {
                                Text("Save", color = GenieTokens.AccentBlueLight)
                            }
                        }
                    }
                }
            } else if (workspace.prompt.isNotEmpty()) {
                Surface(
                    shape = RoundedCornerShape(GenieTokens.Radii.Md),
                    color = GenieTokens.BgHub,
                    border = BorderStroke(1.dp, GenieTokens.BorderSubtle),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Text(
                        text = workspace.prompt,
                        style = MaterialTheme.typography.bodyMedium,
                        color = GenieTokens.TextSecondary,
                        modifier = Modifier.padding(12.dp),
                    )
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Row(
                    modifier = Modifier
                        .weight(1f)
                        .horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Surface(
                        onClick = { showAttachSheet = true },
                        shape = CircleShape,
                        color = GenieTokens.BgElevated,
                        border = BorderStroke(1.dp, GenieTokens.BorderSubtle),
                        modifier = Modifier.minTouchTarget(),
                    ) {
                        Box(contentAlignment = Alignment.Center, modifier = Modifier.size(48.dp)) {
                            Icon(
                                imageVector = Icons.Default.Add,
                                contentDescription = "Add inputs",
                                tint = GenieTokens.TextPrimary,
                            )
                        }
                    }

                    Surface(
                        onClick = onOpenModelSheet,
                        shape = RoundedCornerShape(GenieTokens.Radii.Pill),
                        color = GenieTokens.BgElevated,
                        border = BorderStroke(1.dp, GenieTokens.BorderSubtle),
                        modifier = Modifier.heightIn(min = GenieTokens.MinTouchTarget),
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 12.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            Icon(
                                imageVector = Icons.Default.Tune,
                                contentDescription = null,
                                tint = GenieTokens.AccentBlueLight,
                                modifier = Modifier.size(16.dp),
                            )
                            Text(
                                text = modelLabel,
                                style = MaterialTheme.typography.labelLarge,
                                color = GenieTokens.TextPrimary,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.widthIn(max = 156.dp),
                            )
                            Icon(
                                imageVector = Icons.Default.KeyboardArrowDown,
                                contentDescription = "Open model options",
                                tint = GenieTokens.TextMuted,
                                modifier = Modifier.size(16.dp),
                            )
                        }
                    }

                    AutoManualModeToggle(
                        autoMode = autoLaunchMode,
                        isBatchFieldAvailable = batchField != null,
                        isBatchSelected = isBatchSelected,
                        canEdit = canEdit,
                        onSelectAuto = {
                            autoLaunchMode = true
                            if (batchField != null && isBatchSelected) {
                                onSendWorkspaceEdit("batch_mode", false)
                            }
                        },
                        onSelectManual = {
                            autoLaunchMode = false
                            if (batchField != null && !isBatchSelected) {
                                onSendWorkspaceEdit("batch_mode", true)
                            }
                        },
                    )
                }

                primaryAction?.let { action ->
                    val canTriggerPrimary = canEdit && (
                        (!dirty && action.enabled) ||
                            (dirty && autoLaunchMode && prompt.isNotBlank())
                        )
                    FilledIconButton(
                        onClick = {
                            if (dirty) {
                                onSavePrompt()
                            }
                            if (!dirty || autoLaunchMode) {
                                onSendWorkspaceAction(action.id)
                            }
                        },
                        enabled = canTriggerPrimary,
                        colors = IconButtonDefaults.filledIconButtonColors(
                            containerColor = GenieTokens.AccentBlue,
                            contentColor = GenieTokens.TextPrimary,
                            disabledContainerColor = GenieTokens.BgElevated,
                            disabledContentColor = GenieTokens.TextMuted,
                        ),
                        modifier = Modifier.minTouchTarget(),
                    ) {
                        Icon(
                            imageVector = Icons.Default.ArrowUpward,
                            contentDescription = action.label,
                        )
                    }
                }
            }

            primaryAction?.let { action ->
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = if (!action.enabled && !action.reason.isNullOrBlank()) {
                            action.reason
                        } else {
                            "${action.label} · ${if (autoLaunchMode) "Auto launch" else "Manual review"}"
                        },
                        style = MaterialTheme.typography.bodySmall,
                        color = if (!action.enabled && !action.reason.isNullOrBlank()) {
                            GenieTokens.StatusConnecting
                        } else {
                            GenieTokens.TextMuted
                        },
                        modifier = Modifier.weight(1f),
                    )
                    if (secondaryActions.isNotEmpty()) {
                        TextButton(
                            onClick = { showMoreActions = !showMoreActions },
                            contentPadding = PaddingValues(horizontal = 8.dp, vertical = 4.dp),
                        ) {
                            Text(
                                text = if (showMoreActions) "Hide actions" else "Actions (${secondaryActions.size})",
                                style = MaterialTheme.typography.labelMedium,
                                color = GenieTokens.AccentBlueLight,
                            )
                        }
                    }
                }
            }

            if (showMoreActions && secondaryActions.isNotEmpty()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    secondaryActions.forEach { action ->
                        SecondaryWorkspaceActionPill(
                            action = action,
                            enabled = canEdit && !dirty && action.enabled,
                            onClick = { onSendWorkspaceAction(action.id) },
                        )
                    }
                }
            }
        }
    }

    if (showAttachSheet) {
        val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
        ModalBottomSheet(
            onDismissRequest = { showAttachSheet = false },
            sheetState = sheetState,
            containerColor = GenieTokens.BgPanel,
            contentColor = GenieTokens.TextPrimary,
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    text = "Add to Workspace",
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                    color = GenieTokens.TextPrimary,
                    modifier = Modifier.padding(bottom = 4.dp),
                )
                AttachSheetRow(
                    icon = Icons.Default.CameraAlt,
                    title = "Camera",
                    subtitle = "Capture single photos or 360° orbit scan",
                    onClick = {
                        showAttachSheet = false
                        onTakePhoto()
                    },
                )
                AttachSheetRow(
                    icon = Icons.Default.PhotoLibrary,
                    title = "Photo Library",
                    subtitle = "Choose photos compressed to 1600px by default",
                    onClick = {
                        showAttachSheet = false
                        onPickGallery()
                    },
                )
                AttachSheetRow(
                    icon = Icons.Default.FolderOpen,
                    title = "Desktop Media",
                    subtitle = "Stage saved images or concepts from your computer",
                    onClick = {
                        showAttachSheet = false
                        onOpenDesktopMedia()
                    },
                )
                Spacer(modifier = Modifier.size(16.dp))
            }
        }
    }
}

@Composable
private fun AutoManualModeToggle(
    autoMode: Boolean,
    isBatchFieldAvailable: Boolean,
    isBatchSelected: Boolean,
    canEdit: Boolean,
    onSelectAuto: () -> Unit,
    onSelectManual: () -> Unit,
) {
    val activeAuto = if (isBatchFieldAvailable) !isBatchSelected else autoMode
    Surface(
        shape = RoundedCornerShape(GenieTokens.Radii.Pill),
        color = GenieTokens.BgHub,
        border = BorderStroke(1.dp, GenieTokens.BorderSubtle),
        modifier = Modifier.heightIn(min = GenieTokens.MinTouchTarget),
    ) {
        Row(
            modifier = Modifier.padding(4.dp),
            horizontalArrangement = Arrangement.spacedBy(4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            ModeSegmentPill(
                label = "Auto",
                selected = activeAuto,
                enabled = !isBatchFieldAvailable || canEdit,
                onClick = onSelectAuto,
            )
            ModeSegmentPill(
                label = "Manual",
                selected = !activeAuto,
                enabled = !isBatchFieldAvailable || canEdit,
                onClick = onSelectManual,
            )
        }
    }
}

@Composable
private fun ModeSegmentPill(
    label: String,
    selected: Boolean,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    Surface(
        onClick = onClick,
        enabled = enabled,
        shape = RoundedCornerShape(GenieTokens.Radii.Pill),
        color = if (selected) GenieTokens.AccentBlue.copy(alpha = 0.22f) else Color.Transparent,
        border = if (selected) BorderStroke(1.dp, GenieTokens.BorderFocus) else null,
    ) {
        Box(
            modifier = Modifier
                .heightIn(min = 38.dp)
                .padding(horizontal = 12.dp, vertical = 6.dp),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = label,
                style = MaterialTheme.typography.labelMedium,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                color = if (selected) GenieTokens.TextPrimary else GenieTokens.TextMuted,
            )
        }
    }
}

@Composable
private fun AttachSheetRow(
    icon: ImageVector,
    title: String,
    subtitle: String,
    onClick: () -> Unit,
) {
    Surface(
        onClick = onClick,
        shape = RoundedCornerShape(GenieTokens.Radii.Row),
        color = GenieTokens.BgHub,
        border = BorderStroke(1.dp, GenieTokens.BorderSubtle),
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = GenieTokens.MinTouchTarget),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(40.dp)
                    .clip(RoundedCornerShape(GenieTokens.Radii.Sm))
                    .background(GenieTokens.AccentBlue.copy(alpha = 0.14f)),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = icon,
                    contentDescription = null,
                    tint = GenieTokens.AccentBlueLight,
                    modifier = Modifier.size(20.dp),
                )
            }
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = title,
                    style = MaterialTheme.typography.bodyLarge,
                    fontWeight = FontWeight.Medium,
                    color = GenieTokens.TextPrimary,
                )
                Text(
                    text = subtitle,
                    style = MaterialTheme.typography.bodySmall,
                    color = GenieTokens.TextMuted,
                )
            }
        }
    }
}

@Composable
private fun StagedInputStripTile(
    input: WorkspaceInput,
    workspace: WorkspaceDocument,
    enabled: Boolean,
    onSendWorkspaceAction: (String) -> Unit,
) {
    val selectAction = workspace.actions.firstOrNull {
        it.id == "select:${input.id}" || it.id == "include:${input.id}"
    }
    val removeAction = workspace.actions.firstOrNull { it.id == "remove:${input.id}" }

    Box(modifier = Modifier.size(72.dp)) {
        WorkspaceInputThumbnail(
            input = input,
            modifier = Modifier
                .fillMaxSize()
                .clip(RoundedCornerShape(GenieTokens.Radii.Row))
                .border(
                    width = if (input.selected) 2.dp else 1.dp,
                    color = if (input.selected) GenieTokens.BorderFocus else GenieTokens.BorderSubtle,
                    shape = RoundedCornerShape(GenieTokens.Radii.Row),
                )
                .clickable(enabled = enabled && selectAction?.enabled == true) {
                    selectAction?.let { onSendWorkspaceAction(it.id) }
                },
        )
        if (removeAction != null) {
            IconButton(
                onClick = { onSendWorkspaceAction(removeAction.id) },
                enabled = enabled && removeAction.enabled,
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .size(28.dp)
                    .padding(2.dp)
                    .clip(CircleShape)
                    .background(GenieTokens.BgSmokedGlass),
            ) {
                Icon(
                    imageVector = Icons.Default.Close,
                    contentDescription = "Remove ${input.name}",
                    tint = GenieTokens.TextPrimary,
                    modifier = Modifier.size(14.dp),
                )
            }
        }
    }
}

@Composable
private fun ReceivedInputCard(
    input: WorkspaceInput,
    canStage: Boolean,
    onStage: () -> Unit,
) {
    Column(
        modifier = Modifier.width(104.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        WorkspaceInputThumbnail(
            input = input,
            modifier = Modifier
                .size(104.dp, 72.dp)
                .clip(RoundedCornerShape(GenieTokens.Radii.Row))
                .border(1.dp, GenieTokens.BorderSubtle, RoundedCornerShape(GenieTokens.Radii.Row)),
        )
        Text(
            text = input.name,
            style = MaterialTheme.typography.labelSmall,
            color = GenieTokens.TextSecondary,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Surface(
            onClick = onStage,
            enabled = canStage,
            shape = RoundedCornerShape(GenieTokens.Radii.Sm),
            color = GenieTokens.AccentBlue.copy(alpha = 0.16f),
            border = BorderStroke(1.dp, GenieTokens.BorderFocus),
            modifier = Modifier.fillMaxWidth(),
        ) {
            Box(
                modifier = Modifier
                    .heightIn(min = 36.dp)
                    .padding(horizontal = 8.dp, vertical = 4.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = "Stage",
                    style = MaterialTheme.typography.labelMedium,
                    color = GenieTokens.AccentBlueLight,
                )
            }
        }
    }
}

@Composable
private fun SecondaryWorkspaceActionPill(
    action: WorkspaceAction,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    Surface(
        onClick = onClick,
        enabled = enabled,
        shape = RoundedCornerShape(GenieTokens.Radii.Pill),
        color = GenieTokens.BgElevated,
        border = BorderStroke(
            1.dp,
            if (enabled) GenieTokens.BorderSubtle else GenieTokens.TextDim,
        ),
        modifier = Modifier.heightIn(min = 40.dp),
    ) {
        Box(
            modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = action.label,
                style = MaterialTheme.typography.labelMedium,
                color = if (enabled) GenieTokens.TextPrimary else GenieTokens.TextMuted,
                maxLines = 1,
            )
        }
    }
}

@Composable
internal fun WorkspaceInputThumbnail(
    input: WorkspaceInput,
    modifier: Modifier = Modifier,
) {
    val bitmap = remember(input.previewData) {
        try {
            input.previewData
                ?.substringAfter(',')
                ?.let { Base64.decode(it, Base64.DEFAULT) }
                ?.let { BitmapFactory.decodeByteArray(it, 0, it.size)?.asImageBitmap() }
        } catch (_: Exception) {
            null
        }
    }
    if (bitmap != null) {
        Image(
            bitmap = bitmap,
            contentDescription = input.name,
            contentScale = ContentScale.Crop,
            modifier = modifier.background(GenieTokens.ThumbnailBackdrop),
        )
    } else {
        Box(
            modifier = modifier.background(GenieTokens.BgElevated),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                imageVector = Icons.Default.Image,
                contentDescription = input.name,
                tint = GenieTokens.TextMuted,
                modifier = Modifier.size(22.dp),
            )
        }
    }
}
