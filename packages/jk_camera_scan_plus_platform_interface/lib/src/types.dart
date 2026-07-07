import 'messages.g.dart';

/// A barcode/QR code symbology.
enum BarcodeFormat {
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
  unknown;

  /// Converts from the wire representation, degrading any format this build
  /// doesn't recognize (e.g. one added by a newer native implementation) to
  /// [unknown] instead of throwing.
  static BarcodeFormat fromMessage(BarcodeFormatMessage message) {
    switch (message) {
      case BarcodeFormatMessage.qrCode:
        return BarcodeFormat.qrCode;
      case BarcodeFormatMessage.aztec:
        return BarcodeFormat.aztec;
      case BarcodeFormatMessage.codabar:
        return BarcodeFormat.codabar;
      case BarcodeFormatMessage.code39:
        return BarcodeFormat.code39;
      case BarcodeFormatMessage.code93:
        return BarcodeFormat.code93;
      case BarcodeFormatMessage.code128:
        return BarcodeFormat.code128;
      case BarcodeFormatMessage.dataMatrix:
        return BarcodeFormat.dataMatrix;
      case BarcodeFormatMessage.ean8:
        return BarcodeFormat.ean8;
      case BarcodeFormatMessage.ean13:
        return BarcodeFormat.ean13;
      case BarcodeFormatMessage.itf:
        return BarcodeFormat.itf;
      case BarcodeFormatMessage.pdf417:
        return BarcodeFormat.pdf417;
      case BarcodeFormatMessage.upcA:
        return BarcodeFormat.upcA;
      case BarcodeFormatMessage.upcE:
        return BarcodeFormat.upcE;
      case BarcodeFormatMessage.unknown:
        return BarcodeFormat.unknown;
    }
  }

  BarcodeFormatMessage toMessage() {
    switch (this) {
      case BarcodeFormat.qrCode:
        return BarcodeFormatMessage.qrCode;
      case BarcodeFormat.aztec:
        return BarcodeFormatMessage.aztec;
      case BarcodeFormat.codabar:
        return BarcodeFormatMessage.codabar;
      case BarcodeFormat.code39:
        return BarcodeFormatMessage.code39;
      case BarcodeFormat.code93:
        return BarcodeFormatMessage.code93;
      case BarcodeFormat.code128:
        return BarcodeFormatMessage.code128;
      case BarcodeFormat.dataMatrix:
        return BarcodeFormatMessage.dataMatrix;
      case BarcodeFormat.ean8:
        return BarcodeFormatMessage.ean8;
      case BarcodeFormat.ean13:
        return BarcodeFormatMessage.ean13;
      case BarcodeFormat.itf:
        return BarcodeFormatMessage.itf;
      case BarcodeFormat.pdf417:
        return BarcodeFormatMessage.pdf417;
      case BarcodeFormat.upcA:
        return BarcodeFormatMessage.upcA;
      case BarcodeFormat.upcE:
        return BarcodeFormatMessage.upcE;
      case BarcodeFormat.unknown:
        return BarcodeFormatMessage.unknown;
    }
  }
}

/// Torch (flashlight) state, including a hardware-driven `unavailable` when
/// the device has no flash unit.
enum TorchState {
  off,
  on,
  unavailable;

  static TorchState fromMessage(TorchStateMessage message) {
    switch (message) {
      case TorchStateMessage.off:
        return TorchState.off;
      case TorchStateMessage.on:
        return TorchState.on;
      case TorchStateMessage.unavailable:
        return TorchState.unavailable;
    }
  }

  TorchStateMessage toMessage() {
    switch (this) {
      case TorchState.off:
        return TorchStateMessage.off;
      case TorchState.on:
        return TorchStateMessage.on;
      case TorchState.unavailable:
        return TorchStateMessage.unavailable;
    }
  }
}

/// Which physical camera a `ScannerView` is bound to.
enum CameraFacing {
  back,
  front;

  static CameraFacing fromMessage(CameraFacingMessage message) {
    switch (message) {
      case CameraFacingMessage.back:
        return CameraFacing.back;
      case CameraFacingMessage.front:
        return CameraFacing.front;
    }
  }

  CameraFacingMessage toMessage() {
    switch (this) {
      case CameraFacing.back:
        return CameraFacingMessage.back;
      case CameraFacing.front:
        return CameraFacingMessage.front;
    }
  }
}

/// A single decoded barcode/QR code.
///
/// No corner points / bounding box are exposed here by design: overlay math
/// stays fully native and never crosses the platform-channel boundary.
class BarcodeResult {
  const BarcodeResult({required this.format, this.rawValue, this.displayValue});

  factory BarcodeResult.fromMessage(BarcodeResultMessage message) {
    return BarcodeResult(
      format: BarcodeFormat.fromMessage(message.format),
      rawValue: message.rawValue,
      displayValue: message.displayValue,
    );
  }

  final BarcodeFormat format;

  /// The raw decoded bytes as a string. Null if the underlying bytes could
  /// not be decoded as UTF-8 (e.g. some binary-encoded formats).
  final String? rawValue;

  /// The native "safe to show" fallback representation. Prefer this for
  /// display purposes; prefer [rawValue] for exact-match/parsing logic.
  final String? displayValue;

  @override
  String toString() =>
      'BarcodeResult(format: $format, rawValue: $rawValue, displayValue: $displayValue)';
}

/// Options controlling a scan session or a one-shot gallery decode.
///
/// Passed once at `startScan`; changing options mid-session requires
/// stopping and starting the scan again.
class ScanOptions {
  const ScanOptions({
    this.formats = const <BarcodeFormat>{},
    this.detectMultiple = false,
    this.facing = CameraFacing.back,
    this.debounce = const Duration(milliseconds: 1500),
  });

  /// Scans for every supported format.
  const ScanOptions.allFormats({
    bool detectMultiple = false,
    CameraFacing facing = CameraFacing.back,
    Duration debounce = const Duration(milliseconds: 1500),
  }) : this(
          formats: const <BarcodeFormat>{},
          detectMultiple: detectMultiple,
          facing: facing,
          debounce: debounce,
        );

  /// Restricts detection to QR codes only, narrowing the native detector
  /// itself (a real performance win, not just Dart-side filtering).
  const ScanOptions.qrOnly({
    bool detectMultiple = false,
    CameraFacing facing = CameraFacing.back,
    Duration debounce = const Duration(milliseconds: 1500),
  }) : this(
          formats: const <BarcodeFormat>{BarcodeFormat.qrCode},
          detectMultiple: detectMultiple,
          facing: facing,
          debounce: debounce,
        );

  /// The barcode formats to detect. An empty set means "all formats".
  final Set<BarcodeFormat> formats;

  /// If `false` (default), only the most prominent (largest) barcode in
  /// frame is delivered per detection. If `true`, all detected barcodes are
  /// delivered in one batch.
  final bool detectMultiple;

  final CameraFacing facing;

  /// Minimum time between repeated deliveries of the same `format+rawValue`.
  /// [Duration.zero] disables debouncing.
  final Duration debounce;

  /// Converts to the wire type. An empty [formats] set is passed through as
  /// an empty list; native implementations treat empty (or [unknown]-only)
  /// as "detect all supported formats".
  ScanOptionsMessage toMessage() {
    return ScanOptionsMessage(
      formats: formats.map((format) => format.toMessage()).toList(),
      detectMultiple: detectMultiple,
      facing: facing.toMessage(),
      debounceMs: debounce.inMilliseconds,
    );
  }
}
