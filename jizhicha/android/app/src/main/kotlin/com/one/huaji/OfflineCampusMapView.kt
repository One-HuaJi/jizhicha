package com.one.huaji

import android.annotation.SuppressLint
import android.content.Context
import android.net.Uri
import android.view.View
import android.webkit.GeolocationPermissions
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import androidx.webkit.WebMessageCompat
import androidx.webkit.WebViewAssetLoader
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import androidx.webkit.WebViewStartUpConfig
import io.flutter.FlutterInjector
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import org.json.JSONObject
import java.io.IOException
import java.util.concurrent.ForkJoinPool

internal class OfflineCampusMapFactory(private val messenger: BinaryMessenger) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    companion object {
        const val TYPE = "com.one.huaji/offline_campus_map"

        @androidx.annotation.OptIn(WebViewCompat.ExperimentalAsyncStartUp::class)
        fun prepare(context: Context) {
            // 只预热 WebView 运行库，不创建页面、不加载地图或申请定位。
            val config = WebViewStartUpConfig.Builder(ForkJoinPool.commonPool())
                .setShouldRunUiThreadStartUpTasks(false)
                .build()
            try {
                WebViewCompat.startUpWebView(context.applicationContext, config) { }
            } catch (_: RuntimeException) {
                // 仍可从地图页正常初始化或打开地点目录。
            }
        }
    }

    private val cache = CampusMapAssetCache()

    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        val fragment = (args as? String)?.takeIf { it.startsWith("course=") && it.length <= 4096 }
        val entry = Uri.parse(CampusMapAssets.ENTRY).buildUpon().encodedFragment(fragment).build()
        return OfflineCampusMapView(context, MethodChannel(messenger, "$TYPE/$viewId"), entry, cache)
    }
}

private class MapPathHandler(
    context: Context,
    private val data: CampusMapData,
    private val cache: CampusMapAssetCache,
) : WebViewAssetLoader.PathHandler {
    private val assets = context.applicationContext.assets
    private val flutterLoader = FlutterInjector.instance().flutterLoader()
    private val headers = mapOf(
        "Content-Security-Policy" to CampusMapAssets.CONTENT_POLICY,
        // 更新数据后资源 URL 不变，禁用缓存使重载时读取当前快照。
        "Cache-Control" to "no-store",
        "X-Content-Type-Options" to "nosniff",
        "Referrer-Policy" to "no-referrer",
    )

    override fun handle(path: String): WebResourceResponse {
        val mime = CampusMapAssets.mimeType(path) ?: return unavailable()
        return try {
            val stream = cache.open(path, data) {
                assets.open(flutterLoader.getLookupKeyForAsset("assets/campus_map/$path.gz"))
            }
            val charset = if (mime == "application/x-protobuf") null else "UTF-8"
            WebResourceResponse(mime, charset, 200, "OK", headers, stream)
        } catch (_: IOException) {
            unavailable()
        }
    }

    companion object {
        fun unavailable() = WebResourceResponse(
            "text/plain", "UTF-8", 404, "Not Found",
            mapOf("Cache-Control" to "no-store"), null,
        )
    }
}

private class OfflineCampusMapView(
    context: Context,
    private val channel: MethodChannel,
    private val entry: Uri,
    private val cache: CampusMapAssetCache,
) : PlatformView, MethodChannel.MethodCallHandler {
    private val container: FrameLayout = object : FrameLayout(context) {
        override fun onVisibilityAggregated(isVisible: Boolean) {
            super.onVisibilityAggregated(isVisible)
            if (!isVisible) position.hidden()
        }
    }
    private var web: WebView? = null
    private var disposed = false
    private var ready = false
    private var waitingForPermission = false
    private var allowLocation = false
    private val position = CampusMapPosition(context.applicationContext, ::locationVisible) { id, fix ->
        val page = web
        if (page != null && ready && !disposed) {
            val coords = fix?.let {
                JSONObject().put("longitude", it.longitude).put("latitude", it.latitude)
                    .put("accuracy", it.accuracy.toDouble())
            }
            page.evaluateJavascript("window.campusApp.position($id, $coords)", null)
        }
    }

    private fun locationVisible(): Boolean = ready && allowLocation && !disposed &&
        container.isShown && container.windowVisibility == View.VISIBLE

    private fun requestPermission(page: WebView, action: String) {
        if (!ready || waitingForPermission) return
        position.cancel()
        allowLocation = false
        page.settings.setGeolocationEnabled(false)
        if (action == "locateAuto" && !CampusMapGeolocation.canLocateAutomatically()) {
            page.evaluateJavascript("window.campusApp.locationPermission(false)", null)
            return
        }
        waitingForPermission = true
        channel.invokeMethod(action, null)
    }

    init {
        channel.setMethodCallHandler(this)
    }

    override fun getView(): View = container

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val page = web
        when (call.method) {
            "start", "reload" -> {
                val data = try {
                    CampusMapData.snapshot(call.arguments)
                } catch (_: IllegalArgumentException) {
                    result.error("INVALID_MAP_DATA", "地图数据包不完整或格式不符，请恢复内置地图。", null)
                    return
                }
                loadMap(data)
                result.success(null)
            }
            "focus" -> {
                val fragment = call.arguments as? String
                if (!ready || page == null || fragment.isNullOrEmpty() || fragment.length > 4096) {
                    return result.success(false)
                }
                page.evaluateJavascript("window.campusApp.select(${JSONObject.quote(fragment)})") {
                    result.success(it == "true")
                }
            }
            "back" -> {
                if (!ready || page == null) return result.success(false)
                page.evaluateJavascript("Boolean(window.campusApp && window.campusApp.back())") {
                    result.success(it == "true")
                }
            }
            "locationPermission" -> {
                if (waitingForPermission && ready && page != null) {
                    waitingForPermission = false
                    allowLocation = call.arguments == true &&
                        CampusMapGeolocation.hasLocationPermission(container.context)
                    page.settings.setGeolocationEnabled(allowLocation)
                    page.evaluateJavascript("window.campusApp.locationPermission($allowLocation)", null)
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun loadMap(data: CampusMapData) {
        releasePage()
        try {
            if (!WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)) {
                failed("请更新 Android 系统 WebView 后再打开校园地图。")
                return
            }
            val page = WebView(container.context)
            web = page
            page.overScrollMode = View.OVER_SCROLL_NEVER
            page.isVerticalScrollBarEnabled = false
            page.isHorizontalScrollBarEnabled = false
            page.settings.apply {
                javaScriptEnabled = true
                domStorageEnabled = true
                allowContentAccess = false
                allowFileAccess = false
                blockNetworkLoads = true
                mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
                javaScriptCanOpenWindowsAutomatically = false
                setSupportMultipleWindows(false)
                setSupportZoom(false)
                setGeolocationEnabled(false)
            }
            page.webViewClient = LocalClient(
                WebViewAssetLoader.Builder()
                    .addPathHandler(CampusMapAssets.PREFIX, MapPathHandler(container.context, data, cache))
                    .build(),
            )
            page.webChromeClient = LocationClient(page)
            WebViewCompat.addWebMessageListener(
                page, "CampusMapBridge", setOf(CampusMapAssets.ORIGIN),
            ) { view, message, origin, mainFrame, _ ->
                // 重载前后的页面同源，仍需通过 WebView 实例排除旧页面迟到的消息。
                if (view === web && mainFrame && CampusMapAssets.isOrigin(origin.toString()) &&
                    message.type == WebMessageCompat.TYPE_STRING
                ) {
                    when (val action = message.data) {
                        "ready" -> if (!ready) {
                            ready = true
                            channel.invokeMethod("ready", null)
                        }
                        "failed" -> failed("校园地图加载失败，请重试或更新 Android 系统 WebView。")
                        "locate", "locateAuto" -> requestPermission(view, action)
                        else -> if (ready && action != null) {
                            CampusPositionMessage.id(action, "position:")?.let { position.request(it) }
                            CampusPositionMessage.id(action, "cancelPosition:")?.let { position.cancel(it) }
                        }
                    }
                }
            }
            container.addView(page, FrameLayout.LayoutParams(-1, -1))
            page.loadUrl(entry.toString())
        } catch (_: RuntimeException) {
            releasePage()
            failed("无法启动校园地图，请检查 Android 系统 WebView 是否可用。")
        }
    }

    private inner class LocalClient(private val loader: WebViewAssetLoader) : WebViewClient() {
        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = true

        override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse {
            // 部分 WebView 会在拦截请求前去掉片段，只允许本次入口或原始入口。
            val url = if (request.isForMainFrame && request.url == entry) CampusMapAssets.ENTRY else request.url.toString()
            if (!CampusMapAssets.accepts(url, request.method, request.isForMainFrame)) {
                return MapPathHandler.unavailable()
            }
            // 返回 null 会交给 WebView 继续加载，未命中的请求统一在本机返回 404。
            return loader.shouldInterceptRequest(request.url) ?: MapPathHandler.unavailable()
        }

        override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
            if (view === web && request.isForMainFrame) failed("校园地图未能打开，请重新加载。")
        }

        override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, errorResponse: WebResourceResponse) {
            if (view === web && request.isForMainFrame) failed("校园地图资源不完整，请检查安装包。")
        }

        override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
            if (view === web) {
                releasePage()
                failed("地图渲染已中断，请重新加载。")
            }
            return true
        }
    }

    private inner class LocationClient(private val owner: WebView) : WebChromeClient() {
        override fun onGeolocationPermissionsShowPrompt(origin: String, callback: GeolocationPermissions.Callback) {
            val allowed = owner === web && locationVisible() && CampusMapAssets.isOrigin(origin) &&
                CampusMapGeolocation.hasLocationPermission(container.context)
            // 最后一个参数控制是否记住站点授权，每次提示都重新核对系统权限。
            callback.invoke(origin, allowed, false)
        }
    }

    private fun failed(message: String) {
        ready = false
        position.cancel()
        if (!disposed) channel.invokeMethod("failed", message)
    }

    private fun releasePage() {
        ready = false
        position.cancel()
        waitingForPermission = false
        allowLocation = false
        val page = web ?: return
        web = null
        container.removeView(page)
        page.destroy()
    }

    override fun onFlutterViewDetached() {
        position.hidden()
        web?.onPause()
    }

    override fun onFlutterViewAttached(flutterView: View) {
        web?.onResume()
    }

    override fun dispose() {
        disposed = true
        channel.setMethodCallHandler(null)
        releasePage()
    }
}
