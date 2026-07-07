import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/src/messages.g.dart',
    kotlinOut:
        '../jk_camera_scan_plus_android/android/src/main/kotlin/com/jk/camera_scan_plus/Messages.g.kt',
    kotlinOptions: KotlinOptions(package: 'com.jk.camera_scan_plus'),
    swiftOut: '../jk_camera_scan_plus_ios/ios/Classes/Messages.g.swift',
    dartPackageName: 'jk_camera_scan_plus_platform_interface',
  ),
)
enum BarcodeFormatMessage {
  qrCode,
  aztec,
  codabar,
  code39,
  code93,
  code128,
  dataMatrix,
  ean8,
  ean13,
  itf,
  pdf417,
  upcA,
  upcE,
  unknown,
}

enum TorchStateMessage { off, on, unavailable }

enum CameraFacingMessage { back, front }

enum ScannerErrorCodeMessage {
  cameraPermissionDenied,
  cameraUnavailable,
  cameraAlreadyInUse,
  decodeFailed,
  invalidImagePath,
  imageTooLarge,
  unsupportedFormat,
  nativeViewNotReady,
  unknown,
}

/// A single decoded barcode/QR code.
///
/// No corner points / bounding box fields are included here: overlay math
/// stays fully native (CameraX `CoordinateTransform` / AVFoundation
/// `transformedMetadataObject(for:)`) and never crosses the Pigeon boundary.
class BarcodeResultMessage {
  BarcodeResultMessage({
    required this.format,
    this.rawValue,
    this.displayValue,
  });

  final BarcodeFormatMessage format;

  /// The raw decoded bytes as a string. Nullable because binary-encoded
  /// formats can fail UTF-8 decoding.
  final String? rawValue;

  /// The native "safe to show" fallback representation.
  final String? displayValue;
}

class ScannerErrorMessage {
  ScannerErrorMessage({
    required this.code,
    required this.message,
    this.nativeStackTrace,
  });

  final ScannerErrorCodeMessage code;
  final String message;
  final String? nativeStackTrace;
}

/// Options passed once at [CameraScanHostApi.startScan]. Changing options
/// mid-session requires stopScan+startScan again.
class ScanOptionsMessage {
  ScanOptionsMessage({
    required this.formats,
    required this.detectMultiple,
    required this.facing,
    required this.debounceMs,
  });

  final List<BarcodeFormatMessage?> formats;
  final bool detectMultiple;
  final CameraFacingMessage facing;
  final int debounceMs;
}

/// Flutter -> Native. All view-scoped methods are keyed by [viewId] so
/// multiple concurrent `ScannerView`s don't cross-talk.
@HostApi()
abstract class CameraScanHostApi {
  @async
  void startScan(int viewId, ScanOptionsMessage options);

  @async
  void stopScan(int viewId);

  @async
  TorchStateMessage toggleTorch(int viewId);

  @async
  void setTorch(int viewId, bool on);

  @async
  CameraFacingMessage switchCamera(int viewId);

  @async
  void setZoom(int viewId, double zoomRatio);

  @async
  void focusAt(int viewId, double x, double y);

  /// Stateless: usable with zero live scan sessions.
  @async
  List<BarcodeResultMessage> scanImagePath(String path, ScanOptionsMessage options);
}

/// Native -> Flutter.
@FlutterApi()
abstract class CameraScanFlutterApi {
  void onScanResult(int viewId, List<BarcodeResultMessage> results);
  void onTorchStateChanged(int viewId, TorchStateMessage state);
  void onZoomChanged(int viewId, double ratio);
  void onError(int viewId, ScannerErrorMessage error);
  void onCameraReady(int viewId);
}
