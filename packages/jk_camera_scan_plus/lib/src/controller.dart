import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';
import 'package:jk_camera_scan_plus_platform_interface/jk_camera_scan_plus_platform_interface.dart';

/// Owns one native `ScannerPlatformView` session: starting/stopping scans,
/// torch/zoom/focus control, and the result/error/torch/zoom streams.
///
/// Must be disposed via [dispose] -- failing to do so leaks native
/// camera/stream resources for the lifetime of the isolate. In debug/profile
/// builds, a [Finalizer] logs a warning (not a hard error) if a controller
/// is garbage-collected while still apparently active.
class JkCameraScannerController {
  JkCameraScannerController() : creationId = _nextCreationId++ {
    if (!kReleaseMode) {
      _finalizer.attach(this, creationId, detach: this);
    }
  }

  static int _nextCreationId = 0;

  static final Finalizer<int> _finalizer = Finalizer<int>((int creationId) {
    debugPrint(
      'JkCameraScannerController (creationId: $creationId) was garbage-collected '
      'without calling dispose(). Always call dispose() when you are done with '
      'a ScannerView/controller.',
    );
  });

  /// Identifies this controller's native `ScannerPlatformView` for every
  /// platform channel call. Caller-assigned (not a Flutter-internal platform
  /// view id) and immutable for the controller's lifetime.
  final int creationId;

  JkCameraScanPlusPlatform get _platform => JkCameraScanPlusPlatform.instance;

  bool _disposed = false;

  /// Whether [dispose] has already been called.
  bool get isDisposed => _disposed;

  Stream<List<BarcodeResult>> get onScan => _platform.scanResults(creationId);

  Stream<TorchState> get onTorchStateChanged =>
      _platform.torchState(creationId);

  Stream<double> get onZoomChanged => _platform.zoomLevel(creationId);

  Stream<ScannerException> get onError => _platform.errors(creationId);

  /// Completes once the native camera session is bound and streaming frames.
  ///
  /// Never completes if the camera never starts (e.g. a permission denial);
  /// listen to [onError] as well rather than awaiting this alone.
  Future<void> get ready => _platform.cameraReady(creationId);

  /// Starts (or restarts) a scan session with [options].
  ///
  /// Changing options while already scanning requires [stop] then [start]
  /// again -- this is not hidden behind an implicit restart.
  Future<void> start({ScanOptions options = const ScanOptions()}) {
    _checkNotDisposed();
    return _platform.startScan(creationId, options);
  }

  Future<void> stop() {
    _checkNotDisposed();
    return _platform.stopScan(creationId);
  }

  Future<TorchState> toggleTorch() {
    _checkNotDisposed();
    return _platform.toggleTorch(creationId);
  }

  Future<void> setTorch(bool on) {
    _checkNotDisposed();
    return _platform.setTorch(creationId, on);
  }

  Future<CameraFacing> switchCamera() {
    _checkNotDisposed();
    return _platform.switchCamera(creationId);
  }

  /// [zoomRatio] is normalized `0.0..1.0`; native clamps to the hardware range.
  Future<void> setZoom(double zoomRatio) {
    _checkNotDisposed();
    return _platform.setZoom(creationId, zoomRatio);
  }

  /// [normalizedPosition]'s `dx`/`dy` must each be in `0.0..1.0`, relative to
  /// the `ScannerView`'s own rendered size -- the caller is responsible for
  /// normalizing e.g. a `GestureDetector`'s tap position against the
  /// widget's `RenderBox` size before calling this.
  Future<void> focusAt(Offset normalizedPosition) {
    _checkNotDisposed();
    return _platform.focusAt(
        creationId, normalizedPosition.dx, normalizedPosition.dy);
  }

  void _checkNotDisposed() {
    if (_disposed) {
      throw StateError('This JkCameraScannerController was already disposed.');
    }
  }

  /// Releases every native resource associated with this controller.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (!kReleaseMode) {
      _finalizer.detach(this);
    }
    _platform.disposeView(creationId);
  }
}
