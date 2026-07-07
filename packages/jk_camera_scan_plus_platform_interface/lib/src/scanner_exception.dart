import 'package:flutter/services.dart' show PlatformException;

import 'messages.g.dart';

/// Categorizes every way a scan operation can fail.
///
/// Key documented asymmetry: real failures throw [ScannerException]; "zero
/// barcodes found" and "user canceled the gallery picker" both return an
/// empty list instead, since both are normal, expected outcomes rather than
/// errors.
enum ScannerErrorType {
  cameraPermissionDenied,
  cameraUnavailable,
  cameraAlreadyInUse,
  decodeFailed,
  invalidImagePath,
  imageTooLarge,
  unsupportedFormat,
  platformViewNotReady,
  unknown;

  static ScannerErrorType fromMessage(ScannerErrorCodeMessage code) {
    switch (code) {
      case ScannerErrorCodeMessage.cameraPermissionDenied:
        return ScannerErrorType.cameraPermissionDenied;
      case ScannerErrorCodeMessage.cameraUnavailable:
        return ScannerErrorType.cameraUnavailable;
      case ScannerErrorCodeMessage.cameraAlreadyInUse:
        return ScannerErrorType.cameraAlreadyInUse;
      case ScannerErrorCodeMessage.decodeFailed:
        return ScannerErrorType.decodeFailed;
      case ScannerErrorCodeMessage.invalidImagePath:
        return ScannerErrorType.invalidImagePath;
      case ScannerErrorCodeMessage.imageTooLarge:
        return ScannerErrorType.imageTooLarge;
      case ScannerErrorCodeMessage.unsupportedFormat:
        return ScannerErrorType.unsupportedFormat;
      case ScannerErrorCodeMessage.nativeViewNotReady:
        return ScannerErrorType.platformViewNotReady;
      case ScannerErrorCodeMessage.unknown:
        return ScannerErrorType.unknown;
    }
  }
}

/// The single exception type thrown by every `jk_camera_scan_plus` API.
///
/// `_android`/`_ios` never define their own Dart-visible exception types;
/// everything funnels through the mapping functions here.
class ScannerException implements Exception {
  const ScannerException(this.type, this.message, [this.nativeCause]);

  factory ScannerException.fromMessage(ScannerErrorMessage message) {
    return ScannerException(
      ScannerErrorType.fromMessage(message.code),
      message.message,
      message.nativeStackTrace,
    );
  }

  /// Maps a raw [PlatformException] thrown by a synchronous `CameraScanHostApi`
  /// call (as opposed to an async [ScannerErrorMessage] pushed via
  /// `onError`) to a [ScannerException].
  ///
  /// Native implementations set `FlutterError.code` to the exact
  /// [ScannerErrorType.name] wire code so this recovers full fidelity
  /// instead of collapsing every synchronous failure to [ScannerErrorType.unknown].
  factory ScannerException.fromPlatformException(PlatformException exception) {
    final ScannerErrorType type = ScannerErrorType.values.firstWhere(
      (ScannerErrorType type) => type.name == exception.code,
      orElse: () => ScannerErrorType.unknown,
    );
    return ScannerException(
      type,
      exception.message ?? exception.code,
      exception,
    );
  }

  final ScannerErrorType type;
  final String message;
  final Object? nativeCause;

  @override
  String toString() => 'ScannerException($type, $message)';
}
