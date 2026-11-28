package com.genie3d.companion.core.media

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import androidx.exifinterface.media.ExifInterface
import com.genie3d.companion.core.model.PhotoUploadQuality
import com.genie3d.companion.core.model.UploadCompressionMetadata
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.UUID
import kotlin.math.roundToInt

data class ExifTransform(
    val rotationDegrees: Int,
    val flipHorizontal: Boolean
)

/**
 * Pure-JVM image geometry, EXIF orientation mapping, and magic-byte helpers.
 * Kept free of Android framework dependencies so unit tests run directly on JVM.
 */
object ImageGeometry {
    const val DEFAULT_MAX_EDGE = 1600
    const val JPEG_QUALITY_COMPRESSED = 82
    const val JPEG_QUALITY_ORIGINAL_TRANSCODE = 95
    const val SMALL_JPEG_PASSTHROUGH_BYTES = 250L * 1024L

    const val ORIENTATION_UNDEFINED = 0
    const val ORIENTATION_NORMAL = 1
    const val ORIENTATION_FLIP_HORIZONTAL = 2
    const val ORIENTATION_ROTATE_180 = 3
    const val ORIENTATION_FLIP_VERTICAL = 4
    const val ORIENTATION_TRANSPOSE = 5
    const val ORIENTATION_ROTATE_90 = 6
    const val ORIENTATION_TRANSVERSE = 7
    const val ORIENTATION_ROTATE_270 = 8

    fun computeScaledDimensions(
        width: Int,
        height: Int,
        maxEdge: Int = DEFAULT_MAX_EDGE
    ): Pair<Int, Int> {
        require(width > 0 && height > 0) { "Image dimensions must be positive ($width x $height)." }
        require(maxEdge > 0) { "maxEdge must be positive ($maxEdge)." }
        val longest = maxOf(width, height)
        if (longest <= maxEdge) {
            return width to height
        }
        return if (width >= height) {
            val scaledHeight = ((height.toDouble() * maxEdge.toDouble()) / width.toDouble())
                .roundToInt()
                .coerceAtLeast(1)
            maxEdge to scaledHeight
        } else {
            val scaledWidth = ((width.toDouble() * maxEdge.toDouble()) / height.toDouble())
                .roundToInt()
                .coerceAtLeast(1)
            scaledWidth to maxEdge
        }
    }

    fun computeInSampleSize(
        width: Int,
        height: Int,
        targetMaxEdge: Int = DEFAULT_MAX_EDGE
    ): Int {
        require(width > 0 && height > 0) { "Image dimensions must be positive ($width x $height)." }
        require(targetMaxEdge > 0) { "targetMaxEdge must be positive ($targetMaxEdge)." }
        var inSampleSize = 1
        val longest = maxOf(width, height)
        if (longest > targetMaxEdge) {
            var half = longest / 2
            while (half >= targetMaxEdge) {
                inSampleSize *= 2
                half /= 2
            }
        }
        return inSampleSize
    }

    fun exifTransformForTag(orientation: Int): ExifTransform = when (orientation) {
        ORIENTATION_FLIP_HORIZONTAL -> ExifTransform(rotationDegrees = 0, flipHorizontal = true)
        ORIENTATION_ROTATE_180 -> ExifTransform(rotationDegrees = 180, flipHorizontal = false)
        ORIENTATION_FLIP_VERTICAL -> ExifTransform(rotationDegrees = 180, flipHorizontal = true)
        ORIENTATION_TRANSPOSE -> ExifTransform(rotationDegrees = 270, flipHorizontal = true)
        ORIENTATION_ROTATE_90 -> ExifTransform(rotationDegrees = 90, flipHorizontal = false)
        ORIENTATION_TRANSVERSE -> ExifTransform(rotationDegrees = 90, flipHorizontal = true)
        ORIENTATION_ROTATE_270 -> ExifTransform(rotationDegrees = 270, flipHorizontal = false)
        else -> ExifTransform(rotationDegrees = 0, flipHorizontal = false)
    }

    fun orientedDimensions(width: Int, height: Int, orientation: Int): Pair<Int, Int> {
        val transform = exifTransformForTag(orientation)
        return if (transform.rotationDegrees == 90 || transform.rotationDegrees == 270) {
            height to width
        } else {
            width to height
        }
    }

    fun detectMimeType(headerBytes: ByteArray): String? {
        if (headerBytes.size >= 2 &&
            headerBytes[0] == 0xFF.toByte() &&
            headerBytes[1] == 0xD8.toByte()
        ) {
            return "image/jpeg"
        }
        if (headerBytes.size >= 8 &&
            headerBytes[0] == 0x89.toByte() &&
            headerBytes[1] == 0x50.toByte() &&
            headerBytes[2] == 0x4E.toByte() &&
            headerBytes[3] == 0x47.toByte()
        ) {
            return "image/png"
        }
        if (headerBytes.size >= 12 &&
            headerBytes[0] == 'R'.code.toByte() &&
            headerBytes[1] == 'I'.code.toByte() &&
            headerBytes[2] == 'F'.code.toByte() &&
            headerBytes[3] == 'F'.code.toByte() &&
            headerBytes[8] == 'W'.code.toByte() &&
            headerBytes[9] == 'E'.code.toByte() &&
            headerBytes[10] == 'B'.code.toByte() &&
            headerBytes[11] == 'P'.code.toByte()
        ) {
            return "image/webp"
        }
        return null
    }

    fun extensionForMime(mimeType: String?): String = when (mimeType) {
        "image/png" -> ".png"
        "image/webp" -> ".webp"
        else -> ".jpg"
    }
}

data class PreparedUpload(
    val file: File,
    val metadata: UploadCompressionMetadata,
    val mimeType: String,
    val deleteAfterEnqueue: Boolean
)

object ImageCompressor {
    fun prepareForUpload(
        sourceFile: File,
        quality: PhotoUploadQuality,
        cacheDir: File
    ): PreparedUpload {
        require(sourceFile.exists() && sourceFile.isFile) { "Source image does not exist." }
        val originalBytes = sourceFile.length()
        require(originalBytes > 0L) { "Source image is empty." }
        if (!cacheDir.exists()) {
            cacheDir.mkdirs()
        }

        val header = ByteArray(16)
        val headerRead = FileInputStream(sourceFile).use { fis ->
            val count = fis.read(header)
            if (count > 0) count else 0
        }
        val detectedMime = ImageGeometry.detectMimeType(header.copyOf(headerRead))

        val boundsOpts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(sourceFile.absolutePath, boundsOpts)
        val rawWidth = boundsOpts.outWidth
        val rawHeight = boundsOpts.outHeight
        require(rawWidth > 0 && rawHeight > 0) { "Photo cannot be decoded." }

        val exifOrientation = runCatching {
            ExifInterface(sourceFile.absolutePath)
                .getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
        }.getOrDefault(ExifInterface.ORIENTATION_NORMAL)
        val transform = ImageGeometry.exifTransformForTag(exifOrientation)
        val (orientedWidth, orientedHeight) =
            ImageGeometry.orientedDimensions(rawWidth, rawHeight, exifOrientation)

        if (quality == PhotoUploadQuality.ORIGINAL) {
            if (detectedMime != null) {
                val ext = ImageGeometry.extensionForMime(detectedMime)
                val outFile = File(cacheDir, "upload_${UUID.randomUUID()}$ext")
                sourceFile.copyTo(outFile, overwrite = true)
                return PreparedUpload(
                    file = outFile,
                    metadata = UploadCompressionMetadata(
                        uploadMode = PhotoUploadQuality.ORIGINAL.wireValue,
                        originalWidth = rawWidth,
                        originalHeight = rawHeight,
                        originalBytes = originalBytes,
                        encodedWidth = rawWidth,
                        encodedHeight = rawHeight,
                        encodedBytes = outFile.length(),
                        exifBaked = false
                    ),
                    mimeType = detectedMime,
                    deleteAfterEnqueue = true
                )
            }
            return encodeWithTransform(
                sourceFile = sourceFile,
                cacheDir = cacheDir,
                uploadMode = PhotoUploadQuality.ORIGINAL.wireValue,
                rawWidth = rawWidth,
                rawHeight = rawHeight,
                originalBytes = originalBytes,
                transform = transform,
                maxEdge = null,
                jpegQuality = ImageGeometry.JPEG_QUALITY_ORIGINAL_TRANSCODE
            )
        }

        val isSmallUprightJpeg = detectedMime == "image/jpeg" &&
            originalBytes <= ImageGeometry.SMALL_JPEG_PASSTHROUGH_BYTES &&
            maxOf(rawWidth, rawHeight) <= ImageGeometry.DEFAULT_MAX_EDGE &&
            transform.rotationDegrees == 0 &&
            !transform.flipHorizontal

        if (isSmallUprightJpeg) {
            val outFile = File(cacheDir, "upload_${UUID.randomUUID()}.jpg")
            sourceFile.copyTo(outFile, overwrite = true)
            return PreparedUpload(
                file = outFile,
                metadata = UploadCompressionMetadata(
                    uploadMode = PhotoUploadQuality.COMPRESSED_1600.wireValue,
                    originalWidth = rawWidth,
                    originalHeight = rawHeight,
                    originalBytes = originalBytes,
                    encodedWidth = rawWidth,
                    encodedHeight = rawHeight,
                    encodedBytes = outFile.length(),
                    exifBaked = true
                ),
                mimeType = "image/jpeg",
                deleteAfterEnqueue = true
            )
        }

        return encodeWithTransform(
            sourceFile = sourceFile,
            cacheDir = cacheDir,
            uploadMode = PhotoUploadQuality.COMPRESSED_1600.wireValue,
            rawWidth = rawWidth,
            rawHeight = rawHeight,
            originalBytes = originalBytes,
            transform = transform,
            maxEdge = ImageGeometry.DEFAULT_MAX_EDGE,
            jpegQuality = ImageGeometry.JPEG_QUALITY_COMPRESSED,
            inSampleSize = ImageGeometry.computeInSampleSize(
                orientedWidth,
                orientedHeight,
                ImageGeometry.DEFAULT_MAX_EDGE
            )
        )
    }

    private fun encodeWithTransform(
        sourceFile: File,
        cacheDir: File,
        uploadMode: String,
        rawWidth: Int,
        rawHeight: Int,
        originalBytes: Long,
        transform: ExifTransform,
        maxEdge: Int?,
        jpegQuality: Int,
        inSampleSize: Int = 1
    ): PreparedUpload {
        val decodeOpts = BitmapFactory.Options().apply {
            this.inSampleSize = inSampleSize
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        val decoded = BitmapFactory.decodeFile(sourceFile.absolutePath, decodeOpts)
            ?: throw IllegalArgumentException("Photo cannot be read.")

        var oriented: Bitmap? = null
        var scaled: Bitmap? = null
        try {
            val activeOriented = if (transform.rotationDegrees != 0 || transform.flipHorizontal) {
                val matrix = Matrix()
                if (transform.flipHorizontal) {
                    matrix.postScale(-1f, 1f)
                }
                if (transform.rotationDegrees != 0) {
                    matrix.postRotate(transform.rotationDegrees.toFloat())
                }
                Bitmap.createBitmap(decoded, 0, 0, decoded.width, decoded.height, matrix, true)
            } else {
                decoded
            }
            oriented = activeOriented

            val activeScaled = if (maxEdge != null) {
                val (targetW, targetH) = ImageGeometry.computeScaledDimensions(
                    activeOriented.width,
                    activeOriented.height,
                    maxEdge
                )
                if (activeOriented.width != targetW || activeOriented.height != targetH) {
                    Bitmap.createScaledBitmap(activeOriented, targetW, targetH, true)
                } else {
                    activeOriented
                }
            } else {
                activeOriented
            }
            scaled = activeScaled

            val encodedWidth = activeScaled.width
            val encodedHeight = activeScaled.height
            val outFile = File(cacheDir, "upload_${UUID.randomUUID()}.jpg")
            FileOutputStream(outFile).use { fos ->
                check(activeScaled.compress(Bitmap.CompressFormat.JPEG, jpegQuality, fos)) {
                    "Failed to encode JPEG upload."
                }
                fos.flush()
            }

            return PreparedUpload(
                file = outFile,
                metadata = UploadCompressionMetadata(
                    uploadMode = uploadMode,
                    originalWidth = rawWidth,
                    originalHeight = rawHeight,
                    originalBytes = originalBytes,
                    encodedWidth = encodedWidth,
                    encodedHeight = encodedHeight,
                    encodedBytes = outFile.length(),
                    exifBaked = true
                ),
                mimeType = "image/jpeg",
                deleteAfterEnqueue = true
            )
        } finally {
            if (scaled != null && scaled !== oriented && scaled !== decoded && !scaled.isRecycled) {
                scaled.recycle()
            }
            if (oriented != null && oriented !== decoded && !oriented.isRecycled) {
                oriented.recycle()
            }
            if (!decoded.isRecycled) {
                decoded.recycle()
            }
        }
    }
}
