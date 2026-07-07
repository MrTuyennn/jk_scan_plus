# Plan: `jk_camera_scan_plus` — Flutter QR/Barcode Scanner Plugin

## Context

The user wants a Flutter package that can scan QR codes/barcodes via a live camera view and also decode a QR/barcode from an image picked from the gallery. Across the conversation we locked in an architecture: a **federated Flutter plugin** (Dart-facing package + platform_interface + native Android + native iOS), using **Pigeon** for the Flutter↔native contract, a **native `PlatformView`** for the live camera (CameraX+MLKit on Android, AVFoundation+Vision on iOS) rather than Flutter's `camera` package, and **overlay/focus-animation drawn entirely natively** (using CameraX's `CoordinateTransform` and AVFoundation's `previewLayer.transformedMetadataObject(for:)`) rather than in a Flutter `CustomPainter`, so no bounding-box coordinates ever cross the Pigeon boundary.

The user then asked for a **full plan covering every case** (permissions, lifecycle, multi-barcode, debounce, gallery edge cases, error model, testing, CI, and publishing to pub.dev) before any code is written, and asked that the project be created under `~/Documents/flutter/` (a directory where they already keep other Flutter plugin packages such as `crop_image_plus`), named **`jk_camera_scan_plus`**, with the plan saved as a markdown file in that new project folder first.

This plan file is the source of truth for that request. The first implementation step (once approved) is to create `~/Documents/flutter/jk_camera_scan_plus/` and write this plan into `PLAN.md` there, before any scaffolding happens.

---

## 0. Package Topology

```
jk_camera_scan_plus/                          # workspace root (melos)
├── PLAN.md                                   # this plan, copied in as first step
├── melos.yaml
├── analysis_options.yaml                     # shared, extended by each package
├── .github/workflows/ci.yml
├── .github/workflows/publish.yml
├── packages/
│   ├── jk_camera_scan_plus/                  # app-facing package (public API)
│   ├── jk_camera_scan_plus_platform_interface/
│   ├── jk_camera_scan_plus_android/
│   └── jk_camera_scan_plus_ios/
```

- Root pubspec is not published; only the 4 `packages/*` go to pub.dev.
- `jk_camera_scan_plus/pubspec.yaml` declares `_android`/`_ios` as `default_package` entries under `flutter.plugin.platforms`, the standard federated-plugin pattern (e.g. `image_picker`, `path_provider`).
- Only `jk_camera_scan_plus` ships a real `example/` app; the other 3 ship a minimal placeholder example (pub.dev scoring wants *some* example per package).

---

## Phase 0 — Scaffold

1. Create the workspace with `flutter create --template=plugin --org com.jk -a kotlin -i swift jk_camera_scan_plus`, then reshape into the 4-package federated layout above.
2. `jk_camera_scan_plus_platform_interface`: pure Dart package (`flutter create --template=package`), no `android/`/`ios/` dirs.
3. `jk_camera_scan_plus_android` / `_ios`: platform-only plugin packages, each depending on the platform_interface package.
4. Root `melos.yaml` wiring all 4 packages + example as workspace members; scripts: `analyze`, `format`, `test`, `pigeon-gen`, `pigeon-check`, `version`, `publish`.
5. Root `.gitignore`, root `README.md` (workspace overview only — real pub.dev README lives in `jk_camera_scan_plus/README.md`), MIT `LICENSE` at root, duplicated into each `packages/*/LICENSE` (pub.dev requires each published package to carry its own copy). **MIT is a default pick — confirm with the user before first publish if a different license is intended.**
6. SDK constraints, identical across all 4 pubspecs: `sdk: '>=3.4.0 <4.0.0'`, `flutter: '>=3.22.0'`.
7. Naming consistency: Kotlin package `com.jk.camera_scan_plus`, iOS module `jk_camera_scan_plus_ios`, matching the Dart family name throughout.

**Done when:** `melos bootstrap` succeeds, all 4 pubspecs resolve against each other via path overrides, `flutter analyze` passes on the empty scaffold.

---

## Phase 1 — `jk_camera_scan_plus_platform_interface` (Pigeon + abstract interface)

### 1.1 Pigeon schema (`pigeons/messages.dart`)

- **Enums**: `BarcodeFormatMessage` (`qrCode, aztec, codabar, code39, code93, code128, dataMatrix, ean8, ean13, itf, pdf417, upcA, upcE, unknown`), `TorchStateMessage` (`off, on, unavailable`), `CameraFacingMessage` (`back, front`), `ScannerErrorCodeMessage` (`cameraPermissionDenied, cameraUnavailable, cameraAlreadyInUse, decodeFailed, invalidImagePath, imageTooLarge, unsupportedFormat, nativeViewNotReady, unknown`).
- **Data classes**:
  - `BarcodeResultMessage { format, rawValue: String?, displayValue: String? }` — no corner points / bounding box fields (overlay math stays fully native, per architecture decision). `rawValue` nullable because binary-encoded formats can fail UTF-8 decode; `displayValue` is the native "safe to show" fallback.
  - `ScannerErrorMessage { code, message, nativeStackTrace: String? }`.
  - `ScanOptionsMessage { formats: List<BarcodeFormatMessage>, detectMultiple: bool, facing: CameraFacingMessage, debounceMs: int }` — passed once at `startScan`; changing it mid-session requires `stopScan`+`startScan` again (documented, not hidden).
- **HostApi `CameraScanHostApi`** (Flutter→Native), viewId-scoped so multiple views don't cross-talk:
  - `startScan(int viewId, ScanOptionsMessage options)`, `stopScan(int viewId)`
  - `TorchStateMessage toggleTorch(int viewId)`, `setTorch(int viewId, bool on)`
  - `CameraFacingMessage switchCamera(int viewId)`
  - `setZoom(int viewId, double zoomRatio)` (normalized 0.0–1.0, native clamps to hardware range)
  - `focusAt(int viewId, double x, double y)` (normalized tap-to-focus point)
  - `List<BarcodeResultMessage> scanImagePath(String path, ScanOptionsMessage options)` — stateless, not viewId-scoped, usable with zero live sessions.
- **FlutterApi `CameraScanFlutterApi`** (Native→Flutter): `onScanResult(viewId, results)`, `onTorchStateChanged(viewId, state)`, `onZoomChanged(viewId, ratio)`, `onError(viewId, error)`, `onCameraReady(viewId)`.

### 1.2 Codegen wiring

- `pigeon.yaml` at repo root, multi-target output landing in each downstream package's `lib/src/messages.g.dart` / `android/.../Messages.g.kt` / `ios/Classes/Messages.g.swift`.
- `melos run pigeon-gen` regenerates; `melos run pigeon-check` regenerates into a temp dir and diffs — used later in CI to catch drift.
- Generated files are committed to git (standard federated-plugin convention, e.g. `webview_flutter`), so consumers don't need Pigeon installed.

### 1.3 Abstract platform interface

- `abstract class JkCameraScanPlusPlatform extends PlatformInterface`, standard `PlatformInterface.verify` token-guard pattern. Each concrete package (`_android`, `_ios`) sets `JkCameraScanPlusPlatform.instance` in its own registration, discovered via `flutter.plugin.platforms` at build time.
- Abstract `buildScannerView({required int creationId, required ScanOptionsMessage options, required PlatformViewCreatedCallback onCreated})` returning the platform's `AndroidView`/`UiKitView`.
- Typed streams backing the FlutterApi callbacks, so the app-facing package never touches Pigeon types directly: `scanResults(viewId)`, `torchState(viewId)`, `zoomLevel(viewId)`, `errors(viewId)`, plus `Future<void> cameraReady(viewId)`.
- Hand-written public Dart types (not Pigeon-generated) also live here so both native packages share them: `BarcodeFormat`, `BarcodeResult`, `TorchState`, `CameraFacing`, `ScannerException`, `ScannerErrorType`.

**Done when:** Pigeon generates cleanly; platform_interface compiles standalone with unit tests passing (format enum round-trip, stream fan-out from a fake FlutterApi).

---

## Phase 2 — `jk_camera_scan_plus_android` (Kotlin)

### 2.1 Native PlatformView

- `ScannerPlatformViewFactory` registered in `onAttachedToEngine`, one `ScannerPlatformView` per `viewId`.
- `ScannerPlatformView` wraps a `FrameLayout`: `PreviewView` (CameraX) at index 0, `ScanOverlayView` (custom `View`) at index 1.
- CameraX `ProcessCameraProvider` bound to `Preview` + `ImageAnalysis`, against the `LifecycleOwner` from `FlutterActivity`/`FlutterFragmentActivity` (embedding v2 already implements `LifecycleOwner` — no consumer change needed).
- **minSdkVersion: 21** (CameraX floor) — documented in the umbrella README as the effective consumer floor.
- `BarcodeScannerOptions.Builder().setBarcodeFormats(...)` built from `ScanOptionsMessage.formats` (empty/`unknown` → `FORMAT_ALL_FORMATS`).
- `ImageAnalysis.Analyzer` on a background executor, `STRATEGY_KEEP_ONLY_LATEST` backpressure so stale frames are dropped, not queued.

### 2.2 Overlay/focus animation

- `androidx.camera.view.transform.CoordinateTransform(imageAnalysis, previewView)` maps MLKit's bounding box into `PreviewView` pixel space — entirely inside this package, never crosses Pigeon.
- `ScanOverlayView.showFocusBox(rect)`: `ValueAnimator` 150ms ease-out grow + `ArgbEvaluator` gray→green, then 400ms fade-out, self-clearing. Purely cosmetic — never gates the `onScanResult` Pigeon call.

### 2.3 Gallery decode (`scanImagePath`)

- `InputImage.fromFilePath(...)` fed to the same `BarcodeScanner`, single-shot `scanner.process(...)`.
- **Downscale**: `BitmapFactory.Options.inJustDecodeBounds` first; if longest edge > 4096px, compute `inSampleSize` to cap it before decoding into a bitmap.
- **EXIF rotation**: read via `ExifInterface`, converted to degrees, passed into `InputImage.fromBitmap(bitmap, rotationDegrees)` — never silently ignored.
- **No barcode found** → empty list, not an error. `decodeFailed` is reserved for actual pipeline exceptions.
- **Corrupted/unreadable file** → `invalidImagePath` (missing/unreadable) vs `decodeFailed` (unsupported codec), intentionally distinguished.
- HEIC not applicable on this path (`image_picker` doesn't emit HEIC on Android).

### 2.4 Permissions

- Runtime `CAMERA` permission requested by the plugin itself, inline in `startScan` (tied to the exact moment the scanner UI is committed to) — denial surfaces as `onError(cameraPermissionDenied)`.
- Plugin manifest declares `CAMERA` permission + `<uses-feature android:required="false">` so camera-less devices aren't excluded from store listings.
- Gallery/photo permission: **not handled by this plugin at all** — delegated entirely to `image_picker` (a Dart dependency of the app-facing package), which already handles `READ_MEDIA_IMAGES`/legacy storage/Photo Picker internally.
- Denied-permission UX: plugin only signals the error; **no native "open settings" method**. A cross-platform `JkCameraScanPlus.openAppSettings()` helper (Dart-level, via `permission_handler`) is the one entry point, keeping native surface minimal.

### 2.5 Lifecycle

- `DefaultLifecycleObserver`: `onPause` → `cameraProvider.unbindAll()` (full release, not just pause); `onResume` → full rebind using the last `ScanOptionsMessage`, gated by an `isScanningIntended` flag so an explicit `stop()` isn't overridden by auto-resume.
- Torch not auto-restored on resume (hardware forces it off) — `onTorchStateChanged(off)` fires so Dart's icon doesn't go stale.
- `dispose()`: unregister lifecycle observer, `unbindAll()`, `barcodeScanner.close()`, and a `volatile isDisposed` flag checked first-thing in the analyzer callback to guard against a disposed-view-still-receiving-frames crash.
- Hot reload doesn't recreate PlatformViews (native state survives); guard `onAttachedToEngine` against double factory registration. Hot restart goes through the normal dispose→recreate path.
- Rotation: CameraX/`PreviewView` handles resize internally; this plugin's own responsibility is recomputing `CoordinateTransform` on every `onLayout`, never caching it indefinitely.
- Multiple `ScannerView` instances: allowed for different camera facings; same-facing conflict is caught and surfaced as `onError(cameraAlreadyInUse)`, not a crash.

### 2.6 Detection edge cases

- Multiple barcodes/frame: `detectMultiple:false` (default) delivers only the largest-bounding-box barcode (a "most prominent" proxy since raw coordinates aren't exposed to Dart); `true` delivers all, in one `onScanResult` call.
- Duplicate-scan debounce: `HashMap<String, Long>` keyed by `format+rawValue`, default **1500ms**, configurable via `ScanOptionsMessage.debounceMs` (0 disables).
- Format filtering narrows the MLKit detector itself (real perf win, not just a Dart-side filter).
- Autofocus: CameraX continuous AF by default; `focusAt(x,y)` builds a `FocusMeteringAction` with `autoCancelDuration` 3s reverting to continuous AF.
- Zoom: `setZoom(ratio)` → `CameraControl.setLinearZoom(ratio)`; pinch-to-zoom via a native `ScaleGestureDetector` on `PreviewView` (not a Flutter gesture layer, to avoid PlatformView touch-forwarding conflicts) driving the same call and firing `onZoomChanged`.
- Torch: `CameraControl.enableTorch(...)`; hardware-driven changes (incl. `unavailable` when `hasFlashUnit()==false`) observed via `LiveData<Int>` and forwarded through `onTorchStateChanged`.

**Done when:** example app on a physical Android device shows live preview, detects a real printed QR code, shows the focus-box animation, toggles torch, and `scanImagePath` decodes a sample gallery photo.

---

## Phase 3 — `jk_camera_scan_plus_ios` (Swift)

### 3.1 Native PlatformView

- `ScannerPlatformViewFactory` registered in `register(with:)`; `ScannerPlatformView` owns a container `UIView` with `AVCaptureVideoPreviewLayer` + a `CAShapeLayer` overlay sublayer above it.
- Live detection via `AVCaptureMetadataOutput` (not Vision — Vision only helps on the static-image path), `metadataObjectTypes` mapped from `ScanOptionsMessage.formats`. **UPC-A/EAN-13 quirk**: iOS reports UPC-A as EAN-13 with a leading zero; the Swift mapping layer normalizes this back to `upcA` when the leading digit is 0, so Dart-side reporting matches Android.
- `previewLayer.transformedMetadataObject(for:)` gives preview-space coordinates for the overlay for free — never sent to Dart.
- Session runs on a dedicated serial `sessionQueue`, never main thread; UI/Pigeon calls dispatched back to main queue.

### 3.2 Overlay/focus animation

- `CAShapeLayer.path` set to the transformed object's bounds, animated via `CATransaction`/`CABasicAnimation` (150ms grow, 400ms fade — numerically matched to Android's constants so the two platforms feel identical, called out in code comments since Kotlin/Swift can't literally share the constant).

### 3.3 Gallery decode (`scanImagePath`)

- `VNDetectBarcodesRequest` + `VNImageRequestHandler` (Vision), since `AVCaptureMetadataOutput` can't process a static image. `symbologies` filtered from `ScanOptionsMessage.formats`.
- **Downscale**: `CGImageSource` with `kCGImageSourceThumbnailMaxPixelSize: 4096` (matches Android's cap), avoiding a full-resolution decode.
- **HEIC**: handled natively by `ImageIO`/`CGImageSource` with zero extra code — explicitly tested since this is an iOS-only concern.
- **EXIF/orientation**: read `kCGImagePropertyOrientation`, converted to `CGImagePropertyOrientation`, passed to `VNImageRequestHandler` — otherwise Vision assumes `.up` and misreads rotated codes.
- **No barcode found** → `[]`, not an error. **Corrupted/unreadable file**: `nil` image source → `invalidImagePath`; a thrown `VNError` during `perform` → `decodeFailed`.

### 3.4 Permissions

- `AVCaptureDevice.authorizationStatus(for: .video)` checked in `startScan`; `.notDetermined` → `requestAccess` inline (plugin requests it itself, matching Android for API symmetry); `.denied`/`.restricted` → immediate `onError(cameraPermissionDenied)`.
- Plugin cannot inject `NSCameraUsageDescription` into the host `Info.plist` — documented as a manual consumer step in the README, demonstrated in the example app.
- Photo library: zero native permission code in this package (delegated to `image_picker`'s `PHPickerViewController`-based flow, which needs no `NSPhotoLibraryUsageDescription` on iOS 14+); README still recommends adding the key defensively, matching `image_picker`'s own guidance.
- Denied-permission UX: same as Android — no native "open Settings"; the Dart-level `openAppSettings()` (via `permission_handler`, `UIApplication.openSettingsURLString` under the hood) is the only entry point.

### 3.5 Lifecycle

- `willResignActiveNotification`/`didBecomeActiveNotification` observed: resign → `captureSession.stopRunning()`; become-active → `startRunning()` only if `isScanningIntended` (same flag pattern as Android).
- Torch forced off by iOS when session stops; `onTorchStateChanged(.off)` emitted on resume if the cached state was `.on`.
- `dispose()`: remove observers, `stopRunning()` on the session queue, clear the metadata delegate, `weak self` in the callback closure so an in-flight callback after dispose no-ops instead of touching deallocated state.
- Rotation: unlike Android's `PreviewView`, AVFoundation requires manually keeping `previewLayer.connection?.videoOrientation` in sync with device rotation (via `viewWillTransition`/orientation notifications) — flagged as the one clearly asymmetric platform requirement vs Android.
- Multiple `ScannerView`s: same policy as Android; same-camera conflicts surfaced via observed `AVCaptureSessionRuntimeError` → `onError(cameraAlreadyInUse)`.

### 3.6 Detection edge cases

- Same `detectMultiple` semantics as Android, using transformed bounding-box area as the "most prominent" proxy.
- Same debounce map/interval/config semantics, kept numerically parallel to Android.
- Zoom via `videoZoomFactor` normalized against `min/maxAvailableVideoZoomFactor`, ramped via `device.ramp(toVideoZoomFactor:withRate:)` for smoothness; pinch via a native `UIPinchGestureRecognizer` on the container view (same touch-conflict rationale as Android).
- Torch via `device.torchMode`, `hasTorch` checked up front for `.unavailable`; changes re-emitted after every explicit set and after resume (iOS has no `LiveData`-equivalent hardware-change observer, another noted asymmetry).

**Done when:** example app on a physical iPhone shows live preview, detects a real QR code, overlay timing matches Android, torch toggles, `scanImagePath` decodes both a JPEG and a HEIC gallery photo.

---

## Phase 4 — `jk_camera_scan_plus` (public Dart API + widgets)

### 4.1 Public surface

- `JkCameraScannerController`: `start({ScanOptions})`, `stop()`, `toggleTorch()`, `setTorch(bool)`, `switchCamera()`, `setZoom(double)`, `focusAt(Offset)`; streams `onScan`, `onTorchStateChanged`, `onZoomChanged`, `onError`; `Future<void> get ready`; `dispose()` (required — a debug-only `Finalizer` logs a warning if a controller is GC'd while still apparently active, not a hard enforcement).
- `ScannerView`: `StatefulWidget` wrapping `buildScannerView(...)`. Supports both "simple mode" (widget owns its own controller, `ScannerView(onScan: ...)` in 3 lines) and "advanced mode" (consumer supplies and owns the controller) — mirrors `CameraController`/`video_player` ownership conventions; widget only disposes a controller it created itself.
- `JkCameraScanPlus` static utility: `scanImage(path, {ScanOptions})`, `pickAndScanImage({ScanOptions})` (wraps `image_picker`; user-cancel → `[]`, not an exception — canceling is a normal user action), `openAppSettings()` (thin `permission_handler` wrapper).
- Re-exported types: `BarcodeFormat`, `BarcodeResult`, `ScanOptions` (with `ScanOptions.qrOnly()`/`.allFormats()` convenience constructors), `TorchState`, `CameraFacing`, `ScannerException`, `ScannerErrorType`.

### 4.2 Error model

```dart
class ScannerException implements Exception {
  final ScannerErrorType type;
  final String message;
  final Object? nativeCause;
}
enum ScannerErrorType {
  cameraPermissionDenied, cameraUnavailable, cameraAlreadyInUse,
  decodeFailed, invalidImagePath, imageTooLarge, unsupportedFormat,
  platformViewNotReady, unknown,
}
```

- One mapping function (`ScannerException.fromMessage`/`.fromPlatformException`) in the platform_interface layer — `_android`/`_ios` never define their own Dart-visible exception types.
- **Key documented asymmetry**: real failures throw `ScannerException`; "zero results" and "user canceled the picker" both return `[]`. This is called out prominently in the README since it's the detail consumers are most likely to get wrong.

### 4.3 Widget-level handling

- `ScannerView` shows a `builder`-driven error state (default: minimal built-in placeholder) if `ready` never completes because of a permission denial, instead of hanging on a spinner forever.
- `WidgetsBindingObserver` mirrors native pause/resume into Dart-level loading state only — actual pause/resume logic stays native (Phase 2.5/3.5), avoiding competing logic in two places.

**Done when:** example app's Dart-only code (no direct platform_interface/native imports) runs the full happy path: `ScannerView`, scan, result, torch toggle, camera switch, gallery pick, simulated permission denial.

---

## Phase 5 — Edge-Case Consolidation Pass

A dedicated hardening pass — no new features, just confirming every case below is implemented **and** covered by an automated test (Phase 6), or explicitly flagged as manual-only with a reason:

- [ ] Camera permission denial → `ScannerException(cameraPermissionDenied)`, no crash; `openAppSettings()` verified on both platforms.
- [ ] Backgrounded mid-scan → camera released → foregrounded → auto-resumes only if `isScanningIntended`.
- [ ] `ScannerView` disposed mid-scan → no crash, no leaked `BarcodeScanner`/`AVCaptureSession`.
- [ ] Hot reload doesn't duplicate PlatformView registration.
- [ ] Rotation mid-scan → overlay still aligns (manual, device-only).
- [ ] Two same-facing `ScannerView`s → clean `cameraAlreadyInUse`, not a crash.
- [ ] `detectMultiple:true` with 3 codes in frame → all 3 delivered; `false` → 1 (largest).
- [ ] Same code held 5s at default debounce → ~3–4 emissions, not one per frame.
- [ ] `ScanOptions.qrOnly()` → a Code128 in frame is never reported.
- [ ] Tap-to-focus refocuses, auto-reverts to continuous AF after 3s (manual, device-only).
- [ ] Pinch-zoom and `setZoom()` don't fight (last-writer-wins acceptable, no crash).
- [ ] Torch icon never shows stale "on" after background/foreground.
- [ ] Gallery image with zero barcodes → `[]`, not exception.
- [ ] 40MP photo decodes without OOM, sub-second on a mid-range device.
- [ ] EXIF-rotated photo still decodes correctly.
- [ ] HEIC photo decodes correctly on iOS.
- [ ] Deleted/moved file path → `invalidImagePath`, not a generic crash.
- [ ] Non-image file renamed `.jpg` → `decodeFailed`, not a crash.
- [ ] User cancels gallery picker → `[]`, not exception, not hang.

---

## Phase 6 — Testing Strategy

- **`_platform_interface`**: Dart unit tests — enum↔message round-trip (incl. unrecognized future format degrading to `unknown`), `ScannerException` mapping for every error type, stream fan-out correctly scoped per `viewId` using a fake `CameraScanFlutterApi`.
- **`jk_camera_scan_plus`**: unit tests for `ScanOptions` convenience constructors and `pickAndScanImage` cancel→`[]` (mocked `ImagePicker`); widget tests for `ScannerView` (loading/ready/error states, controller ownership/dispose rules) against a mocked `JkCameraScanPlusPlatform`.
- **`_android`**: plain JUnit tests for format-enum mapping, EXIF-degrees conversion, downscale `inSampleSize` math (boundary values incl. exactly 4096, 4097, extreme aspect ratios); Espresso instrumentation tests for the debounce map (fake clock, not real sleeps) and the dispose-then-late-callback no-op.
- **`_ios`**: debounce/format-filter logic refactored into small pure Swift functions (since `AVMetadataMachineReadableCodeObject` can't be constructed by test code) so they're unit-testable without a real capture pipeline; format-mapping tests incl. the UPC-A/EAN-13 quirk; EXIF-orientation mapping table test.
- **`example/` integration_test**: live-scan test targets the plumbing up to `onCameraReady`/"ready" UI state (real barcode detection against a physical printed code is left to manual QA — CI has no real code to show a camera); gallery-pick test calls `JkCameraScanPlus.scanImage(bundledAssetPath)` directly rather than automating the native picker UI; permission-denied test uses `adb shell pm revoke` / `xcrun simctl privacy revoke camera`; torch/camera-switch tests run on real devices only, `skip: true` with a comment on emulators/simulators lacking hardware (logic still covered by mocked widget tests).

**Done when:** `melos run test` is green across all 4 packages, native instrumentation/XCTest suites pass locally, and the example app's integration_test suite passes on one real Android + one real iOS device.

---

## Phase 7 — CI (GitHub Actions)

`.github/workflows/ci.yml`, on push/PR to `main`:

1. **`analyze_and_format`** (matrix, all 4 packages): `dart format --set-exit-if-changed`, `flutter analyze --fatal-infos`.
2. **`pigeon_drift_check`**: regenerate into a scratch dir, diff against committed `.g.` files, fail with a clear "run `melos run pigeon-gen`" message if drift is found.
3. **`dart_unit_tests`**: `melos run test` (pure-Dart suites).
4. **`android_build_and_unit_test`**: JUnit suite + `flutter build apk --debug` for the example app (compile gate).
5. **`android_instrumentation_test`**: Espresso suite on a GH-hosted emulator (`reactivecircus/android-emulator-runner`) — covers mock-frame debounce/dispose tests, not visual detection accuracy (documented limitation).
6. **`ios_build_and_unit_test`** (`macos-latest`): XCTest suite + `flutter build ios --debug --no-codesign` (compile gate).
7. **`example_static_analysis`**: analyze + widget/unit tests for `example/` alone.
8. **`publish_dry_run`**: `dart pub publish --dry-run` for all 4 packages, on every PR — catches pub.dev scoring issues early.
9. Dependency graph: 1–3 parallel; 4–6 depend on 1; 7 depends on 1; 8 depends on 3+4+6. Real-device torch/zoom/live-detection integration tests are **explicitly not run in default CI** (flaky/hardware-constrained) — left to a manual pre-release checklist or an optional `workflow_dispatch` job against a device farm.

`.github/workflows/publish.yml`, on `v*` tags: re-runs `ci.yml` as a safety net, then `melos run publish`, gated behind pub.dev trusted publishing (OIDC) if available at implementation time, else a stored `PUB_CREDENTIALS` secret.

**Done when:** a PR with an intentionally stale Pigeon file is rejected by `pigeon_drift_check`, and a clean PR goes green across all jobs (~10–15 min wall clock, iOS job typically slowest).

---

## Phase 8 — Publishing to pub.dev

- **Versioning: lockstep** across all 4 packages (one version number for all, like `google_maps_flutter`'s family) — simpler for consumers and for melos config, at the minor cost of sometimes bumping platform packages with no functional change.
- Per-package `pubspec.yaml`: correct `platforms:` declarations, `topics:` (max 5, e.g. `camera, qr-code, barcode, scanner, mlkit`) only on the umbrella package, shared `repository`/`homepage`/`issue_tracker`.
- Docs: full README on the umbrella package (quick-start, API table, manifest/Info.plist permission snippets, the `ScannerException`-vs-empty-list asymmetry called out explicitly, a screenshot/GIF captured manually post-implementation); minimal READMEs on the other 3 pointing back to it; CHANGELOG per package bumped together at each release.
- Root MIT `LICENSE` duplicated into all 4 `packages/*/LICENSE`.
- pub.dev checklist: real or placeholder `example/` in every package, clean dry-run (gated in CI), no analyzer warnings, reasonable package size (`.pubignore` for large test assets), `public_member_api_docs` lint enabled only on the two consumer-facing packages (`jk_camera_scan_plus`, `_platform_interface`).
- First release: merge behind green CI → `melos run version` (start at **`1.0.0`**, since the API/error model/architecture were designed up front rather than grown organically) → push tag → `publish.yml` fires, publishing in dependency order (`_platform_interface` → `_android`/`_ios` → `jk_camera_scan_plus`) → post-publish smoke test: a throwaway app depending on the real pub.dev version (not path deps) confirming it resolves and the README quick-start compiles.

---

## Decisions Log (quick reference)

| # | Question | Decision |
|---|---|---|
| 1 | Permission requesting | Plugin requests camera permission itself in `startScan`; gallery permission fully delegated to `image_picker`; "open settings" is a Dart-level `permission_handler` helper, not native. |
| 2 | Backgrounding | Full unbind/stop on pause, full rebind on resume, gated by `isScanningIntended`. |
| 3 | Multiple `ScannerView`s | Allowed for different camera facings; same-facing conflict → `cameraAlreadyInUse`, not a crash. |
| 4 | Multiple barcodes/frame | `detectMultiple:false` (default) → largest-bbox only; `true` → all. |
| 5 | Duplicate-scan debounce | 1500ms default per `format+rawValue`, configurable via `debounceMs`, 0 disables. |
| 6 | Gallery: no barcode found | `[]`, not an exception. |
| 7 | Gallery: large images | Downscaled to a 4096px longest-edge cap before decode, both platforms. |
| 8 | Gallery: user cancels picker | `[]`, not an exception. |
| 9 | Error model | One `ScannerException`/`ScannerErrorType` enum, funneled through a single mapping function. |
| 10 | Testing gaps | Real-device torch/zoom/live-detection tests are not in default CI; covered by manual pre-release checklist. |
| 11 | Versioning | Lockstep across all 4 packages, starting at `1.0.0`. |
| 12 | License | MIT (confirm with user before first publish). |

---

## Critical Files

- `~/Documents/flutter/jk_camera_scan_plus/pigeons/messages.dart` — the contract every other package depends on; get this right first.
- `~/Documents/flutter/jk_camera_scan_plus/packages/jk_camera_scan_plus_platform_interface/lib/jk_camera_scan_plus_platform_interface.dart` — abstract interface + shared public Dart types.
- `~/Documents/flutter/jk_camera_scan_plus/packages/jk_camera_scan_plus_android/android/src/main/kotlin/.../ScannerPlatformView.kt` — CameraX+MLKit binding, lifecycle, debounce, overlay.
- `~/Documents/flutter/jk_camera_scan_plus/packages/jk_camera_scan_plus_ios/ios/Classes/ScannerPlatformView.swift` — AVFoundation+Vision equivalent.
- `~/Documents/flutter/jk_camera_scan_plus/packages/jk_camera_scan_plus/lib/src/scanner_view.dart` + `controller.dart` — the widget/controller surface consumers actually import.
- `~/Documents/flutter/jk_camera_scan_plus/.github/workflows/ci.yml` — drift-check, matrix analyze/test, dry-run publish gates.
- `~/Documents/flutter/jk_camera_scan_plus/melos.yaml` — bootstrap, lockstep versioning, script orchestration.

---

## Immediate Next Step (this session's actual deliverable)

Per the user's explicit request, before any scaffolding:
1. Create `~/Documents/flutter/jk_camera_scan_plus/`.
2. Write this plan into `~/Documents/flutter/jk_camera_scan_plus/PLAN.md`.
3. Stop there for this round — Phase 0 scaffolding begins only when the user asks to proceed.

## Verification

- After step 2 above: `cat ~/Documents/flutter/jk_camera_scan_plus/PLAN.md | head -20` to confirm the file was written correctly and the directory exists.
- No code is run or built in this pass — verification is limited to confirming the file/folder exist with the right content.
