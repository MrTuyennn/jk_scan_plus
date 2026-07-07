package com.jk.camera_scan_plus

import com.google.mlkit.vision.barcode.BarcodeScannerOptions
import com.google.mlkit.vision.barcode.common.Barcode

/** Converts a wire format enum to its MLKit `Barcode.FORMAT_*` constant. */
fun BarcodeFormatMessage.toMlkitFormat(): Int =
    when (this) {
        BarcodeFormatMessage.QR_CODE -> Barcode.FORMAT_QR_CODE
        BarcodeFormatMessage.AZTEC -> Barcode.FORMAT_AZTEC
        BarcodeFormatMessage.CODABAR -> Barcode.FORMAT_CODABAR
        BarcodeFormatMessage.CODE39 -> Barcode.FORMAT_CODE_39
        BarcodeFormatMessage.CODE93 -> Barcode.FORMAT_CODE_93
        BarcodeFormatMessage.CODE128 -> Barcode.FORMAT_CODE_128
        BarcodeFormatMessage.DATA_MATRIX -> Barcode.FORMAT_DATA_MATRIX
        BarcodeFormatMessage.EAN8 -> Barcode.FORMAT_EAN_8
        BarcodeFormatMessage.EAN13 -> Barcode.FORMAT_EAN_13
        BarcodeFormatMessage.ITF -> Barcode.FORMAT_ITF
        BarcodeFormatMessage.PDF417 -> Barcode.FORMAT_PDF417
        BarcodeFormatMessage.UPC_A -> Barcode.FORMAT_UPC_A
        BarcodeFormatMessage.UPC_E -> Barcode.FORMAT_UPC_E
        BarcodeFormatMessage.UNKNOWN -> Barcode.FORMAT_ALL_FORMATS
    }

/**
 * Converts a concrete MLKit detection result format back to the wire enum.
 * Each detected [Barcode] always reports exactly one concrete format, never
 * a bitmask, regardless of how the scanner was configured.
 */
fun mlkitFormatToMessage(format: Int): BarcodeFormatMessage =
    when (format) {
        Barcode.FORMAT_QR_CODE -> BarcodeFormatMessage.QR_CODE
        Barcode.FORMAT_AZTEC -> BarcodeFormatMessage.AZTEC
        Barcode.FORMAT_CODABAR -> BarcodeFormatMessage.CODABAR
        Barcode.FORMAT_CODE_39 -> BarcodeFormatMessage.CODE39
        Barcode.FORMAT_CODE_93 -> BarcodeFormatMessage.CODE93
        Barcode.FORMAT_CODE_128 -> BarcodeFormatMessage.CODE128
        Barcode.FORMAT_DATA_MATRIX -> BarcodeFormatMessage.DATA_MATRIX
        Barcode.FORMAT_EAN_8 -> BarcodeFormatMessage.EAN8
        Barcode.FORMAT_EAN_13 -> BarcodeFormatMessage.EAN13
        Barcode.FORMAT_ITF -> BarcodeFormatMessage.ITF
        Barcode.FORMAT_PDF417 -> BarcodeFormatMessage.PDF417
        Barcode.FORMAT_UPC_A -> BarcodeFormatMessage.UPC_A
        Barcode.FORMAT_UPC_E -> BarcodeFormatMessage.UPC_E
        else -> BarcodeFormatMessage.UNKNOWN
    }

/**
 * Builds MLKit scanner options from the wire format list. An empty list, or
 * one containing [BarcodeFormatMessage.UNKNOWN], narrows to nothing and
 * MLKit is configured for [Barcode.FORMAT_ALL_FORMATS] instead — this is a
 * real detector-level performance win, not just Dart-side filtering.
 */
fun buildBarcodeScannerOptions(formats: List<BarcodeFormatMessage?>): BarcodeScannerOptions {
    val nonNull = formats.filterNotNull()
    if (nonNull.isEmpty() || nonNull.contains(BarcodeFormatMessage.UNKNOWN)) {
        return BarcodeScannerOptions.Builder()
            .setBarcodeFormats(Barcode.FORMAT_ALL_FORMATS)
            .build()
    }
    val mlkitFormats = nonNull.map { it.toMlkitFormat() }
    return BarcodeScannerOptions.Builder()
        .setBarcodeFormats(mlkitFormats.first(), *mlkitFormats.drop(1).toIntArray())
        .build()
}
