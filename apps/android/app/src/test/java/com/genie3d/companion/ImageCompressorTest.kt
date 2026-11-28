package com.genie3d.companion

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import androidx.exifinterface.media.ExifInterface
import com.genie3d.companion.core.media.ImageCompressor
import com.genie3d.companion.core.media.ImageGeometry
import com.genie3d.companion.core.model.PhotoUploadQuality
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File
import java.io.FileOutputStream
import java.nio.file.Files
import kotlin.math.abs

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class ImageCompressorTest {
    private lateinit var tempDir: File
    private lateinit var cacheDir: File

    @Before
    fun setUp() {
        tempDir = Files.createTempDirectory("img-comp-test-").toFile()
        cacheDir = File(tempDir, "cache").apply { mkdirs() }
    }

    @After
    fun tearDown() {
        tempDir.deleteRecursively()
    }

    @Test
    fun computeScaledDimensions_preservesAspectAndNeverUpscales() {
        assertEquals(1600 to 1200, ImageGeometry.computeScaledDimensions(4032, 3024, 1600))
        assertEquals(1200 to 1600, ImageGeometry.computeScaledDimensions(3024, 4032, 1600))
        assertEquals(1200 to 900, ImageGeometry.computeScaledDimensions(1200, 900, 1600))

        val (w, h) = ImageGeometry.computeScaledDimensions(4000, 2250, 1600)
        assertEquals(1600, w)
        val expectedRatio = 4000.0 / 2250.0
        val actualRatio = w.toDouble() / h.toDouble()
        assertTrue(abs(expectedRatio - actualRatio) / expectedRatio < 0.005)
    }

    @Test
    fun computeInSampleSize_andExifTransformMapping_areAccurate() {
        assertEquals(1, ImageGeometry.computeInSampleSize(1200, 900, 1600))
        assertEquals(2, ImageGeometry.computeInSampleSize(4032, 3024, 1600))
        assertEquals(4, ImageGeometry.computeInSampleSize(8000, 6000, 1600))

        val rot90 = ImageGeometry.exifTransformForTag(ImageGeometry.ORIENTATION_ROTATE_90)
        assertEquals(90, rot90.rotationDegrees)
        assertFalse(rot90.flipHorizontal)

        val transpose = ImageGeometry.exifTransformForTag(ImageGeometry.ORIENTATION_TRANSPOSE)
        assertEquals(270, transpose.rotationDegrees)
        assertTrue(transpose.flipHorizontal)
    }

    @Test
    fun prepareForUpload_compressed1600_downscalesAndReducesBytes() {
        val srcFile = File(tempDir, "highres.png")
        val bmp = createTexturedBitmap(2400, 1800)
        try {
            FileOutputStream(srcFile).use { fos ->
                assertTrue(bmp.compress(Bitmap.CompressFormat.PNG, 100, fos))
            }
        } finally {
            bmp.recycle()
        }

        val prepared = ImageCompressor.prepareForUpload(srcFile, PhotoUploadQuality.COMPRESSED_1600, cacheDir)

        assertEquals("compressed", prepared.metadata.uploadMode)
        assertEquals(2400, prepared.metadata.originalWidth)
        assertEquals(1800, prepared.metadata.originalHeight)
        assertEquals(srcFile.length(), prepared.metadata.originalBytes)
        assertEquals(1600, prepared.metadata.encodedWidth)
        assertEquals(1200, prepared.metadata.encodedHeight)
        assertTrue(prepared.metadata.exifBaked)
        assertEquals("image/jpeg", prepared.mimeType)
        assertTrue(prepared.metadata.encodedBytes > 0L)
        assertTrue(prepared.metadata.encodedBytes < prepared.metadata.originalBytes)

        val decoded = BitmapFactory.decodeFile(prepared.file.absolutePath)
        try {
            assertEquals(1600, decoded.width)
            assertEquals(1200, decoded.height)
        } finally {
            decoded.recycle()
        }
    }

    @Test
    fun prepareForUpload_compressed1600_bakesExifRotate90IntoUprightPixels() {
        val srcFile = File(tempDir, "rotated90.jpg")
        val bmp = createTexturedBitmap(2000, 1000)
        try {
            FileOutputStream(srcFile).use { fos ->
                assertTrue(bmp.compress(Bitmap.CompressFormat.JPEG, 95, fos))
            }
        } finally {
            bmp.recycle()
        }
        ExifInterface(srcFile.absolutePath).apply {
            setAttribute(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_ROTATE_90.toString())
            saveAttributes()
        }

        val prepared = ImageCompressor.prepareForUpload(srcFile, PhotoUploadQuality.COMPRESSED_1600, cacheDir)

        assertEquals("compressed", prepared.metadata.uploadMode)
        assertTrue(prepared.metadata.exifBaked)
        assertEquals(800, prepared.metadata.encodedWidth)
        assertEquals(1600, prepared.metadata.encodedHeight)

        val outBitmap = BitmapFactory.decodeFile(prepared.file.absolutePath)
        try {
            assertEquals(800, outBitmap.width)
            assertEquals(1600, outBitmap.height)
        } finally {
            outBitmap.recycle()
        }

        val outExif = ExifInterface(prepared.file.absolutePath)
            .getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
        assertTrue(
            outExif == ExifInterface.ORIENTATION_NORMAL || outExif == ExifInterface.ORIENTATION_UNDEFINED
        )
    }

    @Test
    fun prepareForUpload_original_preservesRawBytesAndDimensionsExactly() {
        val srcFile = File(tempDir, "raw_original.png")
        val bmp = createTexturedBitmap(2400, 1800)
        try {
            FileOutputStream(srcFile).use { fos ->
                assertTrue(bmp.compress(Bitmap.CompressFormat.PNG, 100, fos))
            }
        } finally {
            bmp.recycle()
        }
        val rawBytes = srcFile.readBytes()

        val prepared = ImageCompressor.prepareForUpload(srcFile, PhotoUploadQuality.ORIGINAL, cacheDir)

        assertEquals("original", prepared.metadata.uploadMode)
        assertFalse(prepared.metadata.exifBaked)
        assertEquals("image/png", prepared.mimeType)
        assertEquals(2400, prepared.metadata.originalWidth)
        assertEquals(1800, prepared.metadata.originalHeight)
        assertEquals(2400, prepared.metadata.encodedWidth)
        assertEquals(1800, prepared.metadata.encodedHeight)
        assertEquals(rawBytes.size.toLong(), prepared.metadata.originalBytes)
        assertEquals(rawBytes.size.toLong(), prepared.metadata.encodedBytes)
        assertArrayEquals(rawBytes, prepared.file.readBytes())
    }

    private fun createTexturedBitmap(width: Int, height: Int): Bitmap {
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        canvas.drawColor(Color.rgb(24, 32, 48))
        val paint = Paint()
        for (i in 0 until 20) {
            paint.color = Color.rgb((i * 37) % 255, (i * 73) % 255, (i * 113) % 255)
            val left = (i * width / 20f)
            canvas.drawRect(left, 0f, left + width / 24f, height.toFloat(), paint)
        }
        return bitmap
    }
}
