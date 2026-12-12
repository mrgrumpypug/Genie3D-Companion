package com.genie3d.companion

import com.genie3d.companion.core.model.CapturedFrameMetadata
import com.genie3d.companion.core.model.ConnectionState
import com.genie3d.companion.core.model.PairedDesktop
import com.genie3d.companion.core.model.TransferItem
import com.genie3d.companion.core.model.TransferStatus
import com.genie3d.companion.core.network.NetworkService
import com.genie3d.companion.core.network.QueueReconnectPolicy
import com.genie3d.companion.core.network.RemotePairingClient
import com.genie3d.companion.core.network.reconnectExpired
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File
import java.nio.file.Files

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class NetworkReconnectStateTest {
    @Test
    fun reconnectExpiresAtFifteenMinutes() {
        val now = 1_000_000L
        assertFalse(reconnectExpired(now - 899_999L, now))
        assertTrue(reconnectExpired(now - 900_000L, now))
        assertTrue(reconnectExpired(now + 1L, now))
        assertTrue(reconnectExpired(0L, now))
    }

    private val tempFiles = mutableListOf<File>()

    @After
    fun tearDown() {
        NetworkService.shared.setDesktop(null)
        runBlocking { NetworkService.shared.awaitRemoteHeartbeatForTest() }
        NetworkService.shared.beginNewBatch()
        NetworkService.shared.setCacheDirForTest(null)
        tempFiles.forEach { it.deleteRecursively() }
        tempFiles.clear()
    }

    @Test
    fun queueReconnectPolicy_transitionsOfflineEnqueueAndAutoResume() {
        assertEquals(
            TransferStatus.WAITING_FOR_CONNECTION,
            QueueReconnectPolicy.initialEnqueueStatus(ConnectionState.PAIRED_OFFLINE)
        )
        assertEquals(
            TransferStatus.WAITING_FOR_CONNECTION,
            QueueReconnectPolicy.initialEnqueueStatus(ConnectionState.RECONNECTING)
        )
        assertEquals(
            TransferStatus.PENDING,
            QueueReconnectPolicy.initialEnqueueStatus(ConnectionState.CONNECTED_REMOTE)
        )

        val dummyFile = createTempPhoto("sample.jpg")
        val pendingItem = TransferItem(localFile = dummyFile, filename = "a.jpg", checksumSha256 = "0".repeat(64), status = TransferStatus.PENDING)
        val uploadingItem = TransferItem(localFile = dummyFile, filename = "b.jpg", checksumSha256 = "1".repeat(64), status = TransferStatus.UPLOADING, progress = 0.5f)
        val verifiedItem = TransferItem(localFile = dummyFile, filename = "c.jpg", checksumSha256 = "2".repeat(64), status = TransferStatus.UPLOADED_AND_VERIFIED, progress = 1f)
        val pausedItem = TransferItem(localFile = dummyFile, filename = "d.jpg", checksumSha256 = "3".repeat(64), status = TransferStatus.PAUSED)

        val queue = listOf(pendingItem, uploadingItem, verifiedItem, pausedItem)
        assertTrue(QueueReconnectPolicy.onNetworkLost(queue))
        assertEquals(TransferStatus.WAITING_FOR_CONNECTION, pendingItem.status)
        assertEquals(TransferStatus.WAITING_FOR_CONNECTION, uploadingItem.status)
        assertEquals(0f, uploadingItem.progress, 0.001f)
        assertEquals(TransferStatus.UPLOADED_AND_VERIFIED, verifiedItem.status)
        assertEquals(TransferStatus.PAUSED, pausedItem.status)
        assertEquals(2, QueueReconnectPolicy.activeQueueBadgeCount(queue))

        assertTrue(QueueReconnectPolicy.onConnectionRestored(queue))
        assertEquals(TransferStatus.PENDING, pendingItem.status)
        assertEquals(TransferStatus.PENDING, uploadingItem.status)
        assertEquals(TransferStatus.UPLOADED_AND_VERIFIED, verifiedItem.status)
        assertEquals(TransferStatus.PAUSED, pausedItem.status)
    }

    @Test
    fun networkService_enqueueOfflineMarksWaitingAndNetworkLostTransitionsToReconnecting() {
        val service = NetworkService.shared
        service.setDesktop(
            PairedDesktop(
                deviceId = "dev-1",
                name = "Desktop",
                endpoint = "peer://genie3d-v1",
                fingerprint = "fp",
                token = "",
                remote = true
            )
        )
        val file = createTempPhoto("offline.jpg")
        service.enqueuePhoto(file, file.name, null)

        val queued = service.uploadQueue.value
        assertEquals(1, queued.size)
        assertEquals(TransferStatus.WAITING_FOR_CONNECTION, queued[0].status)

        service.onNetworkLostEvent()
        runBlocking { service.awaitRemoteHeartbeatForTest() }
        assertEquals(ConnectionState.RECONNECTING, service.connectionState.value)
        assertEquals(TransferStatus.WAITING_FOR_CONNECTION, service.uploadQueue.value[0].status)

        service.cancelAllTransfers()
        assertEquals(TransferStatus.CANCELLED, service.uploadQueue.value[0].status)
    }

    @Test
    fun networkService_enqueuePhotoReusesValidChecksumMetadataAndFallsBackWhenInvalid() {
        val service = NetworkService.shared
        val file = createTempPhoto("reuse-sha.jpg")
        val providedSha = "AB".repeat(32)

        service.enqueuePhoto(
            file = file,
            filename = file.name,
            metadata = CapturedFrameMetadata(
                filename = file.name,
                checksumSha256 = providedSha,
                width = 1600,
                height = 1200,
            ),
        )
        assertEquals(providedSha.lowercase(), service.uploadQueue.value.last().checksumSha256)

        service.enqueuePhoto(
            file = file,
            filename = "fallback.jpg",
            metadata = CapturedFrameMetadata(
                filename = "fallback.jpg",
                checksumSha256 = "not-a-valid-sha256",
                width = 1600,
                height = 1200,
            ),
        )
        assertEquals(service.calculateSha256(file), service.uploadQueue.value.last().checksumSha256)
    }

    @Test
    fun networkService_cancelTransfersDeletesOnlyTempUploadFilesInCacheDir() {
        val service = NetworkService.shared
        val cacheDir = Files.createTempDirectory("net-cache-test-").toFile().also { tempFiles.add(it) }
        val externalDir = Files.createTempDirectory("net-external-test-").toFile().also { tempFiles.add(it) }
        service.setCacheDirForTest(cacheDir)

        val tempUploadInCache = File(cacheDir, "upload_temp_1.jpg").apply { writeBytes(byteArrayOf(1, 2, 3)) }
        val nonTempInCache = File(cacheDir, "kept_photo.jpg").apply { writeBytes(byteArrayOf(4, 5, 6)) }
        val tempUploadOutsideCache = File(externalDir, "upload_external_1.jpg").apply { writeBytes(byteArrayOf(7, 8, 9)) }

        service.enqueuePhoto(tempUploadInCache, "a.jpg", null)
        service.enqueuePhoto(nonTempInCache, "b.jpg", null)
        service.enqueuePhoto(tempUploadOutsideCache, "c.jpg", null)

        service.cancelAllTransfers()

        assertFalse(tempUploadInCache.exists())
        assertTrue(nonTempInCache.exists())
        assertTrue(tempUploadOutsideCache.exists())
    }

    @Test
    fun remotePairingClient_pingPayloadNeverSetsDirectOnly() {
        val ping = RemotePairingClient.buildPingCommand()
        assertEquals("ping", ping.getString("type"))
        assertFalse(ping.has("directOnly"))
    }

    private fun createTempPhoto(name: String): File {
        val file = Files.createTempFile("net-test-", name).toFile()
        file.writeBytes(byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 0xD9.toByte()))
        tempFiles.add(file)
        return file
    }
}
