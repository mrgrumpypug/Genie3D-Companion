package com.genie3d.companion.ui

import android.graphics.BitmapFactory
import android.util.Base64
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.genie3d.companion.network.*
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.Dispatchers
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

@OptIn(ExperimentalMaterial3Api::class)
@Composable fun DesktopWorkspaceContent(onCapture: () -> Unit) {
    val service = DesktopWorkspaceService
    val workspace by service.workspace.collectAsState()
    val message by service.message.collectAsState()
    val pending by service.pending.collectAsState()
    val synced by service.synchronized.collectAsState()
    val connection by NetworkService.shared.connectionState.collectAsState()
    var prompt by remember { mutableStateOf("") }
    var promptRevision by remember { mutableStateOf("") }
    var dirty by remember { mutableStateOf(false) }
    var settings by remember { mutableStateOf<WorkspaceDocument?>(null) }
    var erase by remember { mutableStateOf(false) }
    var importError by remember { mutableStateOf("") }
    val context = LocalContext.current
    val downloadScope = rememberCoroutineScope()
    var downloadedBytes by remember { mutableStateOf<ByteArray?>(null) }
    var downloading by remember { mutableStateOf(false) }
    var downloadMessage by remember { mutableStateOf("") }
    val saveFile = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("model/gltf-binary")) { uri ->
        val bytes = downloadedBytes
        if (uri == null || bytes == null) { downloadedBytes = null; downloadMessage = "Save cancelled." }
        else downloadScope.launch {
            try { withContext(Dispatchers.IO) { (context.contentResolver.openOutputStream(uri) ?: error("Phone location cannot be written.")).use { it.write(bytes) } }; downloadMessage = "GLB saved to your chosen phone location." }
            catch (error: Exception) { downloadMessage = error.message ?: "Could not save GLB." }
            finally { downloadedBytes = null }
        }
    }

    val gallery = rememberLauncherForActivityResult(ActivityResultContracts.GetMultipleContents()) { uris ->
        importError = ""
        for (uri in uris.take(20)) {
            try {
                if (NetworkService.shared.uploadQueue.value.size >= 20) { importError = "The queue supports up to 20 photos."; break }
                val bytes = context.contentResolver.openInputStream(uri)?.use { stream ->
                    val output = java.io.ByteArrayOutputStream(); val buffer = ByteArray(8192)
                    while (true) { val count = stream.read(buffer); if (count < 0) break; require(output.size() + count <= 33554432) { "Choose photos up to 32 MiB." }; output.write(buffer, 0, count) }
                    output.toByteArray()
                } ?: error("Photo unavailable.")
                val extensionName = when {
                    bytes.size >= 2 && bytes[0] == 0xff.toByte() && bytes[1] == 0xd8.toByte() -> ".jpg"
                    bytes.size >= 8 && bytes[0] == 0x89.toByte() && bytes[1] == 0x50.toByte() -> ".png"
                    bytes.size >= 12 && String(bytes, 0, 4, Charsets.US_ASCII) == "RIFF" && String(bytes, 8, 4, Charsets.US_ASCII) == "WEBP" -> ".webp"
                    else -> null
                }
                val file = File.createTempFile("gallery-", extensionName ?: ".jpg", context.cacheDir)
                if (extensionName != null) file.writeBytes(bytes)
                else {
                    val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size) ?: error("Photo cannot be read.")
                    try { file.outputStream().use { check(bitmap.compress(android.graphics.Bitmap.CompressFormat.JPEG, 95, it)) } } finally { bitmap.recycle() }
                }
                NetworkService.shared.enqueuePhoto(file, file.name, null)
            } catch (error: Exception) { importError = error.message ?: "Photo import failed." }
        }
    }
    LaunchedEffect(workspace?.revision) { if (!dirty) { prompt = workspace?.prompt ?: ""; promptRevision = workspace?.revision ?: "" } }
    val canEdit = synced && connection.isConnected && !pending && workspace?.busy != true
    Card(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text("Desktop workspace", style = MaterialTheme.typography.titleLarge)
            Text(message, style = MaterialTheme.typography.bodySmall)
            val scope = rememberCoroutineScope()
            TextButton(onClick = { scope.launchRefresh() }) { Text("Refresh workspace") }
            workspace?.let { current ->
                Text(current.project.ifEmpty { "Untitled project" }, style = MaterialTheme.typography.titleMedium)
                Text("${current.mode} · ${current.stage}")
                if (current.stage == "Input") {
                    OutlinedTextField(value = prompt, onValueChange = { if (!dirty) promptRevision = current.revision; dirty = true; prompt = it.take(4000) }, label = { Text("Prompt") }, modifier = Modifier.fillMaxWidth())
                    Button(enabled = canEdit, onClick = { service.send(JSONObject().put("type", "workspace_edit").put("field", "prompt").put("value", prompt).put("revision", promptRevision)) }) { Text("Apply prompt") }
                    if (dirty && prompt == current.prompt) SideEffect { dirty = false }
                    if (dirty && promptRevision != current.revision) Text("Desktop changed. Your draft is preserved; applying it requires review.")
                } else if (current.prompt.isNotEmpty()) Text(current.prompt)
                for (input in current.inputs) {
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        WorkspaceImage(input, Modifier.size(80.dp))
                        Column(Modifier.weight(1f)) {
                            Text(input.name)
                            Text(if (input.role == "received") "Received on desktop · not staged" else if (input.selected) "Staged / selected" else "Not selected", style = MaterialTheme.typography.bodySmall)
                            if (input.role == "received" && current.stage == "Input") TextButton(enabled = canEdit, onClick = { service.send(JSONObject().put("type", "workspace_edit").put("field", "stage_received").put("value", input.id)) }) { Text("Stage in workspace") }
                            current.actions.filter { it.id == "select:${input.id}" || it.id == "include:${input.id}" }.forEach { WorkspaceActionButton(it, canEdit) }
                        }
                    }
                }
                if (current.inputs.isEmpty()) Text("No inputs staged in desktop workspace.")
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Button(onClick = onCapture, modifier = Modifier.weight(1f)) { Text("Take photo") }
                    Button(onClick = { gallery.launch("image/*") }, modifier = Modifier.weight(1f)) { Text("Choose photos") }
                }
                Text("Photos arrive in desktop intake. Stage received photos explicitly above.", style = MaterialTheme.typography.bodySmall)
                if (importError.isNotEmpty()) Text(importError, color = MaterialTheme.colorScheme.error)
                if (current.fields.isNotEmpty()) OutlinedButton(onClick = { settings = current }) { Text("Settings") }
                if (current.actions.any { it.id == "mask_stroke" && it.enabled }) {
                    val selected = current.inputs.firstOrNull { it.selected }
                    if (selected != null) {
                        Text("Refine mask", style = MaterialTheme.typography.titleMedium)
                        Row { Switch(checked = erase, onCheckedChange = { erase = it }); Text("Erase", Modifier.padding(12.dp)) }
                        WorkspaceMask(selected, current.revision, erase, canEdit)
                    }
                }
                current.job?.let { job ->
                    Text("Job ${job.id}", style = MaterialTheme.typography.bodySmall)
                    Text(job.state)
                    job.stage?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
                    job.error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                    job.progress?.let { progress -> LinearProgressIndicator(progress = progress.toFloat(), modifier = Modifier.fillMaxWidth()); Text("${(progress * 100).toInt()}%") }
                }
                current.download?.let { file ->
                    Text("Download to phone", style = MaterialTheme.typography.titleMedium)
                    Text("${file.name} · ${String.format("%.1f", file.size / 1048576.0)} MiB")
                    OutlinedButton(enabled = canEdit && !downloading && downloadedBytes == null, onClick = {
                        downloading = true
                        downloadScope.launch {
                            try { downloadedBytes = RemotePairingClient.download(file); saveFile.launch(file.name) }
                            catch (error: Exception) { downloadMessage = error.message ?: "Download failed." }
                            finally { downloading = false }
                        }
                    }) { Text("Save GLB to phone") }
                    if (downloading) CircularProgressIndicator()
                    if (downloadMessage.isNotEmpty()) Text(downloadMessage)
                }
                if (current.notice.isNotEmpty()) Text(current.notice)
                current.actions.filter { it.id != "mask_stroke" && !it.id.startsWith("select:") && !it.id.startsWith("include:") }.forEach { WorkspaceActionButton(it, canEdit) }
            }
        }
    }
    settings?.let { current ->
        ModalBottomSheet(onDismissRequest = { settings = null }) {
            Column(Modifier.padding(16.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text("Settings", style = MaterialTheme.typography.titleLarge)
                current.fields.forEach { field ->
                    WorkspaceSetting(field, canEdit) { value -> service.send(JSONObject().put("type", "workspace_edit").put("field", field.id).put("value", value).put("revision", current.revision)); settings = null }
                }
                TextButton(onClick = { settings = null }) { Text("Done") }
                Spacer(Modifier.height(32.dp))
            }
        }
    }
}

private fun kotlinx.coroutines.CoroutineScope.launchRefresh() = launch { DesktopWorkspaceService.refresh() }
@Composable private fun WorkspaceActionButton(action: WorkspaceAction, enabled: Boolean) {
    Button(enabled = enabled && action.enabled, onClick = { DesktopWorkspaceService.send(JSONObject().put("type", "workspace_action").put("action", action.id)) }, modifier = Modifier.fillMaxWidth()) { Text(action.label) }
    if (!action.enabled && action.reason != null) Text(action.reason, style = MaterialTheme.typography.bodySmall)
}
@Composable private fun WorkspaceImage(input: WorkspaceInput, modifier: Modifier) {
    val image = remember(input.previewData) { try { input.previewData?.substringAfter(',')?.let { Base64.decode(it, Base64.DEFAULT) }?.let { BitmapFactory.decodeByteArray(it, 0, it.size)?.asImageBitmap() } } catch (_: Exception) { null } }
    if (image != null) Image(image, contentDescription = input.name, modifier = modifier)
}
@Composable private fun WorkspaceMask(input: WorkspaceInput, revision: String, erase: Boolean, enabled: Boolean) {
    val image = remember(input.previewData) { try { input.previewData?.substringAfter(',')?.let { Base64.decode(it, Base64.DEFAULT) }?.let { BitmapFactory.decodeByteArray(it, 0, it.size)?.asImageBitmap() } } catch (_: Exception) { null } } ?: return
    Image(image, contentDescription = "Mask brush preview", modifier = Modifier.fillMaxWidth().aspectRatio(image.width.toFloat() / image.height).pointerInput(revision, erase, enabled) {
        var points = JSONArray()
        fun point(x: Float, y: Float) { if (points.length() < 128 && size.width > 0 && size.height > 0) points.put(JSONObject().put("x", (x / size.width).coerceIn(0f, 1f)).put("y", (y / size.height).coerceIn(0f, 1f))) }
        detectDragGestures(onDragStart = { points = JSONArray(); if (enabled) point(it.x, it.y) }, onDragEnd = {
            if (enabled && points.length() > 0) DesktopWorkspaceService.send(JSONObject().put("type", "workspace_action").put("action", "mask_stroke").put("revision", revision).put("value", JSONObject().put("points", points).put("erase", erase).put("radius", 0.035)))
            points = JSONArray()
        }, onDragCancel = { points = JSONArray() }, onDrag = { change, _ -> if (enabled) { change.consume(); point(change.position.x, change.position.y) } })
    })
}
@Composable private fun WorkspaceSetting(field: WorkspaceField, enabled: Boolean, apply: (Any) -> Unit) {
    val primitive = field.value.asJsonPrimitive
    if (field.readOnly == true) { Text("${field.label}: ${primitive.asString}"); return }
    if (field.options != null) {
        Text(field.label)
        field.options.forEach { option -> TextButton(enabled = enabled, onClick = { apply(option.id) }) { Text(if (option.id == primitive.asString) "✓ ${option.label}" else option.label) } }
    } else if (primitive.isBoolean) {
        Row { Switch(checked = primitive.asBoolean, enabled = enabled, onCheckedChange = { apply(it) }); Text(field.label, Modifier.padding(12.dp)) }
    } else {
        var text by remember(field.id) { mutableStateOf(primitive.asString) }
        OutlinedTextField(value = text, onValueChange = { text = it }, enabled = enabled, label = { Text(field.label) })
        TextButton(enabled = enabled, onClick = { if (primitive.isNumber) text.toDoubleOrNull()?.let(apply) else apply(text) }) { Text("Apply ${field.label}") }
    }
}
