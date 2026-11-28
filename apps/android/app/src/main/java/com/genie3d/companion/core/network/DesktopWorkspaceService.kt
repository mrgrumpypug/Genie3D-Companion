package com.genie3d.companion.core.network

import com.genie3d.companion.core.media.Preview3DCache
import com.genie3d.companion.core.model.Preview3DMetadata
import com.genie3d.companion.core.model.PreviewEditPayload
import com.genie3d.companion.core.model.PreviewEditState
import com.genie3d.companion.core.model.ProjectSummary
import com.genie3d.companion.core.model.WorkspaceDocument
import com.genie3d.companion.core.model.WorkspaceMediaItem
import com.genie3d.companion.core.model.WorkspaceMediaListReply
import com.genie3d.companion.core.model.WorkspaceProjectsReply
import com.genie3d.companion.core.model.WorkspaceProtocolConstants
import com.google.gson.Gson
import com.google.gson.reflect.TypeToken
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.TimeUnit

object DesktopWorkspaceService {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val gson = Gson()
    private val lanClient = OkHttpClient.Builder()
        .connectTimeout(10, TimeUnit.SECONDS)
        .readTimeout(20, TimeUnit.SECONDS)
        .build()

    private val _workspace = MutableStateFlow<WorkspaceDocument?>(null)
    val workspace: StateFlow<WorkspaceDocument?> = _workspace

    private val _optimisticEditState = MutableStateFlow<PreviewEditState?>(null)
    val optimisticEditState: StateFlow<PreviewEditState?> = _optimisticEditState

    private val _projects = MutableStateFlow<List<ProjectSummary>>(emptyList())
    val projects: StateFlow<List<ProjectSummary>> = _projects

    private val _mediaItems = MutableStateFlow<List<WorkspaceMediaItem>>(emptyList())
    val mediaItems: StateFlow<List<WorkspaceMediaItem>> = _mediaItems

    val message = MutableStateFlow("Connect to your desktop to review its workspace.")
    val pending = MutableStateFlow(false)
    val synchronized = MutableStateFlow(false)

    private var refreshing = false
    private var deviceID: String? = null
    private var epoch = 0

    suspend fun refresh() {
        val network = NetworkService.shared
        val device = network.currentDesktop.value
        if (device == null) {
            _workspace.value = null
            _optimisticEditState.value = null
            _projects.value = emptyList()
            _mediaItems.value = emptyList()
            deviceID = null
            synchronized.value = false
            message.value = "Pair with your Genie3D desktop to review its workspace."
            return
        }
        if (!device.remote) {
            synchronized.value = false
            message.value = "This older pairing supports photo transfers. Pair with the current desktop to synchronize its workspace."
            return
        }
        if (!network.connectionState.value.isConnected) {
            synchronized.value = false
            message.value = "Connection lost. Desktop work may still be running."
            return
        }
        if (pending.value || refreshing) return
        if (deviceID != device.deviceId) {
            _workspace.value = null
            _optimisticEditState.value = null
            _projects.value = emptyList()
            _mediaItems.value = emptyList()
            deviceID = device.deviceId
        }
        val token = epoch
        refreshing = true
        try {
            val reply = RemotePairingClient.workspace(JSONObject().put("type", "workspace_get"))
            if (epoch != token || network.currentDesktop.value?.deviceId != device.deviceId) return
            val doc = gson.fromJson(reply.getJSONObject("workspace").toString(), WorkspaceDocument::class.java)
            _workspace.value = doc
            _optimisticEditState.value = doc.preview3d?.editState?.sanitized()
            synchronized.value = network.connectionState.value.isConnected
            message.value = "Synchronized with desktop."
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            synchronized.value = false
            message.value = error.message ?: "Workspace unavailable."
        } finally {
            refreshing = false
        }
    }

    fun send(command: JSONObject) {
        val current = _workspace.value ?: return
        if (!synchronized.value || pending.value || !NetworkService.shared.connectionState.value.isConnected) return
        val device = NetworkService.shared.currentDesktop.value?.deviceId
        epoch++
        pending.value = true
        message.value = "Awaiting desktop acknowledgement…"
        command
            .put("revision", command.optString("revision").ifEmpty { current.revision })
            .put("operationId", UUID.randomUUID().toString())
            .put("selectedIds", JSONArray(current.inputs.filter { it.selected }.map { it.id }))
        scope.launch {
            try {
                val reply = RemotePairingClient.workspace(command)
                if (NetworkService.shared.currentDesktop.value?.deviceId != device) return@launch
                val doc = gson.fromJson(reply.getJSONObject("workspace").toString(), WorkspaceDocument::class.java)
                _workspace.value = doc
                _optimisticEditState.value = doc.preview3d?.editState?.sanitized()
                message.value = when {
                    reply.optBoolean("conflict") ->
                        reply.optString("message", "Desktop changed. Review before applying your edit again.")
                    reply.optBoolean("pending") -> "Desktop accepted; operation is running."
                    else -> "Desktop acknowledged."
                }
            } catch (error: Exception) {
                synchronized.value = false
                message.value =
                    "${error.message} Refresh before trying again; the request may have reached desktop."
            } finally {
                pending.value = false
            }
        }
    }

    fun sendPreviewEdit(payload: PreviewEditPayload) {
        val current = _workspace.value ?: return
        if (!synchronized.value || pending.value || !NetworkService.shared.connectionState.value.isConnected) return
        val device = NetworkService.shared.currentDesktop.value?.deviceId
        val previousEditState = _optimisticEditState.value ?: current.preview3d?.editState?.sanitized()
        val nextEditState = previousEditState?.let { payload.applyOptimistically(it) }

        if (nextEditState != null) {
            _optimisticEditState.value = nextEditState
            current.preview3d?.let { p3d ->
                _workspace.value = current.copy(preview3d = p3d.copy(editState = nextEditState))
            }
        }

        epoch++
        pending.value = true
        message.value = "Syncing preview edit…"
        val command = JSONObject()
            .put("type", "workspace_action")
            .put("action", "preview_edit")
            .put("value", payload.toWireJsonString(gson))
            .put("revision", current.revision)
            .put("operationId", UUID.randomUUID().toString())
            .put("selectedIds", JSONArray(current.inputs.filter { it.selected }.map { it.id }))

        scope.launch {
            try {
                val reply = RemotePairingClient.workspace(command)
                if (NetworkService.shared.currentDesktop.value?.deviceId != device) return@launch
                val doc = gson.fromJson(reply.getJSONObject("workspace").toString(), WorkspaceDocument::class.java)
                _workspace.value = doc
                _optimisticEditState.value = doc.preview3d?.editState?.sanitized()
                message.value = when {
                    reply.optBoolean("conflict") ->
                        reply.optString("message", "Desktop changed. Review before applying your edit again.")
                    reply.optBoolean("pending") -> "Desktop accepted; operation is running."
                    else -> "Desktop acknowledged."
                }
            } catch (error: Exception) {
                if (previousEditState != null) {
                    _optimisticEditState.value = previousEditState
                    _workspace.value?.let { latest ->
                        latest.preview3d?.let { p3d ->
                            _workspace.value = latest.copy(preview3d = p3d.copy(editState = previousEditState))
                        }
                    }
                }
                synchronized.value = false
                message.value =
                    "${error.message} Refresh before trying again; the request may have reached desktop."
            } finally {
                pending.value = false
            }
        }
    }

    suspend fun fetchPreview3dBytes(
        meta: Preview3DMetadata,
        preview3DCache: Preview3DCache
    ): ByteArray = withContext(Dispatchers.IO) {
        require(meta.isValid()) { "Invalid 3D preview metadata." }
        preview3DCache.get(meta.sha256, meta.size)?.let { cached ->
            return@withContext cached
        }
        val fetched = RemotePairingClient.fetchPreview3d(meta)
        preview3DCache.put(meta, fetched)
        fetched
    }

    suspend fun fetchProjects(
        offset: Int = 0,
        limit: Int = WorkspaceProtocolConstants.WORKSPACE_LIST_DEFAULT_LIMIT,
        query: String? = null
    ): WorkspaceProjectsReply = withContext(Dispatchers.IO) {
        val device = NetworkService.shared.currentDesktop.value
            ?: error("Pair with your Genie3D desktop first.")
        val safeOffset = offset.coerceAtLeast(0)
        val safeLimit = limit.coerceIn(1, WorkspaceProtocolConstants.WORKSPACE_LIST_MAX_LIMIT)

        val parsed = if (device.remote) {
            val cmd = JSONObject()
                .put("type", "workspace_projects")
                .put("offset", safeOffset)
                .put("limit", safeLimit)
            val trimmedQuery = query?.trim()?.take(128)
            if (!trimmedQuery.isNullOrEmpty()) {
                cmd.put("query", trimmedQuery)
            }
            // IMPORTANT: workspace_projects does not return reply.workspace; dispatch via RemotePairingClient.command().
            val reply = RemotePairingClient.command(cmd)
            gson.fromJson(reply.toString(), WorkspaceProjectsReply::class.java)
                ?: WorkspaceProjectsReply()
        } else {
            val request = Request.Builder()
                .url("${device.endpoint}/api/v1/projects")
                .header("Authorization", "Bearer ${device.token}")
                .get()
                .build()
            lanClient.newCall(request).execute().use { response ->
                check(response.isSuccessful) { "Failed with status ${response.code}" }
                val body = response.body?.string() ?: "[]"
                val type = object : TypeToken<List<ProjectSummary>>() {}.type
                val list: List<ProjectSummary> = gson.fromJson(body, type) ?: emptyList()
                val sliced = list.drop(safeOffset).take(safeLimit)
                WorkspaceProjectsReply(
                    projects = sliced,
                    total = list.size,
                    offset = safeOffset,
                    limit = safeLimit,
                    hasMore = safeOffset + sliced.size < list.size
                )
            }
        }

        _projects.value = if (safeOffset == 0) {
            parsed.projects
        } else {
            (_projects.value + parsed.projects).distinctBy { it.id }
        }
        parsed
    }

    suspend fun openProject(projectId: String): WorkspaceDocument {
        val trimmed = projectId.trim()
        require(trimmed.isNotEmpty()) { "A project ID is required." }
        val current = _workspace.value
        val cmd = JSONObject()
            .put("type", "workspace_open_project")
            .put("projectId", trimmed)
            .put("operationId", UUID.randomUUID().toString())
        current?.let {
            cmd.put("revision", it.revision)
            cmd.put("selectedIds", JSONArray(it.inputs.filter { input -> input.selected }.map { input -> input.id }))
        }
        val reply = RemotePairingClient.workspace(cmd)
        val doc = gson.fromJson(reply.getJSONObject("workspace").toString(), WorkspaceDocument::class.java)
        _workspace.value = doc
        _optimisticEditState.value = doc.preview3d?.editState?.sanitized()
        synchronized.value = NetworkService.shared.connectionState.value.isConnected
        message.value = "Opened project ${doc.project.ifEmpty { trimmed }}."
        return doc
    }

    suspend fun createProject(name: String? = null, mode: String? = null): WorkspaceDocument {
        val current = _workspace.value
        val cmd = JSONObject()
            .put("type", "workspace_new_project")
            .put("operationId", UUID.randomUUID().toString())
        val trimmedName = name?.trim()?.take(128)
        if (!trimmedName.isNullOrEmpty()) {
            cmd.put("name", trimmedName)
        }
        val trimmedMode = mode?.trim()
        if (!trimmedMode.isNullOrEmpty()) {
            cmd.put("mode", trimmedMode)
        }
        current?.let {
            cmd.put("revision", it.revision)
            cmd.put("selectedIds", JSONArray(it.inputs.filter { input -> input.selected }.map { input -> input.id }))
        }
        val reply = RemotePairingClient.workspace(cmd)
        val doc = gson.fromJson(reply.getJSONObject("workspace").toString(), WorkspaceDocument::class.java)
        _workspace.value = doc
        _optimisticEditState.value = doc.preview3d?.editState?.sanitized()
        synchronized.value = NetworkService.shared.connectionState.value.isConnected
        message.value = "Created new project ${doc.project.ifEmpty { trimmedName ?: "" }}."
        return doc
    }

    suspend fun fetchMediaList(
        offset: Int = 0,
        limit: Int = WorkspaceProtocolConstants.WORKSPACE_LIST_DEFAULT_LIMIT,
        kind: String = "all",
        query: String? = null
    ): WorkspaceMediaListReply = withContext(Dispatchers.IO) {
        val safeOffset = offset.coerceAtLeast(0)
        val safeLimit = limit.coerceIn(1, WorkspaceProtocolConstants.WORKSPACE_LIST_MAX_LIMIT)
        val cmd = JSONObject()
            .put("type", "workspace_media_list")
            .put("offset", safeOffset)
            .put("limit", safeLimit)
            .put("kind", kind)
        val trimmedQuery = query?.trim()?.take(128)
        if (!trimmedQuery.isNullOrEmpty()) {
            cmd.put("query", trimmedQuery)
        }
        // IMPORTANT: workspace_media_list does not return reply.workspace; dispatch via RemotePairingClient.command().
        val reply = RemotePairingClient.command(cmd)
        val parsed = gson.fromJson(reply.toString(), WorkspaceMediaListReply::class.java)
            ?: WorkspaceMediaListReply()
        _mediaItems.value = if (safeOffset == 0) {
            parsed.items
        } else {
            (_mediaItems.value + parsed.items).distinctBy { it.id }
        }
        parsed
    }
}
