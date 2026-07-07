import 'dart:async';

import 'messages.g.dart';
import 'scanner_exception.dart';
import 'types.dart';

/// Fans out [CameraScanFlutterApi] (native -> Flutter) callbacks into
/// per-[viewId] streams/futures, converting Pigeon message types to the
/// hand-written public types along the way so nothing above this layer ever
/// touches a `*Message` type.
///
/// A single instance is registered as the one and only [CameraScanFlutterApi]
/// handler for the whole isolate; native code is expected to always pass the
/// `viewId` it was given at `startScan`/`scanImagePath` time.
class FlutterApiRouter implements CameraScanFlutterApi {
  FlutterApiRouter() {
    CameraScanFlutterApi.setUp(this);
  }

  final Map<int, StreamController<List<BarcodeResult>>> _scanResults =
      <int, StreamController<List<BarcodeResult>>>{};
  final Map<int, StreamController<TorchState>> _torchState =
      <int, StreamController<TorchState>>{};
  final Map<int, StreamController<double>> _zoomLevel =
      <int, StreamController<double>>{};
  final Map<int, StreamController<ScannerException>> _errors =
      <int, StreamController<ScannerException>>{};
  final Map<int, Completer<void>> _cameraReady = <int, Completer<void>>{};

  StreamController<T> _controllerFor<T>(
      Map<int, StreamController<T>> map, int viewId) {
    return map.putIfAbsent(viewId, StreamController<T>.broadcast);
  }

  Stream<List<BarcodeResult>> scanResults(int viewId) =>
      _controllerFor(_scanResults, viewId).stream;

  Stream<TorchState> torchState(int viewId) =>
      _controllerFor(_torchState, viewId).stream;

  Stream<double> zoomLevel(int viewId) =>
      _controllerFor(_zoomLevel, viewId).stream;

  Stream<ScannerException> errors(int viewId) =>
      _controllerFor(_errors, viewId).stream;

  Future<void> cameraReady(int viewId) {
    return _cameraReady.putIfAbsent(viewId, () => Completer<void>()).future;
  }

  /// Releases every stream/completer scoped to [viewId]. Must be called
  /// when a `ScannerView`/controller owning this id is disposed, otherwise
  /// the broadcast controllers leak for the lifetime of the isolate.
  void dispose(int viewId) {
    _scanResults.remove(viewId)?.close();
    _torchState.remove(viewId)?.close();
    _zoomLevel.remove(viewId)?.close();
    _errors.remove(viewId)?.close();
    _cameraReady.remove(viewId);
  }

  @override
  void onScanResult(int viewId, List<BarcodeResultMessage> results) {
    _controllerFor(_scanResults, viewId).add(
      results.map(BarcodeResult.fromMessage).toList(),
    );
  }

  @override
  void onTorchStateChanged(int viewId, TorchStateMessage state) {
    _controllerFor(_torchState, viewId).add(TorchState.fromMessage(state));
  }

  @override
  void onZoomChanged(int viewId, double ratio) {
    _controllerFor(_zoomLevel, viewId).add(ratio);
  }

  @override
  void onError(int viewId, ScannerErrorMessage error) {
    _controllerFor(_errors, viewId).add(ScannerException.fromMessage(error));
  }

  @override
  void onCameraReady(int viewId) {
    final Completer<void> completer =
        _cameraReady.putIfAbsent(viewId, () => Completer<void>());
    if (!completer.isCompleted) {
      completer.complete();
    }
  }
}
