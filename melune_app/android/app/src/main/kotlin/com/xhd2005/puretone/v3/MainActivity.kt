package com.xhd2005.puretone.v3

import android.content.Intent
import android.content.pm.ActivityInfo
import android.os.Build
import android.os.Bundle
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.xhd2005.puretone.v3.overlay.DesktopLyricsOverlayManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {

    private var playerBridge: MelunePlayerBridge? = null
    private var systemBridge: MeluneSystemBridge? = null
    private var pluginJsEngine: MelunePluginJsEngine? = null

    private val isImmersiveFixedEdition: Boolean
        get() = BuildConfig.MELUNE_EDITION == "tv" || BuildConfig.MELUNE_EDITION == "car"

    private fun applyEditionWindowChrome() {
        WindowCompat.setDecorFitsSystemWindows(window, false)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
        if (isImmersiveFixedEdition) {
            requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            val controller = WindowInsetsControllerCompat(window, window.decorView)
            controller.systemBarsBehavior =
                WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            controller.hide(WindowInsetsCompat.Type.systemBars())
        }
    }

    private fun findFlutterView(root: View?): View? {
        if (root == null) return null
        if (root is FlutterView || root.javaClass.name == "io.flutter.embedding.android.FlutterView") {
            return root
        }
        if (root is ViewGroup) {
            for (i in 0 until root.childCount) {
                val found = findFlutterView(root.getChildAt(i))
                if (found != null) return found
            }
        }
        return null
    }

    private fun focusFlutterView() {
        val content = findViewById<ViewGroup>(android.R.id.content)
        content?.apply {
            isFocusable = false
            isFocusableInTouchMode = false
            descendantFocusability = ViewGroup.FOCUS_AFTER_DESCENDANTS
        }
        val fv = findFlutterView(content ?: window?.decorView)
        if (fv != null) {
            fv.isFocusable = true
            fv.isFocusableInTouchMode = true
            fv.requestFocus()
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        applyEditionWindowChrome()
        super.onCreate(savedInstanceState)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && isImmersiveFixedEdition) {
            applyEditionWindowChrome()
            // Fixes Issues #140, #151 & #158: keep android.R.id.content non-focusable so focus
            // stays directly on FlutterView and nudge Dart TV shell to reclaim initial focus.
            window.decorView.post {
                focusFlutterView()
                if (BuildConfig.MELUNE_EDITION == "tv") {
                    systemBridge?.emitTvFocusSignal("window_focus_gained")
                }
            }
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (BuildConfig.MELUNE_EDITION != "tv") {
            return super.dispatchKeyEvent(event)
        }
        // Canonical key strings matching Dart `tv_shell.dart` `handleNativeTvKey` 1:1 (Fixes #158!)
        val mappedKey = when (event.keyCode) {
            KeyEvent.KEYCODE_DPAD_UP -> "up"
            KeyEvent.KEYCODE_DPAD_DOWN -> "down"
            KeyEvent.KEYCODE_DPAD_LEFT -> "left"
            KeyEvent.KEYCODE_DPAD_RIGHT -> "right"
            KeyEvent.KEYCODE_DPAD_CENTER,
            KeyEvent.KEYCODE_ENTER,
            KeyEvent.KEYCODE_NUMPAD_ENTER,
            KeyEvent.KEYCODE_BUTTON_A,
            KeyEvent.KEYCODE_BUTTON_SELECT -> "select"
            KeyEvent.KEYCODE_BACK,
            KeyEvent.KEYCODE_ESCAPE -> "back"
            KeyEvent.KEYCODE_MENU,
            KeyEvent.KEYCODE_INFO -> "menu"
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
            KeyEvent.KEYCODE_MEDIA_PLAY,
            KeyEvent.KEYCODE_MEDIA_PAUSE -> "playPause"
            KeyEvent.KEYCODE_MEDIA_NEXT -> "next"
            KeyEvent.KEYCODE_MEDIA_PREVIOUS -> "prev"
            else -> null
        }
        if (mappedKey != null) {
            val content = findViewById<ViewGroup>(android.R.id.content)
            if (content != null && (content.isFocusable || content.isFocusableInTouchMode)) {
                content.isFocusable = false
                content.isFocusableInTouchMode = false
                content.descendantFocusability = ViewGroup.FOCUS_AFTER_DESCENDANTS
            }
            val fv = findFlutterView(window.decorView)
            if (fv != null && !fv.hasFocus()) {
                fv.isFocusable = true
                fv.isFocusableInTouchMode = true
                fv.requestFocus()
            }
            // Issue #158: On Android 9 Amlogic projectors (mt5862), KEYCODE_NUMPAD_ENTER (160)
            // triggers an unwanted Activity exit if forwarded blindly to default handlers.
            // Intercept it cleanly and route directly as canonical "select" to Dart.
            if (event.keyCode == KeyEvent.KEYCODE_NUMPAD_ENTER) {
                if (event.action == KeyEvent.ACTION_DOWN) {
                    systemBridge?.emitTvKeyFallback(
                        key = "select",
                        isRepeat = event.repeatCount > 0,
                        keyCode = event.keyCode,
                        delayMs = 0L,
                    )
                }
                return true
            }
            val handled = super.dispatchKeyEvent(event)
            // FlutterView.dispatchKeyEvent synchronously returns `true` while queuing keys
            // asynchronously to Dart; on Android 8-9 OEM TVs, Flutter may silently drop them.
            // Always schedule a 48ms mirrored fallback; Dart deduplicates it with zero double-moves
            // whenever Flutter already handled the key or moved focus!
            if (event.action == KeyEvent.ACTION_DOWN) {
                systemBridge?.emitTvKeyFallback(
                    key = mappedKey,
                    isRepeat = event.repeatCount > 0,
                    keyCode = event.keyCode,
                    delayMs = if (handled) 48L else 0L,
                )
            }
            return true
        }
        return super.dispatchKeyEvent(event)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        playerBridge = MelunePlayerBridge(applicationContext, messenger)
        systemBridge = MeluneSystemBridge(this, messenger)
        pluginJsEngine = MelunePluginJsEngine(applicationContext, messenger)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        systemBridge?.onRequestPermissionsResult(requestCode, grantResults)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        systemBridge?.onActivityResult(requestCode, resultCode, data)
    }

    override fun onResume() {
        super.onResume()
        DesktopLyricsOverlayManager.setAppInForeground(applicationContext, true)
        if (isImmersiveFixedEdition) {
            window.decorView.post { focusFlutterView() }
        }
    }

    override fun onPause() {
        DesktopLyricsOverlayManager.setAppInForeground(applicationContext, false)
        super.onPause()
    }

    override fun onDestroy() {
        playerBridge?.dispose()
        playerBridge = null
        systemBridge?.dispose()
        systemBridge = null
        pluginJsEngine?.dispose()
        pluginJsEngine = null
        super.onDestroy()
    }

    companion object {
        /** Compatibility hook invoked by EchoPlaybackService on track end; Flutter engine stays live natively. */
        @JvmStatic
        fun ensureWebViewAwakeForPlayback() {
            // Flutter UI runs natively on Impeller; no WebView UI exists.
        }
    }
}
