package com.jk.camera_scan_plus

import androidx.lifecycle.LifecycleOwner
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.BinaryMessenger

/** The Android implementation of the jk_camera_scan_plus plugin. */
class JkCameraScanPlusAndroidPlugin :
    FlutterPlugin,
    ActivityAware,
    CameraScanHostApi {

    private var flutterApi: CameraScanFlutterApi? = null
    private var galleryDecoder: GalleryDecoder? = null
    private var binaryMessenger: BinaryMessenger? = null
    private var activityBinding: ActivityPluginBinding? = null

    private val permissionManager = CameraPermissionManager()
    private val views = mutableMapOf<Int, ScannerPlatformView>()

    /** `viewId -> facing`, populated only while a view actively holds a bound camera. */
    private val boundFacings = mutableMapOf<Int, CameraFacingMessage>()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val messenger = binding.binaryMessenger
        binaryMessenger = messenger
        val api = CameraScanFlutterApi(messenger)
        flutterApi = api
        galleryDecoder = GalleryDecoder()

        CameraScanHostApi.setUp(messenger, this)

        binding.platformViewRegistry.registerViewFactory(
            "jk_camera_scan_plus/scanner_view",
            ScannerPlatformViewFactory(
                flutterApi = api,
                permissionManager = permissionManager,
                lifecycleOwnerProvider = { activityBinding?.activity as? LifecycleOwner },
                registerView = { viewId, view -> views[viewId] = view },
                tryClaimFacing = ::tryClaimFacing,
                releaseFacing = ::releaseFacing,
            ),
        )
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        binaryMessenger?.let { CameraScanHostApi.setUp(it, null) }
        binaryMessenger = null
        flutterApi = null
        galleryDecoder = null
        views.clear()
        boundFacings.clear()
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activityBinding = binding
        binding.addRequestPermissionsResultListener(permissionManager)
        permissionManager.attach(binding.activity)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        onDetachedFromActivity()
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        onAttachedToActivity(binding)
    }

    override fun onDetachedFromActivity() {
        activityBinding?.removeRequestPermissionsResultListener(permissionManager)
        permissionManager.detach()
        activityBinding = null
    }

    /** Same-facing conflict guard: allowed across different facings, rejected within the same one. */
    @Synchronized
    private fun tryClaimFacing(viewId: Int, facing: CameraFacingMessage): Boolean {
        val conflict = boundFacings.any { (id, boundFacing) -> id != viewId && boundFacing == facing }
        if (conflict) return false
        boundFacings[viewId] = facing
        return true
    }

    @Synchronized
    private fun releaseFacing(viewId: Int) {
        boundFacings.remove(viewId)
    }

    private fun <T> withView(viewId: Long, callback: (Result<T>) -> Unit, body: (ScannerPlatformView) -> Unit) {
        val view = views[viewId.toInt()]
        if (view == null) {
            callback(Result.failure(nativeError(NativeErrorCode.PLATFORM_VIEW_NOT_READY, "No ScannerView with id $viewId")))
            return
        }
        body(view)
    }

    // region CameraScanHostApi

    override fun startScan(viewId: Long, options: ScanOptionsMessage, callback: (Result<Unit>) -> Unit) {
        withView(viewId, callback) { it.startScan(options, callback) }
    }

    override fun stopScan(viewId: Long, callback: (Result<Unit>) -> Unit) {
        withView(viewId, callback) { it.stopScan(callback) }
    }

    override fun toggleTorch(viewId: Long, callback: (Result<TorchStateMessage>) -> Unit) {
        withView(viewId, callback) { it.toggleTorch(callback) }
    }

    override fun setTorch(viewId: Long, on: Boolean, callback: (Result<Unit>) -> Unit) {
        withView(viewId, callback) { it.setTorch(on, callback) }
    }

    override fun switchCamera(viewId: Long, callback: (Result<CameraFacingMessage>) -> Unit) {
        withView(viewId, callback) { it.switchCamera(callback) }
    }

    override fun setZoom(viewId: Long, zoomRatio: Double, callback: (Result<Unit>) -> Unit) {
        withView(viewId, callback) { it.setZoom(zoomRatio, callback) }
    }

    override fun focusAt(viewId: Long, x: Double, y: Double, callback: (Result<Unit>) -> Unit) {
        withView(viewId, callback) { it.focusAt(x, y, callback) }
    }

    override fun scanImagePath(
        path: String,
        options: ScanOptionsMessage,
        callback: (Result<List<BarcodeResultMessage>>) -> Unit,
    ) {
        val decoder = galleryDecoder
        if (decoder == null) {
            callback(Result.failure(nativeError(NativeErrorCode.UNKNOWN, "Plugin not attached to engine")))
            return
        }
        decoder.decode(path, options, callback)
    }

    // endregion
}
