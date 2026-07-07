import Flutter
import UIKit

/// Creates one [ScannerPlatformView] per Flutter `ScannerView` widget.
///
/// The `viewId` used for every subsequent `CameraScanHostApi` call is *not*
/// Flutter's own platform-view id; it's the caller-chosen `creationId` sent
/// through `creationParams`, so Dart can call `startScan` immediately
/// without waiting on a round trip.
final class ScannerPlatformViewFactory: NSObject, FlutterPlatformViewFactory {
  private let flutterApi: CameraScanFlutterApi
  private let permissionManager: CameraPermissionManager
  private let registerView: (Int64, ScannerPlatformView) -> Void
  private let tryClaimFacing: (Int64, CameraFacingMessage) -> Bool
  private let releaseFacing: (Int64) -> Void

  init(
    flutterApi: CameraScanFlutterApi,
    permissionManager: CameraPermissionManager,
    registerView: @escaping (Int64, ScannerPlatformView) -> Void,
    tryClaimFacing: @escaping (Int64, CameraFacingMessage) -> Bool,
    releaseFacing: @escaping (Int64) -> Void
  ) {
    self.flutterApi = flutterApi
    self.permissionManager = permissionManager
    self.registerView = registerView
    self.tryClaimFacing = tryClaimFacing
    self.releaseFacing = releaseFacing
    super.init()
  }

  func create(withFrame frame: CGRect, viewIdentifier flutterViewId: Int64, arguments args: Any?) -> FlutterPlatformView {
    let creationParams = args as? [String: Any]
    let creationId = (creationParams?["creationId"] as? NSNumber)?.int64Value ?? flutterViewId

    let view = ScannerPlatformView(
      frame: frame,
      viewId: creationId,
      flutterApi: flutterApi,
      permissionManager: permissionManager,
      tryClaimFacing: tryClaimFacing,
      releaseFacing: releaseFacing
    )
    registerView(creationId, view)
    return view
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    return FlutterStandardMessageCodec.sharedInstance()
  }
}
