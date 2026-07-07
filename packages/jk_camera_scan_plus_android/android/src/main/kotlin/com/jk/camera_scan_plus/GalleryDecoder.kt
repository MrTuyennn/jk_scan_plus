package com.jk.camera_scan_plus

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.exifinterface.media.ExifInterface
import com.google.mlkit.vision.barcode.BarcodeScanning
import com.google.mlkit.vision.common.InputImage
import java.io.File
import kotlin.math.max

/**
 * One-shot gallery-image decode (`scanImagePath`). Stateless: usable with
 * zero live scan sessions, not tied to any `ScannerPlatformView`.
 */
class GalleryDecoder {

    companion object {
        /** Matches the iOS `kCGImageSourceThumbnailMaxPixelSize` cap. */
        private const val MAX_DIMENSION = 4096
    }

    fun decode(
        path: String,
        options: ScanOptionsMessage,
        callback: (Result<List<BarcodeResultMessage>>) -> Unit,
    ) {
        val file = File(path)
        if (!file.exists() || !file.canRead()) {
            callback(
                Result.failure(
                    nativeError(
                        NativeErrorCode.INVALID_IMAGE_PATH,
                        "Image file does not exist or is not readable: $path",
                    ),
                ),
            )
            return
        }

        val bitmap: Bitmap
        val rotationDegrees: Int
        try {
            val boundsOptions = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(path, boundsOptions)
            if (boundsOptions.outWidth <= 0 || boundsOptions.outHeight <= 0) {
                callback(
                    Result.failure(
                        nativeError(
                            NativeErrorCode.INVALID_IMAGE_PATH,
                            "Unable to read image bounds (not a valid image): $path",
                        ),
                    ),
                )
                return
            }

            val longestEdge = max(boundsOptions.outWidth, boundsOptions.outHeight)
            var sampleSize = 1
            while (longestEdge / (sampleSize * 2) >= MAX_DIMENSION) {
                sampleSize *= 2
            }

            val decodeOptions = BitmapFactory.Options().apply { inSampleSize = sampleSize }
            bitmap = BitmapFactory.decodeFile(path, decodeOptions)
                ?: throw IllegalStateException("BitmapFactory.decodeFile returned null")

            rotationDegrees = when (
                ExifInterface(path).getAttributeInt(
                    ExifInterface.TAG_ORIENTATION,
                    ExifInterface.ORIENTATION_NORMAL,
                )
            ) {
                ExifInterface.ORIENTATION_ROTATE_90 -> 90
                ExifInterface.ORIENTATION_ROTATE_180 -> 180
                ExifInterface.ORIENTATION_ROTATE_270 -> 270
                else -> 0
            }
        } catch (error: Exception) {
            callback(
                Result.failure(
                    nativeError(
                        NativeErrorCode.DECODE_FAILED,
                        "Failed to decode image file: ${error.message}",
                        error.stackTraceToString(),
                    ),
                ),
            )
            return
        }

        val image = InputImage.fromBitmap(bitmap, rotationDegrees)
        val scanner = BarcodeScanning.getClient(buildBarcodeScannerOptions(options.formats))
        scanner.process(image)
            .addOnSuccessListener { barcodes ->
                // No barcode found -> empty list, not an error.
                val results = barcodes.mapNotNull { barcode ->
                    val rawValue = barcode.rawValue
                    val displayValue = barcode.displayValue
                    if (rawValue == null && displayValue == null) return@mapNotNull null
                    BarcodeResultMessage(
                        format = mlkitFormatToMessage(barcode.format),
                        rawValue = rawValue,
                        displayValue = displayValue,
                    )
                }
                callback(Result.success(results))
            }
            .addOnFailureListener { error ->
                callback(
                    Result.failure(
                        nativeError(
                            NativeErrorCode.DECODE_FAILED,
                            "MLKit failed to process image: ${error.message}",
                            error.stackTraceToString(),
                        ),
                    ),
                )
            }
            .addOnCompleteListener {
                scanner.close()
            }
    }
}
