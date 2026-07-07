import Foundation

/// Camel-case wire codes used as `PigeonError.code` for synchronous
/// `CameraScanHostApi` failures. These match `ScannerErrorType.name` on the
/// Dart side exactly (see `ScannerException.fromPlatformException`) so a
/// synchronous failure recovers full error-type fidelity instead of
/// collapsing to "unknown".
enum NativeErrorCode: String {
  case cameraPermissionDenied
  case cameraUnavailable
  case cameraAlreadyInUse
  case decodeFailed
  case invalidImagePath
  case imageTooLarge
  case unsupportedFormat
  case platformViewNotReady
  case unknown

  /// The matching `ScannerErrorCodeMessage` for pushing via `onError`.
  var asErrorCodeMessage: ScannerErrorCodeMessage {
    switch self {
    case .cameraPermissionDenied: return .cameraPermissionDenied
    case .cameraUnavailable: return .cameraUnavailable
    case .cameraAlreadyInUse: return .cameraAlreadyInUse
    case .decodeFailed: return .decodeFailed
    case .invalidImagePath: return .invalidImagePath
    case .imageTooLarge: return .imageTooLarge
    case .unsupportedFormat: return .unsupportedFormat
    case .platformViewNotReady: return .nativeViewNotReady
    case .unknown: return .unknown
    }
  }
}

func nativeError(_ code: NativeErrorCode, _ message: String, details: String? = nil) -> PigeonError {
  return PigeonError(code: code.rawValue, message: message, details: details)
}
