package com.genie3d.companion.network

import android.os.Handler
import android.os.Looper
import com.genie3d.companion.data.*
import com.google.gson.Gson
import com.google.gson.reflect.TypeToken
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import com.genie3d.companion.storage.KeystoreHelper
import okhttp3.*
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.RequestBody.Companion.asRequestBody
import java.io.File
import java.io.FileInputStream
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit

class NetworkService private constructor() {
    companion object {
        val shared = NetworkService()
    }

    private val client = OkHttpClient.Builder()
        .connectTimeout(10, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .writeTimeout(60, TimeUnit.SECONDS)
        .build()

    private val gson = Gson()
    private val mainHandler = Handler(Looper.getMainLooper())

    private val _connectionState = MutableStateFlow(ConnectionState.UNPAIRED)
    val connectionState: StateFlow<ConnectionState> = _connectionState

    private val _currentDesktop = MutableStateFlow<PairedDesktop?>(null)
    val currentDesktop: StateFlow<PairedDesktop?> = _currentDesktop

    private val _uploadQueue = MutableStateFlow<List<TransferItem>>(emptyList())
    val uploadQueue: StateFlow<List<TransferItem>> = _uploadQueue

    private val _generationMessage = MutableStateFlow("")
    val generationMessage: StateFlow<String> = _generationMessage

    private val _generationProgress = MutableStateFlow(0f)
    val generationProgress: StateFlow<Float> = _generationProgress

    private val _generationRunning = MutableStateFlow(false)
    val generationRunning: StateFlow<Boolean> = _generationRunning

    private val verifiedTransfers = ConcurrentHashMap<String, String>()
    private var generationJob: Job? = null

    private var heartbeatRunnable: Runnable? = null
    @Volatile private var activeUploadID: String? = null
    private var isUploading = false
    private val remoteScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var persistence: KeystoreHelper? = null
    @Volatile private var remoteHeartbeatBusy = false
    fun configurePersistence(helper: KeystoreHelper) { persistence = helper }

    fun setDesktop(desktop: PairedDesktop?) {
        if (desktop == null) {
            _uploadQueue.value.filter { it.status != TransferStatus.UPLOADED_AND_VERIFIED }.forEach { it.status = TransferStatus.CANCELLED }
            triggerQueueUpdate()
            generationJob?.cancel()
            generationJob = null
            verifiedTransfers.clear()
            _generationRunning.value = false
            _generationMessage.value = ""
            _generationProgress.value = 0f
            if (_currentDesktop.value?.remote == true) RemotePairingClient.forget()
            persistence?.clearDesktop()
        } else persistence?.saveDesktop(desktop)
        _currentDesktop.value = desktop
        if (desktop != null) {
            _connectionState.value = ConnectionState.PAIRED_OFFLINE
            startConnection()
        } else {
            stopHeartbeat()
            _connectionState.value = ConnectionState.UNPAIRED
        }
    }

    fun startConnection() {
        val desktop = _currentDesktop.value ?: return
        if (desktop.remote) { startHeartbeat(); checkRemoteConnection(); return }
        _connectionState.value = ConnectionState.CONNECTING

        val request = Request.Builder()
            .url("${desktop.endpoint}/api/v1/session/heartbeat")
            .header("Authorization", "Bearer ${desktop.token}")
            .get()
            .build()

        client.newCall(request).enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                _connectionState.value = ConnectionState.PAIRED_OFFLINE
            }

            override fun onResponse(call: Call, response: Response) {
                if (response.isSuccessful) {
                    _connectionState.value = ConnectionState.CONNECTED_LOCAL
                    startHeartbeat()
                    processNextQueueItem()
                } else {
                    _connectionState.value = ConnectionState.PAIRED_OFFLINE
                }
            }
        })
    }

    private fun startHeartbeat() {
        stopHeartbeat()
        heartbeatRunnable = object : Runnable {
            override fun run() {
                val desktop = _currentDesktop.value ?: return
                if (desktop.remote) {
                    checkRemoteConnection()
                    mainHandler.postDelayed(this, 5000)
                    return
                }
                val request = Request.Builder()
                    .url("${desktop.endpoint}/api/v1/session/heartbeat")
                    .header("Authorization", "Bearer ${desktop.token}")
                    .get()
                    .build()

                client.newCall(request).enqueue(object : Callback {
                    override fun onFailure(call: Call, e: IOException) {
                        if (_connectionState.value == ConnectionState.CONNECTED_LOCAL) {
                            _connectionState.value = ConnectionState.RECONNECTING
                        }
                    }

                    override fun onResponse(call: Call, response: Response) {
                        if (response.isSuccessful) {
                            if (_connectionState.value == ConnectionState.RECONNECTING) {
                                _connectionState.value = ConnectionState.CONNECTED_LOCAL
                            }
                        } else {
                            _connectionState.value = ConnectionState.PAIRED_OFFLINE
                        }
                    }
                })
                mainHandler.postDelayed(this, 5000)
            }
        }
        mainHandler.postDelayed(heartbeatRunnable!!, 5000)
    }

    private fun stopHeartbeat() {
        heartbeatRunnable?.let { mainHandler.removeCallbacks(it) }
        heartbeatRunnable = null
    }

    private fun checkRemoteConnection() {
        val desktop = _currentDesktop.value ?: return
        if (remoteHeartbeatBusy) return
        remoteHeartbeatBusy = true
        remoteScope.launch {
            try {
                val alive = RemotePairingClient.heartbeat()
                if (_currentDesktop.value?.deviceId == desktop.deviceId) {
                    _connectionState.value = if (alive) ConnectionState.CONNECTED_REMOTE else ConnectionState.PAIRED_OFFLINE
                    if (alive) processNextQueueItem()
                }
            } finally { remoteHeartbeatBusy = false }
        }
    }

    fun startRemoteGeneration() {
        if (_generationRunning.value || _currentDesktop.value?.remote != true || !_connectionState.value.isConnected) return
        val transfers = _uploadQueue.value
            .filter { it.status == TransferStatus.UPLOADED_AND_VERIFIED }
            .mapNotNull { verifiedTransfers[it.id] }
        if (transfers.isEmpty()) {
            _generationMessage.value = "Transfer photos before starting generation."
            return
        }
        _generationRunning.value = true
        _generationProgress.value = 0f
        _generationMessage.value = "Submitting to desktop…"
        generationJob = remoteScope.launch {
            try {
                val jobId = RemotePairingClient.startGeneration(transfers)
                while (isActive) {
                    val status = RemotePairingClient.jobStatus(jobId)
                    val progress = (status.optDouble("progressPercent", 0.0) / 100.0).coerceIn(0.0, 1.0).toFloat()
                    _generationProgress.value = progress
                    val state = status.optString("state", "unknown")
                    _generationMessage.value = "Desktop generation: ${(progress * 100).toInt()}%"
                    if (state == "completed") {
                        _generationMessage.value = "Completed. Open the result on the desktop."
                        break
                    }
                    if (state == "failed" || state == "unknown") {
                        val errorText = status.optString("error", "")
                        _generationMessage.value = if (errorText.isNotEmpty()) errorText else "Progress unavailable. Check the desktop."
                        break
                    }
                    delay(3000)
                }
            } catch (failure: Exception) {
                _generationMessage.value = "${failure.message ?: "Generation failed."} Check the desktop before starting another job."
            } finally {
                _generationRunning.value = false
            }
        }
    }

    fun beginNewBatch() {
        if (isUploading || _generationRunning.value || _uploadQueue.value.any { it.status == TransferStatus.UPLOADING }) return
        _uploadQueue.value = emptyList()
        verifiedTransfers.clear()
        _generationMessage.value = ""
        _generationProgress.value = 0f
    }

    fun retryFailedTransfers() {
        var changed = false
        for (item in _uploadQueue.value) {
            if (item.status == TransferStatus.FAILED) {
                item.status = TransferStatus.PENDING
                item.errorMessage = null
                changed = true
            }
        }
        if (changed) {
            triggerQueueUpdate()
            processNextQueueItem()
        }
    }

    fun enqueuePhoto(file: File, filename: String, metadata: CapturedFrameMetadata?) {
        val sha256 = calculateSha256(file)
        val item = TransferItem(
            localFile = file,
            filename = filename,
            checksumSha256 = sha256,
            metadata = metadata
        )
        val currentList = _uploadQueue.value.toMutableList()
        currentList.add(item)
        _uploadQueue.value = currentList
        processNextQueueItem()
    }

    fun controlTransfer(id: String, action: String) {
        val item = _uploadQueue.value.firstOrNull { it.id == id } ?: return
        if (_currentDesktop.value?.remote != true || item.status in listOf(TransferStatus.IMPORTING, TransferStatus.UPLOADED_AND_VERIFIED, TransferStatus.CANCELLED)) return
        val active = activeUploadID == id || (isUploading && item.status == TransferStatus.UPLOADING)
        if (!active) {
            item.status = when(action) { "cancel" -> TransferStatus.CANCELLED; "pause" -> TransferStatus.PAUSED; else -> TransferStatus.PENDING }
            triggerQueueUpdate(); processNextQueueItem(); return
        }
        remoteScope.launch {
            try {
                if (!RemotePairingClient.controlUpload(id, action) || item.status in listOf(TransferStatus.IMPORTING, TransferStatus.CANCELLED, TransferStatus.UPLOADED_AND_VERIFIED)) return@launch
                item.status = when(action) { "cancel" -> TransferStatus.CANCELLED; "pause" -> TransferStatus.PAUSED; else -> TransferStatus.UPLOADING }
            } catch (failure: Exception) { item.errorMessage = failure.message }
            finally { triggerQueueUpdate() }
        }
    }
    fun cancelAllTransfers() {
        val active = activeUploadID
        _uploadQueue.value.filter { it.id != active && it.status in listOf(TransferStatus.PENDING, TransferStatus.PAUSED, TransferStatus.FAILED) }.forEach { it.status = TransferStatus.CANCELLED }
        triggerQueueUpdate(); if (active != null) controlTransfer(active, "cancel")
    }

    fun processNextQueueItem() {
        if (isUploading) return
        val desktop = _currentDesktop.value ?: return
        if (!_connectionState.value.isConnected) return

        val item = _uploadQueue.value.firstOrNull { it.status == TransferStatus.PENDING } ?: return
        isUploading = true
        activeUploadID = if (desktop.remote) item.id else null
        item.status = TransferStatus.UPLOADING
        triggerQueueUpdate()

        if (desktop.remote) {
            remoteScope.launch {
                try {
                    activeUploadID = item.id
                    PeerTransport.onUpload = { id, state, progress ->
                        _uploadQueue.value.firstOrNull { it.id == id && it.status != TransferStatus.CANCELLED }?.let { current ->
                            if (state == "importing") current.status = TransferStatus.IMPORTING
                            current.progress = (progress / 100).toFloat().coerceIn(0f, 1f); triggerQueueUpdate()
                        }
                    }
                    val transfer = RemotePairingClient.upload(item.localFile, item.filename, item.id)
                    if (_currentDesktop.value?.deviceId != desktop.deviceId) return@launch
                    verifiedTransfers[item.id] = transfer
                    item.status = TransferStatus.UPLOADED_AND_VERIFIED
                    item.progress = 1.0f
                } catch (failure: Exception) {
                    if (item.status != TransferStatus.CANCELLED) item.status = TransferStatus.FAILED
                    item.errorMessage = if (item.status == TransferStatus.CANCELLED) null else failure.message
                } finally {
                    if (activeUploadID == item.id) activeUploadID = null
                    isUploading = false
                    triggerQueueUpdate()
                    processNextQueueItem()
                }
            }
            return
        }

        val mediaType = "image/jpeg".toMediaTypeOrNull()
        val body = item.localFile.asRequestBody(mediaType)

        val request = Request.Builder()
            .url("${desktop.endpoint}/api/v1/capture-sessions/default/images")
            .header("Authorization", "Bearer ${desktop.token}")
            .header("x-genie-photo-id", item.id)
            .header("x-genie-filename", item.filename)
            .header("x-genie-checksum-sha256", item.checksumSha256)
            .post(body)
            .build()

        client.newCall(request).enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                item.status = TransferStatus.FAILED
                item.errorMessage = e.message
                isUploading = false
                triggerQueueUpdate()
                processNextQueueItem()
            }

            override fun onResponse(call: Call, response: Response) {
                if (response.isSuccessful) {
                    item.status = TransferStatus.UPLOADED_AND_VERIFIED
                    item.progress = 1.0f
                } else {
                    item.status = TransferStatus.FAILED
                    item.errorMessage = "Desktop error: ${response.code}"
                }
                isUploading = false
                triggerQueueUpdate()
                processNextQueueItem()
            }
        })
    }

    private fun triggerQueueUpdate() {
        _uploadQueue.value = ArrayList(_uploadQueue.value)
    }

    fun calculateSha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        FileInputStream(file).use { fis ->
            val buffer = ByteArray(8192)
            var bytesRead: Int
            while (fis.read(buffer).also { bytesRead = it } != -1) {
                digest.update(buffer, 0, bytesRead)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    fun fetchProjects(onSuccess: (List<ProjectSummary>) -> Unit, onError: (String) -> Unit) {
        val desktop = _currentDesktop.value ?: return
        if (desktop.remote) { onSuccess(emptyList()); return }
        val request = Request.Builder()
            .url("${desktop.endpoint}/api/v1/projects")
            .header("Authorization", "Bearer ${desktop.token}")
            .get()
            .build()

        client.newCall(request).enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                onError(e.message ?: "Failed to fetch projects")
            }

            override fun onResponse(call: Call, response: Response) {
                if (response.isSuccessful) {
                    val body = response.body?.string() ?: "[]"
                    val type = object : TypeToken<List<ProjectSummary>>() {}.type
                    val list: List<ProjectSummary> = gson.fromJson(body, type)
                    onSuccess(list)
                } else {
                    onError("Failed with status ${response.code}")
                }
            }
        })
    }
}
