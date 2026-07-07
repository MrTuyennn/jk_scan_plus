package com.jk.camera_scan_plus

import android.content.Context
import android.graphics.RectF
import android.view.MotionEvent
import android.view.ScaleGestureDetector
import android.view.View
import android.widget.FrameLayout
import androidx.camera.core.Camera
import androidx.camera.core.CameraSelector
import androidx.camera.core.FocusMeteringAction
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.core.TorchState as CameraXTorchState
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.camera.view.transform.CoordinateTransform
import androidx.camera.view.transform.ImageProxyTransformFactory
import androidx.core.content.ContextCompat
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import com.google.mlkit.vision.barcode.BarcodeScanner
import com.google.mlkit.vision.barcode.BarcodeScanning
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.common.InputImage
import io.flutter.plugin.platform.PlatformView
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * One live-camera scanning session, backing a single Flutter `ScannerView`.
 *
 * Owns: the CameraX preview + analysis pipeline, the MLKit [BarcodeScanner],
 * the cosmetic overlay, and its own lifecycle/dispose bookkeeping. Never
 * talks to Pigeon channels directly except via the [flutterApi] client and
 * the callbacks passed into its own methods — [JkCameraScanPlusAndroidPlugin]
 * is the only thing that knows about `viewId` <-> instance routing.
 */
class ScannerPlatformView(
    private val context: Context,
    private val viewId: Int,
    private val lifecycleOwner: LifecycleOwner,
    private val flutterApi: CameraScanFlutterApi,
    private val permissionManager: CameraPermissionManager,
    /** Returns `true` if [facing] may be claimed by this view (no same-facing conflict). */
    private val tryClaimFacing: (viewId: Int, facing: CameraFacingMessage) -> Boolean,
    private val releaseFacing: (viewId: Int) -> Unit,
) : PlatformView, DefaultLifecycleObserver {

    private val container: FrameLayout = FrameLayout(context)
    private val previewView: PreviewView = PreviewView(context).apply {
        // PERFORMANCE (the default) prefers a SurfaceView, which punches its
        // own hole in the window and composites outside the normal View
        // z-order -- inside a Flutter AndroidView this reliably ends up
        // drawn *above* overlayView the moment the camera starts streaming
        // real frames, even though overlayView is added after it here.
        // COMPATIBLE forces a TextureView, a regular View that respects
        // normal z-order/alpha compositing, so the overlay stays on top.
        implementationMode = PreviewView.ImplementationMode.COMPATIBLE
    }
    private val overlayView: ScanOverlayView = ScanOverlayView(context)

    private var cameraProvider: ProcessCameraProvider? = null
    private var camera: Camera? = null
    private var barcodeScanner: BarcodeScanner? = null
    private var analysisExecutor: ExecutorService? = null

    private var currentOptions: ScanOptionsMessage? = null

    @Volatile
    private var isDisposed = false
    private var isScanningIntended = false

    private val debounceMap = HashMap<String, Long>()
    private val transformFactory = ImageProxyTransformFactory().apply { isUsingRotationDegrees = true }

    /** Whether this view currently holds a bound camera (used for conflict checks). */
    val boundFacing: CameraFacingMessage?
        get() = if (isScanningIntended) currentOptions?.facing else null

    init {
        container.addView(
            previewView,
            FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT),
        )
        container.addView(
            overlayView,
            FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT),
        )
        lifecycleOwner.lifecycle.addObserver(this)
        setUpPinchToZoom()
    }

    override fun getView(): View = container

    override fun dispose() {
        isDisposed = true
        lifecycleOwner.lifecycle.removeObserver(this)
        releaseFacing(viewId)
        unbind()
        analysisExecutor?.shutdown()
        analysisExecutor = null
    }

    override fun onPause(owner: LifecycleOwner) {
        // Full release, not just pause -- torch is hardware-forced off anyway.
        unbind()
    }

    override fun onResume(owner: LifecycleOwner) {
        val options = currentOptions
        if (isScanningIntended && options != null && !isDisposed) {
            bindCamera(options)
        }
    }

    // region Pigeon-facing operations

    fun startScan(options: ScanOptionsMessage, callback: (Result<Unit>) -> Unit) {
        if (isDisposed) {
            callback(Result.failure(nativeError(NativeErrorCode.PLATFORM_VIEW_NOT_READY, "View has been disposed")))
            return
        }
        if (!permissionManager.hasPermission(context)) {
            permissionManager.requestPermission { granted ->
                if (isDisposed) return@requestPermission
                if (granted) {
                    doStartScan(options, callback)
                } else {
                    callback(Result.failure(nativeError(NativeErrorCode.CAMERA_PERMISSION_DENIED, "Camera permission denied")))
                }
            }
            return
        }
        doStartScan(options, callback)
    }

    private fun doStartScan(options: ScanOptionsMessage, callback: (Result<Unit>) -> Unit) {
        if (!tryClaimFacing(viewId, options.facing)) {
            callback(
                Result.failure(
                    nativeError(
                        NativeErrorCode.CAMERA_ALREADY_IN_USE,
                        "Another ScannerView is already bound to this camera facing",
                    ),
                ),
            )
            return
        }
        currentOptions = options
        isScanningIntended = true
        bindCamera(options)
        callback(Result.success(Unit))
    }

    fun stopScan(callback: (Result<Unit>) -> Unit) {
        isScanningIntended = false
        releaseFacing(viewId)
        unbind()
        callback(Result.success(Unit))
    }

    fun toggleTorch(callback: (Result<TorchStateMessage>) -> Unit) {
        val activeCamera = camera
        if (activeCamera == null) {
            callback(Result.failure(nativeError(NativeErrorCode.CAMERA_UNAVAILABLE, "No active camera session")))
            return
        }
        if (!activeCamera.cameraInfo.hasFlashUnit()) {
            callback(Result.success(TorchStateMessage.UNAVAILABLE))
            return
        }
        val isOn = activeCamera.cameraInfo.torchState.value == CameraXTorchState.ON
        activeCamera.cameraControl.enableTorch(!isOn)
        callback(Result.success(if (isOn) TorchStateMessage.OFF else TorchStateMessage.ON))
    }

    fun setTorch(on: Boolean, callback: (Result<Unit>) -> Unit) {
        val activeCamera = camera
        if (activeCamera == null) {
            callback(Result.failure(nativeError(NativeErrorCode.CAMERA_UNAVAILABLE, "No active camera session")))
            return
        }
        if (!activeCamera.cameraInfo.hasFlashUnit()) {
            callback(Result.success(Unit))
            return
        }
        activeCamera.cameraControl.enableTorch(on)
        callback(Result.success(Unit))
    }

    fun switchCamera(callback: (Result<CameraFacingMessage>) -> Unit) {
        val options = currentOptions
        if (options == null) {
            callback(Result.failure(nativeError(NativeErrorCode.CAMERA_UNAVAILABLE, "No active camera session")))
            return
        }
        val newFacing = if (options.facing == CameraFacingMessage.BACK) CameraFacingMessage.FRONT else CameraFacingMessage.BACK
        // tryClaimFacing excludes this viewId from its own conflict check and only mutates
        // the registry on success, so on failure the old facing entry is left untouched.
        if (!tryClaimFacing(viewId, newFacing)) {
            callback(
                Result.failure(
                    nativeError(NativeErrorCode.CAMERA_ALREADY_IN_USE, "Another ScannerView is already bound to this camera facing"),
                ),
            )
            return
        }
        val newOptions = ScanOptionsMessage(
            formats = options.formats,
            detectMultiple = options.detectMultiple,
            facing = newFacing,
            debounceMs = options.debounceMs,
        )
        currentOptions = newOptions
        bindCamera(newOptions)
        callback(Result.success(newFacing))
    }

    fun setZoom(zoomRatio: Double, callback: (Result<Unit>) -> Unit) {
        val activeCamera = camera
        if (activeCamera == null) {
            callback(Result.failure(nativeError(NativeErrorCode.CAMERA_UNAVAILABLE, "No active camera session")))
            return
        }
        activeCamera.cameraControl.setLinearZoom(zoomRatio.toFloat().coerceIn(0f, 1f))
        flutterApi.onZoomChanged(viewId.toLong(), zoomRatio) {}
        callback(Result.success(Unit))
    }

    fun focusAt(x: Double, y: Double, callback: (Result<Unit>) -> Unit) {
        val activeCamera = camera
        if (activeCamera == null) {
            callback(Result.failure(nativeError(NativeErrorCode.CAMERA_UNAVAILABLE, "No active camera session")))
            return
        }
        val point = previewView.meteringPointFactory.createPoint(
            (x.toFloat() * previewView.width),
            (y.toFloat() * previewView.height),
        )
        val action = FocusMeteringAction.Builder(point)
            .setAutoCancelDuration(3, TimeUnit.SECONDS)
            .build()
        activeCamera.cameraControl.startFocusAndMetering(action)
        callback(Result.success(Unit))
    }

    // endregion

    private fun bindCamera(options: ScanOptionsMessage) {
        val providerFuture = ProcessCameraProvider.getInstance(context)
        providerFuture.addListener(
            {
                if (isDisposed) return@addListener
                val provider = providerFuture.get()
                cameraProvider = provider

                barcodeScanner?.close()
                val scanner = BarcodeScanning.getClient(buildBarcodeScannerOptions(options.formats))
                barcodeScanner = scanner

                analysisExecutor?.shutdown()
                val executor = Executors.newSingleThreadExecutor()
                analysisExecutor = executor

                val preview = Preview.Builder().build().also {
                    it.surfaceProvider = previewView.surfaceProvider
                }

                val analysis = ImageAnalysis.Builder()
                    .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                    .build()
                analysis.setAnalyzer(executor) { imageProxy -> analyzeFrame(imageProxy, scanner, options) }

                val selector = if (options.facing == CameraFacingMessage.FRONT) {
                    CameraSelector.DEFAULT_FRONT_CAMERA
                } else {
                    CameraSelector.DEFAULT_BACK_CAMERA
                }

                try {
                    provider.unbindAll()
                    val bound = provider.bindToLifecycle(lifecycleOwner, selector, preview, analysis)
                    camera = bound
                    bound.cameraInfo.torchState.observe(lifecycleOwner) { state ->
                        val torchMessage = if (state == CameraXTorchState.ON) TorchStateMessage.ON else TorchStateMessage.OFF
                        flutterApi.onTorchStateChanged(viewId.toLong(), torchMessage) {}
                    }
                    flutterApi.onCameraReady(viewId.toLong()) {}
                } catch (error: Exception) {
                    emitError(NativeErrorCode.CAMERA_UNAVAILABLE, "Failed to bind camera: ${error.message}")
                }
            },
            ContextCompat.getMainExecutor(context),
        )
    }

    private fun unbind() {
        camera = null
        cameraProvider?.unbindAll()
        barcodeScanner?.close()
        barcodeScanner = null
        analysisExecutor?.shutdown()
        analysisExecutor = null
    }

    private fun analyzeFrame(imageProxy: ImageProxy, scanner: BarcodeScanner, options: ScanOptionsMessage) {
        if (isDisposed) {
            imageProxy.close()
            return
        }
        val mediaImage = imageProxy.image
        if (mediaImage == null) {
            imageProxy.close()
            return
        }
        val image = InputImage.fromMediaImage(mediaImage, imageProxy.imageInfo.rotationDegrees)
        scanner.process(image)
            .addOnSuccessListener { barcodes -> handleDetections(barcodes, imageProxy, options) }
            .addOnFailureListener { /* Transient per-frame failures are not surfaced; the session continues. */ }
            .addOnCompleteListener { imageProxy.close() }
    }

    private fun handleDetections(barcodes: List<Barcode>, imageProxy: ImageProxy, options: ScanOptionsMessage) {
        if (barcodes.isEmpty()) return

        val debounceMs = options.debounceMs
        val now = System.currentTimeMillis()
        val eligible = barcodes.filter { barcode ->
            val key = debounceKey(barcode) ?: return@filter false
            if (debounceMs <= 0) return@filter true
            val last = debounceMap[key]
            if (last != null && now - last < debounceMs) {
                false
            } else {
                debounceMap[key] = now
                true
            }
        }
        if (eligible.isEmpty()) return

        val selected = if (options.detectMultiple) {
            eligible
        } else {
            listOfNotNull(eligible.maxByOrNull { barcodeArea(it) })
        }

        updateOverlay(selected, imageProxy)

        val results = selected.map { barcode ->
            BarcodeResultMessage(
                format = mlkitFormatToMessage(barcode.format),
                rawValue = barcode.rawValue,
                displayValue = barcode.displayValue,
            )
        }
        flutterApi.onScanResult(viewId.toLong(), results) {}
    }

    private fun debounceKey(barcode: Barcode): String? {
        val value = barcode.rawValue ?: barcode.displayValue ?: return null
        return "${barcode.format}:$value"
    }

    private fun barcodeArea(barcode: Barcode): Int {
        val box = barcode.boundingBox ?: return 0
        return box.width() * box.height()
    }

    /** Purely cosmetic; failures here must never affect [handleDetections]'s delivery. */
    private fun updateOverlay(barcodes: List<Barcode>, imageProxy: ImageProxy) {
        try {
            val target = barcodes.maxByOrNull { barcodeArea(it) } ?: return
            val box = target.boundingBox ?: return
            val source = transformFactory.getOutputTransform(imageProxy)
            val previewTransform = previewView.outputTransform ?: return
            val rectF = RectF(box)
            CoordinateTransform(source, previewTransform).mapRect(rectF)
            rectF.sort()
            // 1D/linear formats (Code128, EAN, PDF417, ...) yield thin, edge-hugging
            // boxes that can map to a degenerate rect; showFocusBox guards against
            // this too, but skip the pointless post when we already know it's bad.
            if (rectF.width() <= 0f || rectF.height() <= 0f) return
            overlayView.post { overlayView.showFocusBox(rectF) }
        } catch (_: Exception) {
            // Overlay is cosmetic only -- swallow and skip this frame's animation.
        }
    }

    private fun emitError(code: NativeErrorCode, message: String) {
        flutterApi.onError(
            viewId.toLong(),
            ScannerErrorMessage(code = code.toErrorCodeMessage(), message = message),
        ) {}
    }

    private fun setUpPinchToZoom() {
        val scaleGestureDetector = ScaleGestureDetector(
            context,
            object : ScaleGestureDetector.SimpleOnScaleGestureListener() {
                override fun onScale(detector: ScaleGestureDetector): Boolean {
                    val activeCamera = camera ?: return false
                    val currentZoom = activeCamera.cameraInfo.zoomState.value?.linearZoom ?: 0f
                    val newZoom = (currentZoom + (detector.scaleFactor - 1f)).coerceIn(0f, 1f)
                    activeCamera.cameraControl.setLinearZoom(newZoom)
                    flutterApi.onZoomChanged(viewId.toLong(), newZoom.toDouble()) {}
                    return true
                }
            },
        )
        previewView.setOnTouchListener { _, event: MotionEvent ->
            scaleGestureDetector.onTouchEvent(event)
            true
        }
    }
}
