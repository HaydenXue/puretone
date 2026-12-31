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
            // Fixes Issues #140 & #151: keep android.R.id.content non-focusable so focus
            // stays directly on FlutterView rather than being stolen by the container.
            window.decorView.post { focusFlutterView() }
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (BuildConfig.MELUNE_EDITION != "tv") {
            return super.dispatchKeyEvent(event)
        }
        val mappedKey = when (event.keyCode) {
            KeyEvent.KEYCODE_DPAD_UP -> "ArrowUp"
            KeyEvent.KEYCODE_DPAD_DOWN -> "ArrowDown"
            KeyEvent.KEYCODE_DPAD_LEFT -> "ArrowLeft"
            KeyEvent.KEYCODE_DPAD_RIGHT -> "ArrowRight"
            KeyEvent.KEYCODE_DPAD_CENTER,
            KeyEvent.KEYCODE_ENTER,
            KeyEvent.KEYCODE_NUMPAD_ENTER,
            KeyEvent.KEYCODE_BUTTON_A,
            KeyEvent.KEYCODE_BUTTON_SELECT -> "Enter"
            KeyEvent.KEYCODE_MENU -> "ContextMenu"
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
            KeyEvent.KEYCODE_MEDIA_PLAY,
            KeyEvent.KEYCODE_MEDIA_PAUSE -> "MediaPlayPause"
            KeyEvent.KEYCODE_MEDIA_NEXT -> "MediaTrackNext"
            KeyEvent.KEYCODE_MEDIA_PREVIOUS -> "MediaTrackPrevious"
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
            val handled = super.dispatchKeyEvent(event)
            if (!handled && event.action == KeyEvent.ACTION_DOWN) {
                systemBridge?.emitTvKeyFallback(mappedKey, event.repeatCount > 0)
                return true
            }
            return handled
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
