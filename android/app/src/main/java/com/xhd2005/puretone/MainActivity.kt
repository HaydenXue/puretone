package com.xhd2005.puretone

import android.app.AlertDialog
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.provider.OpenableColumns
import android.view.KeyEvent
import android.view.WindowManager
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebView
import android.widget.Toast
import androidx.activity.OnBackPressedCallback
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import androidx.core.view.WindowCompat
import com.getcapacitor.BridgeActivity
import com.getcapacitor.BridgeWebChromeClient
import com.xhd2005.puretone.overlay.DesktopLyricsOverlayManager
import com.xhd2005.puretone.player.EchoPlaybackService
import com.xhd2005.puretone.plugins.DeviceFormFactorDetector
import com.xhd2005.puretone.plugins.DlnaCastPlugin
import com.xhd2005.puretone.plugins.EchoHttpPlugin
import com.xhd2005.puretone.plugins.EchoPlayerPlugin
import com.xhd2005.puretone.plugins.EchoSystemPlugin
import com.xhd2005.puretone.plugins.EchoWebAuthPlugin
import com.xhd2005.puretone.plugins.TabletOrientationPolicy
import java.io.ByteArrayOutputStream
import java.lang.ref.WeakReference

class MainActivity : BridgeActivity() {

    private var pendingSafeFileChooserCallback: ValueCallback<Array<Uri>>? = null
    private lateinit var safeFileChooserLauncher: ActivityResultLauncher<Intent>

    companion object {
        @Volatile
        private var activeActivityRef: WeakReference<MainActivity>? = null

        /**
         * Gently nudges WebView timers & JS task queue back awake when EchoPlaybackService
         * emits a critical track-transition or recovery event while backgrounded.
         */
        fun ensureWebViewAwakeForPlayback() {
            val act = activeActivityRef?.get() ?: return
            if (act.isFinishing || act.isDestroyed) return
            // Only wake WebView when the screen is interactive (never force Chromium awake in screen-off Doze!)
            val pm = act.getSystemService(POWER_SERVICE) as? android.os.PowerManager
            if (pm != null && !pm.isInteractive) return
            act.runOnUiThread {
                try {
                    act.bridge?.webView?.onResume()
                    act.bridge?.webView?.resumeTimers()
                } catch (_: Exception) {
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // Instant Logo-free launch: hold the transparent themed launch surface only until Vue paints
        // its very first frame (strictly capped at 320ms) and remove instantaneously with zero lingering animation.
        val launchStartedAtMs = SystemClock.elapsedRealtime()
        EchoSystemPlugin.isFirstFrameReady = false
        try {
            val splashScreen = installSplashScreen()
            splashScreen.setKeepOnScreenCondition {
                !EchoSystemPlugin.isFirstFrameReady &&
                    (SystemClock.elapsedRealtime() - launchStartedAtMs) < 320L
            }
            splashScreen.setOnExitAnimationListener { splashViewProvider ->
                try {
                    splashViewProvider.remove()
                } catch (_: Exception) {
                }
                applySystemBarsAppearance()
            }
        } catch (_: Exception) {
            // Defensive fallback for exotic Android 6/7/8 OEM TV/Car ROMs
            setTheme(R.style.AppTheme_NoActionBar)
        }

        activeActivityRef = WeakReference(this)
        // Strictly allow WebView remote debugging in Debug builds only (never leak tokens in Release)
        WebView.setWebContentsDebuggingEnabled(BuildConfig.DEBUG)
        registerPlugin(EchoHttpPlugin::class.java)
        registerPlugin(EchoPlayerPlugin::class.java)
        registerPlugin(EchoSystemPlugin::class.java)
        registerPlugin(EchoWebAuthPlugin::class.java)
        registerPlugin(DlnaCastPlugin::class.java)

        safeFileChooserLauncher = registerForActivityResult(
            ActivityResultContracts.StartActivityForResult(),
        ) { result ->
            val cb = pendingSafeFileChooserCallback
            pendingSafeFileChooserCallback = null
            if (cb == null) return@registerForActivityResult
            try {
                if (result.resultCode == RESULT_OK && result.data != null) {
                    val data = result.data!!
                    val uris = ArrayList<Uri>()
                    data.clipData?.let { clip ->
                        for (i in 0 until clip.itemCount) {
                            clip.getItemAt(i)?.uri?.let { uris.add(it) }
                        }
                    }
                    if (uris.isEmpty()) {
                        data.data?.let { uris.add(it) }
                    }
                    cb.onReceiveValue(if (uris.isEmpty()) null else uris.toTypedArray())
                } else {
                    cb.onReceiveValue(null)
                }
            } catch (_: Throwable) {
                runCatching { cb.onReceiveValue(null) }
            }
        }

        super.onCreate(savedInstanceState)

        // Safe crash-proof WebChromeClient wrapper for stripped Car/TV ROMs (e.g. BYD DiLink lacking DocumentsUI — Discussion #79)
        bridge?.let { capBridge ->
            try {
                capBridge.webView?.webChromeClient = object : BridgeWebChromeClient(capBridge) {
                    override fun onShowFileChooser(
                        webView: WebView?,
                        filePathCallback: ValueCallback<Array<Uri>>,
                        fileChooserParams: FileChooserParams,
                    ): Boolean {
                        return launchSafeFileChooser(filePathCallback, fileChooserParams)
                    }
                }
            } catch (_: Throwable) {
                // Keep default BridgeWebChromeClient if unavailable
            }
        }

        // Always bind hardware volume keys to STREAM_MUSIC so connecting Bluetooth mid-playback
        // never gets stuck adjusting ringtone or voice-call volume instead of media volume.
        volumeControlStream = AudioManager.STREAM_MUSIC

        // Edge-to-edge layout on Phone/Tablet/TV; strictly respect opaque Top Status + Bottom HVAC bars on Android Automotive OS
        val detectedFormFactor = DeviceFormFactorDetector.detect(this).formFactor
        WindowCompat.setDecorFitsSystemWindows(window, detectedFormFactor == "car")
        // Match system Day/Night canvas immediately so first paint never flashes navy or mismatched white;
        // Android 6-9 TVs lack system Dark Mode and always use MELUNE's dark 10-foot cinema surface.
        val isNightMode =
            (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES
        val initialBackdrop = Color.parseColor(
            when {
                detectedFormFactor == "tv" -> "#080B14"
                isNightMode -> "#0A0A0D"
                else -> "#FFFFFF"
            },
        )
        window.setBackgroundDrawable(ColorDrawable(initialBackdrop))
        bridge?.webView?.setBackgroundColor(initialBackdrop)
        applySystemBarsAppearance()
        bridge?.webView?.let { wv ->
            try {
                wv.settings.domStorageEnabled = true
                wv.settings.databaseEnabled = true
                wv.settings.mediaPlaybackRequiresUserGesture = false
            } catch (_: Exception) {
            }
            // Strictly prevent ColorOS / OriginOS / HyperOS OEM Force Dark from inverting MELUNE's own OLED Dark & Light palettes
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                wv.isForceDarkAllowed = false
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                try {
                    wv.settings.isAlgorithmicDarkeningAllowed = false
                } catch (_: Exception) {
                }
            }
            if (detectedFormFactor == "tv") {
                try {
                    wv.isFocusable = true
                    wv.isFocusableInTouchMode = true
                    wv.requestFocus()
                } catch (_: Exception) {
                }
            }
            checkLegacyWebViewVersionAndWarnIfNeeded(wv)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val lp = window.attributes
            lp.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            window.attributes = lp
        }
        requestHighRefreshRate()
        applyAdaptiveOrientationPolicy(resources.configuration.smallestScreenWidthDp)
        applySystemBarsAppearance()

        handleLaunchIntent(intent, isColdStart = true)

        onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() {
                if (!EchoSystemPlugin.dispatchHardwareBack()) {
                    moveTaskToBack(true)
                }
            }
        })
    }

    override fun onResume() {
        super.onResume()
        volumeControlStream = AudioManager.STREAM_MUSIC
        activeActivityRef = WeakReference(this)
        EchoPlaybackService.setAppInForeground(true)
        requestHighRefreshRate()
        applyAdaptiveOrientationPolicy(resources.configuration.smallestScreenWidthDp)
        applySystemBarsAppearance()
        EchoSystemPlugin.dispatchSystemAppearanceChange(isSystemNightModeNow(resources.configuration))
        if (DeviceFormFactorDetector.detect(this).formFactor == "tv") {
            try {
                bridge?.webView?.let { wv ->
                    wv.isFocusable = true
                    wv.isFocusableInTouchMode = true
                    if (!wv.hasFocus()) wv.requestFocus()
                }
            } catch (_: Exception) {
            }
        }
        DesktopLyricsOverlayManager.onAppResume(applicationContext)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        applyAdaptiveOrientationPolicy(newConfig.smallestScreenWidthDp)
        applySystemBarsAppearance()
        EchoSystemPlugin.dispatchSystemAppearanceChange(isSystemNightModeNow(newConfig))
    }

    private fun isSystemNightModeNow(config: Configuration): Boolean {
        val masked = config.uiMode and Configuration.UI_MODE_NIGHT_MASK
        if (masked == Configuration.UI_MODE_NIGHT_YES) return true
        if (masked == Configuration.UI_MODE_NIGHT_NO) return false
        val uiModeMgr = getSystemService(UI_MODE_SERVICE) as? android.app.UiModeManager
        return uiModeMgr?.nightMode == android.app.UiModeManager.MODE_NIGHT_YES
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            applySystemBarsAppearance()
        }
    }

    private fun applySystemBarsAppearance() {
        val detectedFormFactor = DeviceFormFactorDetector.detect(this).formFactor
        val isNightMode =
            (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES
        val defaultDarkIcons = !isNightMode && detectedFormFactor != "tv"
        EchoSystemPlugin.applyEffectiveStatusBarStyle(
            activity = this,
            fallbackDarkIcons = defaultDarkIcons,
            webView = bridge?.webView,
            syncSurface = false,
        )
    }

    private fun applyAdaptiveOrientationPolicy(smallestScreenWidthDp: Int) {
        if (EchoSystemPlugin.isLandscapeStageActive) return
        val detected = DeviceFormFactorDetector.detect(this)
        val desired = TabletOrientationPolicy.defaultOrientationFor(smallestScreenWidthDp, detected.formFactor)
        if (requestedOrientation != desired) {
            try {
                requestedOrientation = desired
            } catch (_: Exception) {
                // Guard against Android 8.0 (API 26) OEM translucent-window orientation exception
            }
        }
    }

    private fun parseChromiumMajorVersion(raw: String?): Int {
        if (raw.isNullOrBlank()) return 0
        val chromeMatch = Regex("""Chrome/(\d+)""", RegexOption.IGNORE_CASE).find(raw)
        if (chromeMatch != null) {
            return chromeMatch.groupValues[1].toIntOrNull() ?: 0
        }
        val dotMatch = Regex("""^(\d+)\.""").find(raw.trim())
        return dotMatch?.groupValues?.get(1)?.toIntOrNull() ?: 0
    }

    private fun checkLegacyWebViewVersionAndWarnIfNeeded(wv: WebView) {
        try {
            val pkgVersion = try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    WebView.getCurrentWebViewPackage()?.versionName
                } else {
                    listOf("com.google.android.webview", "com.android.webview", "com.android.chrome")
                        .firstNotNullOfOrNull { pkg ->
                            try {
                                @Suppress("DEPRECATION")
                                packageManager.getPackageInfo(pkg, 0)?.versionName
                            } catch (_: Exception) {
                                null
                            }
                        }
                }
            } catch (_: Exception) {
                null
            }
            val uaVersion = try {
                wv.settings.userAgentString
            } catch (_: Exception) {
                null
            }
            val major = parseChromiumMajorVersion(pkgVersion).takeIf { it > 0 }
                ?: parseChromiumMajorVersion(uaVersion)
            if (major in 1..54) {
                wv.postDelayed({
                    if (isFinishing || isDestroyed) return@postDelayed
                    try {
                        AlertDialog.Builder(this)
                            .setTitle("当前系统 WebView 内核过旧（Chromium $major）")
                            .setMessage(
                                "检测到该车机 / 电视自带的系统 WebView 版本过低（需 Chromium 55+ 且系统 Android 6.0+），可能导致界面白屏或排版异常。\n\n建议在应用商店或浏览器安装新版「Android System WebView」后重启弥音即可恢复正常。",
                            )
                            .setPositiveButton("继续尝试", null)
                            .setNeutralButton("获取新版 WebView") { _, _ ->
                                try {
                                    startActivity(
                                        Intent(
                                            Intent.ACTION_VIEW,
                                            Uri.parse("https://www.apkmirror.com/apk/google-inc/android-system-webview/"),
                                        ),
                                    )
                                } catch (_: Exception) {
                                }
                            }
                            .show()
                    } catch (_: Exception) {
                    }
                }, 650L)
            }
        } catch (_: Exception) {
        }
    }

    private fun launchSafeFileChooser(
        filePathCallback: ValueCallback<Array<Uri>>,
        fileChooserParams: WebChromeClient.FileChooserParams?,
    ): Boolean {
        try {
            pendingSafeFileChooserCallback?.onReceiveValue(null)
        } catch (_: Throwable) {
        }
        pendingSafeFileChooserCallback = filePathCallback
        val allowMultiple = fileChooserParams?.mode == WebChromeClient.FileChooserParams.MODE_OPEN_MULTIPLE
        val candidates = ArrayList<Intent>()

        try {
            val baseIntent = fileChooserParams?.createIntent()
            if (baseIntent != null) {
                baseIntent.type = "*/*"
                if (allowMultiple) baseIntent.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                candidates.add(baseIntent)
            }
        } catch (_: Throwable) {
        }
        candidates.add(
            Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
                if (allowMultiple) putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            },
        )
        candidates.add(
            Intent(Intent.ACTION_GET_CONTENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
                if (allowMultiple) putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            },
        )

        for (intent in candidates) {
            try {
                if (intent.resolveActivity(packageManager) != null) {
                    safeFileChooserLauncher.launch(intent)
                    return true
                }
            } catch (_: ActivityNotFoundException) {
            } catch (_: Throwable) {
            }
        }

        // Stripped car head-unit ROM has no system file chooser: fail gracefully without crashing!
        pendingSafeFileChooserCallback = null
        runCatching { filePathCallback.onReceiveValue(null) }
        runOnUiThread {
            runCatching {
                Toast.makeText(
                    this,
                    "当前系统未内置文件选择器，请使用「手机扫码传源/传文件」导入",
                    Toast.LENGTH_LONG,
                ).show()
            }
        }
        return true
    }

    private fun mapTvRemoteKeyCode(keyCode: Int): String? {
        return when (keyCode) {
            KeyEvent.KEYCODE_DPAD_UP -> "ArrowUp"
            KeyEvent.KEYCODE_DPAD_DOWN -> "ArrowDown"
            KeyEvent.KEYCODE_DPAD_LEFT -> "ArrowLeft"
            KeyEvent.KEYCODE_DPAD_RIGHT -> "ArrowRight"
            KeyEvent.KEYCODE_DPAD_CENTER,
            KeyEvent.KEYCODE_ENTER,
            KeyEvent.KEYCODE_NUMPAD_ENTER,
            KeyEvent.KEYCODE_BUTTON_A,
            KeyEvent.KEYCODE_BUTTON_SELECT,
            -> "Enter"
            KeyEvent.KEYCODE_MENU -> "ContextMenu"
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
            KeyEvent.KEYCODE_MEDIA_PLAY,
            KeyEvent.KEYCODE_MEDIA_PAUSE,
            -> "MediaPlayPause"
            KeyEvent.KEYCODE_MEDIA_NEXT -> "MediaTrackNext"
            KeyEvent.KEYCODE_MEDIA_PREVIOUS -> "MediaTrackPrevious"
            else -> null
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val mappedKey = mapTvRemoteKeyCode(event.keyCode)
        if (mappedKey != null && EchoSystemPlugin.hasTvKeyListeners()) {
            if (event.action == KeyEvent.ACTION_DOWN) {
                try {
                    val wv = bridge?.webView
                    if (wv != null && !wv.hasFocus()) {
                        wv.requestFocus()
                    }
                } catch (_: Exception) {
                }
                if (EchoSystemPlugin.dispatchTvKeyEvent(mappedKey)) {
                    return true
                }
            } else if (event.action == KeyEvent.ACTION_UP) {
                // Consume matching ACTION_UP so Android TV WebView never sees an unpaired key-up
                // that steals focus or double-triggers buttons!
                return true
            }
        }
        // Global Android Car / Head-Unit / Headset hardware media key interception (Issue #44 & Discussion #79)
        when (event.keyCode) {
            KeyEvent.KEYCODE_MEDIA_NEXT,
            KeyEvent.KEYCODE_MEDIA_SKIP_FORWARD,
            KeyEvent.KEYCODE_MEDIA_PREVIOUS,
            KeyEvent.KEYCODE_MEDIA_SKIP_BACKWARD,
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
            KeyEvent.KEYCODE_MEDIA_PLAY,
            KeyEvent.KEYCODE_MEDIA_PAUSE,
            KeyEvent.KEYCODE_HEADSETHOOK,
            -> {
                val svc = EchoPlaybackService.activeService
                if (svc != null) {
                    if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
                        svc.handleHardwareMediaKey(event.keyCode)
                    }
                    return true
                }
                // Even before EchoPlaybackService starts, forward steering-wheel media keys to JS
                if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
                    val jsCmd = when (event.keyCode) {
                        KeyEvent.KEYCODE_MEDIA_NEXT, KeyEvent.KEYCODE_MEDIA_SKIP_FORWARD -> "MediaTrackNext"
                        KeyEvent.KEYCODE_MEDIA_PREVIOUS, KeyEvent.KEYCODE_MEDIA_SKIP_BACKWARD -> "MediaTrackPrevious"
                        else -> "MediaPlayPause"
                    }
                    if (EchoSystemPlugin.dispatchTvKeyEvent(jsCmd)) {
                        return true
                    }
                }
            }
        }
        return super.dispatchKeyEvent(event)
    }

    /**
     * Unlocks 90Hz / 120Hz / 144Hz LTPO high-refresh rendering for WebView animations and lyrics
     * on Android devices (OriginOS / ColorOS / HyperOS / OneUI) that otherwise throttle to 60Hz.
     */
    private fun requestHighRefreshRate() {
        try {
            val activeDisplay = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                display
            } else {
                @Suppress("DEPRECATION")
                windowManager.defaultDisplay
            } ?: return
            val currentMode = activeDisplay.mode ?: return
            val bestMode = activeDisplay.supportedModes
                ?.filter {
                    it.physicalWidth == currentMode.physicalWidth &&
                        it.physicalHeight == currentMode.physicalHeight
                }
                ?.maxByOrNull { it.refreshRate }
                ?: return
            val params = window.attributes
            if (params.preferredDisplayModeId != bestMode.modeId) {
                params.preferredDisplayModeId = bestMode.modeId
                window.attributes = params
            }
        } catch (_: Exception) {
            // Non-fatal on exotic displays
        }
    }

    override fun onPause() {
        super.onPause()
        EchoPlaybackService.setAppInForeground(false)
        DesktopLyricsOverlayManager.setAppInForeground(applicationContext, false)
    }

    override fun onStop() {
        super.onStop()
        EchoPlaybackService.setAppInForeground(false)
        DesktopLyricsOverlayManager.setAppInForeground(applicationContext, false)
    }

    override fun onDestroy() {
        if (activeActivityRef?.get() === this) {
            activeActivityRef = null
        }
        super.onDestroy()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleLaunchIntent(intent, isColdStart = false)
    }

    private fun handleLaunchIntent(intent: Intent?, isColdStart: Boolean) {
        if (intent == null) return
        if (intent.getBooleanExtra("openNowPlaying", false)) {
            if (isColdStart) EchoSystemPlugin.pendingOpenNowPlaying = true
            else EchoSystemPlugin.dispatchOpenNowPlayingIntent()
        }
        val pluginId = intent.getStringExtra("openPluginId")?.trim().orEmpty()
        if (pluginId.isNotEmpty()) {
            if (isColdStart) EchoSystemPlugin.pendingOpenPluginId = pluginId
            else EchoSystemPlugin.dispatchOpenPluginIntent(pluginId)
        }
        val uriStr = intent.dataString?.trim().orEmpty()
        if (EchoSystemPlugin.isAllowedMeluneDeepLink(uriStr)) {
            if (isColdStart) EchoSystemPlugin.pendingDeepLink = uriStr
            else EchoSystemPlugin.dispatchDeepLink(uriStr)
            return
        }
        val dataUri = intent.data
        if (intent.action == Intent.ACTION_VIEW && dataUri != null && (dataUri.scheme == "content" || dataUri.scheme == "file")) {
            handleIncomingPluginFileUri(dataUri)
        }
    }

    private fun handleIncomingPluginFileUri(uri: Uri) {
        val resolver = applicationContext.contentResolver
        Thread {
            try {
                var displayName = ""
                if (uri.scheme == "content") {
                    resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                        if (cursor.moveToFirst()) {
                            val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                            if (idx >= 0) displayName = cursor.getString(idx)?.trim().orEmpty()
                        }
                    }
                }
                if (displayName.isBlank()) {
                    displayName = uri.lastPathSegment?.substringAfterLast('/')?.trim().orEmpty()
                }
                if (displayName.isBlank()) {
                    displayName = "plugin.melune"
                }

                val maxBytes = 2 * 1024 * 1024
                val rawBytes = resolver.openInputStream(uri)?.use { input ->
                    val buf = ByteArray(16384)
                    val out = ByteArrayOutputStream()
                    var total = 0
                    while (true) {
                        val n = input.read(buf)
                        if (n <= 0) break
                        total += n
                        if (total > maxBytes) return@Thread
                        out.write(buf, 0, n)
                    }
                    out.toByteArray()
                } ?: return@Thread

                val text = String(rawBytes, Charsets.UTF_8).trim()
                if (text.isEmpty() || !text.startsWith("{")) return@Thread
                val lowerName = displayName.lowercase()
                val looksLikeMeluneBundle =
                    lowerName.endsWith(".melune") ||
                        text.contains("\"melune-ext-bundle/") ||
                        text.contains("\"melune-ext-pack/") ||
                        (lowerName.endsWith(".json") && text.contains("\"melune-ext/v1\""))
                if (!looksLikeMeluneBundle) return@Thread

                EchoSystemPlugin.dispatchIncomingPluginBundle(displayName, text)
            } catch (_: Exception) {
                // Ignore unreadable or non-plugin external files gracefully
            }
        }.start()
    }
}
