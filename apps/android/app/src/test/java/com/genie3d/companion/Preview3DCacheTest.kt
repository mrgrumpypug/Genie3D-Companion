package com.genie3d.companion

import com.genie3d.companion.core.media.Preview3DCache
import com.genie3d.companion.core.model.Preview3DMetadata
import com.genie3d.companion.core.model.WorkspaceProtocolConstants
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.File
import java.nio.file.Files

class Preview3DCacheTest {
    private lateinit var tempDir: File
    private lateinit var cache: Preview3DCache

    @Before
    fun setUp() {
        tempDir = Files.createTempDirectory("preview3d-cache-test-").toFile()
        cache = Preview3DCache(tempDir)
    }

    @After
    fun tearDown() {
        tempDir.deleteRecursively()
    }

    @Test
    fun cacheHit_returnsExactVerifiedBytes() {
        val payload = "glTF_mock_binary_payload_12345".toByteArray()
        val meta = makeMeta("mesh_1", payload)

        assertTrue(cache.put(meta, payload))
        assertEquals(1, cache.entryCount())
        assertEquals(payload.size.toLong(), cache.totalBytes())

        val hit = cache.get(meta.sha256, meta.size)
        assertNotNull(hit)
        assertArrayEquals(payload, hit)
    }

    @Test
    fun sha256Mismatch_rejectedOnPutAndDeletedOnCorruptGet() {
        val payload = "valid-glb-bytes".toByteArray()
        val wrongHash = "a".repeat(64)
        val badMeta = Preview3DMetadata(
            id = "bad_mesh",
            revision = 1,
            sha256 = wrongHash,
            size = payload.size,
            triangles = 100
        )
        assertFalse(cache.put(badMeta, payload))
        assertEquals(0, cache.entryCount())

        val goodMeta = makeMeta("good_mesh", payload)
        assertTrue(cache.put(goodMeta, payload))
        val cachedFile = File(File(tempDir, "preview3d"), "${goodMeta.sha256}.glb")
        assertTrue(cachedFile.exists())

        // Corrupt 1 byte on disk
        val corrupted = payload.copyOf()
        corrupted[0] = (corrupted[0].toInt() xor 0x55).toByte()
        cachedFile.writeBytes(corrupted)

        assertNull(cache.get(goodMeta.sha256, goodMeta.size))
        assertFalse(cachedFile.exists())
        assertEquals(0, cache.entryCount())
    }

    @Test
    fun oversizedEntry_greaterThan3Point5MiB_isRejected() {
        val maxSize = WorkspaceProtocolConstants.PREVIEW_3D_MAX_BYTES
        val maxBytes = ByteArray(maxSize) { 0x2A }
        val maxMeta = makeMeta("max_ok", maxBytes)
        assertTrue(cache.put(maxMeta, maxBytes))

        val oversized = ByteArray(maxSize + 1) { 0x2B }
        val overMeta = makeMeta("too_big", oversized)
        assertFalse(cache.put(overMeta, oversized))
        assertFalse(cache.contains(overMeta.sha256))
    }

    @Test
    fun lruEviction_evictsOldestWhenExceeding32Entries() {
        val metas = (0 until 33).map { index ->
            val bytes = "mesh-entry-$index".toByteArray()
            makeMeta("mesh_$index", bytes) to bytes
        }

        for (i in 0 until 32) {
            assertTrue(cache.put(metas[i].first, metas[i].second))
        }
        assertEquals(32, cache.entryCount())

        // Touch entry 0 so entry 1 becomes least recently used
        assertNotNull(cache.get(metas[0].first.sha256, metas[0].first.size))

        // Insert 33rd entry -> entry 1 must be evicted while entry 0 stays
        assertTrue(cache.put(metas[32].first, metas[32].second))
        assertEquals(32, cache.entryCount())
        assertTrue(cache.contains(metas[0].first.sha256))
        assertFalse(cache.contains(metas[1].first.sha256))
        assertTrue(cache.contains(metas[32].first.sha256))
    }

    @Test
    fun lruEviction_evictsOldestWhenExceeding64MiB() {
        val chunkSize = 3_500_000
        val metas = (0 until 20).map { index ->
            val bytes = ByteArray(chunkSize) { (index + 1).toByte() }
            makeMeta("big_$index", bytes) to bytes
        }

        for ((meta, bytes) in metas) {
            assertTrue(cache.put(meta, bytes))
        }

        assertTrue(cache.totalBytes() <= Preview3DCache.MAX_TOTAL_BYTES)
        assertTrue(cache.entryCount() < 20)
        assertFalse(cache.contains(metas[0].first.sha256))
        assertTrue(cache.contains(metas[19].first.sha256))
    }

    private fun makeMeta(id: String, bytes: ByteArray): Preview3DMetadata =
        Preview3DMetadata(
            id = id,
            revision = 1,
            sha256 = Preview3DCache.sha256Hex(bytes),
            size = bytes.size,
            triangles = 1200
        )
}
