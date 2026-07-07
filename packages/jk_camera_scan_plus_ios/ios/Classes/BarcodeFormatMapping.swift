import AVFoundation
import Vision

extension BarcodeFormatMessage {
  /// `nil` if this format has no `AVMetadataObject.ObjectType` equivalent.
  /// Codabar is the one format `AVCaptureMetadataOutput` cannot detect live
  /// on iOS at all -- gallery decode (Vision, see `visionSymbology`) is the
  /// only way to read a Codabar code on this platform.
  var avMetadataObjectType: AVMetadataObject.ObjectType? {
    switch self {
    case .qrCode: return .qr
    case .aztec: return .aztec
    case .codabar: return nil
    case .code39: return .code39
    case .code93: return .code93
    case .code128: return .code128
    case .dataMatrix: return .dataMatrix
    case .ean8: return .ean8
    // iOS reports UPC-A as EAN-13 with a leading zero; requesting either
    // format live means listening for `.ean13` and normalizing afterwards.
    case .ean13, .upcA: return .ean13
    case .itf: return .interleaved2of5
    case .pdf417: return .pdf417
    case .upcE: return .upce
    case .unknown: return nil
    }
  }

  @available(iOS 15.0, *)
  var visionSymbology: VNBarcodeSymbology? {
    switch self {
    case .qrCode: return .qr
    case .aztec: return .aztec
    case .codabar: return .codabar
    case .code39: return .code39
    case .code93: return .code93
    case .code128: return .code128
    case .dataMatrix: return .dataMatrix
    case .ean8: return .ean8
    case .ean13, .upcA: return .ean13
    case .itf: return .i2of5
    case .pdf417: return .pdf417
    case .upcE: return .upce
    case .unknown: return nil
    }
  }
}

/// Converts an AVFoundation live-detection type back to the wire enum,
/// normalizing the well-known iOS quirk where UPC-A is reported as EAN-13
/// with a leading zero digit.
func barcodeFormatMessage(for objectType: AVMetadataObject.ObjectType, stringValue: String?) -> BarcodeFormatMessage {
  switch objectType {
  case .qr: return .qrCode
  case .aztec: return .aztec
  case .code39, .code39Mod43: return .code39
  case .code93: return .code93
  case .code128: return .code128
  case .dataMatrix: return .dataMatrix
  case .ean8: return .ean8
  case .ean13:
    if let value = stringValue, value.hasPrefix("0"), value.count == 13 {
      return .upcA
    }
    return .ean13
  case .interleaved2of5, .itf14:
    return .itf
  case .pdf417:
    return .pdf417
  case .upce:
    return .upcE
  default:
    return .unknown
  }
}

@available(iOS 15.0, *)
func barcodeFormatMessage(for symbology: VNBarcodeSymbology, payload: String?) -> BarcodeFormatMessage {
  switch symbology {
  case .qr: return .qrCode
  case .aztec: return .aztec
  case .codabar: return .codabar
  case .code39, .code39Checksum, .code39FullASCII, .code39FullASCIIChecksum: return .code39
  case .code93, .code93i: return .code93
  case .code128: return .code128
  case .dataMatrix: return .dataMatrix
  case .ean8: return .ean8
  case .ean13:
    if let value = payload, value.hasPrefix("0"), value.count == 13 {
      return .upcA
    }
    return .ean13
  case .i2of5, .i2of5Checksum, .itf14: return .itf
  case .pdf417: return .pdf417
  case .upce: return .upcE
  default: return .unknown
  }
}
