package com.xhd2005.puretone.v3.auth

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.Message
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import android.widget.Toast
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import org.json.JSONArray
import org.json.JSONObject
import java.util.LinkedHashMap
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Standalone native WebView login Activity for MELUNE v3 (`ctx.auth.openWebLogin`).
 *
 * Security & Compliance:
 * - Strictly permits HTTPS URLs on whitelisted official & supported music platform domains ONLY
 *   (KuGou, NetEase 163, QQ/WeChat, Bilibili, Qishui/Douyin, Kuwo, Migu, YouTube/Google, Spotify).
 * - Displays the genuine login page in a visible full-screen WebView so the user completes login
 *   directly; harvests HttpOnly and standard session cookies via Android's CookieManager.
 */
class EchoWebAuthActivity : Activity() {

    private val mainHandler = Handler(Looper.getMainLooper())
    private val finished = AtomicBoolean(false)
    private val settleScheduled = AtomicBoolean(false)

    private var webView: WebView? = null
    private var pollRunnable: Runnable? = null
    private var timeoutRunnable: Runnable? = null

    private lateinit var targetUrl: String
    private var cookieUrls: List<String> = emptyList()
    private var requiredGroups: List<List<String>> = emptyList()
    private var successUrlPatterns: List<String> = emptyList()
    private lateinit var cookieManager: CookieManager

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        targetUrl = intent.getStringExtra(EXTRA_URL)?.trim().orEmpty()
        if (!isAllowedAuthUrl(targetUrl)) {
            finishWithError("目标登录地址不在白名单域名内，已拦截")
            return
        }

        val title = intent.getStringExtra(EXTRA_TITLE)?.trim().orEmpty().ifEmpty { "网页授权登录" }
        val userAgent = intent.getStringExtra(EXTRA_USER_AGENT)?.trim().orEmpty()
        val clearExisting = intent.getBooleanExtra(EXTRA_CLEAR_EXISTING, true)
        val timeoutMs = intent.getLongExtra(EXTRA_TIMEOUT_MS, DEFAULT_TIMEOUT_MS).coerceIn(30_000L, 600_000L)

        val urls = LinkedHashSet<String>()
        urls.add(targetUrl)
        intent.getStringArrayListExtra(EXTRA_COOKIE_URLS)?.forEach { raw ->
            val u = normalizeCookieUrl(raw)
            if (u != null && isAllowedAuthUrl(u)) urls.add(u)
        }
        intent.getStringArrayListExtra(EXTRA_COOKIE_DOMAINS)?.forEach { domain ->
            val u = normalizeCookieUrl(domain)
            if (u != null && isAllowedAuthUrl(u)) urls.add(u)
        }
        cookieUrls = urls.toList()

        requiredGroups = parseRequiredGroups(intent.getStringExtra(EXTRA_REQUIRED_COOKIE_GROUPS_JSON))
        successUrlPatterns = intent.getStringArrayListExtra(EXTRA_SUCCESS_URL_PATTERNS)
            ?.map { it.trim() }
            ?.filter { it.isNotEmpty() }
            ?: emptyList()

        cookieManager = CookieManager.getInstance()
        cookieManager.setAcceptCookie(true)
        if (clearExisting) {
            clearCookiesForUrls(cookieManager, cookieUrls)
        }

        val isDark =
            (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES
        val bgSurface = if (isDark) Color.parseColor("#111216") else Color.parseColor("#FFFFFF")
        val barSurface = if (isDark) Color.parseColor("#181A20") else Color.parseColor("#F7F8FA")
        val textPrimary = if (isDark) Color.parseColor("#F5F6FA") else Color.parseColor("#121318")
        val textSecondary = if (isDark) Color.parseColor("#9BA1B0") else Color.parseColor("#636875")
        val hairlineColor = if (isDark) Color.parseColor("#2A2D36") else Color.parseColor("#E5E7EB")
        val accentColor = Color.parseColor("#FA2D48")
        val density = resources.displayMetrics.density
        fun dp(v: Int): Int = (v * density + 0.5f).toInt()

        window?.apply {
            setBackgroundDrawable(ColorDrawable(bgSurface))
            addFlags(WindowManager.LayoutParams.FLAG_DRAWS_SYSTEM_BAR_BACKGROUNDS)
            @Suppress("DEPRECATION")
            statusBarColor = barSurface
            @Suppress("DEPRECATION")
            navigationBarColor = bgSurface
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && !isDark) {
                @Suppress("DEPRECATION")
                decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR
            }
        }

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(bgSurface)
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
        }

        val fallbackStatusBarPx = run {
            val resId = resources.getIdentifier("status_bar_height", "dimen", "android")
            if (resId > 0) resources.getDimensionPixelSize(resId) else dp(28)
        }

        val toolbar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(barSurface)
            setPadding(dp(12), fallbackStatusBarPx + dp(10), dp(12), dp(10))
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            )
        }

        ViewCompat.setOnApplyWindowInsetsListener(root) { _, insets ->
            val sysBars = insets.getInsets(WindowInsetsCompat.Type.statusBars() or WindowInsetsCompat.Type.displayCutout())
            val navBars = insets.getInsets(WindowInsetsCompat.Type.navigationBars())
            val safeTop = if (sysBars.top > 0) sysBars.top else fallbackStatusBarPx
            toolbar.setPadding(dp(12), safeTop + dp(10), dp(12), dp(10))
            root.setPadding(0, 0, 0, navBars.bottom)
            insets
        }

        val closeBtn = TextView(this).apply {
            text = "关闭"
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
            setTextColor(textSecondary)
            setPadding(dp(10), dp(6), dp(10), dp(6))
            gravity = Gravity.CENTER
            background = GradientDrawable().apply {
                cornerRadius = dp(16).toFloat()
                setColor(if (isDark) Color.parseColor("#252832") else Color.parseColor("#EAECEF"))
            }
        }

        val titleCol = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setPadding(dp(8), 0, dp(8), 0)
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }
        val titleView = TextView(this).apply {
            text = title
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            setTypeface(null, Typeface.BOLD)
            setTextColor(textPrimary)
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            gravity = Gravity.CENTER
        }
        val hostSubView = TextView(this).apply {
            text = "安全直连 · ${Uri.parse(targetUrl).host ?: ""}"
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
            setTextColor(textSecondary)
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            gravity = Gravity.CENTER
        }
        titleCol.addView(titleView)
        titleCol.addView(hostSubView)

        val checkBtn = TextView(this).apply {
            text = if (requiredGroups.isEmpty() && successUrlPatterns.isEmpty()) "完成登录" else "检测登录"
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            setTypeface(null, Typeface.BOLD)
            setTextColor(Color.WHITE)
            setPadding(dp(12), dp(6), dp(12), dp(6))
            gravity = Gravity.CENTER
            background = GradientDrawable().apply {
                cornerRadius = dp(16).toFloat()
                setColor(accentColor)
            }
        }

        toolbar.addView(closeBtn)
        toolbar.addView(titleCol)
        toolbar.addView(checkBtn)

        val progressBar = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
            max = 100
            progress = 12
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(2))
        }

        val divider = View(this).apply {
            setBackgroundColor(hairlineColor)
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 1)
        }

        val wv = WebView(this).apply {
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f)
            setBackgroundColor(bgSurface)
        }
        webView = wv
        cookieManager.setAcceptThirdPartyCookies(wv, true)

        wv.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            databaseEnabled = true
            useWideViewPort = true
            loadWithOverviewMode = true
            setSupportZoom(true)
            builtInZoomControls = true
            displayZoomControls = false
            setSupportMultipleWindows(true)
            javaScriptCanOpenWindowsAutomatically = true
            mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
            if (userAgent.isNotEmpty()) {
                userAgentString = userAgent
            } else {
                userAgentString = userAgentString.replace("; wv)", ")")
            }
        }

        wv.webChromeClient = object : WebChromeClient() {
            override fun onProgressChanged(view: WebView?, newProgress: Int) {
                progressBar.progress = newProgress
                progressBar.visibility = if (newProgress in 1..99) View.VISIBLE else View.INVISIBLE
            }

            override fun onCreateWindow(
                view: WebView?,
                isDialog: Boolean,
                isUserGesture: Boolean,
                resultMsg: Message?,
            ): Boolean {
                val temp = WebView(this@EchoWebAuthActivity)
                temp.webViewClient = object : WebViewClient() {
                    override fun shouldOverrideUrlLoading(v: WebView?, request: WebResourceRequest?): Boolean {
                        val nextUrl = request?.url?.toString().orEmpty()
                        if (nextUrl.startsWith("https://", ignoreCase = true) || nextUrl.startsWith("http://", ignoreCase = true)) {
                            wv.loadUrl(nextUrl)
                        }
                        runCatching { temp.destroy() }
                        return true
                    }
                }
                val transport = resultMsg?.obj as? WebView.WebViewTransport
                transport?.webView = temp
                resultMsg?.sendToTarget()
                return true
            }
        }

        wv.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean {
                val u = request?.url?.toString().orEmpty()
                if (u.startsWith("https://", ignoreCase = true) || u.startsWith("http://", ignoreCase = true)) {
                    val host = request?.url?.host.orEmpty()
                    if (host.isNotEmpty()) {
                        hostSubView.text = "安全直连 · $host"
                    }
                    return false
                }
                // Block custom app-jump schemes (snssdk://, orpheus://, qqmusic://, bilibili://)
                return true
            }

            override fun onPageFinished(view: WebView?, url: String?) {
                super.onPageFinished(view, url)
                val host = runCatching { Uri.parse(url.orEmpty()).host.orEmpty() }.getOrDefault("")
                if (host.isNotEmpty()) {
                    hostSubView.text = "安全直连 · $host"
                }
                checkLoginAndMaybeFinish(manualTrigger = false)
            }
        }

        closeBtn.setOnClickListener {
            finishCancelled()
        }

        checkBtn.setOnClickListener {
            checkLoginAndMaybeFinish(manualTrigger = true)
        }

        root.addView(toolbar)
        root.addView(progressBar)
        root.addView(divider)
        root.addView(wv)
        setContentView(root)

        val poller = object : Runnable {
            override fun run() {
                if (finished.get()) return
                checkLoginAndMaybeFinish(manualTrigger = false)
                if (!finished.get()) {
                    mainHandler.postDelayed(this, POLL_INTERVAL_MS)
                }
            }
        }
        pollRunnable = poller
        mainHandler.postDelayed(poller, POLL_INTERVAL_MS)

        val timeout = Runnable {
            finishWithError("网页授权登录超时，请重新打开尝试")
        }
        timeoutRunnable = timeout
        mainHandler.postDelayed(timeout, timeoutMs)

        wv.loadUrl(targetUrl)
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        if (keyCode == KeyEvent.KEYCODE_BACK) {
            val wv = webView
            if (wv != null && wv.canGoBack()) {
                wv.goBack()
                return true
            }
            finishCancelled()
            return true
        }
        return super.onKeyDown(keyCode, event)
    }

    override fun onDestroy() {
        pollRunnable?.let { mainHandler.removeCallbacks(it) }
        timeoutRunnable?.let { mainHandler.removeCallbacks(it) }
        pollRunnable = null
        timeoutRunnable = null
        val wv = webView
        webView = null
        runCatching {
            wv?.stopLoading()
            wv?.loadUrl("about:blank")
            (wv?.parent as? ViewGroup)?.removeView(wv)
            wv?.destroy()
        }
        super.onDestroy()
    }

    private fun harvestCookies(currentUrl: String?): LinkedHashMap<String, String> {
        runCatching { cookieManager.flush() }
        val merged = LinkedHashMap<String, String>()
        val probeUrls = LinkedHashSet<String>(cookieUrls)
        if (!currentUrl.isNullOrBlank() && isAllowedAuthUrl(currentUrl)) {
            probeUrls.add(currentUrl)
        }
        for (u in probeUrls) {
            val raw = runCatching { cookieManager.getCookie(u) }.getOrNull() ?: continue
            for (seg in raw.split(";")) {
                val trimmed = seg.trim()
                val eq = trimmed.indexOf('=')
                if (eq <= 0) continue
                val name = trimmed.substring(0, eq).trim()
                val value = trimmed.substring(eq + 1).trim()
                if (name.isEmpty()) continue
                if (value.lowercase() in INVALID_COOKIE_VALUES) continue
                merged[name] = value
            }
        }
        return merged
    }

    private fun matchesRequiredCookies(cookies: Map<String, String>): Boolean {
        if (requiredGroups.isEmpty()) return false
        return requiredGroups.any { group ->
            group.all { requiredName ->
                val hit = cookies[requiredName]
                    ?: cookies.entries.firstOrNull { it.key.equals(requiredName, ignoreCase = true) }?.value
                !hit.isNullOrBlank() && hit.lowercase() !in INVALID_COOKIE_VALUES
            }
        }
    }

    private fun matchesSuccessUrl(currentUrl: String): Boolean {
        if (successUrlPatterns.isEmpty() || currentUrl.isBlank()) return false
        return successUrlPatterns.any { pat ->
            if (currentUrl.contains(pat, ignoreCase = true)) {
                true
            } else {
                runCatching { Regex(pat, RegexOption.IGNORE_CASE).containsMatchIn(currentUrl) }.getOrDefault(false)
            }
        }
    }

    private fun checkLoginAndMaybeFinish(manualTrigger: Boolean) {
        if (finished.get()) return
        val curUrl = webView?.url ?: targetUrl
        val snap = harvestCookies(curUrl)

        val autoSatisfied = when {
            requiredGroups.isNotEmpty() -> matchesRequiredCookies(snap)
            successUrlPatterns.isNotEmpty() -> matchesSuccessUrl(curUrl) && snap.isNotEmpty()
            else -> false
        }

        if (autoSatisfied) {
            if (manualTrigger) {
                completeWithCookies(snap, curUrl)
            } else if (settleScheduled.compareAndSet(false, true)) {
                mainHandler.postDelayed(
                    {
                        if (finished.get()) return@postDelayed
                        val latestUrl = webView?.url ?: curUrl
                        val latestSnap = harvestCookies(latestUrl)
                        completeWithCookies(if (latestSnap.isNotEmpty()) latestSnap else snap, latestUrl)
                    },
                    SETTLE_DELAY_MS,
                )
            }
        } else if (manualTrigger) {
            if (requiredGroups.isEmpty() && snap.isNotEmpty()) {
                completeWithCookies(snap, curUrl)
            } else {
                Toast.makeText(this, "暂未检测到有效登录态，请先在页面内完成登录", Toast.LENGTH_SHORT).show()
            }
        }
    }

    private fun completeWithCookies(finalCookies: Map<String, String>, finalUrl: String) {
        if (!finished.compareAndSet(false, true)) return
        val cookieHeader = finalCookies.entries.joinToString("; ") { "${it.key}=${it.value}" }
        val cookiesObj = JSONObject()
        for ((k, v) in finalCookies) {
            cookiesObj.put(k, v)
        }
        val data = Intent().apply {
            putExtra(EXTRA_RESULT_OK, true)
            putExtra(EXTRA_RESULT_CANCELLED, false)
            putExtra(EXTRA_RESULT_URL, finalUrl)
            putExtra(EXTRA_RESULT_COOKIE, cookieHeader)
            putExtra(EXTRA_RESULT_COOKIES_JSON, cookiesObj.toString())
            putExtra(EXTRA_RESULT_ERROR, "")
        }
        setResult(Activity.RESULT_OK, data)
        finish()
    }

    private fun finishCancelled() {
        if (!finished.compareAndSet(false, true)) return
        val data = Intent().apply {
            putExtra(EXTRA_RESULT_OK, false)
            putExtra(EXTRA_RESULT_CANCELLED, true)
            putExtra(EXTRA_RESULT_URL, webView?.url ?: targetUrl)
            putExtra(EXTRA_RESULT_COOKIE, "")
            putExtra(EXTRA_RESULT_COOKIES_JSON, "{}")
            putExtra(EXTRA_RESULT_ERROR, "")
        }
        setResult(Activity.RESULT_CANCELED, data)
        finish()
    }

    private fun finishWithError(message: String) {
        if (!finished.compareAndSet(false, true)) return
        val data = Intent().apply {
            putExtra(EXTRA_RESULT_OK, false)
            putExtra(EXTRA_RESULT_CANCELLED, false)
            putExtra(EXTRA_RESULT_URL, webView?.url ?: "")
            putExtra(EXTRA_RESULT_COOKIE, "")
            putExtra(EXTRA_RESULT_COOKIES_JSON, "{}")
            putExtra(EXTRA_RESULT_ERROR, message)
        }
        setResult(Activity.RESULT_OK, data)
        finish()
    }

    private fun parseRequiredGroups(rawJson: String?): List<List<String>> {
        if (rawJson.isNullOrBlank()) return emptyList()
        return runCatching {
            val arr = JSONArray(rawJson)
            val groups = mutableListOf<List<String>>()
            for (i in 0 until arr.length()) {
                val item = arr.opt(i)
                if (item is JSONArray) {
                    val g = mutableListOf<String>()
                    for (j in 0 until item.length()) {
                        val name = item.optString(j, "").trim()
                        if (name.isNotEmpty()) g.add(name)
                    }
                    if (g.isNotEmpty()) groups.add(g)
                } else if (item is String && item.trim().isNotEmpty()) {
                    groups.add(listOf(item.trim()))
                }
            }
            groups
        }.getOrDefault(emptyList())
    }

    private fun clearCookiesForUrls(cm: CookieManager, urls: List<String>) {
        runCatching {
            for (u in urls) {
                val existing = cm.getCookie(u) ?: continue
                val host = Uri.parse(u).host ?: continue
                for (seg in existing.split(";")) {
                    val eq = seg.indexOf('=')
                    if (eq <= 0) continue
                    val name = seg.substring(0, eq).trim()
                    if (name.isEmpty()) continue
                    cm.setCookie(u, "$name=; Max-Age=0; Path=/")
                    val parts = host.split(".")
                    if (parts.size >= 2) {
                        val rootDomain = ".${parts.takeLast(2).joinToString(".")}"
                        cm.setCookie(u, "$name=; Domain=$rootDomain; Max-Age=0; Path=/")
                    }
                }
            }
            cm.flush()
        }
    }

    companion object {
        const val EXTRA_URL = "melune.auth.url"
        const val EXTRA_TITLE = "melune.auth.title"
        const val EXTRA_USER_AGENT = "melune.auth.userAgent"
        const val EXTRA_COOKIE_URLS = "melune.auth.cookieUrls"
        const val EXTRA_COOKIE_DOMAINS = "melune.auth.cookieDomains"
        const val EXTRA_REQUIRED_COOKIE_GROUPS_JSON = "melune.auth.requiredCookieGroupsJson"
        const val EXTRA_SUCCESS_URL_PATTERNS = "melune.auth.successUrlPatterns"
        const val EXTRA_CLEAR_EXISTING = "melune.auth.clearExisting"
        const val EXTRA_TIMEOUT_MS = "melune.auth.timeoutMs"

        const val EXTRA_RESULT_OK = "melune.auth.result.ok"
        const val EXTRA_RESULT_CANCELLED = "melune.auth.result.cancelled"
        const val EXTRA_RESULT_URL = "melune.auth.result.url"
        const val EXTRA_RESULT_COOKIE = "melune.auth.result.cookie"
        const val EXTRA_RESULT_COOKIES_JSON = "melune.auth.result.cookiesJson"
        const val EXTRA_RESULT_ERROR = "melune.auth.result.error"

        private const val DEFAULT_TIMEOUT_MS = 300_000L
        private const val POLL_INTERVAL_MS = 750L
        private const val SETTLE_DELAY_MS = 650L

        private val ALLOWED_HOST_SUFFIXES = listOf(
            "kugou.com",
            "kgimg.com",
            "qishui.com",
            "douyin.com",
            "iesdouyin.com",
            "bytedance.com",
            "snssdk.com",
            "byteimg.com",
            "163.com",
            "qq.com",
            "gtimg.cn",
            "bilibili.com",
            "bilivideo.com",
            "hdslb.com",
            "kuwo.cn",
            "migu.cn",
            "cmvideo.cn",
            "youtube.com",
            "google.com",
            "gstatic.com",
            "googleusercontent.com",
            "spotify.com",
        )

        private val INVALID_COOKIE_VALUES = setOf("", "null", "undefined", "deleted", "none")

        fun normalizeCookieUrl(raw: String?): String? {
            val trimmed = raw?.trim().orEmpty()
            if (trimmed.isEmpty()) return null
            if (trimmed.startsWith("https://", ignoreCase = true)) return trimmed
            if (trimmed.startsWith("http://", ignoreCase = true)) return "https://${trimmed.substring(7)}"
            val cleanHost = trimmed.trimStart('.').substringBefore('/')
            if (cleanHost.isEmpty()) return null
            return "https://$cleanHost/"
        }

        fun isAllowedAuthUrl(rawUrl: String?): Boolean {
            val trimmed = rawUrl?.trim().orEmpty()
            if (trimmed.isEmpty()) return false
            val uri = runCatching { Uri.parse(trimmed) }.getOrNull() ?: return false
            if (!"https".equals(uri.scheme, ignoreCase = true)) return false
            val host = (uri.host ?: "").lowercase()
            if (host.isEmpty()) return false
            return ALLOWED_HOST_SUFFIXES.any { suffix ->
                host == suffix || host.endsWith(".$suffix")
            }
        }
    }
}
