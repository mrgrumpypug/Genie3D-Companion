package com.genie3d.companion.core.network

import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import org.json.JSONObject
import java.io.IOException
import java.security.MessageDigest
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLContext
import javax.net.ssl.X509TrustManager
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

object PinnedHTTPS {
    suspend fun request(value: JSONObject): JSONObject {
        val url = value.getString("url").toHttpUrl()
        val pin = value.getString("pin")
        val body = value.getJSONObject("body")
        require(
            url.isHttps &&
                url.username.isEmpty() &&
                url.password.isEmpty() &&
                url.query == null &&
                url.fragment == null &&
                url.encodedPath == "/companion/v1"
        ) { "Invalid connection endpoint." }
        require(
            pin.matches(Regex("[a-f0-9]{64}")) &&
                body.getString("op") in setOf("pair", "status", "cancel", "command")
        ) { "Invalid private connection request." }

        val encoded = body.toString().toByteArray(Charsets.UTF_8)
        require(encoded.size <= 1048576) { "Connection request is too large." }

        val trust = object : X509TrustManager {
            override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()

            override fun checkClientTrusted(chain: Array<X509Certificate>, authType: String) {
                throw CertificateException("Client certificates are not used.")
            }

            override fun checkServerTrusted(chain: Array<X509Certificate>, authType: String) {
                if (chain.isEmpty()) throw CertificateException("Missing computer certificate.")
                val leaf = chain[0]
                leaf.checkValidity()
                val actual = MessageDigest.getInstance("SHA-256")
                    .digest(leaf.encoded)
                    .joinToString("") { "%02x".format(it.toInt() and 255) }
                if (actual != pin) throw CertificateException("Computer identity does not match the scanned QR.")
                // Native bootstrap certificates are self-signed; verify their signature as well as the exact pin.
                leaf.verify(leaf.publicKey)
            }
        }

        val tls = SSLContext.getInstance("TLS").apply { init(null, arrayOf(trust), null) }
        val client = OkHttpClient.Builder()
            .sslSocketFactory(tls.socketFactory, trust)
            // Exact certificate pin, not a DNS hostname, is this connection's identity.
            .hostnameVerifier { host, session ->
                host == url.host && runCatching {
                    val actual = MessageDigest.getInstance("SHA-256")
                        .digest(session.peerCertificates[0].encoded)
                    actual.joinToString("") { "%02x".format(it.toInt() and 255) } == pin
                }.getOrDefault(false)
            }
            .followRedirects(false)
            .followSslRedirects(false)
            .retryOnConnectionFailure(false)
            .callTimeout(40, TimeUnit.SECONDS)
            .build()

        val call = client.newCall(
            Request.Builder()
                .url(url)
                .post(encoded.toRequestBody("application/json".toMediaType()))
                .build()
        )
        return try {
            suspendCancellableCoroutine { continuation ->
                continuation.invokeOnCancellation { call.cancel() }
                call.enqueue(object : Callback {
                    override fun onFailure(call: Call, e: IOException) {
                        if (continuation.isActive) continuation.resumeWithException(e)
                    }

                    override fun onResponse(call: Call, response: Response) {
                        try {
                            response.use {
                                val source = it.body?.source() ?: throw IOException("Empty computer response.")
                                if (source.request(1048577L)) throw IOException("Computer returned an oversized response.")
                                val result = JSONObject(source.readUtf8())
                                if (!it.isSuccessful) {
                                    throw IOException(result.optString("error", "Computer rejected this request."))
                                }
                                if (continuation.isActive) continuation.resume(result)
                            }
                        } catch (e: Exception) {
                            if (continuation.isActive) continuation.resumeWithException(e)
                        }
                    }
                })
            }
        } finally {
            client.connectionPool.evictAll()
            client.dispatcher.executorService.shutdown()
        }
    }
}
