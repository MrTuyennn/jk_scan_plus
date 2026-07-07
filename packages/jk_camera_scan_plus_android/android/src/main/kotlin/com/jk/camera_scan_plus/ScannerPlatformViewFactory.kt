package com.jk.camera_scan_plus

import android.content.Context
import androidx.lifecycle.LifecycleOwner
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

/**
 * Creates one [ScannerPlatformView] per Flutter `ScannerView` widget.
 *
 * The `viewId` used for every subsequent [CameraScanHostApi] call is *not*
 * Flutter's own platform-view id (which the Dart side can't know ahead of
 * `onPlatformViewCreated`); it's the caller-chosen `creationId` sent through
 * `creationParams`, so Dart can call `startScan` immediately without waiting
 * on a round trip.
 */
class ScannerPlatformViewFactory(
    private val flutterApi: CameraScanFlutterApi,
    private val permissionManager: CameraPermissionManager,
    private val lifecycleOwnerProvider: () -> LifecycleOwner?,
    private val registerView: (viewId: Int, view: ScannerPlatformView) -> Unit,
    private val tryClaimFacing: (viewId: Int, facing: CameraFacingMessage) -> Boolean,
    private val releaseFacing: (viewId: Int) -> Unit,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {

    override fun create(context: Context, flutterViewId: Int, args: Any?): PlatformView {
        val lifecycleOwner = lifecycleOwnerProvider()
            ?: throw IllegalStateException(
                "No LifecycleOwner available; the host Activity must implement LifecycleOwner " +
                    "(FlutterActivity/FlutterFragmentActivity do by default).",
            )

        val creationParams = args as? Map<*, *>
        val creationId = (creationParams?.get("creationId") as? Number)?.toInt() ?: flutterViewId

        val view = ScannerPlatformView(
            context = context,
            viewId = creationId,
            lifecycleOwner = lifecycleOwner,
            flutterApi = flutterApi,
            permissionManager = permissionManager,
            tryClaimFacing = tryClaimFacing,
            releaseFacing = releaseFacing,
        )
        registerView(creationId, view)
        return view
    }
}
