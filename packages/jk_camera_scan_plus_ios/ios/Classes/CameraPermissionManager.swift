import AVFoundation

/// Requests camera access inline, tied to the exact moment a scan is
/// committed to (`startScan`), matching the Android implementation for API
/// symmetry.
final class CameraPermissionManager {
  func requestPermissionIfNeeded(completion: @escaping (Bool) -> Void) {
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .authorized:
      completion(true)
    case .notDetermined:
      AVCaptureDevice.requestAccess(for: .video) { granted in
        DispatchQueue.main.async { completion(granted) }
      }
    case .denied, .restricted:
      completion(false)
    @unknown default:
      completion(false)
    }
  }
}
