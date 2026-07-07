import QuartzCore
import UIKit

/// Purely cosmetic scan overlay drawn on top of the camera preview.
///
/// The white guide square sits at the center by default with a scan-line
/// sliding inside it, auto-starting as soon as this layer has a size (i.e.
/// as soon as the camera preview attaches, no explicit trigger needed).
/// There is no separate "detection box": when a barcode is found, this
/// *same* square animates from its current rect to the barcode's real
/// location (turning green), then animates back to the default center rect
/// (turning white again) once done, resuming the scan-line. Timing (150ms
/// move, 400ms return) is numerically matched to Android's `ScanOverlayView`
/// so the two platforms feel identical -- Kotlin/Swift can't literally share
/// the constant, hence this note.
final class ScanOverlayLayer: CALayer {

  private static let frameSizeRatio: CGFloat = 0.7
  private static let frameCornerRadius: CGFloat = 16
  private static let scanLineDuration: CFTimeInterval = 1.8
  private static let focusMoveDuration: CFTimeInterval = 0.15
  private static let focusReturnDuration: CFTimeInterval = 0.4

  private let dimLayer = CAShapeLayer()
  private let frameLayer = CAShapeLayer()
  private let scanLineLayer = CAGradientLayer()

  private var defaultFrameRect: CGRect = .zero
  /// The guide square's current *model* rect (not a mid-animation
  /// presentation value) -- updated immediately when a transition starts, so
  /// a second detection arriving mid-transition can read a consistent value.
  private var currentFrameRect: CGRect = .zero

  /// Explicit visibility intent for the scan line, tracked separately from
  /// `scanLineLayer.opacity` -- that layer starts at opacity 0 before its
  /// first layout pass, so reading it back to decide whether to keep the
  /// line visible would (and once did) keep it hidden forever until the
  /// first detection cycle happened to call `resumeScanLineAnimation`.
  private var isScanLineHidden = false

  /// Bumped on every `showFocusBox` call; lets a stale completion block from
  /// a superseded transition (e.g. two detections within the ~550ms
  /// move+return window) recognize it's no longer current and no-op instead
  /// of firing `returnToDefault`/`resumeScanLineAnimation` out of turn.
  private var transitionGeneration = 0

  override init() {
    super.init()
    setUpLayers()
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    setUpLayers()
  }

  override init(layer: Any) {
    super.init(layer: layer)
  }

  private func setUpLayers() {
    dimLayer.fillColor = UIColor.black.withAlphaComponent(0.6).cgColor
    dimLayer.fillRule = .evenOdd
    addSublayer(dimLayer)

    frameLayer.fillColor = UIColor.clear.cgColor
    frameLayer.strokeColor = UIColor.white.cgColor
    frameLayer.lineWidth = 3
    addSublayer(frameLayer)

    scanLineLayer.colors = [
      UIColor.green.withAlphaComponent(0).cgColor,
      UIColor.green.cgColor,
      UIColor.green.withAlphaComponent(0).cgColor,
    ]
    scanLineLayer.startPoint = CGPoint(x: 0, y: 0.5)
    scanLineLayer.endPoint = CGPoint(x: 1, y: 0.5)
    scanLineLayer.opacity = 0
    addSublayer(scanLineLayer)
  }

  override func layoutSublayers() {
    super.layoutSublayers()
    guard bounds.width > 0, bounds.height > 0 else { return }

    let side = min(bounds.width, bounds.height) * Self.frameSizeRatio
    defaultFrameRect = CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)

    dimLayer.frame = bounds
    frameLayer.frame = bounds

    let isMidTransition = frameLayer.animation(forKey: "focusMove") != nil
      || frameLayer.animation(forKey: "focusReturn") != nil
    if !isMidTransition {
      currentFrameRect = defaultFrameRect
      frameLayer.path = framePath(for: defaultFrameRect)
      dimLayer.path = dimPath(hole: defaultFrameRect)
    }

    scanLineLayer.frame = CGRect(x: defaultFrameRect.minX, y: defaultFrameRect.minY, width: defaultFrameRect.width, height: 3)

    // Geometry changed, so any in-flight scan-line animation's from/to
    // values are stale -- always restart it, but preserve current
    // visibility (hidden while focusing, per `pauseScanLineAnimation`).
    scanLineLayer.removeAnimation(forKey: "scanLineMove")
    startScanLineAnimation()
    scanLineLayer.opacity = isScanLineHidden ? 0 : 1
  }

  private func framePath(for rect: CGRect) -> CGPath {
    let radius = min(Self.frameCornerRadius, min(rect.width, rect.height) / 2)
    return UIBezierPath(roundedRect: rect, cornerRadius: radius).cgPath
  }

  private func dimPath(hole: CGRect) -> CGPath {
    let radius = min(Self.frameCornerRadius, min(hole.width, hole.height) / 2)
    let full = UIBezierPath(rect: bounds)
    full.append(UIBezierPath(roundedRect: hole, cornerRadius: radius))
    return full.cgPath
  }

  private func startScanLineAnimation() {
    guard !defaultFrameRect.isEmpty else { return }
    let animation = CABasicAnimation(keyPath: "position.y")
    animation.fromValue = defaultFrameRect.minY + 1.5
    animation.toValue = defaultFrameRect.maxY - 1.5
    animation.duration = Self.scanLineDuration
    animation.autoreverses = true
    animation.repeatCount = .infinity
    animation.timingFunction = CAMediaTimingFunction(name: .linear)
    scanLineLayer.add(animation, forKey: "scanLineMove")
  }

  /// Hides the scan line without stopping its animation, so it resumes from
  /// wherever it left off (rather than jumping back to the top) once the
  /// guide square finishes returning to center.
  private func pauseScanLineAnimation() {
    isScanLineHidden = true
    scanLineLayer.opacity = 0
  }

  private func resumeScanLineAnimation() {
    isScanLineHidden = false
    if scanLineLayer.animation(forKey: "scanLineMove") == nil {
      startScanLineAnimation()
    }
    scanLineLayer.opacity = 1
  }

  /// Animates the guide square to [rect] (in this layer's own coordinate
  /// space), then back to its default center position.
  func showFocusBox(_ rect: CGRect) {
    transitionGeneration += 1
    let generation = transitionGeneration

    pauseScanLineAnimation()
    frameLayer.removeAnimation(forKey: "focusReturn")
    dimLayer.removeAnimation(forKey: "focusReturnDim")
    frameLayer.removeAnimation(forKey: "focusReturnColor")

    let fromFramePath = frameLayer.path ?? framePath(for: currentFrameRect)
    let fromDimPath = dimLayer.path ?? dimPath(hole: currentFrameRect)
    let fromColor = frameLayer.strokeColor ?? UIColor.white.cgColor

    let toFramePath = framePath(for: rect)
    let toDimPath = dimPath(hole: rect)

    frameLayer.path = toFramePath
    dimLayer.path = toDimPath
    frameLayer.strokeColor = UIColor.green.cgColor
    currentFrameRect = rect

    let pathAnimation = CABasicAnimation(keyPath: "path")
    pathAnimation.fromValue = fromFramePath
    pathAnimation.duration = Self.focusMoveDuration
    pathAnimation.timingFunction = CAMediaTimingFunction(name: .easeOut)

    let dimAnimation = CABasicAnimation(keyPath: "path")
    dimAnimation.fromValue = fromDimPath
    dimAnimation.duration = Self.focusMoveDuration
    dimAnimation.timingFunction = CAMediaTimingFunction(name: .easeOut)

    let colorAnimation = CABasicAnimation(keyPath: "strokeColor")
    colorAnimation.fromValue = fromColor
    colorAnimation.toValue = UIColor.green.cgColor
    colorAnimation.duration = Self.focusMoveDuration
    colorAnimation.timingFunction = CAMediaTimingFunction(name: .easeOut)

    CATransaction.begin()
    CATransaction.setCompletionBlock { [weak self] in
      guard let self = self, self.transitionGeneration == generation else { return }
      self.returnToDefault(generation: generation)
    }
    frameLayer.add(pathAnimation, forKey: "focusMove")
    frameLayer.add(colorAnimation, forKey: "focusMoveColor")
    dimLayer.add(dimAnimation, forKey: "focusMoveDim")
    CATransaction.commit()
  }

  private func returnToDefault(generation: Int) {
    let fromFramePath = frameLayer.path ?? framePath(for: currentFrameRect)
    let fromDimPath = dimLayer.path ?? dimPath(hole: currentFrameRect)

    let toFramePath = framePath(for: defaultFrameRect)
    let toDimPath = dimPath(hole: defaultFrameRect)

    frameLayer.path = toFramePath
    dimLayer.path = toDimPath
    frameLayer.strokeColor = UIColor.white.cgColor
    currentFrameRect = defaultFrameRect

    let pathAnimation = CABasicAnimation(keyPath: "path")
    pathAnimation.fromValue = fromFramePath
    pathAnimation.duration = Self.focusReturnDuration
    pathAnimation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)

    let dimAnimation = CABasicAnimation(keyPath: "path")
    dimAnimation.fromValue = fromDimPath
    dimAnimation.duration = Self.focusReturnDuration
    dimAnimation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)

    let colorAnimation = CABasicAnimation(keyPath: "strokeColor")
    colorAnimation.fromValue = UIColor.green.cgColor
    colorAnimation.toValue = UIColor.white.cgColor
    colorAnimation.duration = Self.focusReturnDuration
    colorAnimation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)

    CATransaction.begin()
    CATransaction.setCompletionBlock { [weak self] in
      guard let self = self, self.transitionGeneration == generation else { return }
      self.resumeScanLineAnimation()
    }
    frameLayer.add(pathAnimation, forKey: "focusReturn")
    frameLayer.add(colorAnimation, forKey: "focusReturnColor")
    dimLayer.add(dimAnimation, forKey: "focusReturnDim")
    CATransaction.commit()
  }
}
