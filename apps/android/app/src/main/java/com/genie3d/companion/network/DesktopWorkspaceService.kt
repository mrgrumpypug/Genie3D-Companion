package com.genie3d.companion.network

import com.google.gson.Gson
import com.google.gson.JsonElement
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

data class WorkspaceInput(val id: String, val name: String, val selected: Boolean, val role: String, val order: Int, val previewData: String?)
data class WorkspaceOption(val id: String, val label: String)
data class WorkspaceField(val id: String, val label: String, val value: JsonElement, val options: List<WorkspaceOption>?, val min: Double?, val max: Double?, val step: Double?, val readOnly: Boolean?)
data class WorkspaceAction(val id: String, val label: String, val enabled: Boolean, val reason: String?)
data class WorkspaceJob(val id: String, val state: String, val progress: Double?, val stage: String?, val error: String?)
data class WorkspaceDownload(val id: String, val name: String, val size: Int, val sha256: String)
data class WorkspaceDocument(val revision: String, val project: String, val mode: String, val stage: String, val prompt: String, val inputs: List<WorkspaceInput>, val fields: List<WorkspaceField>, val actions: List<WorkspaceAction>, val notice: String, val busy: Boolean, val download: WorkspaceDownload?, val job: WorkspaceJob?)
object DesktopWorkspaceService {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val _workspace = MutableStateFlow<WorkspaceDocument?>(null)
    val workspace: StateFlow<WorkspaceDocument?> = _workspace
    val message = MutableStateFlow("Connect to your desktop to review its workspace.")
    val pending = MutableStateFlow(false)
    val synchronized = MutableStateFlow(false)
    private var refreshing = false
    private var deviceID: String? = null
    private var epoch = 0
    suspend fun refresh() {
        val network = NetworkService.shared
        val device = network.currentDesktop.value
        if (device == null) { _workspace.value = null; deviceID = null; synchronized.value = false; message.value = "Pair with your Genie3D desktop to review its workspace."; return }
        if (!device.remote) { synchronized.value = false; message.value = "This older pairing supports photo transfers. Pair with the current desktop to synchronize its workspace."; return }
        if (!network.connectionState.value.isConnected) { synchronized.value = false; message.value = "Connection lost. Desktop work may still be running."; return }
        if (pending.value || refreshing) return
        if (deviceID != device.deviceId) { _workspace.value = null; deviceID = device.deviceId }
        val token = epoch
        refreshing = true
        try {
            val reply = RemotePairingClient.workspace(JSONObject().put("type", "workspace_get"))
            if (epoch != token || network.currentDesktop.value?.deviceId != device.deviceId) return
            _workspace.value = Gson().fromJson(reply.getJSONObject("workspace").toString(), WorkspaceDocument::class.java)
            synchronized.value = network.connectionState.value.isConnected
            message.value = "Synchronized with desktop."
        } catch (error: Exception) { if (error is CancellationException) throw error; synchronized.value = false; message.value = error.message ?: "Workspace unavailable." }
        finally { refreshing = false }
    }
    fun send(command: JSONObject) {
        val current = _workspace.value ?: return
        if (!synchronized.value || pending.value || !NetworkService.shared.connectionState.value.isConnected) return
        val device = NetworkService.shared.currentDesktop.value?.deviceId
        epoch++; pending.value = true; message.value = "Awaiting desktop acknowledgement…"
        command.put("revision", command.optString("revision").ifEmpty { current.revision }).put("operationId", UUID.randomUUID().toString())
            .put("selectedIds", JSONArray(current.inputs.filter { it.selected }.map { it.id }))
        scope.launch {
            try {
                val reply = RemotePairingClient.workspace(command)
                if (NetworkService.shared.currentDesktop.value?.deviceId != device) return@launch
                _workspace.value = Gson().fromJson(reply.getJSONObject("workspace").toString(), WorkspaceDocument::class.java)
                message.value = if (reply.optBoolean("conflict")) reply.optString("message", "Desktop changed. Review before applying your edit again.") else if (reply.optBoolean("pending")) "Desktop accepted; operation is running." else "Desktop acknowledged."
            } catch (error: Exception) { synchronized.value = false; message.value = "${error.message} Refresh before trying again; the request may have reached desktop." }
            finally { pending.value = false }
        }
    }
}
