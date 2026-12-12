package com.genie3d.companion.core.network

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Handler
import android.os.Looper
import com.genie3d.companion.core.media.ImageGeometry
import com.genie3d.companion.core.model.CapturedFrameMetadata
import com.genie3d.companion.core.model.ConnectionState
import com.genie3d.companion.core.model.PairedDesktop
import com.genie3d.companion.core.model.ProjectSummary
import com.genie3d.companion.core.model.TransferItem
import com.genie3d.companion.core.model.TransferStatus
import com.genie3d.companion.core.model.UploadCompressionMetadata
import com.genie3d.companion.core.model.WorkspaceProtocolConstants
import com.genie3d.companion.core.storage.KeystoreHelper
import com.google.gson.Gson
import com.google.gson.reflect.TypeToken
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.asRequestBody
import okhttp3.Response
import java.io.File
import java.io.FileInputStream
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit

/**
 * Pure testable state policy for transfer queue pausing/resuming across network loss & reconnect.
 */
object QueueReconnectPolicy {
    const val INITIAL_BACKOFF_MS = 1000L
    const val MAX_BACKOFF_MS = 30_000L

    fun initialEnqueueStatus(connectionState: ConnectionState): TransferStatus =
        if (connectionState.isConnected) TransferStatus.PENDING else TransferStatus.WAITING_FOR_CONNECTION

    fun onNetworkLost(items: List<TransferItem>): Boolean {
        var changed = false
        for (item in items) {
            if (item.status == TransferStatus.PENDING || item.status == TransferStatus.UPLOADING) {
                item.status = TransferStatus.WAITING_FOR_CONNECTION
                item.progress = 0f
                item.errorMessage = null
                changed = true
            }
        }
        return changed
    }

    fun onConnectionRestored(items: List<TransferItem>): Boolean {
        var changed = false
        for (item in items) {
            if (item.status == TransferStatus.WAITING_FOR_CONNECTION) {
                item.status = TransferStatus.PENDING
                item.errorMessage = null
                changed = true
            }
        }
        return changed
    }

    fun activeQueueBadgeCount(items: List<TransferItem>): Int =
        items.count {
            it.status == TransferStatus.PENDING ||
                it.status == TransferStatus.WAITING_FOR_CONNECTION ||
                it.status == TransferStatus.UPLOADING ||
                it.status == TransferStatus.IMPORTING
        }

    fun nextBackoffMs(currentBackoffMs: Long): Long {
        val base = if (currentBackoffMs < INITIAL_BACKOFF_MS) INITIAL_BACKOFF_MS else currentBackoffMs
        return (base * 2L).coerceAtMost(MAX_BACKOFF_MS)
    }
}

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
    private val mainHandler by lazy { Handler(Looper.getMainLooper()) }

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
    @Volatile
    private var activeUploadID: String? = null
    @Volatile
    private var isUploading = false
    private val remoteScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var persistence: KeystoreHelper? = null
    @Volatile
    private var remoteHeartbeatBusy = false
    @Volatile
    private var remoteHeartbeatJob: Job? = null
    @Volatile
    private var networkAvailable = true
    @Volatile
    private var connectionEpoch = 0L
    @Volatile
    private var appCacheDir: File? = null

    private var connectivityManager: ConnectivityManager? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    @Volatile
    private var reconnectBackoffMs: Long = QueueReconnectPolicy.INITIAL_BACKOFF_MS

    private val _needsReconnectVerification = MutableStateFlow(false)
    val needsReconnectVerification: StateFlow<Boolean> = _needsReconnectVerification
    @Volatile private var desktopConnectionAuthorized = true
    @Volatile private var verificationEnabled = false
    @Volatile private var lastDesktopContact = System.currentTimeMillis()
    @Volatile private var backgroundedAt = 0L

    fun markBackgrounded() {
        backgroundedAt = System.currentTimeMillis()
    }

    fun authorizeDesktopConnection(allowed: Boolean, expires: Boolean) {
        verificationEnabled = expires
        if (allowed) {
            if (!desktopConnectionAuthorized) lastDesktopContact = System.currentTimeMillis()
            desktopConnectionAuthorized = true
            backgroundedAt = 0L
            _needsReconnectVerification.value = false
            PeerTransport.setLocked(false)
        } else {
            desktopConnectionAuthorized = false
            connectionEpoch++
            stopHeartbeat()
            if (_currentDesktop.value != null) _connectionState.value = ConnectionState.PAIRED_OFFLINE
            PeerTransport.setLocked(true)
        }
    }

    private fun permitsConnection(): Boolean {
        if (!desktopConnectionAuthorized) return false
        val background = backgroundedAt
        if (verificationEnabled && (reconnectExpired(lastDesktopContact) || (background != 0L && reconnectExpired(background)))) {
            authorizeDesktopConnection(allowed = false, expires = true)
            _needsReconnectVerification.value = true
            return false
        }
        return true
    }

    fun configurePersistence(helper: KeystoreHelper) {
        persistence = helper
    }

    fun registerNetworkMonitor(context: Context) {
        val appContext = context.applicationContext
        appCacheDir = appContext.cacheDir
        if (networkCallback != null) return
        val cm = appContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
        connectivityManager = cm
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                onNetworkRestoredEvent()
            }

            override fun onCapabilitiesChanged(network: Network, networkCapabilities: NetworkCapabilities) {
                val hasInternet = networkCapabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                val validated = networkCapabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
                if (hasInternet && validated) {
                    onNetworkRestoredEvent()
                }
            }

            override fun onLost(network: Network) {
                val active = cm.activeNetwork
                val activeCaps = if (active != null) cm.getNetworkCapabilities(active) else null
                val stillConnected = activeCaps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true
                if (!stillConnected) {
                    onNetworkLostEvent()
                }
            }
        }
        networkCallback = callback
        val request = NetworkRequest.Builder()
            .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .build()
        cm.registerNetworkCallback(request, callback)
    }

    fun unregisterNetworkMonitor() {
        val cb = networkCallback ?: return
        try {
            connectivityManager?.unregisterNetworkCallback(cb)
        } catch (_: Exception) {
        } finally {
            networkCallback = null
        }
    }

    internal fun onNetworkRestoredEvent() {
        networkAvailable = true
        connectionEpoch++
        reconnectBackoffMs = QueueReconnectPolicy.INITIAL_BACKOFF_MS
        val desktop = _currentDesktop.value ?: return
        if (!permitsConnection()) return
        if (!_connectionState.value.isConnected) {
            _connectionState.value = ConnectionState.RECONNECTING
            startConnection()
        } else {
            onConnectionEstablished(desktop)
        }
    }

    internal fun onNetworkLostEvent() {
        networkAvailable = false
        connectionEpoch++
        if (_currentDesktop.value != null) {
            _connectionState.value = ConnectionState.RECONNECTING
        }
        isUploading = false
        activeUploadID = null
        if (QueueReconnectPolicy.onNetworkLost(_uploadQueue.value)) {
            triggerQueueUpdate()
        }
    }

    fun setDesktop(desktop: PairedDesktop?) {
        connectionEpoch++
        if (desktop == null) {
            networkAvailable = true
            _uploadQueue.value
                .filter { it.status != TransferStatus.UPLOADED_AND_VERIFIED }
                .forEach { item ->
                    item.status = TransferStatus.CANCELLED
                    cleanupTemporaryUploadFile(item)
                }
            triggerQueueUpdate()
            generationJob?.cancel()
            generationJob = null
            verifiedTransfers.clear()
            _generationRunning.value = false
            _generationMessage.value = ""
            _generationProgress.value = 0f
            if (_currentDesktop.value?.remote == true) RemotePairingClient.forget()
            persistence?.clearDesktop()
        } else {
            lastDesktopContact = System.currentTimeMillis()
            persistence?.saveDesktop(desktop)
        }
        _currentDesktop.value = desktop
        reconnectBackoffMs = QueueReconnectPolicy.INITIAL_BACKOFF_MS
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
        if (!permitsConnection()) return
        val startEpoch = connectionEpoch
        if (desktop.remote) {
            startHeartbeat()
            checkRemoteConnection()
            return
        }
        _connectionState.value = ConnectionState.CONNECTING

        val request = Request.Builder()
            .url("${desktop.endpoint}/api/v1/session/heartbeat")
            .header("Authorization", "Bearer ${desktop.token}")
            .get()
            .build()

        client.newCall(request).enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                if (desktopConnectionAuthorized && startEpoch == connectionEpoch && _currentDesktop.value?.deviceId == desktop.deviceId) {
                    _connectionState.value = ConnectionState.PAIRED_OFFLINE
                }
            }

            override fun onResponse(call: Call, response: Response) {
                response.use {
                    if (!desktopConnectionAuthorized || startEpoch != connectionEpoch || _currentDesktop.value?.deviceId != desktop.deviceId) return
                    if (it.isSuccessful) {
                        lastDesktopContact = System.currentTimeMillis()
                        reconnectBackoffMs = QueueReconnectPolicy.INITIAL_BACKOFF_MS
                        _connectionState.value = ConnectionState.CONNECTED_LOCAL
                        startHeartbeat()
                        onConnectionEstablished(desktop)
                    } else {
                        _connectionState.value = ConnectionState.PAIRED_OFFLINE
                    }
                }
            }
        })
    }

    private fun onConnectionEstablished(desktop: PairedDesktop) {
        if (QueueReconnectPolicy.onConnectionRestored(_uploadQueue.value)) {
            triggerQueueUpdate()
        }
        processNextQueueItem()
        if (desktop.remote) {
            remoteScope.launch {
                runCatching { DesktopWorkspaceService.refresh() }
            }
        }
    }

    private fun startHeartbeat() {
        stopHeartbeat()
        heartbeatRunnable = object : Runnable {
            override fun run() {
                val desktop = _currentDesktop.value ?: return
                if (!permitsConnection()) return
                val startEpoch = connectionEpoch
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
                        if (desktopConnectionAuthorized && startEpoch == connectionEpoch && _connectionState.value == ConnectionState.CONNECTED_LOCAL) {
                            _connectionState.value = ConnectionState.RECONNECTING
                            if (QueueReconnectPolicy.onNetworkLost(_uploadQueue.value)) {
                                triggerQueueUpdate()
                            }
                        }
                    }

                    override fun onResponse(call: Call, response: Response) {
                        response.use {
                            if (!desktopConnectionAuthorized || startEpoch != connectionEpoch) return
                            if (it.isSuccessful) {
                                lastDesktopContact = System.currentTimeMillis()
                                val wasDisconnected = !_connectionState.value.isConnected
                                _connectionState.value = ConnectionState.CONNECTED_LOCAL
                                if (wasDisconnected) {
                                    onConnectionEstablished(desktop)
                                }
                            } else {
                                _connectionState.value = ConnectionState.PAIRED_OFFLINE
                            }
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
        if (remoteHeartbeatBusy || !permitsConnection()) return
        remoteHeartbeatBusy = true
        val startEpoch = connectionEpoch
        remoteHeartbeatJob = remoteScope.launch {
            try {
                val alive = RemotePairingClient.heartbeat()
                if (desktopConnectionAuthorized && _currentDesktop.value?.deviceId == desktop.deviceId) {
                    if (alive) {
                        if (startEpoch != connectionEpoch) return@launch
                        lastDesktopContact = System.currentTimeMillis()
                        reconnectBackoffMs = QueueReconnectPolicy.INITIAL_BACKOFF_MS
                        val wasDisconnected = !_connectionState.value.isConnected
                        _connectionState.value = ConnectionState.CONNECTED_REMOTE
                        if (wasDisconnected || _uploadQueue.value.any { it.status == TransferStatus.WAITING_FOR_CONNECTION }) {
                            onConnectionEstablished(desktop)
                        } else {
                            processNextQueueItem()
                        }
                    } else {
                        reconnectBackoffMs = QueueReconnectPolicy.nextBackoffMs(reconnectBackoffMs)
                        val networkLossRecorded = !networkAvailable || startEpoch != connectionEpoch
                        if (!networkLossRecorded) {
                            _connectionState.value = ConnectionState.PAIRED_OFFLINE
                        }
                    }
                }
            } finally {
                remoteHeartbeatBusy = false
            }
        }
    }

    internal suspend fun awaitRemoteHeartbeatForTest() {
        remoteHeartbeatJob?.join()
    }

    internal fun setCacheDirForTest(dir: File?) {
        appCacheDir = dir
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
                    val progress = (status.optDouble("progressPercent", 0.0) / 100.0)
                        .coerceIn(0.0, 1.0)
                        .toFloat()
                    _generationProgress.value = progress
                    val state = status.optString("state", "unknown")
                    _generationMessage.value = "Desktop generation: ${(progress * 100).toInt()}%"
                    if (state == "completed") {
                        _generationMessage.value = "Completed. Open the result on the desktop."
                        break
                    }
                    if (state == "failed" || state == "unknown") {
                        val errorText = status.optString("error", "")
                        _generationMessage.value = if (errorText.isNotEmpty()) {
                            errorText
                        } else {
                            "Progress unavailable. Check the desktop."
                        }
                        break
                    }
                    delay(3000)
                }
            } catch (failure: Exception) {
                _generationMessage.value =
                    "${failure.message ?: "Generation failed."} Check the desktop before starting another job."
            } finally {
                _generationRunning.value = false
            }
        }
    }

    fun beginNewBatch() {
        if (isUploading || _generationRunning.value || _uploadQueue.value.any { it.status == TransferStatus.UPLOADING }) {
            return
        }
        _uploadQueue.value = emptyList()
        verifiedTransfers.clear()
        _generationMessage.value = ""
        _generationProgress.value = 0f
    }

    fun retryFailedTransfers() {
        var changed = false
        val targetStatus = QueueReconnectPolicy.initialEnqueueStatus(_connectionState.value)
        for (item in _uploadQueue.value) {
            if (item.status == TransferStatus.FAILED) {
                item.status = targetStatus
                item.errorMessage = null
                changed = true
            }
        }
        if (changed) {
            triggerQueueUpdate()
            processNextQueueItem()
        }
    }

    fun enqueuePhoto(
        file: File,
        filename: String,
        metadata: CapturedFrameMetadata?,
        compressionMetadata: UploadCompressionMetadata? = null,
        saveToLibrary: Boolean = false,
    ) {
        val candidateSha = metadata?.checksumSha256?.lowercase()
        val sha256 = if (candidateSha != null && WorkspaceProtocolConstants.SHA256_HEX_REGEX.matches(candidateSha)) {
            candidateSha
        } else {
            calculateSha256(file)
        }
        val initialStatus = QueueReconnectPolicy.initialEnqueueStatus(_connectionState.value)
        val item = TransferItem(
            localFile = file,
            filename = filename,
            checksumSha256 = sha256,
            status = initialStatus,
            metadata = metadata,
            compressionMetadata = compressionMetadata,
            saveToLibrary = saveToLibrary,
        )
        val currentList = _uploadQueue.value.toMutableList()
        currentList.add(item)
        _uploadQueue.value = currentList
        if (initialStatus == TransferStatus.PENDING) {
            processNextQueueItem()
        }
    }

    fun controlTransfer(id: String, action: String) {
        val item = _uploadQueue.value.firstOrNull { it.id == id } ?: return
        if (_currentDesktop.value?.remote != true ||
            item.status in listOf(
                TransferStatus.IMPORTING,
                TransferStatus.UPLOADED_AND_VERIFIED,
                TransferStatus.CANCELLED
            )
        ) {
            return
        }
        val active = activeUploadID == id || (isUploading && item.status == TransferStatus.UPLOADING)
        if (!active) {
            item.status = when (action) {
                "cancel" -> TransferStatus.CANCELLED
                "pause" -> TransferStatus.PAUSED
                else -> QueueReconnectPolicy.initialEnqueueStatus(_connectionState.value)
            }
            if (item.status == TransferStatus.CANCELLED) {
                cleanupTemporaryUploadFile(item)
            }
            triggerQueueUpdate()
            processNextQueueItem()
            return
        }
        remoteScope.launch {
            try {
                if (!RemotePairingClient.controlUpload(id, action) ||
                    item.status in listOf(
                        TransferStatus.IMPORTING,
                        TransferStatus.CANCELLED,
                        TransferStatus.UPLOADED_AND_VERIFIED
                    )
                ) {
                    return@launch
                }
                item.status = when (action) {
                    "cancel" -> TransferStatus.CANCELLED
                    "pause" -> TransferStatus.PAUSED
                    else -> TransferStatus.UPLOADING
                }
                if (item.status == TransferStatus.CANCELLED && !isUploading) {
                    cleanupTemporaryUploadFile(item)
                }
            } catch (failure: Exception) {
                item.errorMessage = failure.message
            } finally {
                triggerQueueUpdate()
            }
        }
    }

    fun cancelAllTransfers() {
        val active = activeUploadID
        _uploadQueue.value
            .filter {
                it.id != active && it.status in listOf(
                    TransferStatus.PENDING,
                    TransferStatus.WAITING_FOR_CONNECTION,
                    TransferStatus.PAUSED,
                    TransferStatus.FAILED
                )
            }
            .forEach { item ->
                item.status = TransferStatus.CANCELLED
                cleanupTemporaryUploadFile(item)
            }
        triggerQueueUpdate()
        if (active != null) controlTransfer(active, "cancel")
    }

    fun processNextQueueItem() {
        if (isUploading) return
        val desktop = _currentDesktop.value ?: return
        if (!_connectionState.value.isConnected || !permitsConnection()) return

        if (QueueReconnectPolicy.onConnectionRestored(_uploadQueue.value)) {
            triggerQueueUpdate()
        }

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
                        _uploadQueue.value
                            .firstOrNull { it.id == id && it.status != TransferStatus.CANCELLED }
                            ?.let { current ->
                                if (state == "importing") current.status = TransferStatus.IMPORTING
                                current.progress = (progress / 100.0).toFloat().coerceIn(0f, 1f)
                                triggerQueueUpdate()
                            }
                    }
                    val transfer = RemotePairingClient.upload(
                        file = item.localFile,
                        name = item.filename,
                        uploadId = item.id,
                        compressionMetadata = item.compressionMetadata,
                        saveToLibrary = item.saveToLibrary,
                    )
                    if (_currentDesktop.value?.deviceId != desktop.deviceId) return@launch
                    if (!item.saveToLibrary) verifiedTransfers[item.id] = transfer
                    item.status = TransferStatus.UPLOADED_AND_VERIFIED
                    item.progress = 1.0f
                } catch (failure: Exception) {
                    if (!_connectionState.value.isConnected && item.status != TransferStatus.CANCELLED) {
                        item.status = TransferStatus.WAITING_FOR_CONNECTION
                        item.progress = 0f
                        item.errorMessage = null
                    } else {
                        if (item.status != TransferStatus.CANCELLED) item.status = TransferStatus.FAILED
                        item.errorMessage = if (item.status == TransferStatus.CANCELLED) null else failure.message
                    }
                } finally {
                    if (item.status == TransferStatus.UPLOADED_AND_VERIFIED || item.status == TransferStatus.CANCELLED) {
                        cleanupTemporaryUploadFile(item)
                    }
                    if (activeUploadID == item.id) activeUploadID = null
                    isUploading = false
                    triggerQueueUpdate()
                    processNextQueueItem()
                }
            }
            return
        }

        if (item.saveToLibrary) {
            item.status = TransferStatus.FAILED
            item.errorMessage = "Pair with the current Genie3D desktop to upload to the Library."
            isUploading = false
            triggerQueueUpdate()
            processNextQueueItem()
            return
        }
        val mime = detectFileMimeType(item.localFile)
        val mediaType = mime.toMediaTypeOrNull()
        val body = item.localFile.asRequestBody(mediaType)

        val requestBuilder = Request.Builder()
            .url("${desktop.endpoint}/api/v1/capture-sessions/default/images")
            .header("Authorization", "Bearer ${desktop.token}")
            .header("x-genie-photo-id", item.id)
            .header("x-genie-filename", item.filename)
            .header("x-genie-checksum-sha256", item.checksumSha256)

        item.compressionMetadata?.let { meta ->
            requestBuilder
                .header("x-genie-upload-mode", meta.uploadMode)
                .header("x-genie-original-width", meta.originalWidth.toString())
                .header("x-genie-original-height", meta.originalHeight.toString())
                .header("x-genie-original-bytes", meta.originalBytes.toString())
                .header("x-genie-encoded-width", meta.encodedWidth.toString())
                .header("x-genie-encoded-height", meta.encodedHeight.toString())
                .header("x-genie-encoded-bytes", meta.encodedBytes.toString())
                .header("x-genie-exif-baked", meta.exifBaked.toString())
        }

        client.newCall(requestBuilder.post(body).build()).enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                if (!_connectionState.value.isConnected) {
                    item.status = TransferStatus.WAITING_FOR_CONNECTION
                    item.progress = 0f
                    item.errorMessage = null
                } else {
                    item.status = TransferStatus.FAILED
                    item.errorMessage = e.message
                }
                isUploading = false
                triggerQueueUpdate()
                processNextQueueItem()
            }

            override fun onResponse(call: Call, response: Response) {
                response.use {
                    if (it.isSuccessful) {
                        item.status = TransferStatus.UPLOADED_AND_VERIFIED
                        item.progress = 1.0f
                    } else {
                        item.status = TransferStatus.FAILED
                        item.errorMessage = "Desktop error: ${it.code}"
                    }
                    if (item.status == TransferStatus.UPLOADED_AND_VERIFIED || item.status == TransferStatus.CANCELLED) {
                        cleanupTemporaryUploadFile(item)
                    }
                    isUploading = false
                    triggerQueueUpdate()
                    processNextQueueItem()
                }
            }
        })
    }

    private fun cleanupTemporaryUploadFile(item: TransferItem) {
        val file = item.localFile
        if (!file.name.startsWith("upload_")) return
        val cacheDir = appCacheDir
        val isInsideCacheDir = if (cacheDir != null) {
            runCatching {
                val cacheRoot = cacheDir.canonicalPath
                val filePath = file.canonicalPath
                filePath == cacheRoot || filePath.startsWith(cacheRoot + File.separator)
            }.getOrDefault(false)
        } else {
            file.parentFile?.name == "cache"
        }
        if (isInsideCacheDir) {
            runCatching { file.delete() }
        }
    }

    private fun detectFileMimeType(file: File): String {
        val header = ByteArray(16)
        val count = runCatching {
            FileInputStream(file).use { fis -> fis.read(header).coerceAtLeast(0) }
        }.getOrDefault(0)
        return ImageGeometry.detectMimeType(header.copyOf(count)) ?: "image/jpeg"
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
        if (desktop.remote) {
            remoteScope.launch {
                try {
                    val reply = DesktopWorkspaceService.fetchProjects()
                    onSuccess(reply.projects)
                } catch (e: Exception) {
                    onError(e.message ?: "Failed to fetch projects")
                }
            }
            return
        }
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
                response.use {
                    if (it.isSuccessful) {
                        val body = it.body?.string() ?: "[]"
                        val type = object : TypeToken<List<ProjectSummary>>() {}.type
                        val list: List<ProjectSummary> = gson.fromJson(body, type)
                        onSuccess(list)
                    } else {
                        onError("Failed with status ${it.code}")
                    }
                }
            }
        })
    }
}

internal fun reconnectExpired(since: Long, now: Long = System.currentTimeMillis()): Boolean {
    val age = now - since
    return since == 0L || age < 0L || age >= 15 * 60 * 1000L
}
