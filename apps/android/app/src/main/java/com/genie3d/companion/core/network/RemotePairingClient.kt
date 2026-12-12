package com.genie3d.companion.core.network

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import com.genie3d.companion.BuildConfig
import com.genie3d.companion.core.media.Preview3DCache
import com.genie3d.companion.core.model.PairedDesktop
import com.genie3d.companion.core.model.Preview3DMetadata
import com.genie3d.companion.core.model.UploadCompressionMetadata
import com.genie3d.companion.core.model.WorkspaceDownload
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.math.BigInteger
import java.net.URI
import java.security.AlgorithmParameters
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.MessageDigest
import java.security.SecureRandom
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec
import java.security.spec.ECParameterSpec
import java.security.spec.ECPoint
import java.security.spec.ECPublicKeySpec
import java.security.spec.PKCS8EncodedKeySpec
import java.util.UUID
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.KeyAgreement
import javax.crypto.KeyGenerator
import javax.crypto.Mac
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

object RemotePairingClient {
    private lateinit var context: Context
    private val client = OkHttpClient.Builder()
        .callTimeout(15, TimeUnit.SECONDS)
        .followRedirects(false)
        .build()
    private val store
        get() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    private const val storageAlias = "genie_remote_v2_storage"
    private val legacyTransportEnabled = false

    private fun b64(bytes: ByteArray) = Base64.encodeToString(bytes, Base64.NO_WRAP)
    private fun un64(text: String) = Base64.decode(text, Base64.DEFAULT)

    fun initialize(value: Context) {
        context = value.applicationContext
    }

    internal fun buildPingCommand(): JSONObject = JSONObject().put("type", "ping")

    internal fun attachCompressionMetadata(
        target: JSONObject,
        compressionMetadata: UploadCompressionMetadata?
    ): JSONObject {
        if (compressionMetadata == null) return target
        return target
            .put("uploadMode", compressionMetadata.uploadMode)
            .put("originalWidth", compressionMetadata.originalWidth)
            .put("originalHeight", compressionMetadata.originalHeight)
            .put("originalBytes", compressionMetadata.originalBytes)
            .put("encodedWidth", compressionMetadata.encodedWidth)
            .put("encodedHeight", compressionMetadata.encodedHeight)
            .put("encodedBytes", compressionMetadata.encodedBytes)
            .put("exifBaked", compressionMetadata.exifBaked)
    }

    internal fun preview3dMetadataToJson(meta: Preview3DMetadata): JSONObject =
        JSONObject()
            .put("id", meta.id)
            .put("revision", meta.revision)
            .put("sha256", meta.sha256)
            .put("size", meta.size)
            .put("triangles", meta.triangles)
            .put("format", meta.format)
            .apply { meta.maxEdgePx?.let { put("maxEdgePx", it) } }
            .put(
                "editState",
                JSONObject()
                    .put("pitchDeg", meta.editState.pitchDeg)
                    .put("yawDeg", meta.editState.yawDeg)
                    .put("rollDeg", meta.editState.rollDeg)
                    .put("autoLeveled", meta.editState.autoLeveled)
                    .put("textures", meta.editState.textures)
                    .put("wireframe", meta.editState.wireframe)
                    .put("spin", meta.editState.spin)
                    .put("lighting", meta.editState.lighting.wireValue)
                    .put("materialPreset", meta.editState.materialPreset.wireValue)
                    .apply { meta.editState.tintHex?.let { put("tintHex", it) } }
            )

    private fun storageKey(): SecretKey {
        (store.getKey(storageAlias, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(
                storageAlias,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
        )
        return generator.generateKey()
    }

    private fun encryptPref(key: String, record: JSONObject) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, storageKey())
        val bytes = cipher.iv + cipher.doFinal(record.toString().toByteArray(Charsets.UTF_8))
        check(
            context.getSharedPreferences("genie_remote_v2", Context.MODE_PRIVATE)
                .edit()
                .putString(key, b64(bytes))
                .commit()
        ) { "Could not remember pairing." }
    }

    private fun decryptPref(key: String): JSONObject? = try {
        val text = context.getSharedPreferences("genie_remote_v2", Context.MODE_PRIVATE)
            .getString(key, null)
        if (text == null) {
            null
        } else {
            val bytes = un64(text)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(
                Cipher.DECRYPT_MODE,
                storageKey(),
                GCMParameterSpec(128, bytes.copyOfRange(0, 12))
            )
            JSONObject(String(cipher.doFinal(bytes.copyOfRange(12, bytes.size)), Charsets.UTF_8))
        }
    } catch (_: Exception) {
        null
    }

    private fun save(record: JSONObject) = encryptPref("record", record)
    private fun load(): JSONObject? = decryptPref("record")

    private fun saveKnown(peerRecord: JSONObject) {
        val known = JSONObject()
            .put("service", peerRecord.optString("service"))
            .put("desktopPublicKey", peerRecord.optString("desktopPublicKey"))
        val pin = peerRecord.optString("tlsPin")
        if (pin.isNotEmpty()) known.put("tlsPin", pin)
        encryptPref("known", known)
    }

    private fun loadKnown(): JSONObject? {
        load()?.optJSONObject("peerRecord")?.let { peer ->
            val service = peer.optString("service")
            val desktopKey = peer.optString("desktopPublicKey")
            if (service.isNotEmpty() && desktopKey.isNotEmpty()) {
                return JSONObject()
                    .put("service", service)
                    .put("desktopPublicKey", desktopKey)
                    .apply {
                        val pin = peer.optString("tlsPin")
                        if (pin.isNotEmpty()) put("tlsPin", pin)
                    }
            }
        }
        return decryptPref("known")
    }

    fun forget() {
        if (::context.isInitialized) {
            CoroutineScope(Dispatchers.Main).launch {
                try {
                    PeerTransport.execute(context, JSONObject().put("action", "forget"))
                } catch (_: Exception) {
                }
            }
        }
        load()?.optString("alias")?.let { if (it.isNotEmpty()) store.deleteEntry(it) }
        if (::context.isInitialized) {
            context.getSharedPreferences("genie_remote_v2", Context.MODE_PRIVATE)
                .edit()
                .remove("record")
                .apply()
        }
    }

    private suspend fun request(
        service: String,
        path: String,
        token: String = "",
        body: JSONObject? = null,
        method: String? = null
    ): JSONObject = withContext(Dispatchers.IO) {
        check(legacyTransportEnabled) { "Relay transports are disabled. Pair directly with your computer again." }
        val url = URI(service)
        require(
            url.scheme == "https" &&
                url.host != null &&
                url.userInfo == null &&
                url.query == null &&
                url.fragment == null &&
                (url.path.isNullOrEmpty() || url.path == "/")
        ) { "Hosted pairing URL is not configured." }
        val builder = Request.Builder().url(service.trimEnd('/') + path)
        if (token.isNotEmpty()) builder.header("Authorization", "Bearer $token")
        builder.method(
            method ?: if (body == null) "GET" else "POST",
            body?.toString()?.toRequestBody("application/json".toMediaType())
        )
        client.newCall(builder.build()).execute().use { response ->
            val result = JSONObject(response.body?.string() ?: "{}")
            check(response.isSuccessful) { result.optString("error", "Pairing service unavailable.") }
            result
        }
    }

    private fun shared(record: JSONObject): ByteArray {
        val raw = un64(record.getString("desktopPublicKey"))
        require(raw.size == 65 && raw[0].toInt() == 4)
        val parameters = AlgorithmParameters.getInstance("EC")
            .apply { init(ECGenParameterSpec("secp256r1")) }
            .getParameterSpec(ECParameterSpec::class.java)
        val point = ECPoint(
            BigInteger(1, raw.copyOfRange(1, 33)),
            BigInteger(1, raw.copyOfRange(33, 65))
        )
        val peer = KeyFactory.getInstance("EC").generatePublic(ECPublicKeySpec(point, parameters))
        val own = KeyFactory.getInstance("EC")
            .generatePrivate(PKCS8EncodedKeySpec(un64(record.getString("privateKey"))))
        return KeyAgreement.getInstance("ECDH").run {
            init(own)
            doPhase(peer, true)
            generateSecret()
        }
    }

    private fun key(record: JSONObject, direction: String): SecretKeySpec {
        fun hmac(key: ByteArray, data: ByteArray): ByteArray =
            Mac.getInstance("HmacSHA256").run {
                init(SecretKeySpec(key, "HmacSHA256"))
                doFinal(data)
            }
        val prk = hmac(record.getString("deviceId").toByteArray(Charsets.UTF_8), shared(record))
        return SecretKeySpec(
            hmac(prk, "genie3d-v2:$direction".toByteArray(Charsets.UTF_8) + byteArrayOf(1)),
            "AES"
        )
    }

    suspend fun pair(code: String, onNumber: (String) -> Unit): PairedDesktop {
        val payload = JSONObject().put("action", "pair").put("code", code)
        loadKnown()?.let { payload.put("known", it) }
        val record = PeerTransport.execute(context, payload, onNumber)
        val service = record.optString("service")
        check((service.startsWith("direct:https://") || service == "peer://genie3d-v1") && record.has("identity"))
        save(JSONObject().put("peerRecord", record))
        if (service.startsWith("direct:https://")) saveKnown(record)
        return PairedDesktop(
            deviceId = record.getString("deviceId"),
            name = "Genie3D Desktop",
            endpoint = service,
            fingerprint = record.getString("desktopPublicKey"),
            token = "",
            remote = true
        )
    }

    @Suppress("unused")
    private suspend fun pairLegacy(code: String, onNumber: (String) -> Unit): PairedDesktop {
        if (BuildConfig.PAIRING_SERVICE_URL.isBlank()) {
            return pair(code, onNumber)
        }
        val alias = "genie_remote_" + UUID.randomUUID().toString()
        try {
            val generator = KeyPairGenerator.getInstance("EC")
            generator.initialize(ECGenParameterSpec("secp256r1"))
            val pair = generator.generateKeyPair()
            val ownPublic = pair.public as ECPublicKey
            fun fixed(value: BigInteger): ByteArray = value.toByteArray().let { raw ->
                if (raw.size >= 32) raw.copyOfRange(raw.size - 32, raw.size)
                else ByteArray(32 - raw.size) + raw
            }
            val raw = byteArrayOf(4) + fixed(ownPublic.w.affineX) + fixed(ownPublic.w.affineY)
            val reply = request(
                BuildConfig.PAIRING_SERVICE_URL,
                "/v2/requests",
                body = JSONObject()
                    .put("code", code)
                    .put("deviceName", "Companion Android")
                    .put("publicKey", b64(raw))
            )
            val id = reply.getString("requestId")
            val token = reply.getString("deviceToken")
            val record = JSONObject()
                .put("service", BuildConfig.PAIRING_SERVICE_URL)
                .put("deviceId", id)
                .put("deviceToken", token)
                .put("alias", alias)
                .put("privateKey", b64(pair.private.encoded))
                .put("desktopPublicKey", reply.getString("desktopPublicKey"))
            val digest = MessageDigest.getInstance("SHA-256")
                .digest(shared(record) + "genie3d-v2:sas:$id".toByteArray(Charsets.UTF_8))
            val number = (BigInteger(1, digest.copyOfRange(0, 4)).toLong() % 1000000)
                .toString()
                .padStart(6, '0')
            withContext(Dispatchers.Main) { onNumber(number) }
            while (System.currentTimeMillis() < reply.getLong("expiresAt")) {
                val state = request(BuildConfig.PAIRING_SERVICE_URL, "/v2/requests/$id", token)
                    .getString("status")
                if (state == "approved") {
                    save(record)
                    return PairedDesktop(
                        deviceId = id,
                        name = "Genie3D Desktop",
                        endpoint = BuildConfig.PAIRING_SERVICE_URL,
                        fingerprint = record.getString("desktopPublicKey"),
                        token = "",
                        remote = true
                    )
                }
                check(state == "pending") { "Desktop declined pairing." }
                delay(1500)
            }
            error("Pairing code expired.")
        } catch (failure: Exception) {
            store.deleteEntry(alias)
            throw failure
        }
    }

    suspend fun download(file: WorkspaceDownload): ByteArray {
        val record = load() ?: error("Secure Companion pairing is required.")
        check(record.has("peerRecord")) { "Secure Companion pairing is required." }
        val reply = PeerTransport.execute(
            context,
            JSONObject()
                .put("action", "download")
                .put("record", record.getJSONObject("peerRecord"))
                .put(
                    "download",
                    JSONObject()
                        .put("id", file.id)
                        .put("name", file.name)
                        .put("size", file.size)
                        .put("sha256", file.sha256)
                )
        )
        val bytes = un64(reply.getString("bytes"))
        check(bytes.size == file.size) { "The downloaded GLB is incomplete." }
        return bytes
    }

    suspend fun fetchPreview3d(meta: Preview3DMetadata): ByteArray {
        require(meta.isValid()) { "Invalid 3D preview metadata." }
        val record = load() ?: error("Secure Companion pairing is required.")
        check(record.has("peerRecord")) { "Secure Companion pairing is required." }
        val reply = PeerTransport.execute(
            context,
            JSONObject()
                .put("action", "preview3d")
                .put("record", record.getJSONObject("peerRecord"))
                .put("preview", preview3dMetadataToJson(meta))
        )
        val bytes = un64(reply.getString("bytes"))
        check(bytes.size == meta.size) { "The downloaded 3D preview is incomplete." }
        check(Preview3DCache.sha256Hex(bytes) == meta.sha256) {
            "The downloaded 3D preview failed checksum verification."
        }
        return bytes
    }

    suspend fun workspace(value: JSONObject): JSONObject {
        val record = load() ?: error("Pair with Companion 2.0 to synchronize the workspace.")
        check(record.has("peerRecord")) { "Pair with Companion 2.0 to synchronize the workspace." }
        return PeerTransport.execute(
            context,
            JSONObject()
                .put("action", "workspace")
                .put("record", record.getJSONObject("peerRecord"))
                .put("command", value)
        )
    }

    suspend fun command(value: JSONObject): JSONObject {
        val record = load() ?: error("Pair with Companion 2.0 to send commands.")
        return command(record, value)
    }

    suspend fun heartbeat(): Boolean = try {
        val r = load()
        r != null && command(r, buildPingCommand()).optBoolean("connected")
    } catch (_: Exception) {
        false
    }

    private suspend fun command(record: JSONObject, value: JSONObject): JSONObject {
        if (record.has("peerRecord")) {
            return PeerTransport.execute(
                context,
                JSONObject()
                    .put("action", "command")
                    .put("record", record.getJSONObject("peerRecord"))
                    .put("command", value)
            )
        }
        val id = UUID.randomUUID().toString().replace("-", "")
        val device = record.getString("deviceId")
        val service = record.getString("service")
        val token = record.getString("deviceToken")
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        val iv = ByteArray(12).also { SecureRandom().nextBytes(it) }
        cipher.init(Cipher.ENCRYPT_MODE, key(record, "request"), GCMParameterSpec(128, iv))
        cipher.updateAAD("genie3d-v2:$device:$id:request".toByteArray(Charsets.UTF_8))
        val path = "/v2/devices/$device/messages"
        value.put("sentAt", System.currentTimeMillis())
        request(
            service,
            path,
            token,
            JSONObject()
                .put("id", id)
                .put("payload", b64(iv + cipher.doFinal(value.toString().toByteArray(Charsets.UTF_8))))
        )
        val deadline = System.currentTimeMillis() + 90000
        while (System.currentTimeMillis() < deadline) {
            val reply = request(service, "$path/$id", token)
            if (!reply.isNull("payload")) {
                val bytes = un64(reply.getString("payload"))
                require(bytes.size >= 28)
                cipher.init(
                    Cipher.DECRYPT_MODE,
                    key(record, "response"),
                    GCMParameterSpec(128, bytes.copyOfRange(0, 12))
                )
                cipher.updateAAD("genie3d-v2:$device:$id:response".toByteArray(Charsets.UTF_8))
                val result = JSONObject(
                    String(cipher.doFinal(bytes.copyOfRange(12, bytes.size)), Charsets.UTF_8)
                )
                request(service, "$path/$id", token, method = "DELETE")
                check(!result.has("error")) { result.optString("error") }
                return result
            }
            delay(750)
        }
        error("Desktop did not respond. Keep Genie 3D open and try again.")
    }

    suspend fun startGeneration(transfers: List<String>): String = withContext(Dispatchers.IO) {
        val record = load() ?: error("Pair this phone again.")
        val array = JSONArray().apply { transfers.forEach { put(it) } }
        val result = command(record, JSONObject().put("type", "start_generation").put("transfers", array))
        val id = result.optString("jobId", "")
        check(id.isNotEmpty()) { "Desktop did not confirm a generation job." }
        id
    }

    suspend fun jobStatus(id: String): JSONObject = withContext(Dispatchers.IO) {
        val record = load() ?: error("Pair this phone again.")
        command(record, JSONObject().put("type", "job_status").put("jobId", id))
    }

    suspend fun controlUpload(id: String, action: String): Boolean {
        val record = load() ?: error("Pair with Companion 2.0 for transfer controls.")
        check(record.has("peerRecord")) { "Pair with Companion 2.0 for transfer controls." }
        return PeerTransport.execute(
            context,
            JSONObject()
                .put("action", "upload_control")
                .put("record", record.getJSONObject("peerRecord"))
                .put("uploadId", id)
                .put("control", action)
        ).optBoolean("applied")
    }

    suspend fun upload(
        file: File,
        name: String,
        uploadId: String = UUID.randomUUID().toString(),
        compressionMetadata: UploadCompressionMetadata? = null,
        saveToLibrary: Boolean = false,
    ): String = withContext(Dispatchers.IO) {
        val record = load() ?: error("Pair this phone again.")
        require(file.length() in 1..33554432L) { "Image must be at most 32 MiB." }
        if (record.has("peerRecord")) {
            val payload = JSONObject()
                .put("action", "upload")
                .put("uploadId", uploadId)
                .put("record", record.getJSONObject("peerRecord"))
                .put("bytes", b64(file.readBytes()))
                .put("name", name)
            if (saveToLibrary) payload.put("destination", "library")
            attachCompressionMetadata(payload, compressionMetadata)
            val receipt = PeerTransport.execute(context, payload)
            val transfer = receipt.optString("transfer", "")
            check(transfer.isNotEmpty()) { "Desktop did not verify this photo." }
            return@withContext transfer
        }
        check(!saveToLibrary) { "Pair with the current Genie3D desktop to upload to the Library." }
        val bytes = file.readBytes()
        val transfer = UUID.randomUUID().toString()
        val mime = when {
            bytes.size >= 2 && bytes[0] == 0xFF.toByte() && bytes[1] == 0xD8.toByte() -> "image/jpeg"
            bytes.size >= 8 && bytes[0] == 0x89.toByte() && bytes[1] == 0x50.toByte() -> "image/png"
            bytes.size >= 12 &&
                String(bytes, 0, 4, Charsets.US_ASCII) == "RIFF" &&
                String(bytes, 8, 4, Charsets.US_ASCII) == "WEBP" -> "image/webp"
            else -> "image/jpeg"
        }
        val begin = JSONObject()
            .put("type", "begin")
            .put("transfer", transfer)
            .put("name", name)
            .put("mime", mime)
            .put("size", bytes.size)
            .put("digest", b64(MessageDigest.getInstance("SHA-256").digest(bytes)))
        attachCompressionMetadata(begin, compressionMetadata)
        command(record, begin)
        for (offset in bytes.indices step 393216) {
            command(
                record,
                JSONObject()
                    .put("type", "chunk")
                    .put("transfer", transfer)
                    .put("offset", offset)
                    .put("bytes", b64(bytes.copyOfRange(offset, minOf(offset + 393216, bytes.size))))
            )
        }
        val receipt = command(record, JSONObject().put("type", "finish").put("transfer", transfer))
        check(receipt.optBoolean("stored") && receipt.optString("transfer") == transfer) {
            "Desktop did not confirm this photo."
        }
        transfer
    }
}
