package com.xhd2005.puretone.v3

import android.content.Intent
import android.content.pm.ActivityInfo
import android.os.Build
import android.os.Bundle
import android.view.View
import android.view.WindowManager
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.xhd2005.puretone.v3.overlay.DesktopLyricsOverlayManager
import io.flutter.embedding.android.FlutterActivity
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

    override fun onCreate(savedInstanceState: Bundle?) {
        applyEditionWindowChrome()
        super.onCreate(savedInstanceState)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && isImmersiveFixedEdition) {
            applyEditionWindowChrome()
            // Fixes Issue #140 (XGIMI H3 / Android 8.0 TV remote completely unresponsive):
            // Ensure Android ViewRootImpl returns hardware D-pad focus to the Flutter surface!
            window.decorView.post {
                val content = findViewById<View>(android.R.id.content)
                content?.isFocusable = true
                content?.isFocusableInTouchMode = true
                content?.requestFocus()
            }
        }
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
            window.decorView.post {
                findViewById<View>(android.R.id.content)?.requestFocus()
            }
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
