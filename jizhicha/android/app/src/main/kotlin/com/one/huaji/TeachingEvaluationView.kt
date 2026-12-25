package com.one.huaji

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.view.View
import android.webkit.CookieManager
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import androidx.webkit.ProfileStore
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.net.URI
import java.security.MessageDigest
import java.util.UUID

internal object EvaluationOrigin {
    private const val HOST = "jpv2-2.mycospxk.com"

    fun allows(url: String?, roster: Boolean = false): Boolean {
        if (url == null || url.length > 8192) return false
        val uri = runCatching { URI(url) }.getOrNull() ?: return false
        return uri.scheme == "https" && uri.rawAuthority in setOf(HOST, "$HOST:443") &&
            (!roster || uri.normalize().rawPath.startsWith("/wx/"))
    }

    private val appPath = Regex("""/wx/(?:ver\d+\.\d+\.\d+/)?index\.html""")
    fun loginDocument(url: String?): Boolean {
        val document = url?.substringBefore('#') ?: return false
        return allows(document) && appPath.matches(URI(document).rawPath)
    }

    private fun route(url: String) = url.substringAfter('#', "").substringBefore('?').removeSuffix("/")

    fun surveyHome(url: String): Boolean = loginDocument(url) &&
        route(url).split('/') == listOf("", "home", "homepage", "main")

    fun loginRoute(url: String): Boolean = loginDocument(url) && route(url) == "/user/login"

    private val grades = Regex("/my-task-score-level/(?:[^/?#]+/){3}[^/?#]+/?")
    // 路由表使用 answer-final-evaluate，课程卡片实际 push 的是 answer-Final-evaluate。
    private val rubric = Regex("/my-task/(?:answer-final-evaluate|details/[^?#]+)", RegexOption.IGNORE_CASE)
    // 「下一门课程」用中转页重新挂载同一地址。只识别本站该答卷的编码路径，不执行中转页脚本。
    private val redirect = Regex("/middle-page/%2fmy-task%2fanswer-final-evaluate%3f[^/#]+", RegexOption.IGNORE_CASE)
    fun redirecting(url: String) = loginDocument(url) && redirect.matches(route(url))
    fun displayRoute(url: String): String = when {
        !loginDocument(url) -> "other"
        grades.matches(route(url)) -> "/my-task-score-level/…"
        redirecting(url) -> "/middle-page/…"
        rubric.matches(route(url)) && route(url).startsWith("/my-task/details/", true) -> "/my-task/details/…"
        rubric.matches(route(url)) -> route(url)
        else -> stage(url)
    }
    fun canReturnToList(here: String, previous: String?): Boolean {
        if (previous == null || previous.substringBefore('#') != here.substringBefore('#')) return false
        return stage(here) == "rubric" && route(here).equals("/my-task/answer-final-evaluate", true) &&
            stage(previous) == "rubric" && route(previous).startsWith("/my-task/details/", true)
    }

    fun rubricTransition(from: String, to: String?): String? = when {
        to == null || from == to -> null
        canReturnToList(from, to) -> "list"
        canReturnToList(to, from) -> "answer"
        else -> "other" // 更换查询参数或离开当前问卷不能证明本次提交成功。
    }

    fun stage(url: String): String {
        if (!loginDocument(url)) return "other"
        val path = route(url)
        return when {
            loginRoute(url) -> "login"
            surveyHome(url) -> "home"
            grades.matches(path) -> "grades"
            rubric.matches(path) || redirect.matches(path) -> "rubric"
            else -> "other"
        }
    }
}

internal data class TeachingViewOptions(val studentId: String, val assisted: Boolean) {
    companion object {
        // 不认识的参数一律只显示原页，不启用脚本。
        fun from(args: Any?): TeachingViewOptions {
            val values = args as? Map<*, *> ?: return TeachingViewOptions("", false)
            val id = values["studentId"] as? String ?: return TeachingViewOptions("", false)
            return TeachingViewOptions(
                id,
                values["assisted"] == true,
            )
        }
    }
}

internal class TeachingEvaluationFactory(private val messenger: BinaryMessenger) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    companion object {
        const val TYPE = "com.one.huaji/teaching_evaluation"
    }

    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        TeachingEvaluationView(
            context,
            MethodChannel(messenger, "$TYPE/$viewId"),
            TeachingViewOptions.from(args),
        )
}

internal object TeachingEvaluationProfile {
    fun name(studentId: String): String {
        val normalized = studentId.trim()
        if (normalized.isEmpty()) return "teaching-anonymous-" + UUID.randomUUID()
        val digest = MessageDigest.getInstance("SHA-256")
            .digest(normalized.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }
        return "teaching-$digest"
    }

    // 15005 使用随机 UUID，之后改成按账号分区。两种配置都属于教学评价。
    private val owned = Regex("teaching-(?:[0-9a-f]{64}|(?:anonymous-)?[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})")

    fun clearMatching(names: List<String>, delete: (String) -> Boolean): Boolean {
        var success = true
        for (name in names.filter(owned::matches)) {
            if (!runCatching { delete(name) }.getOrDefault(false)) success = false
        }
        return success
    }

    fun clearAll(): Boolean = runCatching {
        // 默认分区与其他 WebView 共用，不能作为教学评价专属分区删除。
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)) return@runCatching true
        val store = ProfileStore.getInstance()
        clearMatching(store.allProfileNames, store::deleteProfile)
    }.getOrDefault(false)
}

private class TeachingEvaluationView(
    context: Context,
    private val channel: MethodChannel,
    options: TeachingViewOptions,
) : PlatformView, MethodChannel.MethodCallHandler {
    private val container = FrameLayout(context)
    private val profile = TeachingEvaluationProfile.name(options.studentId)
    private var usesProfile = false
    private var web: WebView? = null
    private var disposed = false
    private var attached = true
    private var active = true
    private var paused = false
    private val forms = if (options.assisted)
        TeachingWebForms(channel, ::flushSession, ::cookieManager) { if (paused) null else web } else null

    init {
        channel.setMethodCallHandler(this)
    }

    override fun getView(): View = container

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val page = web
        when (call.method) {
            "open" -> {
                val url = call.arguments as? String
                if (disposed || page != null || !EvaluationOrigin.allows(url, roster = true)) {
                    result.success(false)
                    return
                }
                try {
                    result.success(open(url!!))
                } catch (_: RuntimeException) {
                    release()
                    result.success(false)
                }
            }
            "setActive" -> {
                active = call.arguments == true
                syncActivity()
                result.success(null)
            }
            "back" -> {
                val back = page?.canGoBack() == true
                if (back) page.goBack()
                result.success(back)
            }
            "fillLogin", "prepareSchool", "completeSlider", "submitLogin", "sessionStatus", "roster", "applyGrades", "confirmGrades", "rubric", "applyRubric",
            "submitRubric", "advanceRubric", "findSurvey", "cancelWork", "pageInfo" ->
                forms?.handle(call, result) ?: result.notImplemented()
            "destroyWeb" -> {
                release(flush = true)
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun open(url: String): Boolean {
        var page = WebView(container.context)
        usesProfile = runCatching {
            WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)
        }.getOrDefault(false)
        if (usesProfile) {
            try {
                WebViewCompat.setProfile(page, profile)
            } catch (_: RuntimeException) {
                // 某些厂商声明支持分区却不能设置。丢弃可能已部分初始化的实例。
                page.destroy()
                page = WebView(container.context)
                usesProfile = false
            }
        }
        web = page
        // 共享会话不能证明平台账号身份；先停用历史方案，再开始加载网页。
        if (!usesProfile && forms != null) channel.invokeMethod("sharedSession", true)
        runCatching {
            val cookies = cookieManager(page)
            cookies.setAcceptCookie(true)
            cookies.setAcceptThirdPartyCookies(page, false)
        }
        page.settings.apply {
            textZoom = 100
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            javaScriptCanOpenWindowsAutomatically = false
            setSupportMultipleWindows(false)
            setGeolocationEnabled(false)
        }
        page.webViewClient = Client()
        container.addView(page, FrameLayout.LayoutParams(-1, -1))
        syncActivity()
        page.loadUrl(url)
        return true
    }

    private inner class Client : WebViewClient() {
        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
            if (!request.isForMainFrame) return request.url.scheme != "https"
            val allowed = EvaluationOrigin.allows(request.url.toString())
            if (!allowed && web === view) channel.invokeMethod("blocked", null)
            return !allowed
        }

        override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
            if (!request.isForMainFrame || EvaluationOrigin.allows(request.url.toString())) return null
            return WebResourceResponse("text/plain", "UTF-8", 403, "Blocked", emptyMap(), null)
        }

        override fun onPageStarted(view: WebView, url: String?, favicon: Bitmap?) {
            if (web !== view) return
            forms?.invalidate()
            if (!EvaluationOrigin.allows(url)) {
                view.stopLoading()
                channel.invokeMethod("failed", null)
            }
        }

        override fun doUpdateVisitedHistory(view: WebView, url: String?, isReload: Boolean) {
            if (web === view) forms?.navigated(view)
        }

        override fun onPageFinished(view: WebView, url: String?) {
            if (web === view && EvaluationOrigin.allows(url)) {
                flushSession(view)
                forms?.navigated(view)
                channel.invokeMethod("ready", null)
            }
        }

        override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
            if (web === view && request.isForMainFrame) channel.invokeMethod("failed", null)
        }

        override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, errorResponse: WebResourceResponse) {
            if (web === view && request.isForMainFrame) channel.invokeMethod("failed", null)
        }

        override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
            if (web === view) {
                release()
                channel.invokeMethod("failed", null)
            }
            return true
        }
    }

    private fun cookieManager(page: WebView): CookieManager =
        if (usesProfile) WebViewCompat.getProfile(page).cookieManager else CookieManager.getInstance()

    private fun flushSession(page: WebView, sync: Boolean = false) {
        runCatching {
            val cookies = cookieManager(page)
            if (sync || disposed || !attached || profile.startsWith("teaching-anonymous-")) {
                cookies.flush()
            } else {
                java.util.concurrent.CompletableFuture.runAsync { cookies.flush() }
            }
        }
    }

    private fun syncActivity() {
        val page = web ?: return
        val stop = !attached || !active
        if (paused == stop) return
        if (stop) {
            forms?.pause()
            paused = true
            page.onPause()
            flushSession(page)
        } else {
            paused = false
            page.onResume()
            forms?.navigated(page)
        }
    }

    override fun onFlutterViewDetached() {
        attached = false
        syncActivity()
    }

    override fun onFlutterViewAttached(flutterView: View) {
        attached = true
        syncActivity()
    }

    private fun release(flush: Boolean = false) {
        val page = web ?: return
        forms?.invalidate()
        web = null
        if (flush) flushSession(page, sync = true)
        container.removeView(page)
        page.destroy()
        if (usesProfile && profile.startsWith("teaching-anonymous-")) {
            runCatching { ProfileStore.getInstance().deleteProfile(profile) }
        }
    }

    override fun dispose() {
        disposed = true
        channel.setMethodCallHandler(null)
        release(flush = true)
    }
}
