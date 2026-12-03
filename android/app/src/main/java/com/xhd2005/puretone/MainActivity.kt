package com.xhd2005.puretone

import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import android.webkit.WebView
import androidx.activity.OnBackPressedCallback
import androidx.core.view.WindowCompat
import com.getcapacitor.BridgeActivity
import com.xhd2005.puretone.overlay.DesktopLyricsOverlayManager
import com.xhd2005.puretone.player.EchoPlaybackService
import com.xhd2005.puretone.plugins.EchoHttpPlugin
import com.xhd2005.puretone.plugins.EchoPlayerPlugin
import com.xhd2005.puretone.plugins.EchoSystemPlugin
import com.xhd2005.puretone.plugins.TabletOrientationPolicy

class MainActivity : BridgeActivity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        // Strictly allow WebView remote debugging in Debug builds only (never leak tokens in Release)
        WebView.setWebContentsDebuggingEnabled(BuildConfig.DEBUG)
        registerPlugin(EchoHttpPlugin::class.java)
        registerPlugin(EchoPlayerPlugin::class.java)
        registerPlugin(EchoSystemPlugin::class.java)
        super.onCreate(savedInstanceState)

        // Edge-to-edge layout for iOS 26 Liquid Glass full-bleed bars & punch-hole safe fullscreen landscape
        WindowCompat.setDecorFitsSystemWindows(window, false)
        // Lock deep dark window + WebView backdrop so async WebView resize during rotation never exposes white
        val deepBackdrop = Color.parseColor("#0B1336")
        window.setBackgroundDrawable(ColorDrawable(deepBackdrop))
        bridge?.webView?.setBackgroundColor(deepBackdrop)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val lp = window.attributes
            lp.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            window.attributes = lp
        }
        requestHighRefreshRate()
        applyAdaptiveOrientationPolicy(resources.configuration.smallestScreenWidthDp)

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
        requestHighRefreshRate()
        applyAdaptiveOrientationPolicy(resources.configuration.smallestScreenWidthDp)
        DesktopLyricsOverlayManager.onAppResume(applicationContext)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        applyAdaptiveOrientationPolicy(newConfig.smallestScreenWidthDp)
    }

    private fun applyAdaptiveOrientationPolicy(smallestScreenWidthDp: Int) {
        if (EchoSystemPlugin.isLandscapeStageActive) return
        val desired = TabletOrientationPolicy.defaultOrientationFor(smallestScreenWidthDp)
        if (requestedOrientation != desired) {
            requestedOrientation = desired
        }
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
        DesktopLyricsOverlayManager.setAppInForeground(applicationContext, false)
        // Keep lightweight WebView JS timers alive while music is actively playing in background
        // (e.g. screen-off pocket playback during cycling) so upcoming tracks keep pre-resolving.
        if (EchoPlaybackService.isActivelyPlaying()) {
            try {
                bridge?.webView?.resumeTimers()
            } catch (_: Exception) {
            }
        }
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
        }
    }
}
