package com.one.huaji

import android.annotation.SuppressLint
import android.content.Context
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock

internal data class CampusFix(
    val longitude: Double,
    val latitude: Double,
    val accuracy: Float,
    val elapsedNanos: Long,
) {
    // 系统修改日期不影响过期判断。只用新鲜定位，避免上次到校时的缓存被当作起点。
    fun validAt(now: Long) = longitude in -180.0..180.0 && latitude in -90.0..90.0 &&
        accuracy > 0f && accuracy <= 5000f && elapsedNanos > 0 &&
        now - elapsedNanos in 0L..15_000_000_000L

    fun betterThan(other: CampusFix?, now: Long) = validAt(now) &&
        (other == null || !other.validAt(now) || accuracy < other.accuracy ||
            (accuracy == other.accuracy && elapsedNanos > other.elapsedNanos))
}

internal object CampusPositionMessage {
    fun id(text: String, prefix: String): Int? {
        if (!text.startsWith(prefix) || text.length - prefix.length !in 1..10) return null
        val token = text.substring(prefix.length)
        if (token.any { it !in '0'..'9' }) return null
        return token.toIntOrNull()
    }
}

// 部分设备的 WebView 没有可用的位置后端。只在页面请求兜底时短暂监听系统定位。
internal class CampusMapPosition(
    private val context: Context,
    private val visible: () -> Boolean,
    private val reply: (Int, CampusFix?) -> Unit,
) {
    private val handler = Handler(Looper.getMainLooper())
    private var pending: Request? = null

    private fun allowed() = visible() && CampusMapGeolocation.hasLocationPermission(context)

    fun request(id: Int) {
        if (pending?.id == id) return
        cancel()
        if (!allowed()) return reply(id, null)
        val manager = context.getSystemService(LocationManager::class.java) ?: return reply(id, null)
        val request = Request(id, manager)
        pending = request
        request.start()
    }

    fun cancel(id: Int? = null) {
        val current = pending ?: return
        if (id != null && current.id != id) return
        pending = null
        handler.removeCallbacks(current)
        runCatching { current.manager.removeUpdates(current) }
    }

    fun hidden() {
        pending?.finish(null)
    }

    private inner class Request(val id: Int, val manager: LocationManager) : LocationListener, Runnable {
        private var best: CampusFix? = null
        private val providers = mutableSetOf<String>()

        @SuppressLint("MissingPermission")
        fun start() {
            // 通过 allowed() 才能进入；授权可能在读取缓存与开始监听之间被系统撤回。
            val sources = runCatching { manager.getProviders(true) }.getOrNull().orEmpty()
                .filter { it == LocationManager.GPS_PROVIDER || it == LocationManager.NETWORK_PROVIDER || it == "fused" }
            for (provider in sources) {
                runCatching { manager.getLastKnownLocation(provider) }.getOrNull()?.let { consider(it) }
            }
            if (accurate()) return finish(best)
            for (provider in sources) {
                val registered = runCatching {
                    manager.requestLocationUpdates(provider, 1000L, 0f, this, Looper.getMainLooper())
                }.isSuccess
                if (registered) providers.add(provider)
            }
            if (providers.isEmpty()) return finish(best)
            handler.postDelayed(this, 10_000L)
        }

        private fun consider(location: Location) {
            if (!location.hasAccuracy()) return
            val fix = CampusFix(location.longitude, location.latitude, location.accuracy, location.elapsedRealtimeNanos)
            if (fix.betterThan(best, SystemClock.elapsedRealtimeNanos())) best = fix
        }

        private fun accurate() = (best?.accuracy ?: Float.MAX_VALUE) <= 50f

        override fun onLocationChanged(location: Location) {
            if (pending !== this) return
            if (!allowed()) return finish(null)
            consider(location)
            if (accurate()) finish(best)
        }

        override fun onProviderDisabled(provider: String) {
            providers.remove(provider)
            if (providers.isEmpty()) finish(null)
        }

        override fun onProviderEnabled(provider: String) = Unit

        @Deprecated("Only called on Android 9 and earlier")
        override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) = Unit

        override fun run() = finish(best)

        fun finish(fix: CampusFix?) {
            if (pending !== this) return
            cancel()
            reply(id, fix?.takeIf { allowed() && it.validAt(SystemClock.elapsedRealtimeNanos()) })
        }
    }
}
