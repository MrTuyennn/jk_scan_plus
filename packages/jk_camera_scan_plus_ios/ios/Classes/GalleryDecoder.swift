import Foundation
import ImageIO
import Vision

/// One-shot gallery-image decode (`scanImagePath`). Stateless: usable with
/// zero live scan sessions, not tied to any `ScannerPlatformView`.
final class GalleryDecoder {

  /// Matches Android's `BitmapFactory` downscale cap.
  private static let maxDimension = 4096

  func decode(
    path: String,
    options: ScanOptionsMessage,
    completion: @escaping (Result<[BarcodeResultMessage], Error>) -> Void
  ) {
    guard FileManager.default.fileExists(atPath: path) else {
      completion(.failure(nativeError(.invalidImagePath, "Image file does not exist: \(path)")))
      return
    }

    let url = URL(fileURLWithPath: path)
    guard let imageSource = CGImageSourceCreateWithURL(url as CFURL, nil) else {
      completion(.failure(nativeError(.invalidImagePath, "Unable to read image (not a valid image): \(path)")))
      return
    }

    // Handled natively by ImageIO/CGImageSource with zero extra code -- this
    // covers HEIC transparently, same as any other format.
    let thumbnailOptions: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceThumbnailMaxPixelSize: Self.maxDimension,
      kCGImageSourceCreateThumbnailWithTransform: true,
    ]
    guard let cgImage = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, thumbnailOptions as CFDictionary) else {
      completion(.failure(nativeError(.decodeFailed, "Failed to decode image file: \(path)")))
      return
    }

    // kCGImageSourceCreateThumbnailWithTransform already applies EXIF
    // orientation to the pixel data, so the handler is told `.up`.
    let requestHandler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
    let request = VNDetectBarcodesRequest { [weak self] request, error in
      guard let self = self else { return }
      if let error = error {
        completion(.failure(nativeError(.decodeFailed, "Vision failed to process image: \(error.localizedDescription)")))
        return
      }
      // No barcode found -> empty list, not an error.
      let observations = (request.results as? [VNBarcodeObservation]) ?? []
      let results = self.mapObservations(observations, formats: options.formats)
      completion(.success(results))
    }

    if #available(iOS 15.0, *) {
      let requestedSymbologies = options.formats
        .compactMap { $0?.visionSymbology }
      if !requestedSymbologies.isEmpty {
        request.symbologies = requestedSymbologies
      }
    }

    do {
      try requestHandler.perform([request])
    } catch {
      completion(.failure(nativeError(.decodeFailed, "Vision failed to process image: \(error.localizedDescription)")))
    }
  }

  private func mapObservations(
    _ observations: [VNBarcodeObservation],
    formats: [BarcodeFormatMessage?]
  ) -> [BarcodeResultMessage] {
    return observations.compactMap { observation in
      let rawValue = observation.payloadStringValue
      guard rawValue != nil else { return nil }
      let format: BarcodeFormatMessage
      if #available(iOS 15.0, *) {
        format = barcodeFormatMessage(for: observation.symbology, payload: rawValue)
      } else {
        format = .unknown
      }
      return BarcodeResultMessage(format: format, rawValue: rawValue, displayValue: rawValue)
    }
  }
}
