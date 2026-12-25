package com.one.huaji

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.InputDevice
import android.view.MotionEvent
import android.webkit.CookieManager
import android.webkit.WebView
import kotlin.math.PI
import kotlin.math.sin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.util.UUID

// 网页回传值不能直接转发给 Flutter。类型和总量来自本机核对过的任务。
internal class TeachingProgress(private val kind: String, private val total: Int) {
    var count = 0
        private set

    fun accept(done: Any?, reportedTotal: Any?): Map<String, Any>? {
        if (kind != "grades" && kind != "rubric" || total !in 1..999 ||
            reportedTotal != total || done !is Int || done <= count || done > total
        ) return null
        count = done
        return mapOf("kind" to kind, "count" to count, "total" to total)
    }
}

// 只有列表明确清零才能宣告全部完成。跳到登录、首页或未知路由都不是成功。
internal object TeachingOutcome {
    fun rubric(submit: Boolean, valid: Boolean, movedTo: String?, code: String): String = when {
        code == "interrupted" || code == "blocked" -> "blocked"
        movedTo == "list" && submit -> "returned"
        !submit && movedTo in setOf("list", "answer") -> "advanced"
        movedTo != null || !valid -> "page"
        submit && code in setOf("next", "returned", "submitted_current", "reason_pending", "missing", "disabled") -> code
        !submit && code in setOf("advanced", "all_done", "stay", "wait", "course_done") -> code
        else -> "page"
    }
}

/** 只接受内置的页面操作。不向网页暴露原生接口，也不接受调用方传入脚本或选择器。 */
internal class TeachingWebForms(
    private val channel: MethodChannel,
    private val flushSession: (WebView) -> Unit,
    private val cookieManager: (WebView) -> CookieManager,
    private val current: () -> WebView?,
) {
    private val handler = Handler(Looper.getMainLooper())
    private var revision = 0
    private var previousUrl: String? = null
    private var bound: Pair<String, Int>? = null
    private var gradesReady = false
    private var rubricReady: JSONObject? = null
    private var running: String? = null
    private var interrupt: (() -> Unit)? = null
    private var surveyAttempted = false
    private var lastStage = ""
    private var loginSeen = false
    private var sliderPassedAtMs = 0L
    private var lastDialog = 0
    private val watchToken = Any()
    // 仅在问卷流程受阻时读取弹窗所在九宫格，不回传文字、选择器、截图或输入内容。
    private fun reportDialog(page: WebView, url: String) {
        val stage = EvaluationOrigin.stage(url)
        if (stage !in setOf("grades", "rubric") || current() !== page || page.url != url) return
        val rev = revision
        val probe = """
            (()=>{
              if (document.hidden || location.href !== ${JSONObject.quote(url)}) return 0;
              const q='[role=dialog],[role=alertdialog],[aria-modal=true],.am-modal,.am-modal-wrap,.adm-dialog,.ant-modal,.ant-modal-wrap,.adm-modal';
              const rects = Array.from(document.querySelectorAll(q))
                .filter(n=>n.getClientRects().length && getComputedStyle(n).visibility==='visible' &&
                  getComputedStyle(n).opacity!=='0')
                .map(n=>n.getBoundingClientRect()).filter(r=>r.width>0 && r.height>0 &&
                  r.top<innerHeight && r.left<innerWidth && r.bottom>0 && r.right>0)
                .sort((a,b)=>a.width*a.height-b.width*b.height);
              if (!rects.length) return 0;
              const r=rects[0], cell=v=>Math.max(0,Math.min(2,Math.floor(3*v)));
              return 1+cell((r.left+r.right)/(2*innerWidth))+3*cell((r.top+r.bottom)/(2*innerHeight));
            })()
        """.trimIndent()
        runCatching {
            page.evaluateJavascript(probe) { raw ->
                if (current() !== page || revision != rev || page.url != url) return@evaluateJavascript
                val region = raw?.toIntOrNull() ?: 0
                if (region in 1..9 && region != lastDialog) channel.invokeMethod("dialogRegion", region)
                lastDialog = region
            }
        }
    }
    private fun script(page: WebView, name: String) =
        page.context.assets.open(name).bufferedReader().use { it.readText() }

    // 仅在移交给本人时显示；不取正文、网址参数、表单值，不写日志。
    private val pageInfo = """
        const visible=n=>n.getClientRects().length && getComputedStyle(n).visibility==='visible' &&
          getComputedStyle(n).opacity!=='0';
        const shown=(root,sel)=>Array.from(root.querySelectorAll(sel)).filter(visible);
        const dialogs=shown(document,'[role=dialog],[role=alertdialog],[aria-modal=true],.am-modal,.adm-dialog,.ant-modal,.adm-modal,.am-modal-wrap,.ant-modal-wrap,[class*="TaskMainContent_score_level_tips_modal-"]');
        const d=dialogs[dialogs.length-1];
        const clean=n=>{
          const value=(n?.innerText || '').replace(/\s+/g,'').trim();
          return /^[\u3400-\u9fffA-Za-z！!？?（）()·]{1,18}$/.test(value) &&
            !/姓名|学号|账号|密码|手机|邮箱/.test(value) ? value : '';
        };
        const title=d && shown(d,'[role=heading],h1,h2,h3,h4,.ant-modal-title,.ant-modal-confirm-title,.am-modal-title,.adm-dialog-title,[class*="title" i]').map(clean).find(Boolean);
        const buttons=d ? shown(d,'button,a,[role=button],.am-modal-button,[class*="btn" i]').map(clean).filter(Boolean) : [];
        return {title:title || (d?'未识别弹窗':'未检测到弹窗'),buttons:[...new Set(buttons)].slice(0,4).join('、')};
    """.trimIndent()

    private val detailPattern = Regex("^[a-z0-9_:-]{1,32}$")
    private fun addDetails(payload: MutableMap<String, Any?>, response: JSONObject?, grades: Boolean) {
        for (key in if (grades) listOf("detail", "reason") else listOf("detail")) {
            val tag = response?.opt(key) as? String ?: continue
            if (detailPattern.matches(tag)) payload[key] = tag
        }
    }

    // 独立验证弹窗或验证码输入框出现时，不填入账号，也不提交登录。
    private val challengeVisible = """
        Array.from(document.querySelectorAll(
          '[class*="captcha" i],[id*="captcha" i],input[autocomplete="one-time-code"]'
        )).some(el=>el.getClientRects().length && getComputedStyle(el).visibility==='visible')
    """.trimIndent()
    // SPA 可在离开登录页后保留透明或移出屏幕的旧控件。只在问卷中判定其是否仍可见；
    // 保持登录页自身的 challengeVisible 检查独立。aria-hidden 本身不能证明控件不可见。
    private val verificationVisible = """
        Array.from(document.querySelectorAll(
          '[class*="captcha" i],[id*="captcha" i],input[autocomplete="one-time-code"],[class*="Login_sliderVerify-"]'
        )).some(el=>{
          if (getComputedStyle(el).visibility!=='visible') return false;
          for (let p=el;p;p=p.parentElement) if (getComputedStyle(p).opacity==='0') return false;
          return Array.from(el.getClientRects()).some(r=>r.width>0 && r.height>0 &&
            r.left<innerWidth && r.top<innerHeight && r.right>0 && r.bottom>0);
        })
    """.trimIndent()

    private fun cancelWork() {
        revision++
        bound = null
        gradesReady = false
        rubricReady = null
        interrupt?.invoke()
    }

    fun pause() {
        handler.removeCallbacksAndMessages(watchToken)
        if (running != null || gradesReady || rubricReady != null) cancelWork()
    }

    fun invalidate() {
        cancelWork()
        previousUrl = null
        lastDialog = 0
        lastStage = ""
        handler.removeCallbacksAndMessages(watchToken)
    }

    private fun announce(stage: String) {
        if (stage == lastStage) return
        lastStage = stage
        channel.invokeMethod("stage", stage)
    }

    // hash 路由的切换不会再次触发 onPageFinished。只检测页面类型，不传递网址。
    fun navigated(page: WebView) {
        val url = page.url ?: return
        if (current() !== page) return
        if (!EvaluationOrigin.loginDocument(url)) {
            invalidate()
            announce("other")
            return
        }
        if (previousUrl != url) {
            invalidate()
            previousUrl = url
        }
        // 部分 WebView 对 SPA 的 pushState/hashchange 不发历史回调。
        // 只对比顶层地址，绝不在计时器上执行填表操作。
        handler.removeCallbacksAndMessages(watchToken)
        fun watch() {
            if (current() !== page) return
            if (page.url != url) navigated(page)
            else handler.postAtTime({ watch() }, watchToken, SystemClock.uptimeMillis() + 650)
        }
        handler.postAtTime({ watch() }, watchToken, SystemClock.uptimeMillis() + 650)
        val stage = EvaluationOrigin.stage(url)
        if (stage == "login") {
            val now = SystemClock.uptimeMillis()
            if (sliderPassedAtMs > 0L && now - sliderPassedAtMs < 3500L) {
                handler.postAtTime({
                    if (current() === page && EvaluationOrigin.stage(page.url ?: "") == "login") {
                        sliderPassedAtMs = 0L
                        surveyAttempted = false
                        loginSeen = true
                        announce("login")
                    }
                }, watchToken, now + 600L)
                return
            }
            surveyAttempted = false
            loginSeen = true
        } else if (loginSeen && stage != "other") {
            loginSeen = false
            sliderPassedAtMs = 0L
            flushSession(page)
        }
        announce(stage)
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "cancelWork") {
            cancelWork()
            result.success(true)
            return
        }
        val page = current()
        val url = page?.url
        val unavailable: Any? = when (call.method) {
            "findSurvey" -> "manual"
            "confirmGrades", "submitRubric", "advanceRubric" -> mapOf("status" to "page")
            else -> null
        }
        if (page == null || url == null || !EvaluationOrigin.loginDocument(url) || running != null) {
            result.success(if (call.method == "fillLogin") "page" else unavailable)
            return
        }
        val rev = revision
        val stage = EvaluationOrigin.stage(url)
        fun valid() = current() === page && rev == revision && page.url == url
        fun read(code: String) {
            bound = null
            gradesReady = false
            rubricReady = null
            val probe = """
                (()=>{
                  try {
                    if (location.href !== ${JSONObject.quote(url)}) return null;
                    if (document.hidden) return {waiting:'hidden'};
                    if ($verificationVisible) return {error:'challenge'};
                    $code
                  } catch (_) { return {error:'script'}; }
                })()
            """.trimIndent()
            page.evaluateJavascript(probe) { json ->
                val payload = json?.takeIf { valid() && it.length <= 262144 && it.startsWith("{") }
                if (payload != null) {
                    val data = runCatching { JSONObject(payload) }.getOrNull()
                    if (data?.has("error") == true || data?.optString("waiting") == "notice") reportDialog(page, url)
                    if (data?.has(if (stage == "grades") "rows" else "maxima") == true) bound = url to rev
                }
                result.success(payload)
            }
        }
        try {
            when (call.method) {
                "pageInfo" -> {
                    if (stage !in setOf("grades", "rubric")) return result.success(null)
                    val probe = "(()=>{try{if(document.hidden || location.href !== ${JSONObject.quote(url)}) return null;\n$pageInfo\n}catch(_){return null}})()"
                    page.evaluateJavascript(probe) { raw ->
                        if (!valid()) return@evaluateJavascript result.success(null)
                        val data = runCatching { JSONObject(raw ?: "") }.getOrNull()
                        val safe = Regex("[\\u3400-\\u9fffA-Za-z！!？?（）()·、]{1,76}")
                        result.success(mapOf(
                            "route" to EvaluationOrigin.displayRoute(url),
                            "title" to data?.optString("title")?.takeIf(safe::matches),
                            "buttons" to data?.optString("buttons")?.takeIf(safe::matches),
                        ))
                    }
                }
                "findSurvey" -> {
                    if (surveyAttempted || !EvaluationOrigin.surveyHome(url)) {
                        result.success("manual")
                        return
                    }
                    // 只有明确返回尚未加载时，才允许调用方稍后再探测。点击、跳页或
                    // 无法判定的回调都不能引发第二次点击。
                    surveyAttempted = true
                    val js = script(page, "teaching_navigation.js")
                    val expires = System.currentTimeMillis() + 1500
                    val action = """
                        (()=>{
                          if (Date.now() >= $expires || location.href !== ${JSONObject.quote(url)}) return 'manual';
                          try {
                            $js
                            return openTeachingSurvey();
                          } catch(_) { return 'manual'; }
                        })()
                    """.trimIndent()
                    page.evaluateJavascript(action) { raw ->
                        val status = when {
                            raw == "\"opened\"" -> "opened"
                            raw == "\"wait\"" && valid() -> {
                                surveyAttempted = false
                                "wait"
                            }
                            else -> "manual"
                        }
                        result.success(status)
                    }
                }
                "sessionStatus" -> {
                    val hasCookie = runCatching {
                        !cookieManager(page).getCookie(url).isNullOrBlank()
                    }.getOrDefault(false)
                    val js = script(page, "teaching_login.js")
                    page.evaluateJavascript(
                        "(()=>{try{$js\nreturn teachingSessionState();}catch(_){return {hasStorage:false};}})()"
                    ) { raw ->
                        val hasStorage = runCatching {
                            val clean = raw?.trim()?.let { s ->
                                if (s.startsWith("{")) s else s.removeSurrounding("\"").replace("\\\"", "\"")
                            } ?: "{}"
                            JSONObject(clean).optBoolean("hasStorage", false)
                        }.getOrDefault(false)
                        result.success(mapOf("hasCookie" to hasCookie, "hasStorage" to hasStorage))
                    }
                }
                "completeSlider" -> {
                    if (stage != "login") {
                        result.success(mapOf("status" to "page", "attempts" to 0, "dpr" to 1.0))
                        return
                    }
                    val js = script(page, "teaching_login.js")
                    val maxRetries = (call.argument<Number>("maxRetries")?.toInt() ?: 3).coerceIn(1, 5)
                    val durationMs = (call.argument<Number>("durationMs")?.toInt() ?: 650).coerceIn(250, 2000)
                    val timeoutMs = (call.argument<Number>("timeoutMs")?.toLong() ?: 8000L).coerceIn(1500L, 15000L)
                    fun dispatchSlider(layoutWait: Int) {
                        if (!valid()) {
                            result.success(mapOf("status" to "page", "attempts" to 0, "dpr" to 1.0))
                            return
                        }
                        if (page.width > 0 && page.height > 0) {
                            completeSliderNative(
                                page, url, js, maxRetries, durationMs, timeoutMs,
                                valid = ::valid,
                                result = result,
                            )
                        } else if (layoutWait < 4) {
                            handler.postDelayed({ dispatchSlider(layoutWait + 1) }, 80L)
                        } else {
                            val opts = JSONObject()
                                .put("maxRetries", maxRetries)
                                .put("durationMs", durationMs)
                                .put("timeoutMs", timeoutMs)
                            run(
                                page, url, js, "dragTeachingSlider(active, $opts)",
                                timeoutMs + 1000L, preparingLogin = true,
                            ) { response ->
                                val status = response?.optString("status")
                                    ?.takeIf { it in setOf("passed", "missing", "failed", "timeout", "page") }
                                    ?: "timeout"
                                if (status == "passed") {
                                    sliderPassedAtMs = SystemClock.uptimeMillis()
                                    flushSession(page)
                                }
                                result.success(mapOf(
                                    "status" to if (valid()) status else "page",
                                    "attempts" to (response?.optInt("attempts") ?: 0),
                                    "dpr" to (response?.optDouble("dpr") ?: 1.0),
                                ))
                            }
                        }
                    }
                    dispatchSlider(0)
                }
                "submitLogin" -> {
                    if (stage != "login") {
                        result.success(mapOf("status" to "page"))
                        return
                    }
                    val js = script(page, "teaching_login.js")
                    run(page, url, js, "submitTeachingLogin(active)", 4000L, preparingLogin = true) { response ->
                        val nextUrl = current()?.takeIf { it === page }?.url
                        val code = response?.optString("status") ?: "page"
                        val status = when {
                            nextUrl != null && nextUrl.substringBefore('#') == url.substringBefore('#') &&
                                !EvaluationOrigin.loginRoute(nextUrl) -> "left_login"
                            !valid() -> "page"
                            code in setOf("submitted", "left_login", "missing", "disabled", "blocked") -> code
                            else -> "page"
                        }
                        if (status == "left_login" || status == "submitted") {
                            sliderPassedAtMs = SystemClock.uptimeMillis()
                            flushSession(page)
                        }
                        result.success(mapOf("status" to status))
                    }
                }
                "prepareSchool", "fillLogin" -> {
                    if (stage != "login") {
                        result.success("page")
                        return
                    }
                    val js = script(page, "teaching_login.js")
                    val preparing = call.method == "prepareSchool"
                    run(page, url, js, "prepareTeachingSchool(active, $preparing)", 8000, preparingLogin = true) { response ->
                        val state = response?.optString("status")
                        if (preparing && valid() && state in setOf("ready", "fields", "school")) {
                            surveyAttempted = false
                        }
                        if (call.method == "prepareSchool" || state != "ready" || !valid()) {
                            result.success(if (valid()) state ?: "failed" else "page")
                            return@run
                        }
                        val u = call.argument<String>("username")
                        val p = call.argument<String>("password")
                        if (u.isNullOrBlank() || p.isNullOrEmpty() || u.length > 256 || p.length > 1024) {
                            result.success("failed")
                            return@run
                        }
                        val args = JSONObject().put("username", u).put("password", p)
                        try {
                            val expires = System.currentTimeMillis() + 1500
                            val fill = """
                                (()=>{
                                  if (Date.now() >= $expires || document.hidden ||
                                      location.href !== ${JSONObject.quote(url)} || $challengeVisible) return 'page';
                                  $js
                                  return fillTeachingLogin($args);
                                })()
                            """.trimIndent()
                            page.evaluateJavascript(fill) { answer ->
                                val code = when (answer) {
                                    "\"filled\"" -> "filled"
                                    "\"fields\"" -> "fields"
                                    "\"school\"" -> "school"
                                    "\"page\"" -> "page"
                                    else -> "failed"
                                }
                                // 网页归位后，原生 WebView 仍可能保留搜索学校时的横向偏移。
                                if (valid() && code == "filled" && page.scrollX != 0) {
                                    page.scrollTo(0, page.scrollY)
                                }
                                result.success(if (valid()) code else "page")
                            }
                        } catch (_: Exception) { result.success("failed") }
                    }
                }
                "roster" -> if (stage == "grades") {
                    // 旧读取器只用于错误定位，不拿它推断哪些控件可点击。
                    val detail = script(page, "teaching_roster.js")
                    read(script(page, "teaching_grades.js") + """

                        const snapshot = readGradeRows(${call.argument<Boolean>("advance") == true});
                        if (snapshot) return snapshot;
                        if (teachingGradeDocument().dialogs().length) return {error:'dialog'};
                        const teachingDiagnostics = true;
                        const failure = $detail;
                        return failure?.error ? failure : {error:'unsupported',choices:0};
                    """)
                } else result.success(null)
                "rubric" -> if (stage == "rubric") {
                    if (EvaluationOrigin.redirecting(url)) return result.success("""{"waiting":"entering_rubric"}""")
                    read(script(page, "teaching_rubric.js") + """

                        const state = readTeachingRubric();
                        if (state) return state;
                        if (teachingRubricDocument().dialogs().length) return {error:'dialog'};
                        return null;
                    """)
                } else result.success(null)
                "confirmGrades" -> {
                    // 仅消费同一页、同一轮完整填写的结果一次，不自动重试提交。
                    if (stage != "grades" || !gradesReady || bound != (url to rev)) {
                        result.success(unavailable)
                        return
                    }
                    gradesReady = false
                    val js = script(page, "teaching_grades.js")
                    // 与 JS 的 16 秒说明框等待及 4.2 秒确认回读预算一致，留出桥接时间。
                    run(page, url, js, "confirmTeachingGrades(active)", 23000L) { response ->
                        // SPA 可能在 JS 结果回传之前已切换路由，导致 run 失效。
                        val nextUrl = current()?.takeIf { it === page }?.url
                        val code = response?.optString("status") ?: "page"
                        val status = when {
                            nextUrl != null && nextUrl.substringBefore('#') == url.substringBefore('#') &&
                                EvaluationOrigin.stage(nextUrl) == "rubric" -> "left_grades"
                            !valid() -> "page"
                            code == "interrupted" -> "blocked"
                            code in setOf("submitted", "left_grades", "incomplete", "missing", "disabled", "blocked") -> code
                            else -> "page"
                        }
                        val payload = mutableMapOf<String, Any?>("status" to status)
                        addDetails(payload, response, grades = true)
                        result.success(payload)
                    }
                }
                "submitRubric", "advanceRubric" -> {
                    val submit = call.method == "submitRubric"
                    val expected = rubricReady
                    if (!submit && EvaluationOrigin.redirecting(url)) return result.success(mapOf("status" to "wait"))
                    if (stage != "rubric" || submit && (expected == null || bound != (url to rev))) {
                        result.success(unavailable)
                        return
                    }
                    // 一次完整填写只允许提交一次；同一地址下的教师切换也须重新核对。
                    rubricReady = null
                    val js = script(page, "teaching_rubric.js")
                    val action = if (submit) {
                        "submitTeachingRubric(active, $expected)"
                    } else {
                        "active() ? advanceTeachingRubric() : 'interrupted'"
                    }
                    run(page, url, js, action, if (submit) 22000L else 5000L) { response ->
                        // SPA 的历史回调可能先使旧地址的轮询失效，再通知 Flutter。
                        val next = current()?.takeIf { it === page }?.url
                        val movedTo = if (!submit && next != null && url.substringBefore('#') == next.substringBefore('#') &&
                            EvaluationOrigin.redirecting(next)) "answer" else EvaluationOrigin.rubricTransition(url, next)
                        val code = response?.optString("status") ?: "page"
                        var status = TeachingOutcome.rubric(submit, valid(), movedTo, code)
                        // 仅退回同一文档中紧邻的问卷列表，绝不盲退到首页或另一个问卷。
                        if (status == "course_done" && valid()) {
                            runCatching {
                                val history = page.copyBackForwardList()
                                val previous = if (history.currentIndex > 0)
                                    history.getItemAtIndex(history.currentIndex - 1)?.url else null
                                if (EvaluationOrigin.canReturnToList(url, previous) && page.canGoBack()) {
                                    page.goBack()
                                    status = "advanced"
                                }
                            }
                        }
                        val payload = mutableMapOf<String, Any?>("status" to status)
                        addDetails(payload, response, grades = false)
                        result.success(payload)
                    }
                }
                "applyGrades", "applyRubric" -> {
                    val grades = call.method == "applyGrades"
                    if (grades) gradesReady = false
                    rubricReady = null
                    val expected = if (grades) "grades" else "rubric"
                    val data = call.arguments as? Map<*, *>
                    if (stage != expected || data == null || bound != (url to rev)) {
                        result.success(mapOf("status" to "changed", "count" to 0))
                        return
                    }
                    // 失败可在同一份草稿上重试：脚本将逐行重验并跳过已匹配的项。
                    val args = JSONObject(data).toString()
                    if (args.length > 524288) {
                        result.success(null)
                        return
                    }
                    val js = script(page, if (grades) "teaching_grades.js" else "teaching_rubric.js")
                    val fn = if (grades) "applyTeachingGrades" else "applyTeachingRubric"
                    val total = (data[if (grades) "rows" else "scores"] as? List<*>)?.size ?: 0
                    val progress = TeachingProgress(expected, total)
                    run(page, url, js, "$fn($args,active,progress)", if (grades) 65000 else 20000, progress) { response ->
                        val code = response?.optString("status")
                        val count = response?.opt("count") as? Int ?: progress.count
                        val allowed = setOf("done", "changed", "blocked", "unsupported", "interrupted", "reason_pending")
                        if (valid() && total in 1..999 && count == total) {
                            if (grades && code == "done") gradesReady = true
                            if (!grades && (code == "done" || code == "reason_pending")) {
                                rubricReady = JSONObject(args)
                            }
                        }
                        val payload = mutableMapOf<String, Any?>(
                            "status" to if (valid() && code in allowed) code else "interrupted",
                            "count" to if (count in 0..total && total <= 999) count else progress.count,
                        )
                        addDetails(payload, response, grades)
                        result.success(payload)
                    }
                }
                else -> result.notImplemented()
            }
        } catch (_: Exception) {
            result.success(unavailable)
        }
    }

    // 使用 WebView 原生 MotionEvent 派发真实触摸序列，等比缩放并锁定横向滚动。
    private fun completeSliderNative(
        page: WebView,
        url: String,
        js: String,
        maxRetries: Int,
        durationMs: Int,
        timeoutMs: Long,
        valid: () -> Boolean,
        result: MethodChannel.Result,
    ) {
        val deadline = SystemClock.uptimeMillis() + timeoutMs
        var replied = false
        var lastDpr = 1.0
        fun finish(status: String, attempts: Int) {
            if (replied) return
            replied = true
            runCatching { page.evaluateJavascript("if (window.scrollX) window.scrollTo(0, window.scrollY || 0);", null) }
            if (status == "passed") {
                sliderPassedAtMs = SystemClock.uptimeMillis()
                flushSession(page)
            }
            result.success(mapOf(
                "status" to if (valid() || status == "passed") status else "page",
                "attempts" to attempts,
                "dpr" to lastDpr,
            ))
        }
        fun evalBounds(onBounds: (JSONObject?) -> Unit) {
            if (!valid()) return finish("page", 0)
            val code = "(()=>{try{$js\nreturn getTeachingSliderBounds();}catch(_){return {status:'missing'};}})()"
            page.evaluateJavascript(code) { raw ->
                val parsed = raw?.trim()?.let { s ->
                    if (s.startsWith("{")) runCatching { JSONObject(s) }.getOrNull()
                    else runCatching { JSONObject(s.removeSurrounding("\"").replace("\\\"", "\"")) }.getOrNull()
                }
                onBounds(parsed)
            }
        }
        fun dispatchTouch(downTime: Long, action: Int, x: Float, y: Float) {
            val ev = MotionEvent.obtain(downTime, SystemClock.uptimeMillis(), action, x, y, 0)
            ev.source = InputDevice.SOURCE_TOUCHSCREEN
            page.dispatchTouchEvent(ev)
            ev.recycle()
        }
        fun attempt(index: Int) {
            if (replied) return
            if (!valid()) return finish("page", index - 1)
            if (SystemClock.uptimeMillis() >= deadline) return finish("timeout", index - 1)
            evalBounds { bounds ->
                if (replied) return@evalBounds
                if (!valid()) return@evalBounds finish("page", index - 1)
                val b = bounds ?: return@evalBounds finish("missing", index - 1)
                lastDpr = b.optDouble("dpr", 1.0)
                when (val s = b.optString("status")) {
                    "passed" -> return@evalBounds finish("passed", index - 1)
                    "page", "missing" -> return@evalBounds finish(s, index - 1)
                }
                val vw = b.optDouble("vw", 0.0).toFloat()
                if (page.width <= 0 || page.height <= 0 || vw <= 0f) return@evalBounds finish("failed", index - 1)
                val scale = page.width.toFloat() / vw
                val sx = (b.optDouble("startX").toFloat() * scale).coerceIn(1f, page.width - 1f)
                val sy = (b.optDouble("startY").toFloat() * scale).coerceIn(1f, page.height - 1f)
                val ex = (b.optDouble("endX").toFloat() * scale).coerceIn(sx + 10f, page.width - 1f)
                val dx = ex - sx
                page.evaluateJavascript("window.scrollTo(0, window.scrollY); document.documentElement.style.overflowX='hidden'; if(document.body) document.body.style.overflowX='hidden';", null)
                val steps = (durationMs / 24).coerceIn(18, 34)
                val stepDelay = (durationMs / steps).toLong().coerceAtLeast(12L)
                val downTime = SystemClock.uptimeMillis()
                dispatchTouch(downTime, MotionEvent.ACTION_DOWN, sx, sy)
                fun step(i: Int) {
                    if (replied) return
                    val t = i.toFloat() / steps.toFloat()
                    val eased = if (t < 0.5f) 4f * t * t * t else 1f - (-2f * t + 2f).let { it * it * it } / 2f
                    val jitterY = if (i == steps) 0f else (sin((i * 2.1 + index) * PI / 3.0) * 1.6f).toFloat()
                    val cx = (sx + dx * eased).coerceIn(1f, page.width - 1f)
                    val cy = (sy + jitterY).coerceIn(1f, page.height - 1f)
                    if (!valid() || SystemClock.uptimeMillis() >= deadline) {
                        dispatchTouch(downTime, MotionEvent.ACTION_CANCEL, cx, cy)
                        return finish(if (!valid()) "page" else "timeout", index)
                    }
                    dispatchTouch(downTime, MotionEvent.ACTION_MOVE, cx, cy)
                    if (i < steps) {
                        handler.postDelayed({ step(i + 1) }, stepDelay)
                    } else {
                        handler.postDelayed({
                            if (!valid()) {
                                dispatchTouch(downTime, MotionEvent.ACTION_CANCEL, ex, sy)
                                return@postDelayed finish("page", index)
                            }
                            dispatchTouch(downTime, MotionEvent.ACTION_UP, ex, sy)
                            fun checkPassed(poll: Int) {
                                if (replied) return
                                if (!valid()) return finish("page", index)
                                evalBounds { after ->
                                    if (replied) return@evalBounds
                                    if (after?.optString("status") == "passed" ||
                                        (current() === page && EvaluationOrigin.stage(page.url ?: "") != "login")) {
                                        return@evalBounds finish("passed", index)
                                    }
                                    if (poll < 6 && SystemClock.uptimeMillis() < deadline) {
                                        handler.postDelayed({ checkPassed(poll + 1) }, 120L)
                                    } else if (index < maxRetries && SystemClock.uptimeMillis() + 250L < deadline) {
                                        handler.postDelayed({ attempt(index + 1) }, 240L)
                                    } else {
                                        finish(if (SystemClock.uptimeMillis() >= deadline) "timeout" else "failed", index)
                                    }
                                }
                            }
                            handler.postDelayed({ checkPassed(1) }, 120L)
                        }, stepDelay)
                    }
                }
                handler.postDelayed({ step(1) }, stepDelay)
            }
        }
        attempt(1)
    }

    private fun run(
        page: WebView, url: String, script: String, expression: String, timeout: Long,
        progress: TeachingProgress? = null,
        preparingLogin: Boolean = false,
        reply: (JSONObject?) -> Unit,
    ) {
        val key = "teaching_" + UUID.randomUUID().toString().replace("-", "")
        val rev = revision
        running = key
        var finished = false
        fun active() = current() === page && running == key && revision == rev && page.url == url
        fun finish(value: JSONObject?) {
            if (finished) return
            finished = true
            if (running == key) {
                running = null
                interrupt = null
                runCatching { if (current() === page) page.evaluateJavascript("delete window['$key']", null) }
            }
            if (value?.optString("status") in setOf("blocked","reason_pending","missing","disabled")) reportDialog(page,url)
            reply(value)
        }
        val timer = Runnable { finish(null) }
        fun complete(value: JSONObject?) {
            handler.removeCallbacks(timer)
            finish(value)
        }
        interrupt = { complete(null) }
        fun poll() {
            if (finished) return
            if (!active()) return complete(null)
            try {
                page.evaluateJavascript("window['$key'] || null") { raw ->
                    if (finished) return@evaluateJavascript
                    if (!active()) return@evaluateJavascript complete(null)
                    val slot = raw?.takeIf { it.length <= 256 }?.let {
                        runCatching { JSONObject(it) }.getOrNull()
                    } ?: return@evaluateJavascript complete(null)
                    progress?.accept(slot.opt("count"), slot.opt("total"))?.let {
                        channel.invokeMethod("progress", it)
                    }
                    val response = slot.optJSONObject("result")
                    if (response != null) complete(response)
                    else handler.postDelayed({ poll() }, 90)
                }
            } catch (_: Exception) { complete(null) }
        }
        handler.postDelayed(timer, timeout)
        val expires = System.currentTimeMillis() + timeout
        val blockingChallenge = if (preparingLogin) challengeVisible else verificationVisible
        val action = """
          (()=>{
            if (Date.now() >= $expires || document.hidden || location.href !== ${JSONObject.quote(url)}) return false;
            const revision = location.href, slot = {};
            window['$key']=slot;
            const current = ()=>window['$key']===slot && location.href===revision;
            const interruption = ()=>!current() || document.hidden || Date.now() >= $expires
              ? 'interrupted' : ($blockingChallenge) ? 'challenge' : '';
            const active = ()=>!interruption();
            const progress = (count,total)=>{
              if(active() && Number.isInteger(count) && Number.isInteger(total) &&
                 count>0 && count<=total && total<=999) {slot.count=count;slot.total=total;}
            };
            const publish = v=>{
              if(!current()) return;
              const detail = interruption();
              slot.result=detail?{status:'interrupted',detail}:typeof v==='string'?{status:v}:v;
            };
            $script
            Promise.resolve().then(()=>$expression).then(publish,()=>publish('interrupted'));
            return true;
          })()
        """.trimIndent()
        try {
            page.evaluateJavascript(action) { ok -> if (ok == "true") poll() else complete(null) }
        } catch (_: Exception) { complete(null) }
    }
}
