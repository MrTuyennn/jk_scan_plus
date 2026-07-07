package com.jk.camera_scan_plus

/**
 * Camel-case wire codes used as [FlutterError.code] for synchronous
 * `CameraScanHostApi` failures. These match `ScannerErrorType.name` on the
 * Dart side exactly (see `ScannerException.fromPlatformException`) so a
 * synchronous failure recovers full error-type fidelity instead of
 * collapsing to "unknown".
 */
enum class NativeErrorCode(val wireCode: String) {
    CAMERA_PERMISSION_DENIED("cameraPermissionDenied"),
    CAMERA_UNAVAILABLE("cameraUnavailable"),
    CAMERA_ALREADY_IN_USE("cameraAlreadyInUse"),
    DECODE_FAILED("decodeFailed"),
    INVALID_IMAGE_PATH("invalidImagePath"),
    IMAGE_TOO_LARGE("imageTooLarge"),
    UNSUPPORTED_FORMAT("unsupportedFormat"),
    PLATFORM_VIEW_NOT_READY("platformViewNotReady"),
    UNKNOWN("unknown"),
}

fun nativeError(code: NativeErrorCode, message: String, details: String? = null): FlutterError =
    FlutterError(code.wireCode, message, details)

/** The matching [ScannerErrorCodeMessage] for pushing via `onError`. */
fun NativeErrorCode.toErrorCodeMessage(): ScannerErrorCodeMessage =
    when (this) {
        NativeErrorCode.CAMERA_PERMISSION_DENIED -> ScannerErrorCodeMessage.CAMERA_PERMISSION_DENIED
        NativeErrorCode.CAMERA_UNAVAILABLE -> ScannerErrorCodeMessage.CAMERA_UNAVAILABLE
        NativeErrorCode.CAMERA_ALREADY_IN_USE -> ScannerErrorCodeMessage.CAMERA_ALREADY_IN_USE
        NativeErrorCode.DECODE_FAILED -> ScannerErrorCodeMessage.DECODE_FAILED
        NativeErrorCode.INVALID_IMAGE_PATH -> ScannerErrorCodeMessage.INVALID_IMAGE_PATH
        NativeErrorCode.IMAGE_TOO_LARGE -> ScannerErrorCodeMessage.IMAGE_TOO_LARGE
        NativeErrorCode.UNSUPPORTED_FORMAT -> ScannerErrorCodeMessage.UNSUPPORTED_FORMAT
        NativeErrorCode.PLATFORM_VIEW_NOT_READY -> ScannerErrorCodeMessage.NATIVE_VIEW_NOT_READY
        NativeErrorCode.UNKNOWN -> ScannerErrorCodeMessage.UNKNOWN
    }
