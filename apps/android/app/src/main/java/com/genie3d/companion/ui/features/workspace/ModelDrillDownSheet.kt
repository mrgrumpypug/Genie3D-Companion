package com.genie3d.companion.ui.features.workspace

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ChevronLeft
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.RadioButton
import androidx.compose.material3.RadioButtonDefaults
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.genie3d.companion.core.model.WorkspaceDocument
import com.genie3d.companion.core.model.WorkspaceField
import com.genie3d.companion.core.model.WorkspaceOption
import com.genie3d.companion.ui.theme.GenieTokens
import com.genie3d.companion.ui.theme.minTouchTarget
import kotlin.math.roundToInt

private enum class DrillDownStep {
    MODEL,
    INSTRUCTIONS,
    VIEW,
    GENERATION_SETTINGS,
}

private val DEFAULT_VIEW_MODE_OPTIONS = listOf(
    WorkspaceOption(id = "auto", label = "Auto"),
    WorkspaceOption(id = "three_quarter", label = "Three-Quarter"),
    WorkspaceOption(id = "front", label = "Front"),
    WorkspaceOption(id = "side", label = "Side"),
    WorkspaceOption(id = "rear_three_quarter", label = "Rear Three-Quarter"),
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ModelDrillDownSheet(
    workspace: WorkspaceDocument,
    canEdit: Boolean,
    onSelectField: (fieldId: String, value: Any) -> Unit,
    onDismiss: () -> Unit,
) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var step by rememberSaveable { mutableStateOf(DrillDownStep.MODEL) }

    val modelField = remember(workspace.fields) {
        workspace.fields.firstOrNull { it.id == "model" }
    }
    val viewModeField = remember(workspace.fields) {
        workspace.fields.firstOrNull { it.id == "view_mode" }
    }
    val otherFields = remember(workspace.fields) {
        workspace.fields.filter { it.id != "model" && it.id != "view_mode" }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = GenieTokens.BgPanel,
        contentColor = GenieTokens.TextPrimary,
    ) {
        AnimatedContent(
            targetState = step,
            transitionSpec = { fadeIn() togetherWith fadeOut() },
            label = "modelDrillDownStep",
        ) { activeStep ->
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 16.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                when (activeStep) {
                    DrillDownStep.MODEL -> {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = "Model",
                                    style = MaterialTheme.typography.titleLarge,
                                    fontWeight = FontWeight.SemiBold,
                                    color = GenieTokens.TextPrimary,
                                )
                                Text(
                                    text = "Select pipeline and view behavior",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = GenieTokens.TextMuted,
                                )
                            }
                            TextButton(
                                onClick = onDismiss,
                                modifier = Modifier.minTouchTarget(),
                            ) {
                                Text("Done", color = GenieTokens.AccentBlueLight)
                            }
                        }

                        if (modelField != null) {
                            val selectedId = fieldStringValue(modelField)
                            val options = modelField.options
                            if (!options.isNullOrEmpty()) {
                                options.forEach { option ->
                                    DrillDownRadioRow(
                                        label = option.label,
                                        selected = option.id == selectedId,
                                        enabled = canEdit && modelField.readOnly != true,
                                        onClick = {
                                            onSelectField("model", option.id)
                                        },
                                    )
                                }
                            } else {
                                DrillDownRadioRow(
                                    label = selectedId.ifEmpty { "Desktop active model" },
                                    selected = true,
                                    enabled = false,
                                    onClick = {},
                                )
                            }
                        } else {
                            Text(
                                text = "Desktop manages model selection in this stage.",
                                style = MaterialTheme.typography.bodySmall,
                                color = GenieTokens.TextMuted,
                            )
                        }

                        HorizontalDivider(color = GenieTokens.BorderSubtle)

                        val currentViewId = viewModeField?.let { fieldStringValue(it) } ?: "auto"
                        val currentViewLabel = (viewModeField?.options ?: DEFAULT_VIEW_MODE_OPTIONS)
                            .firstOrNull { it.id == currentViewId }
                            ?.label ?: currentViewId

                        DrillDownNavigationRow(
                            title = "Instructions",
                            subtitle = "View · $currentViewLabel",
                            onClick = { step = DrillDownStep.INSTRUCTIONS },
                        )

                        if (otherFields.isNotEmpty()) {
                            DrillDownNavigationRow(
                                title = "Generation Settings",
                                subtitle = "${otherFields.size} desktop parameters",
                                leadingIcon = Icons.Default.Tune,
                                onClick = { step = DrillDownStep.GENERATION_SETTINGS },
                            )
                        }
                    }

                    DrillDownStep.INSTRUCTIONS -> {
                        DrillDownBackHeader(
                            backLabel = "Model",
                            title = "Instructions",
                            onBack = { step = DrillDownStep.MODEL },
                            onDone = onDismiss,
                        )

                        val currentViewId = viewModeField?.let { fieldStringValue(it) } ?: "auto"
                        val currentViewLabel = (viewModeField?.options ?: DEFAULT_VIEW_MODE_OPTIONS)
                            .firstOrNull { it.id == currentViewId }
                            ?.label ?: currentViewId

                        DrillDownNavigationRow(
                            title = "View",
                            subtitle = currentViewLabel,
                            onClick = { step = DrillDownStep.VIEW },
                        )

                        Surface(
                            shape = RoundedCornerShape(GenieTokens.Radii.Row),
                            color = GenieTokens.BgHub,
                            border = BorderStroke(1.dp, GenieTokens.BorderSubtle),
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(min = GenieTokens.MinTouchTarget)
                                .alpha(0.55f),
                        ) {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 14.dp, vertical = 12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                Icon(
                                    imageVector = Icons.Default.Lock,
                                    contentDescription = null,
                                    tint = GenieTokens.TextMuted,
                                    modifier = Modifier.size(18.dp),
                                )
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        text = "Custom Instructions (Desktop only)",
                                        style = MaterialTheme.typography.bodyMedium,
                                        fontWeight = FontWeight.Medium,
                                        color = GenieTokens.TextSecondary,
                                    )
                                    Text(
                                        text = "Edit custom prompt templates on Genie3D Desktop",
                                        style = MaterialTheme.typography.bodySmall,
                                        color = GenieTokens.TextMuted,
                                    )
                                }
                            }
                        }
                    }

                    DrillDownStep.VIEW -> {
                        DrillDownBackHeader(
                            backLabel = "Instructions",
                            title = "View",
                            onBack = { step = DrillDownStep.INSTRUCTIONS },
                            onDone = onDismiss,
                        )

                        val viewOptions = viewModeField?.options?.takeIf { it.isNotEmpty() }
                            ?: DEFAULT_VIEW_MODE_OPTIONS
                        val currentViewId = viewModeField?.let { fieldStringValue(it) } ?: "auto"
                        val viewEditable = canEdit && viewModeField != null && viewModeField.readOnly != true

                        viewOptions.forEach { option ->
                            DrillDownRadioRow(
                                label = option.label,
                                selected = option.id == currentViewId,
                                enabled = viewEditable,
                                onClick = { onSelectField("view_mode", option.id) },
                            )
                        }

                        if (viewModeField == null) {
                            Text(
                                text = "View preset applies to text-to-3D prompts in the Input stage.",
                                style = MaterialTheme.typography.bodySmall,
                                color = GenieTokens.TextMuted,
                            )
                        }
                    }

                    DrillDownStep.GENERATION_SETTINGS -> {
                        DrillDownBackHeader(
                            backLabel = "Model",
                            title = "Generation Settings",
                            onBack = { step = DrillDownStep.MODEL },
                            onDone = onDismiss,
                        )

                        otherFields.forEach { field ->
                            WorkspaceFieldSettingRow(
                                field = field,
                                enabled = canEdit && field.readOnly != true,
                                onApply = { value -> onSelectField(field.id, value) },
                            )
                        }
                    }
                }

                Spacer(modifier = Modifier.height(20.dp))
            }
        }
    }
}

@Composable
private fun DrillDownBackHeader(
    backLabel: String,
    title: String,
    onBack: () -> Unit,
    onDone: () -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Surface(
                onClick = onBack,
                shape = RoundedCornerShape(GenieTokens.Radii.Row),
                color = GenieTokens.BgHub,
                modifier = Modifier.heightIn(min = GenieTokens.MinTouchTarget),
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Icon(
                        imageVector = Icons.Default.ChevronLeft,
                        contentDescription = "Back to $backLabel",
                        tint = GenieTokens.AccentBlueLight,
                    )
                    Text(
                        text = backLabel,
                        style = MaterialTheme.typography.labelLarge,
                        color = GenieTokens.AccentBlueLight,
                    )
                }
            }
            TextButton(
                onClick = onDone,
                modifier = Modifier.minTouchTarget(),
            ) {
                Text("Done", color = GenieTokens.AccentBlueLight)
            }
        }
        Text(
            text = title,
            style = MaterialTheme.typography.titleLarge,
            fontWeight = FontWeight.SemiBold,
            color = GenieTokens.TextPrimary,
        )
    }
}

@Composable
private fun DrillDownRadioRow(
    label: String,
    selected: Boolean,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    Surface(
        onClick = onClick,
        enabled = enabled,
        shape = RoundedCornerShape(GenieTokens.Radii.Row),
        color = if (selected) GenieTokens.AccentBlue.copy(alpha = 0.14f) else GenieTokens.BgHub,
        border = BorderStroke(
            width = 1.dp,
            color = if (selected) GenieTokens.BorderFocus else GenieTokens.BorderSubtle,
        ),
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = GenieTokens.MinTouchTarget),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            RadioButton(
                selected = selected,
                onClick = null,
                enabled = enabled,
                colors = RadioButtonDefaults.colors(
                    selectedColor = GenieTokens.AccentBlueLight,
                    unselectedColor = GenieTokens.TextMuted,
                ),
            )
            Text(
                text = label,
                style = MaterialTheme.typography.bodyLarge,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                color = if (selected) GenieTokens.TextPrimary else GenieTokens.TextSecondary,
                modifier = Modifier.weight(1f),
            )
        }
    }
}

@Composable
private fun DrillDownNavigationRow(
    title: String,
    subtitle: String,
    leadingIcon: androidx.compose.ui.graphics.vector.ImageVector? = null,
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
            if (leadingIcon != null) {
                Icon(
                    imageVector = leadingIcon,
                    contentDescription = null,
                    tint = GenieTokens.AccentBlueLight,
                    modifier = Modifier.size(18.dp),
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
            Icon(
                imageVector = Icons.Default.ChevronRight,
                contentDescription = null,
                tint = GenieTokens.TextMuted,
            )
        }
    }
}

@Composable
private fun WorkspaceFieldSettingRow(
    field: WorkspaceField,
    enabled: Boolean,
    onApply: (Any) -> Unit,
) {
    val primitive = field.value.takeIf { it.isJsonPrimitive }?.asJsonPrimitive
    if (primitive == null) return

    if (field.readOnly == true) {
        Surface(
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
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(field.label, style = MaterialTheme.typography.bodyMedium, color = GenieTokens.TextMuted)
                Text(primitive.asString, style = MaterialTheme.typography.bodyMedium, color = GenieTokens.TextSecondary)
            }
        }
        return
    }

    if (!field.options.isNullOrEmpty()) {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(
                text = field.label,
                style = MaterialTheme.typography.labelLarge,
                color = GenieTokens.TextSecondary,
                modifier = Modifier.padding(top = 4.dp),
            )
            field.options.forEach { option ->
                DrillDownRadioRow(
                    label = option.label,
                    selected = option.id == primitive.asString,
                    enabled = enabled,
                    onClick = { onApply(option.id) },
                )
            }
        }
    } else if (primitive.isBoolean) {
        Surface(
            onClick = { if (enabled) onApply(!primitive.asBoolean) },
            enabled = enabled,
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
                    .padding(horizontal = 14.dp, vertical = 8.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = field.label,
                    style = MaterialTheme.typography.bodyMedium,
                    color = GenieTokens.TextPrimary,
                    modifier = Modifier.weight(1f),
                )
                Switch(
                    checked = primitive.asBoolean,
                    enabled = enabled,
                    onCheckedChange = { onApply(it) },
                    colors = SwitchDefaults.colors(
                        checkedThumbColor = GenieTokens.TextPrimary,
                        checkedTrackColor = GenieTokens.AccentBlue,
                    ),
                )
            }
        }
    } else if (primitive.isNumber && field.min != null && field.max != null && field.max > field.min) {
        val minVal = field.min.toFloat()
        val maxVal = field.max.toFloat()
        val stepVal = (field.step ?: 1.0).toFloat().coerceAtLeast(0.01f)
        val initialVal = primitive.asDouble.toFloat().coerceIn(minVal, maxVal)
        var sliderValue by remember(field.id, initialVal) { mutableFloatStateOf(initialVal) }
        val isIntegerField = stepVal >= 1f && (stepVal - stepVal.roundToInt().toFloat()).let { kotlin.math.abs(it) < 0.001f }

        Surface(
            shape = RoundedCornerShape(GenieTokens.Radii.Row),
            color = GenieTokens.BgHub,
            border = BorderStroke(1.dp, GenieTokens.BorderSubtle),
            modifier = Modifier.fillMaxWidth(),
        ) {
            Column(
                modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Text(
                        text = field.label,
                        style = MaterialTheme.typography.bodyMedium,
                        color = GenieTokens.TextPrimary,
                    )
                    Text(
                        text = if (isIntegerField) {
                            sliderValue.roundToInt().toString()
                        } else {
                            String.format("%.1f", sliderValue)
                        },
                        style = MaterialTheme.typography.labelLarge,
                        color = GenieTokens.AccentBlueLight,
                    )
                }
                Slider(
                    value = sliderValue,
                    onValueChange = { raw ->
                        val snapped = minVal + ((raw - minVal) / stepVal).roundToInt() * stepVal
                        sliderValue = snapped.coerceIn(minVal, maxVal)
                    },
                    onValueChangeFinished = {
                        val snapped = minVal + ((sliderValue - minVal) / stepVal).roundToInt() * stepVal
                        val clamped = snapped.coerceIn(minVal, maxVal)
                        if (isIntegerField) {
                            onApply(clamped.roundToInt())
                        } else {
                            onApply((clamped * 100.0).roundToInt() / 100.0)
                        }
                    },
                    valueRange = minVal..maxVal,
                    enabled = enabled,
                    colors = SliderDefaults.colors(
                        thumbColor = GenieTokens.AccentBlueLight,
                        activeTrackColor = GenieTokens.AccentBlue,
                    ),
                )
            }
        }
    } else {
        var text by remember(field.id, primitive.asString) { mutableStateOf(primitive.asString) }
        Surface(
            shape = RoundedCornerShape(GenieTokens.Radii.Row),
            color = GenieTokens.BgHub,
            border = BorderStroke(1.dp, GenieTokens.BorderSubtle),
            modifier = Modifier.fillMaxWidth(),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 12.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                OutlinedTextField(
                    value = text,
                    onValueChange = { text = it },
                    enabled = enabled,
                    label = { Text(field.label) },
                    singleLine = true,
                    colors = OutlinedTextFieldDefaults.colors(
                        focusedBorderColor = GenieTokens.BorderFocus,
                        unfocusedBorderColor = GenieTokens.BorderSubtle,
                        focusedTextColor = GenieTokens.TextPrimary,
                        unfocusedTextColor = GenieTokens.TextPrimary,
                    ),
                    modifier = Modifier.weight(1f),
                )
                TextButton(
                    enabled = enabled,
                    onClick = {
                        if (primitive.isNumber) {
                            text.toDoubleOrNull()?.let(onApply)
                        } else {
                            onApply(text)
                        }
                    },
                    modifier = Modifier.minTouchTarget(),
                ) {
                    Text("Apply", color = GenieTokens.AccentBlueLight)
                }
            }
        }
    }
}

private fun fieldStringValue(field: WorkspaceField): String {
    val el = field.value
    return if (el.isJsonPrimitive) el.asJsonPrimitive.asString else el.toString()
}
