package com.genie3d.companion.core.media

import com.genie3d.companion.core.model.Preview3DMetadata
import com.genie3d.companion.core.model.WorkspaceProtocolConstants
import com.google.gson.Gson
import com.google.gson.reflect.TypeToken
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest

class Preview3DCache(
    cacheRootDir: File,
    private val maxEntries: Int = MAX_ENTRIES,
    private val maxTotalBytes: Long = MAX_TOTAL_BYTES,
    private val maxSingleFileBytes: Long = MAX_SINGLE_FILE_BYTES
) {
    data class CacheEntry(
        val sha256: String,
        val id: String,
        val sizeBytes: Long,
        var lastAccessMs: Long
    )

    private val dir = File(cacheRootDir, "preview3d")
    private val manifestFile = File(dir, "manifest.json")
    private val gson = Gson()
    private val lock = Any()
    private var lastMonotonicAccessMs = 0L

    init {
        if (!dir.exists()) {
            dir.mkdirs()
        }
    }

    fun get(sha256: String, expectedSize: Int? = null): ByteArray? = synchronized(lock) {
        if (!WorkspaceProtocolConstants.SHA256_HEX_REGEX.matches(sha256)) {
            return null
        }
        ensureDir()
        val target = glbFile(sha256)
        val entries = loadManifestMutable()
        if (!target.exists() || !target.isFile) {
            if (entries.removeAll { it.sha256 == sha256 }) {
                saveManifest(entries)
            }
            return null
        }

        val length = target.length()
        if (length <= 0L || length > maxSingleFileBytes || (expectedSize != null && length != expectedSize.toLong())) {
            deleteEntryFiles(sha256, entries)
            saveManifest(entries)
            return null
        }

        val bytes = try {
            target.readBytes()
        } catch (_: Exception) {
            deleteEntryFiles(sha256, entries)
            saveManifest(entries)
            return null
        }

        if (bytes.size.toLong() > maxSingleFileBytes ||
            (expectedSize != null && bytes.size != expectedSize) ||
            sha256Hex(bytes) != sha256
        ) {
            deleteEntryFiles(sha256, entries)
            saveManifest(entries)
            return null
        }

        val accessTime = nextAccessTime(entries)
        val existing = entries.firstOrNull { it.sha256 == sha256 }
        if (existing != null) {
            existing.lastAccessMs = accessTime
        } else {
            entries.add(CacheEntry(sha256 = sha256, id = sha256, sizeBytes = bytes.size.toLong(), lastAccessMs = accessTime))
            evictIfNeeded(entries)
        }
        saveManifest(entries)
        return bytes
    }

    fun put(meta: Preview3DMetadata, bytes: ByteArray): Boolean = synchronized(lock) {
        if (!WorkspaceProtocolConstants.SHA256_HEX_REGEX.matches(meta.sha256)) {
            return false
        }
        ensureDir()
        val entries = loadManifestMutable()

        if (bytes.isEmpty() ||
            bytes.size.toLong() > maxSingleFileBytes ||
            meta.size != bytes.size ||
            sha256Hex(bytes) != meta.sha256
        ) {
            deleteEntryFiles(meta.sha256, entries)
            saveManifest(entries)
            return false
        }

        val target = glbFile(meta.sha256)
        val temp = File(dir, "${meta.sha256}.glb.tmp")
        try {
            FileOutputStream(temp).use { fos ->
                fos.write(bytes)
                fos.flush()
                fos.fd.sync()
            }
            if (target.exists()) {
                target.delete()
            }
            if (!temp.renameTo(target)) {
                temp.copyTo(target, overwrite = true)
                temp.delete()
            }
        } catch (_: Exception) {
            temp.delete()
            target.delete()
            return false
        }

        val accessTime = nextAccessTime(entries)
        entries.removeAll { it.sha256 == meta.sha256 }
        entries.add(
            CacheEntry(
                sha256 = meta.sha256,
                id = meta.id,
                sizeBytes = bytes.size.toLong(),
                lastAccessMs = accessTime
            )
        )
        evictIfNeeded(entries)
        saveManifest(entries)
        return true
    }

    fun remove(sha256: String) = synchronized(lock) {
        if (!WorkspaceProtocolConstants.SHA256_HEX_REGEX.matches(sha256)) return
        ensureDir()
        val entries = loadManifestMutable()
        deleteEntryFiles(sha256, entries)
        saveManifest(entries)
    }

    fun clear() = synchronized(lock) {
        ensureDir()
        dir.listFiles()?.forEach { it.delete() }
        saveManifest(emptyList())
    }

    fun entryCount(): Int = synchronized(lock) {
        ensureDir()
        loadManifestMutable().size
    }

    fun totalBytes(): Long = synchronized(lock) {
        ensureDir()
        loadManifestMutable().sumOf { it.sizeBytes }
    }

    fun contains(sha256: String): Boolean = synchronized(lock) {
        if (!WorkspaceProtocolConstants.SHA256_HEX_REGEX.matches(sha256)) return false
        glbFile(sha256).exists() && loadManifestMutable().any { it.sha256 == sha256 }
    }

    private fun ensureDir() {
        if (!dir.exists()) {
            dir.mkdirs()
        }
    }

    private fun glbFile(sha256: String): File = File(dir, "$sha256.glb")

    private fun deleteEntryFiles(sha256: String, entries: MutableList<CacheEntry>) {
        glbFile(sha256).delete()
        File(dir, "$sha256.glb.tmp").delete()
        entries.removeAll { it.sha256 == sha256 }
    }

    private fun nextAccessTime(entries: List<CacheEntry>): Long {
        val currentMax = entries.maxOfOrNull { it.lastAccessMs } ?: 0L
        val next = maxOf(System.currentTimeMillis(), maxOf(currentMax, lastMonotonicAccessMs) + 1L)
        lastMonotonicAccessMs = next
        return next
    }

    private fun evictIfNeeded(entries: MutableList<CacheEntry>) {
        entries.removeAll { !glbFile(it.sha256).exists() }
        entries.sortBy { it.lastAccessMs }
        var total = entries.sumOf { it.sizeBytes }
        while (entries.isNotEmpty() && (entries.size > maxEntries || total > maxTotalBytes)) {
            val oldest = entries.removeAt(0)
            glbFile(oldest.sha256).delete()
            total -= oldest.sizeBytes
        }
    }

    private fun loadManifestMutable(): MutableList<CacheEntry> {
        if (!manifestFile.exists()) return mutableListOf()
        return try {
            val raw = manifestFile.readText(Charsets.UTF_8)
            val listType = object : TypeToken<List<CacheEntry>>() {}.type
            val parsed: List<CacheEntry>? = gson.fromJson(raw, listType)
            parsed?.filter {
                WorkspaceProtocolConstants.SHA256_HEX_REGEX.matches(it.sha256) &&
                    glbFile(it.sha256).exists()
            }?.toMutableList() ?: mutableListOf()
        } catch (_: Exception) {
            mutableListOf()
        }
    }

    private fun saveManifest(entries: List<CacheEntry>) {
        val temp = File(dir, "manifest.json.tmp")
        try {
            FileOutputStream(temp).use { fos ->
                fos.write(gson.toJson(entries).toByteArray(Charsets.UTF_8))
                fos.flush()
            }
            if (manifestFile.exists()) {
                manifestFile.delete()
            }
            if (!temp.renameTo(manifestFile)) {
                temp.copyTo(manifestFile, overwrite = true)
                temp.delete()
            }
        } catch (_: Exception) {
            temp.delete()
        }
    }

    companion object {
        const val MAX_ENTRIES = 32
        const val MAX_TOTAL_BYTES = 64L * 1024L * 1024L
        const val MAX_SINGLE_FILE_BYTES = 3_670_016L

        fun sha256Hex(bytes: ByteArray): String =
            MessageDigest.getInstance("SHA-256")
                .digest(bytes)
                .joinToString("") { "%02x".format(it.toInt() and 255) }
    }
}
