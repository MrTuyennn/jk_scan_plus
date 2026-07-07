import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:jk_camera_scan_plus_platform_interface/jk_camera_scan_plus_platform_interface.dart';

import 'controller.dart';

/// Builds a replacement for the camera preview when [ScannerView] can't
/// start (most commonly a permission denial).
typedef ScannerErrorBuilder = Widget Function(
    BuildContext context, ScannerException error);

/// Live camera QR/barcode scanner view.
///
/// Two ownership modes, mirroring `CameraController`/`video_player`:
///  * **Simple mode**: don't pass [controller] -- the widget creates and
///    disposes its own, so `ScannerView(onScan: ...)` alone is a complete
///    scanner in three lines.
///  * **Advanced mode**: pass your own [controller] -- you own its lifecycle
///    (including calling `dispose()`); the widget never disposes a
///    controller it didn't create.
///
/// A scan session auto-starts using [options] once the native view is
/// created, regardless of which mode is used above.
class ScannerView extends StatefulWidget {
  const ScannerView({
    super.key,
    this.controller,
    this.options = const ScanOptions(),
    this.onScan,
    this.onError,
    this.loadingBuilder,
    this.errorBuilder,
  });

  /// Supply this for advanced mode (you own the controller). Leave null for
  /// simple mode (the widget creates and disposes its own).
  final JkCameraScannerController? controller;

  /// Options for the auto-started scan session. Changing this after the
  /// session has started stops and restarts it with the new options.
  final ScanOptions options;

  final ValueChanged<List<BarcodeResult>>? onScan;

  /// Called for every error, fatal or not. See also [errorBuilder], which
  /// only fires for errors that prevent the camera from ever becoming ready.
  final ValueChanged<ScannerException>? onError;

  /// Shown while waiting for the native camera session to become ready.
  /// Defaults to an empty black box.
  final WidgetBuilder? loadingBuilder;

  /// Shown instead of the camera preview if it never becomes ready (e.g. a
  /// permission denial), instead of hanging on the loading state forever.
  /// Defaults to a minimal built-in placeholder.
  final ScannerErrorBuilder? errorBuilder;

  @override
  State<ScannerView> createState() => _ScannerViewState();
}

class _ScannerViewState extends State<ScannerView> {
  late JkCameraScannerController _controller;
  bool _ownsController = false;
  bool _isReady = false;
  ScannerException? _fatalError;

  StreamSubscription<List<BarcodeResult>>? _scanSubscription;
  StreamSubscription<ScannerException>? _errorSubscription;

  @override
  void initState() {
    super.initState();
    _attachController();
  }

  @override
  void didUpdateWidget(covariant ScannerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      _detachController();
      _attachController();
    } else if (widget.options != oldWidget.options && _isReady) {
      unawaited(_controller
          .stop()
          .then((_) => _controller.start(options: widget.options)));
    }
  }

  void _attachController() {
    final JkCameraScannerController? provided = widget.controller;
    if (provided != null) {
      _controller = provided;
      _ownsController = false;
    } else {
      _controller = JkCameraScannerController();
      _ownsController = true;
    }

    _scanSubscription = _controller.onScan.listen(widget.onScan);
    _errorSubscription = _controller.onError.listen(_handleError);
    unawaited(
      _controller.ready.then((_) {
        if (mounted) setState(() => _isReady = true);
      }),
    );
  }

  void _detachController() {
    _scanSubscription?.cancel();
    _errorSubscription?.cancel();
    if (_ownsController) {
      _controller.dispose();
    }
    _isReady = false;
    _fatalError = null;
  }

  void _handleError(ScannerException error) {
    widget.onError?.call(error);
    // Only errors that arrive before the camera ever becomes ready replace
    // the preview outright; once running, errors are the consumer's to
    // handle via onError (the view keeps showing the live preview).
    if (!_isReady && mounted) {
      setState(() => _fatalError = error);
    }
  }

  @override
  void dispose() {
    _detachController();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ScannerException? error = _fatalError;
    if (error != null) {
      return widget.errorBuilder?.call(context, error) ??
          _DefaultErrorView(error: error);
    }

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        JkCameraScanPlusPlatform.instance.buildScannerView(
          creationId: _controller.creationId,
          options: widget.options,
          onCreated: (int _) {
            unawaited(_controller.start(options: widget.options));
          },
        ),
        if (!_isReady)
          (widget.loadingBuilder?.call(context) ?? const _DefaultLoadingView()),
      ],
    );
  }
}

class _DefaultLoadingView extends StatelessWidget {
  const _DefaultLoadingView();

  @override
  Widget build(BuildContext context) =>
      const ColoredBox(color: Color(0xFF000000));
}

class _DefaultErrorView extends StatelessWidget {
  const _DefaultErrorView({required this.error});

  final ScannerException error;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF000000),
      child: Center(
        child: Text(
          error.message,
          style: const TextStyle(color: Color(0xFFFFFFFF)),
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}
