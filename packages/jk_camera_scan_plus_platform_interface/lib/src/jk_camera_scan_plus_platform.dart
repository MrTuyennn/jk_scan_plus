import 'package:flutter/services.dart'
    show PlatformException, PlatformViewCreatedCallback;
import 'package:flutter/widgets.dart' show Widget;
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'flutter_api_router.dart';
import 'messages.g.dart';
import 'scanner_exception.dart';
import 'types.dart';

/// The interface every `jk_camera_scan_plus` platform implementation must
/// set as [JkCameraScanPlusPlatform.instance].
///
/// Only [buildScannerView] needs a real per-platform override (it decides
/// between an `AndroidView` and a `UiKitView`). Every other member has a
/// concrete default implementation here because the Pigeon [CameraScanHostApi]
/// channel works identically regardless of which native platform registered
/// the handler — duplicating that plumbing in `_android`/`_ios` would just be
/// copy-pasted boilerplate.
abstract class JkCameraScanPlusPlatform extends PlatformInterface {
  JkCameraScanPlusPlatform() : super(token: _token);

  static final Object _token = Object();

  static JkCameraScanPlusPlatform _instance = _PlaceholderPlatform();

  static JkCameraScanPlusPlatform get instance => _instance;

  static set instance(JkCameraScanPlusPlatform instance) {
    PlatformInterface.verifyToken(instance, _token);
    _instance = instance;
  }

  static final CameraScanHostApi _hostApi = CameraScanHostApi();
  static final FlutterApiRouter _router = FlutterApiRouter();

  /// Builds the native `PlatformView` embedding the live camera preview.
  ///
  /// [creationId] is caller-assigned (not a Flutter-internal platform view
  /// id) and becomes the `viewId` used for every other call on this class,
  /// so callers may issue [startScan] etc. immediately without waiting on
  /// [onCreated] to fire.
  Widget buildScannerView({
    required int creationId,
    required ScanOptions options,
    required PlatformViewCreatedCallback onCreated,
  }) {
    throw UnimplementedError('buildScannerView() has not been implemented.');
  }

  Future<void> startScan(int viewId, ScanOptions options) {
    return _guard(() => _hostApi.startScan(viewId, options.toMessage()));
  }

  Future<void> stopScan(int viewId) {
    return _guard(() => _hostApi.stopScan(viewId));
  }

  Future<TorchState> toggleTorch(int viewId) {
    return _guard(
        () async => TorchState.fromMessage(await _hostApi.toggleTorch(viewId)));
  }

  Future<void> setTorch(int viewId, bool on) {
    return _guard(() => _hostApi.setTorch(viewId, on));
  }

  Future<CameraFacing> switchCamera(int viewId) {
    return _guard(() async =>
        CameraFacing.fromMessage(await _hostApi.switchCamera(viewId)));
  }

  Future<void> setZoom(int viewId, double zoomRatio) {
    return _guard(() => _hostApi.setZoom(viewId, zoomRatio));
  }

  Future<void> focusAt(int viewId, double x, double y) {
    return _guard(() => _hostApi.focusAt(viewId, x, y));
  }

  /// Stateless: usable with zero live scan sessions.
  Future<List<BarcodeResult>> scanImagePath(String path, ScanOptions options) {
    return _guard(() async {
      final List<BarcodeResultMessage> results = await _hostApi.scanImagePath(
        path,
        options.toMessage(),
      );
      return results.map(BarcodeResult.fromMessage).toList();
    });
  }

  Stream<List<BarcodeResult>> scanResults(int viewId) =>
      _router.scanResults(viewId);

  Stream<TorchState> torchState(int viewId) => _router.torchState(viewId);

  Stream<double> zoomLevel(int viewId) => _router.zoomLevel(viewId);

  Stream<ScannerException> errors(int viewId) => _router.errors(viewId);

  Future<void> cameraReady(int viewId) => _router.cameraReady(viewId);

  /// Releases every stream/completer scoped to [viewId]. Must be called when
  /// the `ScannerView`/controller owning this id is disposed.
  void disposeView(int viewId) => _router.dispose(viewId);

  static Future<T> _guard<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on PlatformException catch (exception) {
      throw ScannerException.fromPlatformException(exception);
    }
  }
}

/// Installed as [JkCameraScanPlusPlatform.instance] until a concrete
/// platform package (`_android`/`_ios`) registers itself. Only
/// [buildScannerView] needs to throw here — every other member already has a
/// working default implementation on the base class.
class _PlaceholderPlatform extends JkCameraScanPlusPlatform {}
