package com.jk.camera_scan_plus

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.PluginRegistry.RequestPermissionsResultListener

/**
 * Requests the runtime `CAMERA` permission inline, tied to the exact moment
 * a scan is committed to (`startScan`), rather than at plugin registration.
 */
class CameraPermissionManager : RequestPermissionsResultListener {

    companion object {
        private const val REQUEST_CODE = 0x4A43
    }

    private var activity: Activity? = null
    private var pendingCallback: ((Boolean) -> Unit)? = null

    fun attach(activity: Activity) {
        this.activity = activity
    }

    fun detach() {
        this.activity = null
    }

    fun hasPermission(context: Context): Boolean =
        ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) ==
            PackageManager.PERMISSION_GRANTED

    fun requestPermission(callback: (Boolean) -> Unit) {
        val currentActivity = activity
        if (currentActivity == null) {
            callback(false)
            return
        }
        pendingCallback = callback
        ActivityCompat.requestPermissions(currentActivity, arrayOf(Manifest.permission.CAMERA), REQUEST_CODE)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != REQUEST_CODE) return false
        val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        val callback = pendingCallback
        pendingCallback = null
        callback?.invoke(granted)
        return true
    }
}
