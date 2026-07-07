import 'package:image_picker/image_picker.dart';
import 'package:jk_camera_scan_plus_platform_interface/jk_camera_scan_plus_platform_interface.dart';
import 'package:permission_handler/permission_handler.dart'
    as permission_handler;

/// Stateless one-shot operations that don't need a live [ScannerView].
abstract final class JkCameraScanPlus {
  /// Decodes barcodes/QR codes from an image already on disk at [path].
  ///
  /// Returns an empty list if no barcode is found -- that is not an error.
  /// Throws [ScannerException] for real failures (missing file, corrupted
  /// image, etc).
  static Future<List<BarcodeResult>> scanImage(
    String path, {
    ScanOptions options = const ScanOptions(),
  }) {
    return JkCameraScanPlusPlatform.instance.scanImagePath(path, options);
  }

  /// Opens the gallery picker (via `image_picker`) and decodes the chosen
  /// image.
  ///
  /// Returns an empty list both when no barcode is found *and* when the user
  /// cancels the picker -- canceling is a normal user action, not an error.
  static Future<List<BarcodeResult>> pickAndScanImage({
    ScanOptions options = const ScanOptions(),
  }) async {
    final ImagePicker picker = ImagePicker();
    final XFile? file = await picker.pickImage(source: ImageSource.gallery);
    if (file == null) {
      return const <BarcodeResult>[];
    }
    return scanImage(file.path, options: options);
  }

  /// Opens this app's system settings page, for recovering from a denied
  /// camera permission. Thin wrapper over `permission_handler`; there is no
  /// native "open settings" entry point in `_android`/`_ios`.
  static Future<bool> openAppSettings() {
    return permission_handler.openAppSettings();
  }
}
