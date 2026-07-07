import Flutter
import UIKit

/// The iOS implementation of the jk_camera_scan_plus plugin.
public class JkCameraScanPlusIosPlugin: NSObject, FlutterPlugin, CameraScanHostApi {

  private var flutterApi: CameraScanFlutterApi?
  private let permissionManager = CameraPermissionManager()
  private let galleryDecoder = GalleryDecoder()
  private var views: [Int64: ScannerPlatformView] = [:]

  /// `viewId -> facing`, populated only while a view actively holds a bound camera.
  private var boundFacings: [Int64: CameraFacingMessage] = [:]

  public static func register(with registrar: FlutterPluginRegistrar) {
    let instance = JkCameraScanPlusIosPlugin()
    let messenger = registrar.messenger()
    let api = CameraScanFlutterApi(binaryMessenger: messenger)
    instance.flutterApi = api

    CameraScanHostApiSetup.setUp(binaryMessenger: messenger, api: instance)

    let factory = ScannerPlatformViewFactory(
      flutterApi: api,
      permissionManager: instance.permissionManager,
      registerView: { [weak instance] viewId, view in instance?.views[viewId] = view },
      tryClaimFacing: { [weak instance] viewId, facing in instance?.tryClaimFacing(viewId, facing) ?? false },
      releaseFacing: { [weak instance] viewId in instance?.releaseFacing(viewId) }
    )
    registrar.register(factory, withId: "jk_camera_scan_plus/scanner_view")
  }

  /// Same-facing conflict guard: allowed across different facings, rejected within the same one.
  private func tryClaimFacing(_ viewId: Int64, _ facing: CameraFacingMessage) -> Bool {
    let conflict = boundFacings.contains { key, value in key != viewId && value == facing }
    if conflict { return false }
    boundFacings[viewId] = facing
    return true
  }

  private func releaseFacing(_ viewId: Int64) {
    boundFacings.removeValue(forKey: viewId)
  }

  private func withView<T>(
    _ viewId: Int64,
    _ completion: @escaping (Result<T, Error>) -> Void,
    _ body: (ScannerPlatformView) -> Void
  ) {
    guard let view = views[viewId] else {
      completion(.failure(nativeError(.platformViewNotReady, "No ScannerView with id \(viewId)")))
      return
    }
    body(view)
  }

  // MARK: - CameraScanHostApi

  func startScan(viewId: Int64, options: ScanOptionsMessage, completion: @escaping (Result<Void, Error>) -> Void) {
    withView(viewId, completion) { $0.startScan(options: options, completion: completion) }
  }

  func stopScan(viewId: Int64, completion: @escaping (Result<Void, Error>) -> Void) {
    withView(viewId, completion) { $0.stopScan(completion: completion) }
  }

  func toggleTorch(viewId: Int64, completion: @escaping (Result<TorchStateMessage, Error>) -> Void) {
    withView(viewId, completion) { $0.toggleTorch(completion: completion) }
  }

  func setTorch(viewId: Int64, on: Bool, completion: @escaping (Result<Void, Error>) -> Void) {
    withView(viewId, completion) { $0.setTorch(on: on, completion: completion) }
  }

  func switchCamera(viewId: Int64, completion: @escaping (Result<CameraFacingMessage, Error>) -> Void) {
    withView(viewId, completion) { $0.switchCamera(completion: completion) }
  }

  func setZoom(viewId: Int64, zoomRatio: Double, completion: @escaping (Result<Void, Error>) -> Void) {
    withView(viewId, completion) { $0.setZoom(ratio: zoomRatio, completion: completion) }
  }

  func focusAt(viewId: Int64, x: Double, y: Double, completion: @escaping (Result<Void, Error>) -> Void) {
    withView(viewId, completion) { $0.focusAt(x: x, y: y, completion: completion) }
  }

  func scanImagePath(
    path: String,
    options: ScanOptionsMessage,
    completion: @escaping (Result<[BarcodeResultMessage], Error>) -> Void
  ) {
    galleryDecoder.decode(path: path, options: options, completion: completion)
  }
}
