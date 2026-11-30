package com.xhd2005.puretone.overlay

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.Toast
import androidx.appcompat.widget.AppCompatTextView
import androidx.core.app.NotificationCompat
import com.xhd2005.puretone.R
import com.xhd2005.puretone.player.DesktopLyricsSnapshot
import com.xhd2005.puretone.player.DesktopLyricsStateListener
import com.xhd2005.puretone.player.EchoPlaybackService
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

data class DesktopLyricsConfig(
    val enabled: Boolean,
    val locked: Boolean,
    val dualLine: Boolean,
    val fontSize: String,
    val colorPreset: String,
    val posY: Int,
)

/**
 * Custom outlined TextView so floating desktop lyrics remain sharp and readable across
 * pure-white apps (WeChat/Browser), dark games, and vibrant home-screen wallpapers.
 */
private class OutlinedLyricTextView(context: Context) : AppCompatTextView(context) {
    private var fillColor: Int = Color.WHITE
    private var strokeColor: Int = 0xCC070A12.toInt()
    private var strokeWidthPx: Float = 4.5f
    private var drawingOutline: Boolean = false

    fun setLyricColors(fill: Int, stroke: Int = 0xCC070A12.toInt(), strokePx: Float = 4.5f) {
        fillColor = fill
        strokeColor = stroke
        strokeWidthPx = strokePx
        setTextColor(fillColor)
        invalidate()
    }

    override fun invalidate() {
        if (drawingOutline) return
        super.invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        drawingOutline = true
        try {
            val p = paint
            p.style = Paint.Style.STROKE
            p.strokeJoin = Paint.Join.ROUND
            p.strokeCap = Paint.Cap.ROUND
            p.strokeWidth = strokeWidthPx
            setTextColor(strokeColor)
            super.onDraw(canvas)

            p.style = Paint.Style.FILL
            setTextColor(fillColor)
            super.onDraw(canvas)
        } finally {
            drawingOutline = false
        }
    }
}

class DesktopLyricsUnlockReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context?, intent: Intent?) {
        if (context == null) return
        if (intent?.action == DesktopLyricsOverlayManager.ACTION_UNLOCK_DESKTOP_LYRICS) {
            DesktopLyricsOverlayManager.setLocked(context.applicationContext, false)
        }
    }
}

/**
 * Zero-WebView native Android floating desktop lyrics overlay (`TYPE_APPLICATION_OVERLAY`).
 * Subscribes directly to [EchoPlaybackService] for real-time dual-line lyrics & cover accent color,
 * automatically hides when MELUNE is in foreground (unless a 5s live preview is active),
 * and supports vertical drag memory, Liquid Glass mini transport bar, and touch-through locking
 * with one-tap unlock from the system notification shade.
 */
object DesktopLyricsOverlayManager : DesktopLyricsStateListener {

    private const val PREFS_NAME = "melune_desktop_lyrics_prefs"
    private const val KEY_ENABLED = "enabled"
    private const val KEY_LOCKED = "locked"
    private const val KEY_DUAL_LINE = "dual_line"
    private const val KEY_FONT_SIZE = "font_size"
    private const val KEY_COLOR_PRESET = "color_preset"
    private const val KEY_POS_Y = "pos_y"

    const val ACTION_UNLOCK_DESKTOP_LYRICS = "com.xhd2005.puretone.ACTION_UNLOCK_DESKTOP_LYRICS"
    private const val UNLOCK_CHANNEL_ID = "melune_desktop_lyrics_unlock_v1"
    private const val UNLOCK_NOTIFICATION_ID = 4109

    private val mainHandler by lazy { Handler(Looper.getMainLooper()) }
    private var appContext: Context? = null
    private var attachedToService = false
    private var appInForeground = true
    private var previewUntilMs = 0L
    private var lastSnapshot: DesktopLyricsSnapshot? = null

    private var windowManager: WindowManager? = null
    private var rootView: LinearLayout? = null
    private var primaryLineView: OutlinedLyricTextView? = null
    private var secondaryLineView: OutlinedLyricTextView? = null
    private var controlsBar: LinearLayout? = null
    private var playPauseBtn: AppCompatTextView? = null
    private var dualLineBtn: AppCompatTextView? = null
    private var layoutParams: WindowManager.LayoutParams? = null
    private var controlsVisible = false

    private val hideControlsRunnable = Runnable {
        controlsVisible = false
        controlsBar?.visibility = View.GONE
    }

    private val previewEndRunnable = Runnable {
        previewUntilMs = 0L
        refreshOverlayVisibility()
    }

    // ---- Pure JVM-Testable Helpers ----

    fun sanitizeFontSize(raw: String?): String {
        return when (raw?.trim()?.lowercase()) {
            "large" -> "large"
            "xlarge" -> "xlarge"
            else -> "standard"
        }
    }

    fun sanitizeColorPreset(raw: String?): String {
        return when (raw?.trim()?.lowercase()) {
            "white" -> "white"
            "gold" -> "gold"
            "cyan" -> "cyan"
            else -> "dynamic"
        }
    }

    fun fontSizeSp(size: String): Float {
        return when (sanitizeFontSize(size)) {
            "large" -> 21.5f
            "xlarge" -> 25f
            else -> 18f
        }
    }

    fun resolvePrimaryColor(preset: String, dynamicAccent: Int): Int {
        return when (sanitizeColorPreset(preset)) {
            "white" -> 0xFFFFFFFF.toInt()
            "gold" -> 0xFFFFDC7A.toInt()
            "cyan" -> 0xFF8BE9FD.toInt()
            else -> {
                // Brighten dark album accents cleanly for luminous floating legibility
                val r = (dynamicAccent ushr 16) and 0xFF
                val g = (dynamicAccent ushr 8) and 0xFF
                val b = dynamicAccent and 0xFF
                val liftedR = min(255, (r + (255 - r) * 0.56f).roundToInt()).coerceIn(135, 255)
                val liftedG = min(255, (g + (255 - g) * 0.56f).roundToInt()).coerceIn(135, 255)
                val liftedB = min(255, (b + (255 - b) * 0.56f).roundToInt()).coerceIn(145, 255)
                (0xFF shl 24) or (liftedR shl 16) or (liftedG shl 8) or liftedB
            }
        }
    }

    fun clampOverlayY(rawY: Int, screenHeightPx: Int): Int {
        val safeHeight = screenHeightPx.coerceAtLeast(480)
        val minY = 48
        val maxY = max(minY + 120, safeHeight - 220)
        return rawY.coerceIn(minY, maxY)
    }

    fun shouldOverlayBeVisible(
        enabled: Boolean,
        hasOverlayPermission: Boolean,
        inForeground: Boolean,
        isPlaying: Boolean,
        inPreviewWindow: Boolean,
    ): Boolean {
        if (!enabled || !hasOverlayPermission) return false
        if (inPreviewWindow) return true
        if (inForeground) return false
        return isPlaying
    }

    // ---- Config Storage ----

    fun readConfig(context: Context): DesktopLyricsConfig {
        val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val defaultY = (context.resources.displayMetrics.heightPixels * 0.16f).roundToInt().coerceAtLeast(120)
        return DesktopLyricsConfig(
            enabled = prefs.getBoolean(KEY_ENABLED, false),
            locked = prefs.getBoolean(KEY_LOCKED, false),
            dualLine = prefs.getBoolean(KEY_DUAL_LINE, true),
            fontSize = sanitizeFontSize(prefs.getString(KEY_FONT_SIZE, "standard")),
            colorPreset = sanitizeColorPreset(prefs.getString(KEY_COLOR_PRESET, "dynamic")),
            posY = prefs.getInt(KEY_POS_Y, defaultY),
        )
    }

    private fun writeConfig(context: Context, cfg: DesktopLyricsConfig) {
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(KEY_ENABLED, cfg.enabled)
            .putBoolean(KEY_LOCKED, cfg.locked)
            .putBoolean(KEY_DUAL_LINE, cfg.dualLine)
            .putString(KEY_FONT_SIZE, sanitizeFontSize(cfg.fontSize))
            .putString(KEY_COLOR_PRESET, sanitizeColorPreset(cfg.colorPreset))
            .putInt(KEY_POS_Y, cfg.posY)
            .apply()
    }

    fun hasOverlayPermission(context: Context): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            Settings.canDrawOverlays(context.applicationContext)
        } else {
            true
        }
    }

    // ---- Lifecycle & Public Controls ----

    fun attach(context: Context) {
        appContext = context.applicationContext
        if (!attachedToService) {
            EchoPlaybackService.addDesktopLyricsListener(this)
            attachedToService = true
        }
        mainHandler.post {
            lastSnapshot = EchoPlaybackService.activeService?.buildDesktopLyricsSnapshot() ?: lastSnapshot
            refreshOverlayVisibility()
        }
    }

    fun detach() {
        mainHandler.post {
            if (attachedToService) {
                EchoPlaybackService.removeDesktopLyricsListener(this)
                attachedToService = false
            }
            mainHandler.removeCallbacks(hideControlsRunnable)
            mainHandler.removeCallbacks(previewEndRunnable)
            removeOverlayViewLocked()
            appContext?.let { cancelUnlockNotification(it) }
        }
    }

    fun setAppInForeground(context: Context, inForeground: Boolean) {
        appContext = context.applicationContext
        mainHandler.post {
            appInForeground = inForeground
            if (!inForeground) {
                // Leaving MELUNE: ensure listener is attached so overlay pops up immediately if playing
                if (!attachedToService) {
                    EchoPlaybackService.addDesktopLyricsListener(this)
                    attachedToService = true
                }
                lastSnapshot = EchoPlaybackService.activeService?.buildDesktopLyricsSnapshot() ?: lastSnapshot
            }
            refreshOverlayVisibility()
        }
    }

    fun updateConfig(
        context: Context,
        enabled: Boolean? = null,
        locked: Boolean? = null,
        dualLine: Boolean? = null,
        fontSize: String? = null,
        colorPreset: String? = null,
    ): Pair<DesktopLyricsConfig, Boolean> {
        val ctx = context.applicationContext
        appContext = ctx
        val current = readConfig(ctx)
        val wantsEnable = enabled ?: current.enabled
        if (wantsEnable && !hasOverlayPermission(ctx)) {
            val disabled = current.copy(enabled = false)
            writeConfig(ctx, disabled)
            mainHandler.post {
                removeOverlayViewLocked()
                cancelUnlockNotification(ctx)
            }
            return disabled to true // needsOverlayPermission = true
        }

        val updated = current.copy(
            enabled = wantsEnable,
            locked = if (!wantsEnable) false else (locked ?: current.locked),
            dualLine = dualLine ?: current.dualLine,
            fontSize = fontSize?.let { sanitizeFontSize(it) } ?: current.fontSize,
            colorPreset = colorPreset?.let { sanitizeColorPreset(it) } ?: current.colorPreset,
        )
        writeConfig(ctx, updated)
        mainHandler.post {
            if (updated.enabled && !attachedToService) {
                EchoPlaybackService.addDesktopLyricsListener(this)
                attachedToService = true
            }
            lastSnapshot = EchoPlaybackService.activeService?.buildDesktopLyricsSnapshot() ?: lastSnapshot
            if (updated.enabled && updated.locked) {
                postUnlockNotification(ctx)
            } else {
                cancelUnlockNotification(ctx)
            }
            refreshOverlayVisibility()
        }
        return updated to false
    }

    fun setLocked(context: Context, locked: Boolean) {
        val ctx = context.applicationContext
        val (cfg, _) = updateConfig(ctx, locked = locked)
        mainHandler.post {
            if (!cfg.enabled) return@post
            if (locked) {
                controlsVisible = false
                controlsBar?.visibility = View.GONE
                Toast.makeText(ctx, "桌面歌词已锁定，可在通知栏或弥音内一键解锁", Toast.LENGTH_SHORT).show()
            } else {
                showControlsTemporarily()
                Toast.makeText(ctx, "桌面歌词已解锁，可上下拖动位置", Toast.LENGTH_SHORT).show()
            }
        }
    }

    fun previewForDuration(context: Context, durationMs: Long = 5000L): Boolean {
        val ctx = context.applicationContext
        appContext = ctx
        if (!hasOverlayPermission(ctx)) return false
        val current = readConfig(ctx)
        if (!current.enabled) {
            writeConfig(ctx, current.copy(enabled = true))
        }
        mainHandler.post {
            if (!attachedToService) {
                EchoPlaybackService.addDesktopLyricsListener(this)
                attachedToService = true
            }
            lastSnapshot = EchoPlaybackService.activeService?.buildDesktopLyricsSnapshot() ?: lastSnapshot
            previewUntilMs = SystemClock.elapsedRealtime() + durationMs.coerceIn(2000L, 12_000L)
            mainHandler.removeCallbacks(previewEndRunnable)
            mainHandler.postDelayed(previewEndRunnable, durationMs.coerceIn(2000L, 12_000L))
            refreshOverlayVisibility()
            showControlsTemporarily()
        }
        return true
    }

    override fun onDesktopLyricsStateChanged(snapshot: DesktopLyricsSnapshot) {
        mainHandler.post {
            lastSnapshot = snapshot
            refreshOverlayVisibility()
        }
    }

    // ---- Internal Rendering ----

    private fun refreshOverlayVisibility() {
        val ctx = appContext ?: return
        val cfg = readConfig(ctx)
        val inPreview = previewUntilMs > SystemClock.elapsedRealtime()
        val isPlaying = lastSnapshot?.isPlaying == true || EchoPlaybackService.isActivelyPlaying()
        val shouldShow = shouldOverlayBeVisible(
            enabled = cfg.enabled,
            hasOverlayPermission = hasOverlayPermission(ctx),
            inForeground = appInForeground,
            isPlaying = isPlaying,
            inPreviewWindow = inPreview,
        )

        if (!shouldShow) {
            removeOverlayViewLocked()
            if (!cfg.enabled || !cfg.locked) {
                cancelUnlockNotification(ctx)
            }
            return
        }

        ensureOverlayViewLocked(ctx, cfg)
        applyStyleAndContentLocked(ctx, cfg, inPreview)
    }

    private fun dp(ctx: Context, value: Float): Int {
        return TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value, ctx.resources.displayMetrics).roundToInt()
    }

    private fun makeControlChip(ctx: Context, label: String, onClick: () -> Unit): AppCompatTextView {
        return AppCompatTextView(ctx).apply {
            text = label
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
            typeface = Typeface.create("sans-serif-medium", Typeface.BOLD)
            gravity = Gravity.CENTER
            val padH = dp(ctx, 9f)
            val padV = dp(ctx, 5f)
            setPadding(padH, padV, padH, padV)
            minWidth = dp(ctx, 32f)
            setOnClickListener {
                onClick()
                showControlsTemporarily()
            }
        }
    }

    private fun ensureOverlayViewLocked(ctx: Context, cfg: DesktopLyricsConfig) {
        if (rootView != null) {
            updateWindowFlagsLocked(ctx, cfg)
            return
        }
        val wm = ctx.getSystemService(Context.WINDOW_SERVICE) as? WindowManager ?: return
        windowManager = wm

        val primaryTv = OutlinedLyricTextView(ctx).apply {
            gravity = Gravity.CENTER
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
            typeface = Typeface.create("sans-serif", Typeface.BOLD)
            setShadowLayer(6f, 0f, 2f, 0xAA000000.toInt())
        }

        val secondaryTv = OutlinedLyricTextView(ctx).apply {
            gravity = Gravity.CENTER
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
            setShadowLayer(5f, 0f, 1.5f, 0x99000000.toInt())
        }

        val playBtn = makeControlChip(ctx, "⏸") {
            EchoPlaybackService.activeService?.handleWidgetTogglePlay()
        }
        val dualBtn = makeControlChip(ctx, if (cfg.dualLine) "双" else "单") {
            val cur = readConfig(ctx)
            updateConfig(ctx, dualLine = !cur.dualLine)
        }

        val bar = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            visibility = View.GONE
            val padH = dp(ctx, 8f)
            val padV = dp(ctx, 4f)
            setPadding(padH, padV, padH, padV)
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(ctx, 20f).toFloat()
                setColor(0xD8121726.toInt())
                setStroke(dp(ctx, 1f).coerceAtLeast(1), 0x3AFFFFFF)
            }
            addView(makeControlChip(ctx, "⏮") { EchoPlaybackService.activeService?.handleWidgetPrev() })
            addView(playBtn)
            addView(makeControlChip(ctx, "⏭") { EchoPlaybackService.activeService?.handleWidgetNext() })
            addView(dualBtn)
            addView(
                makeControlChip(ctx, "Aa") {
                    val cur = readConfig(ctx)
                    val nextSize = when (cur.fontSize) {
                        "standard" -> "large"
                        "large" -> "xlarge"
                        else -> "standard"
                    }
                    updateConfig(ctx, fontSize = nextSize)
                },
            )
            addView(
                makeControlChip(ctx, "色") {
                    val cur = readConfig(ctx)
                    val nextColor = when (cur.colorPreset) {
                        "dynamic" -> "white"
                        "white" -> "gold"
                        "gold" -> "cyan"
                        else -> "dynamic"
                    }
                    updateConfig(ctx, colorPreset = nextColor)
                },
            )
            addView(makeControlChip(ctx, "锁") { setLocked(ctx, true) })
            addView(makeControlChip(ctx, "✕") { updateConfig(ctx, enabled = false) })
        }

        val container = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            val padH = dp(ctx, 16f)
            val padV = dp(ctx, 6f)
            setPadding(padH, padV, padH, padV)
            addView(
                primaryTv,
                LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ),
            )
            addView(
                secondaryTv,
                LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ).apply {
                    topMargin = dp(ctx, 2f)
                },
            )
            addView(
                bar,
                LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ).apply {
                    topMargin = dp(ctx, 6f)
                },
            )
        }

        val touchSlop = ViewConfiguration.get(ctx).scaledTouchSlop
        var startRawY = 0f
        var startWindowY = 0
        var dragging = false

        container.setOnTouchListener { _, event ->
            val currentCfg = readConfig(ctx)
            if (currentCfg.locked) return@setOnTouchListener false
            val lp = layoutParams ?: return@setOnTouchListener false
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    startRawY = event.rawY
                    startWindowY = lp.y
                    dragging = false
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dy = (event.rawY - startRawY).roundToInt()
                    if (!dragging && abs(dy) > touchSlop) {
                        dragging = true
                    }
                    if (dragging) {
                        val nextY = clampOverlayY(startWindowY + dy, ctx.resources.displayMetrics.heightPixels)
                        lp.y = nextY
                        try {
                            wm.updateViewLayout(container, lp)
                        } catch (_: Exception) {
                        }
                    }
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    if (dragging) {
                        writeConfig(ctx, currentCfg.copy(posY = lp.y))
                    } else if (event.actionMasked == MotionEvent.ACTION_UP) {
                        if (controlsVisible) {
                            mainHandler.removeCallbacks(hideControlsRunnable)
                            controlsVisible = false
                            controlsBar?.visibility = View.GONE
                        } else {
                            showControlsTemporarily()
                        }
                    }
                    dragging = false
                    true
                }
                else -> false
            }
        }

        val windowType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }

        val lp = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            windowType,
            computeWindowFlags(cfg.locked),
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
            y = clampOverlayY(cfg.posY, ctx.resources.displayMetrics.heightPixels)
        }

        try {
            wm.addView(container, lp)
            rootView = container
            primaryLineView = primaryTv
            secondaryLineView = secondaryTv
            controlsBar = bar
            playPauseBtn = playBtn
            dualLineBtn = dualBtn
            layoutParams = lp
        } catch (_: Exception) {
            rootView = null
            layoutParams = null
        }
    }

    private fun computeWindowFlags(locked: Boolean): Int {
        var flags = WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
            WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL
        if (locked) {
            flags = flags or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
        }
        return flags
    }

    private fun updateWindowFlagsLocked(ctx: Context, cfg: DesktopLyricsConfig) {
        val view = rootView ?: return
        val lp = layoutParams ?: return
        val wm = windowManager ?: return
        val desiredFlags = computeWindowFlags(cfg.locked)
        val clampedY = clampOverlayY(cfg.posY, ctx.resources.displayMetrics.heightPixels)
        if (lp.flags != desiredFlags || lp.y != clampedY) {
            lp.flags = desiredFlags
            lp.y = clampedY
            try {
                wm.updateViewLayout(view, lp)
            } catch (_: Exception) {
            }
        }
        if (cfg.locked && controlsVisible) {
            mainHandler.removeCallbacks(hideControlsRunnable)
            controlsVisible = false
            controlsBar?.visibility = View.GONE
        }
    }

    private fun applyStyleAndContentLocked(ctx: Context, cfg: DesktopLyricsConfig, inPreview: Boolean) {
        val primaryTv = primaryLineView ?: return
        val secondaryTv = secondaryLineView ?: return
        val snap = lastSnapshot

        val accent = snap?.accentColor ?: 0xFF3456BE.toInt()
        val primaryColor = resolvePrimaryColor(cfg.colorPreset, accent)
        val strokePx = dp(ctx, 2.4f).toFloat().coerceAtLeast(3f)

        primaryTv.setTextSize(TypedValue.COMPLEX_UNIT_SP, fontSizeSp(cfg.fontSize))
        primaryTv.setLyricColors(primaryColor, 0xD4070A12.toInt(), strokePx)

        val line1 = snap?.lyricCurrent?.takeIf { it.isNotBlank() }
            ?: snap?.title?.takeIf { it.isNotBlank() }
            ?: if (inPreview) "音乐终会停止，余音却可以绵延。" else "弥音 · MELUNE"

        val line2 = snap?.lyricTranslation?.takeIf { it.isNotBlank() }
            ?: snap?.lyricNext?.takeIf { it.isNotBlank() }
            ?: snap?.artist?.takeIf { it.isNotBlank() && snap.lyricCurrent.isBlank() }
            ?: if (inPreview) "Music fades in time, yet echoes linger on." else ""

        primaryTv.text = line1

        if (cfg.dualLine && line2.isNotBlank()) {
            secondaryTv.visibility = View.VISIBLE
            secondaryTv.setLyricColors(0xEBFFFFFF.toInt(), 0xB8070A12.toInt(), (strokePx * 0.78f).coerceAtLeast(2.2f))
            secondaryTv.text = line2
        } else {
            secondaryTv.visibility = View.GONE
        }

        playPauseBtn?.text = if (snap?.isPlaying == true) "⏸" else "▶"
        dualLineBtn?.text = if (cfg.dualLine) "双" else "单"
    }

    private fun showControlsTemporarily() {
        val ctx = appContext ?: return
        if (readConfig(ctx).locked) return
        controlsVisible = true
        controlsBar?.visibility = View.VISIBLE
        mainHandler.removeCallbacks(hideControlsRunnable)
        mainHandler.postDelayed(hideControlsRunnable, 3500L)
    }

    private fun removeOverlayViewLocked() {
        mainHandler.removeCallbacks(hideControlsRunnable)
        controlsVisible = false
        val view = rootView
        val wm = windowManager
        if (view != null && wm != null) {
            try {
                wm.removeViewImmediate(view)
            } catch (_: Exception) {
                try {
                    wm.removeView(view)
                } catch (_: Exception) {
                }
            }
        }
        rootView = null
        primaryLineView = null
        secondaryLineView = null
        controlsBar = null
        playPauseBtn = null
        dualLineBtn = null
        layoutParams = null
    }

    private fun postUnlockNotification(ctx: Context) {
        try {
            val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val channel = NotificationChannel(
                    UNLOCK_CHANNEL_ID,
                    "桌面悬浮歌词解锁控制",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    description = "锁定桌面悬浮歌词后，可从通知栏一键解锁拖动"
                    setShowBadge(false)
                }
                nm.createNotificationChannel(channel)
            }
            val unlockIntent = Intent(ctx, DesktopLyricsUnlockReceiver::class.java).apply {
                action = ACTION_UNLOCK_DESKTOP_LYRICS
            }
            val pending = PendingIntent.getBroadcast(
                ctx,
                UNLOCK_NOTIFICATION_ID,
                unlockIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val notif = NotificationCompat.Builder(ctx, UNLOCK_CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_stat_puretone)
                .setContentTitle("弥音桌面歌词已锁定")
                .setContentText("已开启触摸穿透防误触 · 轻点此处一键解锁")
                .setOngoing(true)
                .setSilent(true)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .setContentIntent(pending)
                .build()
            nm.notify(UNLOCK_NOTIFICATION_ID, notif)
        } catch (_: Exception) {
        }
    }

    private fun cancelUnlockNotification(ctx: Context) {
        try {
            val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
            nm.cancel(UNLOCK_NOTIFICATION_ID)
        } catch (_: Exception) {
        }
    }
}
