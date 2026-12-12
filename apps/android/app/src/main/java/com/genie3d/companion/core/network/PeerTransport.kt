package com.genie3d.companion.core.network

import android.annotation.SuppressLint
import android.content.Context
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.webkit.WebViewAssetLoader
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

// Fixed app-owned assets only. The native UI, camera and encrypted Keystore remain native.
object PeerTransport {
    private var webView: WebView? = null
    @Volatile private var locked = false
    private val ready = CompletableDeferred<Unit>()
    private val pending = ConcurrentHashMap<String, CompletableDeferred<JSONObject>>()
    @Volatile
    var onUpload: ((String, String, Double) -> Unit)? = null
    private var onNumber: ((String) -> Unit)? = null
    private val httpsScope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val httpsTasks = ConcurrentHashMap<String, Job>()

    @SuppressLint("SetJavaScriptEnabled")
    private suspend fun initialize(context: Context) = withContext(Dispatchers.Main) {
        if (webView != null) return@withContext
        val loader = WebViewAssetLoader.Builder()
            .addPathHandler("/assets/", WebViewAssetLoader.AssetsPathHandler(context.applicationContext))
            .build()
        webView = WebView(context.applicationContext).apply {
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = false
            settings.allowFileAccess = false
            settings.allowContentAccess = false
            webViewClient = object : WebViewClient() {
                override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean = true

                override fun shouldInterceptRequest(
                    view: WebView,
                    request: WebResourceRequest
                ): WebResourceResponse? =
                    loader.shouldInterceptRequest(request.url)
                        ?: if (request.url.scheme == "https" && request.url.path == "/companion/v1" && !request.isForMainFrame) {
                            null
                        } else {
                            WebResourceResponse(
                                "text/plain",
                                "utf-8",
                                403,
                                "Blocked",
                                emptyMap(),
                                ByteArrayInputStream(ByteArray(0))
                            )
                        }
            }
            addJavascriptInterface(object {
                @JavascriptInterface
                fun result(text: String) {
                    try {
                        val value = JSONObject(text)
                        when (value.optString("type")) {
                            "upload" -> post {
                                onUpload?.invoke(
                                    value.optString("uploadId"),
                                    value.optString("state"),
                                    value.optDouble("progress", 0.0)
                                )
                            }
                            "ready" -> ready.complete(Unit)
                            "sas" -> post { onNumber?.invoke(value.getString("number")) }
                            "https_cancel" -> post { httpsTasks.remove(value.getString("id"))?.cancel() }
                            "https" -> post {
                                val requestId = value.getString("id")
                                if (!locked && httpsTasks.size < 16 && !httpsTasks.containsKey(requestId)) {
                                    httpsTasks[requestId] = httpsScope.launch {
                                        var result = JSONObject()
                                        var failure = ""
                                        try {
                                            result = PinnedHTTPS.request(value)
                                        } catch (e: Exception) {
                                            failure = e.message ?: "Private connection failed."
                                        } finally {
                                            httpsTasks.remove(requestId)
                                        }
                                        evaluateJavascript(
                                            "window.geniePeer.resolveHttps(" +
                                                JSONObject.quote(requestId) + "," +
                                                result.toString() + "," +
                                                JSONObject.quote(failure) + ");",
                                            null
                                        )
                                    }
                                }
                            }
                            else -> pending.remove(value.optString("id"))?.let { waiting ->
                                if (value.has("error")) {
                                    waiting.completeExceptionally(IllegalStateException(value.getString("error")))
                                } else {
                                    waiting.complete(value.optJSONObject("result") ?: JSONObject())
                                }
                            }
                        }
                    } catch (_: Exception) {
                        // Invalid bridge data cannot enter application state.
                    }
                }
            }, "GenieNative")
            loadUrl("https://appassets.androidplatform.net/assets/peer/index.html")
        }
    }

    fun setLocked(value: Boolean) {
        val changed = locked != value
        locked = value
        if (!changed || !value) return
        httpsScope.launch {
            httpsTasks.values.forEach { it.cancel() }
            httpsTasks.clear()
            pending.values.forEach { it.completeExceptionally(IllegalStateException("Verify your device to reconnect.")) }
            pending.clear()
            if (ready.isCompleted) webView?.evaluateJavascript("window.geniePeer.execute({action: 'lock'})", null)
        }
    }

    suspend fun execute(
        context: Context,
        request: JSONObject,
        number: ((String) -> Unit)? = null
    ): JSONObject {
        val allowedWhileLocked = request.optString("action") == "forget"
        check(!locked || allowedWhileLocked) { "Verify your device to reconnect." }
        initialize(context)
        withTimeout(25000) { ready.await() }
        val id = UUID.randomUUID().toString()
        val response = CompletableDeferred<JSONObject>()
        pending[id] = response
        try {
            withContext(Dispatchers.Main) {
                check(!locked || allowedWhileLocked) { "Verify your device to reconnect." }
                if (request.optString("action") == "pair") onNumber = number
                request.put("id", id)
                webView!!.evaluateJavascript(
                    "window.geniePeer.invoke(" + JSONObject.quote(request.toString()) + ");",
                    null
                )
            }
            return withTimeout(150000) { response.await() }
        } finally {
            pending.remove(id)
            if (request.optString("action") == "pair") {
                withContext(Dispatchers.Main) { onNumber = null }
            }
        }
    }
}
