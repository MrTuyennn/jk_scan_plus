import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:jk_camera_scan_plus_platform_interface/jk_camera_scan_plus_platform_interface.dart';

/// The iOS implementation of `jk_camera_scan_plus`.
///
/// Only [buildScannerView] is overridden here: every other member of
/// [JkCameraScanPlusPlatform] already has a working default implementation
/// backed directly by the Pigeon [CameraScanHostApi], which works
/// identically regardless of which native platform registered the handler.
class JkCameraScanPlusIos extends JkCameraScanPlusPlatform {
  /// Registers this class as the default instance of [JkCameraScanPlusPlatform].
  static void registerWith() {
    JkCameraScanPlusPlatform.instance = JkCameraScanPlusIos();
  }

  @override
  Widget buildScannerView({
    required int creationId,
    required ScanOptions options,
    required PlatformViewCreatedCallback onCreated,
  }) {
    return UiKitView(
      viewType: 'jk_camera_scan_plus/scanner_view',
      creationParams: <String, dynamic>{'creationId': creationId},
      creationParamsCodec: const StandardMessageCodec(),
      onPlatformViewCreated: onCreated,
    );
  }
}
