import AVFoundation
import Flutter
import UIKit

/// A `UIView` that forwards `layoutSubviews` so the preview/overlay layers
/// stay pinned to bounds across rotation/resize without any Flutter-side
/// signal (Flutter just resizes this view like any other).
private final class ContainerView: UIView {
  var onLayout: (() -> Void)?

  override func layoutSubviews() {
    super.layoutSubviews()
    onLayout?()
  }
}

/// One live-camera scanning session, backing a single Flutter `ScannerView`.
///
/// Owns: the AVCaptureSession, the cosmetic overlay, and its own
/// lifecycle/dispose bookkeeping. The session runs entirely on
/// [sessionQueue]; UI/Pigeon calls are always dispatched back to main.
final class ScannerPlatformView: NSObject, FlutterPlatformView {

  private let containerView = ContainerView()
  private let previewLayer: AVCaptureVideoPreviewLayer
  private let overlayLayer = ScanOverlayLayer()

  private let session = AVCaptureSession()
  private let sessionQueue = DispatchQueue(label: "com.jk.camera_scan_plus.session")
  private let metadataQueue = DispatchQueue(label: "com.jk.camera_scan_plus.metadata")
  private let metadataOutput = AVCaptureMetadataOutput()

  private let viewId: Int64
  private let flutterApi: CameraScanFlutterApi
  private let permissionManager: CameraPermissionManager
  private let tryClaimFacing: (Int64, CameraFacingMessage) -> Bool
  private let releaseFacing: (Int64) -> Void

  private var currentOptions: ScanOptionsMessage?
  private var currentDevice: AVCaptureDevice?
  private var isScanningIntended = false
  private var isDisposed = false
  private var cachedTorchOn = false

  private var debounceMap: [String: TimeInterval] = [:]
  private var focusRevertWorkItem: DispatchWorkItem?

  init(
    frame: CGRect,
    viewId: Int64,
    flutterApi: CameraScanFlutterApi,
    permissionManager: CameraPermissionManager,
    tryClaimFacing: @escaping (Int64, CameraFacingMessage) -> Bool,
    releaseFacing: @escaping (Int64) -> Void
  ) {
    self.viewId = viewId
    self.flutterApi = flutterApi
    self.permissionManager = permissionManager
    self.tryClaimFacing = tryClaimFacing
    self.releaseFacing = releaseFacing
    self.previewLayer = AVCaptureVideoPreviewLayer(session: session)
    super.init()

    containerView.frame = frame
    previewLayer.videoGravity = .resizeAspectFill
    containerView.layer.addSublayer(previewLayer)
    containerView.layer.addSublayer(overlayLayer)
    containerView.onLayout = { [weak self] in self?.updateLayerFrames() }
    updateLayerFrames()

    metadataOutput.setMetadataObjectsDelegate(self, queue: metadataQueue)

    let center = NotificationCenter.default
    center.addObserver(self, selector: #selector(handleWillResignActive), name: UIApplication.willResignActiveNotification, object: nil)
    center.addObserver(self, selector: #selector(handleDidBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
    center.addObserver(self, selector: #selector(handleOrientationChange), name: UIDevice.orientationDidChangeNotification, object: nil)

    setUpPinchToZoom()
  }

  func view() -> UIView { containerView }

  /// Called automatically by the Flutter iOS embedder when this platform
  /// view is removed (`FlutterPlatformView`'s optional `dispose()`).
  func dispose() {
    isDisposed = true
    NotificationCenter.default.removeObserver(self)
    focusRevertWorkItem?.cancel()
    releaseFacing(viewId)
    metadataOutput.setMetadataObjectsDelegate(nil, queue: nil)
    sessionQueue.async { [session] in
      session.stopRunning()
    }
  }

  private func updateLayerFrames() {
    previewLayer.frame = containerView.bounds
    overlayLayer.frame = containerView.bounds
  }

  // MARK: - CameraScanHostApi operations

  func startScan(options: ScanOptionsMessage, completion: @escaping (Result<Void, Error>) -> Void) {
    if isDisposed {
      completion(.failure(nativeError(.platformViewNotReady, "View has been disposed")))
      return
    }
    permissionManager.requestPermissionIfNeeded { [weak self] granted in
      guard let self = self, !self.isDisposed else { return }
      if !granted {
        completion(.failure(nativeError(.cameraPermissionDenied, "Camera permission denied")))
        return
      }
      self.doStartScan(options: options, completion: completion)
    }
  }

  private func doStartScan(options: ScanOptionsMessage, completion: @escaping (Result<Void, Error>) -> Void) {
    guard tryClaimFacing(viewId, options.facing) else {
      completion(.failure(nativeError(.cameraAlreadyInUse, "Another ScannerView is already bound to this camera facing")))
      return
    }
    currentOptions = options
    isScanningIntended = true
    sessionQueue.async { [weak self] in
      self?.configureSession(options: options)
      DispatchQueue.main.async { completion(.success(())) }
    }
  }

  func stopScan(completion: @escaping (Result<Void, Error>) -> Void) {
    isScanningIntended = false
    releaseFacing(viewId)
    sessionQueue.async { [weak self] in
      self?.session.stopRunning()
      DispatchQueue.main.async { completion(.success(())) }
    }
  }

  func toggleTorch(completion: @escaping (Result<TorchStateMessage, Error>) -> Void) {
    guard let device = currentDevice else {
      completion(.failure(nativeError(.cameraUnavailable, "No active camera session")))
      return
    }
    guard device.hasTorch else {
      completion(.success(.unavailable))
      return
    }
    let newOn = !cachedTorchOn
    setTorchInternal(on: newOn, device: device)
    completion(.success(newOn ? .on : .off))
  }

  func setTorch(on: Bool, completion: @escaping (Result<Void, Error>) -> Void) {
    guard let device = currentDevice else {
      completion(.failure(nativeError(.cameraUnavailable, "No active camera session")))
      return
    }
    guard device.hasTorch else {
      completion(.success(()))
      return
    }
    setTorchInternal(on: on, device: device)
    completion(.success(()))
  }

  private func setTorchInternal(on: Bool, device: AVCaptureDevice) {
    cachedTorchOn = on
    sessionQueue.async { [weak self] in
      do {
        try device.lockForConfiguration()
        device.torchMode = on ? .on : .off
        device.unlockForConfiguration()
      } catch {
        // Torch is best-effort; a lock failure just means the UI state
        // won't match hardware until the next successful set.
      }
      DispatchQueue.main.async {
        guard let self = self else { return }
        self.flutterApi.onTorchStateChanged(viewId: self.viewId, state: on ? .on : .off) { _ in }
      }
    }
  }

  func switchCamera(completion: @escaping (Result<CameraFacingMessage, Error>) -> Void) {
    guard let options = currentOptions else {
      completion(.failure(nativeError(.cameraUnavailable, "No active camera session")))
      return
    }
    let newFacing: CameraFacingMessage = options.facing == .back ? .front : .back
    guard tryClaimFacing(viewId, newFacing) else {
      completion(.failure(nativeError(.cameraAlreadyInUse, "Another ScannerView is already bound to this camera facing")))
      return
    }
    let newOptions = ScanOptionsMessage(
      formats: options.formats,
      detectMultiple: options.detectMultiple,
      facing: newFacing,
      debounceMs: options.debounceMs
    )
    currentOptions = newOptions
    sessionQueue.async { [weak self] in
      self?.configureSession(options: newOptions)
      DispatchQueue.main.async { completion(.success(newFacing)) }
    }
  }

  func setZoom(ratio: Double, completion: @escaping (Result<Void, Error>) -> Void) {
    guard let device = currentDevice else {
      completion(.failure(nativeError(.cameraUnavailable, "No active camera session")))
      return
    }
    applyZoom(ratio: ratio, device: device)
    completion(.success(()))
  }

  private func applyZoom(ratio: Double, device: AVCaptureDevice) {
    let clamped = min(max(ratio, 0), 1)
    sessionQueue.async { [weak self] in
      let minZoom = device.minAvailableVideoZoomFactor
      let maxZoom = device.maxAvailableVideoZoomFactor
      let factor = minZoom + CGFloat(clamped) * (maxZoom - minZoom)
      do {
        try device.lockForConfiguration()
        device.ramp(toVideoZoomFactor: factor, withRate: 4.0)
        device.unlockForConfiguration()
      } catch {
        // Zoom is best-effort.
      }
      DispatchQueue.main.async {
        guard let self = self else { return }
        self.flutterApi.onZoomChanged(viewId: self.viewId, ratio: clamped) { _ in }
      }
    }
  }

  func focusAt(x: Double, y: Double, completion: @escaping (Result<Void, Error>) -> Void) {
    guard let device = currentDevice else {
      completion(.failure(nativeError(.cameraUnavailable, "No active camera session")))
      return
    }
    let layerPoint = CGPoint(x: CGFloat(x) * containerView.bounds.width, y: CGFloat(y) * containerView.bounds.height)
    let devicePoint = previewLayer.captureDevicePointConverted(fromLayerPoint: layerPoint)
    sessionQueue.async { [weak self] in
      guard let self = self else { return }
      do {
        try device.lockForConfiguration()
        if device.isFocusPointOfInterestSupported {
          device.focusPointOfInterest = devicePoint
          device.focusMode = .autoFocus
        }
        if device.isExposurePointOfInterestSupported {
          device.exposurePointOfInterest = devicePoint
          device.exposureMode = .autoExpose
        }
        device.unlockForConfiguration()
      } catch {
        // Focus is best-effort.
      }
      self.scheduleFocusRevert(device: device)
    }
    completion(.success(()))
  }

  /// AVFoundation has no `autoCancelDuration`-equivalent API (unlike
  /// CameraX's `FocusMeteringAction`), so continuous AF/AE is restored
  /// manually after 3 seconds to match Android's behavior.
  private func scheduleFocusRevert(device: AVCaptureDevice) {
    focusRevertWorkItem?.cancel()
    let workItem = DispatchWorkItem {
      do {
        try device.lockForConfiguration()
        if device.isFocusModeSupported(.continuousAutoFocus) {
          device.focusMode = .continuousAutoFocus
        }
        if device.isExposureModeSupported(.continuousAutoExposure) {
          device.exposureMode = .continuousAutoExposure
        }
        device.unlockForConfiguration()
      } catch {
        // Best-effort.
      }
    }
    focusRevertWorkItem = workItem
    sessionQueue.asyncAfter(deadline: .now() + 3, execute: workItem)
  }

  // MARK: - Session configuration (always runs on sessionQueue)

  private func configureSession(options: ScanOptionsMessage) {
    guard applySessionConfiguration(options: options) else { return }

    // startRunning() must happen strictly after commitConfiguration() has
    // returned -- calling it while configuration is still open throws
    // "startRunning may not be called between calls to beginConfiguration
    // and commitConfiguration".
    session.startRunning()
    updateVideoOrientation()

    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.flutterApi.onCameraReady(viewId: self.viewId) { _ in }
    }
  }

  /// Returns `true` if the session was configured successfully.
  private func applySessionConfiguration(options: ScanOptionsMessage) -> Bool {
    session.beginConfiguration()
    defer { session.commitConfiguration() }

    for input in session.inputs { session.removeInput(input) }
    for output in session.outputs { session.removeOutput(output) }

    let position: AVCaptureDevice.Position = options.facing == .front ? .front : .back
    guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position) else {
      emitError(.cameraUnavailable, "No camera available for the requested facing")
      return false
    }
    guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
      emitError(.cameraUnavailable, "Unable to add camera input")
      return false
    }
    session.addInput(input)
    currentDevice = device
    cachedTorchOn = false

    guard session.canAddOutput(metadataOutput) else {
      emitError(.cameraUnavailable, "Unable to add metadata output")
      return false
    }
    session.addOutput(metadataOutput)

    let requestedTypes = options.formats.compactMap { $0?.avMetadataObjectType }
    let availableTypes = metadataOutput.availableMetadataObjectTypes
    metadataOutput.metadataObjectTypes = requestedTypes.isEmpty
      ? availableTypes
      : requestedTypes.filter { availableTypes.contains($0) }

    return true
  }

  private func emitError(_ code: NativeErrorCode, _ message: String) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.flutterApi.onError(
        viewId: self.viewId,
        error: ScannerErrorMessage(code: code.asErrorCodeMessage, message: message)
      ) { _ in }
    }
  }

  // MARK: - App lifecycle

  @objc private func handleWillResignActive() {
    sessionQueue.async { [weak self] in
      self?.session.stopRunning()
    }
  }

  @objc private func handleDidBecomeActive() {
    guard isScanningIntended else { return }
    sessionQueue.async { [weak self] in
      self?.session.startRunning()
    }
    // Torch is forced off by iOS when the session stops.
    if cachedTorchOn {
      cachedTorchOn = false
      DispatchQueue.main.async { [weak self] in
        guard let self = self else { return }
        self.flutterApi.onTorchStateChanged(viewId: self.viewId, state: .off) { _ in }
      }
    }
  }

  @objc private func handleOrientationChange() {
    updateVideoOrientation()
  }

  private func updateVideoOrientation() {
    guard let connection = previewLayer.connection, connection.isVideoOrientationSupported else { return }
    let orientation: AVCaptureVideoOrientation
    switch UIDevice.current.orientation {
    case .portrait: orientation = .portrait
    case .portraitUpsideDown: orientation = .portraitUpsideDown
    // AVFoundation's videoOrientation is intentionally the mirror of
    // UIDeviceOrientation for landscape -- this is not a bug.
    case .landscapeLeft: orientation = .landscapeRight
    case .landscapeRight: orientation = .landscapeLeft
    default: return
    }
    connection.videoOrientation = orientation
  }

  // MARK: - Pinch to zoom

  private func setUpPinchToZoom() {
    let recognizer = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
    containerView.addGestureRecognizer(recognizer)
  }

  @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
    guard let device = currentDevice, recognizer.state == .changed || recognizer.state == .began else { return }
    sessionQueue.async { [weak self] in
      guard let self = self else { return }
      let minZoom = device.minAvailableVideoZoomFactor
      let maxZoom = device.maxAvailableVideoZoomFactor
      let currentLinear = (device.videoZoomFactor - minZoom) / max(maxZoom - minZoom, 0.0001)
      let delta = Double(recognizer.scale - 1.0)
      let newLinear = min(max(Double(currentLinear) + delta, 0), 1)
      let factor = minZoom + CGFloat(newLinear) * (maxZoom - minZoom)
      do {
        try device.lockForConfiguration()
        device.videoZoomFactor = factor
        device.unlockForConfiguration()
      } catch {
        // Best-effort.
      }
      DispatchQueue.main.async {
        self.flutterApi.onZoomChanged(viewId: self.viewId, ratio: newLinear) { _ in }
      }
    }
    recognizer.scale = 1.0
  }
}

extension ScannerPlatformView: AVCaptureMetadataOutputObjectsDelegate {
  func metadataOutput(
    _ output: AVCaptureMetadataOutput,
    didOutput metadataObjects: [AVMetadataObject],
    from connection: AVCaptureConnection
  ) {
    guard !isDisposed, let options = currentOptions else { return }
    let codeObjects = metadataObjects.compactMap { $0 as? AVMetadataMachineReadableCodeObject }
    if codeObjects.isEmpty { return }

    let now = Date().timeIntervalSince1970
    let debounceSeconds = Double(options.debounceMs) / 1000.0
    let eligible = codeObjects.filter { object in
      guard let value = object.stringValue else { return false }
      let key = "\(object.type.rawValue):\(value)"
      if debounceSeconds <= 0 { return true }
      if let last = debounceMap[key], now - last < debounceSeconds {
        return false
      }
      debounceMap[key] = now
      return true
    }
    if eligible.isEmpty { return }

    let selected = options.detectMultiple ? eligible : [eligible.max(by: { area($0) < area($1) })].compactMap { $0 }

    updateOverlay(selected)

    let results = selected.map { object -> BarcodeResultMessage in
      let value = object.stringValue
      let format = barcodeFormatMessage(for: object.type, stringValue: value)
      return BarcodeResultMessage(format: format, rawValue: value, displayValue: value)
    }
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.flutterApi.onScanResult(viewId: self.viewId, results: results) { _ in }
    }
  }

  private func area(_ object: AVMetadataMachineReadableCodeObject) -> CGFloat {
    return object.bounds.width * object.bounds.height
  }

  /// Purely cosmetic; failures here must never affect detection delivery above.
  private func updateOverlay(_ objects: [AVMetadataMachineReadableCodeObject]) {
    guard let target = objects.max(by: { area($0) < area($1) }) else { return }
    guard let transformed = previewLayer.transformedMetadataObject(for: target) as? AVMetadataMachineReadableCodeObject else {
      return
    }
    let bounds = transformed.bounds
    // 1D/linear formats (Code128, EAN, PDF417, ...) yield thin, edge-hugging
    // boxes that can transform to a degenerate rect; showFocusBox guards
    // against this too, but skip the pointless dispatch when already known bad.
    guard bounds.width > 0, bounds.height > 0,
      bounds.origin.x.isFinite, bounds.origin.y.isFinite,
      bounds.width.isFinite, bounds.height.isFinite
    else {
      return
    }
    DispatchQueue.main.async { [weak self] in
      self?.overlayLayer.showFocusBox(bounds)
    }
  }
}
