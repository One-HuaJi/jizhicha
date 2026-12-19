package com.one.huaji

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

object CampusMapGeolocation {
    const val CHANNEL = "com.one.huaji/campus_map"

    private const val PERMISSION_REQUEST_CODE = 1002

    // Android 12 起需同时请求精确和大致位置，用户仅授予大致位置时也可定位。
    private val LOCATION_PERMISSIONS = arrayOf(
        Manifest.permission.ACCESS_FINE_LOCATION,
        Manifest.permission.ACCESS_COARSE_LOCATION,
    )

    private var activityRef: WeakReference<Activity>? = null

    private val pending = mutableListOf<MethodChannel.Result>()
    private val main = Handler(Looper.getMainLooper())
    private val timeout = Runnable { complete(false) }
    private var declined = false

    fun register(activity: Activity, engine: FlutterEngine) {
        if (activityRef?.get() !== activity) complete(false)
        activityRef = WeakReference(activity)
        val app = activity.applicationContext
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "prepareMap" -> {
                        OfflineCampusMapFactory.prepare(app)
                        result.success(null)
                    }
                    "requestLocationPermission" -> requestLocationPermission(result)
                    else -> result.notImplemented()
                }
            }
    }

    fun onRequestPermissionsResult(activity: Activity, requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != PERMISSION_REQUEST_CODE) return false
        if (activityRef?.get() !== activity) return true
        val granted = hasLocationPermission(activity)
        if (grantResults.isNotEmpty()) declined = !granted
        complete(granted)
        return true
    }

    // 拒绝后再次打开地图不追问；用户仍可主动点定位或从当前位置出发。
    fun canLocateAutomatically(): Boolean {
        val activity = activityRef?.get() ?: return false
        return hasLocationPermission(activity) || pending.isNotEmpty() ||
            (!declined && !ActivityCompat.shouldShowRequestPermissionRationale(
                activity, Manifest.permission.ACCESS_COARSE_LOCATION,
            ))
    }

    private fun complete(granted: Boolean) {
        main.removeCallbacks(timeout)
        val waiting = pending.toList()
        pending.clear()
        waiting.forEach { it.success(granted) }
    }

    fun detach(activity: Activity) {
        // Activity 重建时，旧实例的销毁回调可能晚于新实例注册。
        if (activityRef?.get() !== activity) return
        activityRef = null
        complete(false)
    }

    private fun requestLocationPermission(result: MethodChannel.Result) {
        val activity = activityRef?.get()
        if (activity == null || activity.isFinishing || activity.isDestroyed) {
            result.success(false)
            return
        }
        if (hasLocationPermission(activity)) {
            result.success(true)
            return
        }
        // 重载或切换地图时，后来的页面共用同一次系统弹窗。
        pending.add(result)
        if (pending.size > 1) return
        main.postDelayed(timeout, 42_000L)
        try {
            ActivityCompat.requestPermissions(activity, LOCATION_PERMISSIONS, PERMISSION_REQUEST_CODE)
        } catch (_: RuntimeException) {
            complete(false)
        }
    }

    fun hasLocationPermission(activity: Context): Boolean {
        val fine = ContextCompat.checkSelfPermission(
            activity,
            Manifest.permission.ACCESS_FINE_LOCATION,
        ) == PackageManager.PERMISSION_GRANTED
        if (fine) return true
        return ContextCompat.checkSelfPermission(
            activity,
            Manifest.permission.ACCESS_COARSE_LOCATION,
        ) == PackageManager.PERMISSION_GRANTED
    }
}
