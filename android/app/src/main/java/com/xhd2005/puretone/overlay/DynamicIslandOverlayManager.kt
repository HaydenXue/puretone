package com.xhd2005.puretone.overlay

import android.animation.ValueAnimator
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Outline
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.text.TextUtils
import android.util.TypedValue
import android.view.ContextThemeWrapper
import android.view.Display
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewOutlineProvider
import android.view.WindowManager
import android.view.animation.PathInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.SeekBar
import androidx.appcompat.widget.AppCompatTextView
import com.xhd2005.puretone.MainActivity
import com.xhd2005.puretone.R
import com.xhd2005.puretone.player.EchoPlaybackService
import com.xhd2005.puretone.player.EffectiveIslandEngine
import com.xhd2005.puretone.player.LiveIslandNotificationController
import com.xhd2005.puretone.player.OemIslandProtocol
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin

data class DynamicIslandConfig(
    val offsetX: Int = 0,
    val offsetY: Int = 0,
    val compactWidthDp: Int = 228,
    val showInApp: Boolean = false,
)

data class DynamicIslandSnapshot(
    val title: String,
    val artist: String,
    val lyric: String,
    val isPlaying: Boolean,
    val isFavorite: Boolean,
    val positionMs: Long,
    val durationMs: Long,
    val accentColor: Int,
    val artwork: Bitmap?,
)

data class IslandCutoutPlacement(
    val xPx: Int,
    val yPx: Int,
    val widthPx: Int,
    val heightPx: Int,
)

/**
 * Pure-Canvas 60fps 4-bar album-colored music equalizer spectrum for MELUNE's Built-in Dynamic Island.
 */
private class IslandSpectrumView(context: Context) : View(context) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.FILL
        color = 0xFF7BA4FF.toInt()
    }
    private val rect = RectF()
    private var playing = false
    private var phase = 0f
    private var accentColor = 0xFF7BA4FF.toInt()
    private val tick = object : Runnable {
        override fun run() {
            if (!playing || !isAttachedToWindow) return
            phase += 0.24f
            invalidate()
            postDelayed(this, 33L)
        }
    }

    fun setAccentColor(color: Int) {
        val r = (color ushr 16) and 0xFF
        val g = (color ushr 8) and 0xFF
        val b = color and 0xFF
        val lr = min(255, (r + (255 - r) * 0.48f).roundToInt()).coerceIn(130, 255)
        val lg = min(255, (g + (255 - g) * 0.48f).roundToInt()).coerceIn(130, 255)
        val lb = min(255, (b + (255 - b) * 0.48f).roundToInt()).coerceIn(145, 255)
        accentColor = (0xFF shl 24) or (lr shl 16) or (lg shl 8) or lb
        paint.color = accentColor
        invalidate()
    }

    fun setPlaying(active: Boolean) {
        if (playing == active) return
        playing = active
        removeCallbacks(tick)
        if (playing && isAttachedToWindow) {
            post(tick)
        }
        invalidate()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        if (playing) {
            removeCallbacks(tick)
            post(tick)
        }
    }

    override fun onDetachedFromWindow() {
        removeCallbacks(tick)
        super.onDetachedFromWindow()
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val w = width.toFloat()
        val h = height.toFloat()
        if (w <= 0f || h <= 0f) return
        val bars = 4
        val gap = w * 0.14f
        val barW = (w - gap * (bars - 1)) / bars
        val radius = barW * 0.5f
        for (i in 0 until bars) {
            val amp = if (playing) {
                val wave = 0.5f + 0.5f * sin((phase + i * 1.15f).toDouble()).toFloat()
                0.28f + 0.72f * wave
            } else {
                0.24f
            }
            val barH = max(barW, h * amp)
            val left = i * (barW + gap)
            val top = (h - barH) * 0.5f
            rect.set(left, top, left + barW, top + barH)
            canvas.drawRoundRect(rect, radius, radius, paint)
        }
    }
}

/**
 * Engine B — Full iOS-grade Native Hardware-Cutout Dynamic Island (`TYPE_APPLICATION_OVERLAY`).
 * Zero WebView, 120Hz native Android rendering with Apple critically damped spring morphing:
 * - Compact Pill: pure-black specular super-ellipse wrapping front camera cutout
 *   (mini album art + smooth crossfading active lyric/title + 4-bar accent spectrum)
 * - Expanded Island: tap to spring-open full Music Island deck (HD artwork tap-to-app, title/artist,
 *   active lyric, interactive SeekBar with timestamps, Heart + Prev + Play/Pause + Next + Collapse)
 * - Auto-collapses after 5s idle, swipe-up, or outside tap; auto-hides inside MELUNE;
 *   automatically yields to Android 16/17 System Live Island when active (zero double-island overlap).
 */
object DynamicIslandOverlayManager {

    private const val PREFS_NAME = "melune_dynamic_island_prefs"
    private const val KEY_OFFSET_X = "offset_x"
    private const val KEY_OFFSET_Y = "offset_y"
    private const val KEY_COMPACT_WIDTH_DP = "compact_width_dp"
    private const val KEY_SHOW_IN_APP = "show_in_app"

    private const val AUTO_COLLAPSE_MS = 5200L
    private val APPLE_SPRING = PathInterpolator(0.32f, 0.72f, 0f, 1f)

    private val mainHandler by lazy { Handler(Looper.getMainLooper()) }
    private var appContext: Context? = null
    private var appInForeground = true
    private var previewUntilMs = 0L
    private var expanded = false
    private var seeking = false
    private var lastSnapshot: DynamicIslandSnapshot? = null
    private var lastCompactText: String = ""

    private var windowManager: WindowManager? = null
    private var layoutParams: WindowManager.LayoutParams? = null
    private var islandRoot: FrameLayout? = null
    private var islandBgDrawable: GradientDrawable? = null
    private var compactContainer: LinearLayout? = null
    private var compactArtView: ImageView? = null
    private var compactTextView: AppCompatTextView? = null
    private var compactSpectrumView: IslandSpectrumView? = null

    private var expandedContainer: LinearLayout? = null
    private var expandedArtView: ImageView? = null
    private var expandedTitleView: AppCompatTextView? = null
    private var expandedArtistView: AppCompatTextView? = null
    private var expandedLyricView: AppCompatTextView? = null
    private var expandedSpectrumView: IslandSpectrumView? = null
    private var expandedSeekBar: SeekBar? = null
    private var expandedPosView: AppCompatTextView? = null
    private var expandedDurView: AppCompatTextView? = null
    private var expandedFavBtn: AppCompatTextView? = null
    private var expandedPlayBtn: AppCompatTextView? = null

    private var morphAnimator: ValueAnimator? = null
    private var touchDownY = 0f

    private val autoCollapseRunnable = Runnable {
        if (expanded && !seeking) {
            setExpandedLocked(false)
        }
    }

    private val previewEndRunnable = Runnable {
        previewUntilMs = 0L
        refreshVisibilityLocked()
    }

    // ---- Pure JVM-Testable Geometry & Policy Helpers ----

    fun clampCompactWidthDp(rawDp: Int): Int = rawDp.coerceIn(176, 300)
    fun clampOffsetX(rawDp: Int): Int = rawDp.coerceIn(-90, 90)
    fun clampOffsetY(rawDp: Int): Int = rawDp.coerceIn(-16, 48)

    fun computeCutoutPlacement(
        screenWidthPx: Int,
        density: Float,
        cutoutCenterXPx: Int?,
        cutoutTopPx: Int?,
        compactWidthDp: Int,
        offsetXDp: Int,
        offsetYDp: Int,
        isExpanded: Boolean,
    ): IslandCutoutPlacement {
        val safeScreenW = screenWidthPx.coerceAtLeast(320)
        val safeDensity = density.coerceAtLeast(1f)
        val targetW = if (isExpanded) {
            min((344f * safeDensity).roundToInt(), safeScreenW - (24f * safeDensity).roundToInt())
        } else {
            min((clampCompactWidthDp(compactWidthDp) * safeDensity).roundToInt(), safeScreenW - (32f * safeDensity).roundToInt())
        }
        val targetH = if (isExpanded) {
            (176f * safeDensity).roundToInt()
        } else {
            (36f * safeDensity).roundToInt()
        }
        val anchorCenterX = if (isExpanded) {
            safeScreenW / 2
        } else {
            (cutoutCenterXPx ?: (safeScreenW / 2)) + (clampOffsetX(offsetXDp) * safeDensity).roundToInt()
        }
        val minMarginX = (12f * safeDensity).roundToInt()
        val rawX = anchorCenterX - targetW / 2
        val clampedX = rawX.coerceIn(minMarginX, max(minMarginX, safeScreenW - targetW - minMarginX))
        val baseY = (cutoutTopPx ?: (8f * safeDensity).roundToInt()).coerceIn(0, (44f * safeDensity).roundToInt())
        val finalY = (baseY + (clampOffsetY(offsetYDp) * safeDensity).roundToInt()).coerceIn(0, (96f * safeDensity).roundToInt())
        return IslandCutoutPlacement(clampedX, finalY, targetW, targetH)
    }

    fun formatTimestamp(ms: Long): String {
        val totalSec = (ms.coerceAtLeast(0L) / 1000L)
        val min = totalSec / 60L
        val sec = totalSec % 60L
        return "$min:${sec.toString().padStart(2, '0')}"
    }

    // ---- Config & Permissions ----

    fun hasOverlayPermission(context: Context): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            Settings.canDrawOverlays(context.applicationContext)
        } else {
            true
        }
    }

    fun readConfig(context: Context): DynamicIslandConfig {
        val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return DynamicIslandConfig(
            offsetX = clampOffsetX(prefs.getInt(KEY_OFFSET_X, 0)),
            offsetY = clampOffsetY(prefs.getInt(KEY_OFFSET_Y, 0)),
            compactWidthDp = clampCompactWidthDp(prefs.getInt(KEY_COMPACT_WIDTH_DP, 228)),
            showInApp = prefs.getBoolean(KEY_SHOW_IN_APP, false),
        )
    }

    fun updateConfig(
        context: Context,
        offsetX: Int? = null,
        offsetY: Int? = null,
        compactWidthDp: Int? = null,
        showInApp: Boolean? = null,
    ): DynamicIslandConfig {
        val cur = readConfig(context)
        val next = DynamicIslandConfig(
            offsetX = offsetX?.let { clampOffsetX(it) } ?: cur.offsetX,
            offsetY = offsetY?.let { clampOffsetY(it) } ?: cur.offsetY,
            compactWidthDp = compactWidthDp?.let { clampCompactWidthDp(it) } ?: cur.compactWidthDp,
            showInApp = showInApp ?: cur.showInApp,
        )
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putInt(KEY_OFFSET_X, next.offsetX)
            .putInt(KEY_OFFSET_Y, next.offsetY)
            .putInt(KEY_COMPACT_WIDTH_DP, next.compactWidthDp)
            .putBoolean(KEY_SHOW_IN_APP, next.showInApp)
            .apply()
        mainHandler.post {
            updateLayoutGeometryLocked(animate = false)
            refreshVisibilityLocked()
        }
        return next
    }

    // ---- Lifecycle & Sync ----

    fun attach(context: Context) {
        appContext = context.applicationContext
        mainHandler.post { refreshVisibilityLocked() }
    }

    fun detach() {
        mainHandler.post {
            mainHandler.removeCallbacks(autoCollapseRunnable)
            mainHandler.removeCallbacks(previewEndRunnable)
            morphAnimator?.cancel()
            morphAnimator = null
            removeOverlayViewLocked()
        }
    }

    fun setAppInForeground(context: Context, inForeground: Boolean) {
        appContext = context.applicationContext
        mainHandler.post {
            appInForeground = inForeground
            if (inForeground && expanded && System.currentTimeMillis() >= previewUntilMs) {
                setExpandedLocked(false)
            }
            refreshVisibilityLocked()
        }
    }

    fun showPreview(context: Context, durationMs: Long = 8000L): Boolean {
        val appCtx = context.applicationContext
        appContext = appCtx
        if (!hasOverlayPermission(appCtx)) return false
        mainHandler.post {
            previewUntilMs = System.currentTimeMillis() + durationMs.coerceIn(3000L, 15000L)
            mainHandler.removeCallbacks(previewEndRunnable)
            mainHandler.postDelayed(previewEndRunnable, durationMs.coerceIn(3000L, 15000L) + 60L)
            if (lastSnapshot == null) {
                lastSnapshot = DynamicIslandSnapshot(
                    title = "弥音 · MELUNE",
                    artist = "轻点胶囊展开音乐大岛",
                    lyric = "音乐终会停止，余音却可以绵延",
                    isPlaying = true,
                    isFavorite = false,
                    positionMs = 42_000L,
                    durationMs = 216_000L,
                    accentColor = 0xFF3456BE.toInt(),
                    artwork = null,
                )
            }
            refreshVisibilityLocked()
        }
        return true
    }

    fun updateSnapshot(context: Context, snapshot: DynamicIslandSnapshot) {
        appContext = context.applicationContext
        mainHandler.post {
            lastSnapshot = snapshot
            refreshVisibilityLocked()
            if (islandRoot != null) {
                bindSnapshotLocked(snapshot)
            }
        }
    }

    // ---- Internal WindowManager & Spring Morph Engine ----

    private fun shouldShowBuiltInIsland(ctx: Context): Boolean {
        if (!hasOverlayPermission(ctx)) return false
        val inPreview = System.currentTimeMillis() < previewUntilMs
        if (inPreview) return true
        val liveCfg = LiveIslandNotificationController.readConfig(ctx)
        val pref = OemIslandProtocol.sanitizePreference(liveCfg.enginePreference)
        val effective = OemIslandProtocol.resolveEffectiveIslandEngine(
            preference = pref,
            sdkInt = Build.VERSION.SDK_INT,
            canPostPromoted = LiveIslandNotificationController.canPostPromotedNotifications(ctx),
            hasOverlayPermission = true,
        )
        if (effective != EffectiveIslandEngine.MELUNE_DYNAMIC_ISLAND) return false
        val diCfg = readConfig(ctx)
        if (appInForeground && !diCfg.showInApp) return false
        val snap = lastSnapshot ?: return false
        return snap.isPlaying || expanded
    }

    private fun refreshVisibilityLocked() {
        val ctx = appContext ?: return
        if (shouldShowBuiltInIsland(ctx)) {
            ensureOverlayViewLocked(ctx)
            lastSnapshot?.let { bindSnapshotLocked(it) }
        } else {
            expanded = false
            removeOverlayViewLocked()
        }
    }

    private fun resolveOverlayContext(baseCtx: Context): Context {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                val dm = baseCtx.getSystemService(Context.DISPLAY_SERVICE) as? DisplayManager
                val display = dm?.getDisplay(Display.DEFAULT_DISPLAY)
                if (display != null) {
                    val wc = baseCtx.createDisplayContext(display)
                        .createWindowContext(WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY, null)
                    return ContextThemeWrapper(wc, R.style.AppTheme)
                }
            } catch (_: Exception) {
            }
        }
        return ContextThemeWrapper(baseCtx, R.style.AppTheme)
    }

    private fun detectCutoutAnchor(wm: WindowManager): Pair<Int?, Int?> {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                val cutout = wm.currentWindowMetrics.windowInsets.displayCutout
                val topRect = cutout?.boundingRectTop
                if (topRect != null && !topRect.isEmpty) {
                    return Pair(topRect.centerX(), max(4, topRect.top))
                }
            } catch (_: Exception) {
            }
        }
        return Pair(null, null)
    }

    private fun ensureOverlayViewLocked(appCtx: Context) {
        if (islandRoot != null) return
        val overlayCtx = resolveOverlayContext(appCtx)
        val wm = overlayCtx.getSystemService(Context.WINDOW_SERVICE) as? WindowManager ?: return
        windowManager = wm
        val density = overlayCtx.resources.displayMetrics.density
        fun dp(v: Float): Int = (v * density).roundToInt()

        val bg = GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            setColor(0xF505060A.toInt())
            cornerRadius = dp(18f).toFloat()
            setStroke(max(1, dp(0.75f)), 0x2EFFFFFF)
        }
        islandBgDrawable = bg

        val root = FrameLayout(overlayCtx).apply {
            background = bg
            elevation = dp(14f).toFloat()
            clipToOutline = true
            outlineProvider = object : ViewOutlineProvider() {
                override fun getOutline(view: View, outline: Outline) {
                    val r = bg.cornerRadius
                    outline.setRoundRect(0, 0, view.width, view.height, r)
                }
            }
        }

        // ---- Compact Pill View ----
        val compact = LinearLayout(overlayCtx).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(8f), dp(4f), dp(10f), dp(4f))
        }
        val compactArt = ImageView(overlayCtx).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            clipToOutline = true
            outlineProvider = object : ViewOutlineProvider() {
                override fun getOutline(view: View, outline: Outline) {
                    outline.setOval(0, 0, view.width, view.height)
                }
            }
            setBackgroundColor(0xFF1F2B56.toInt())
        }
        compact.addView(compactArt, LinearLayout.LayoutParams(dp(22f), dp(22f)))

        val compactText = AppCompatTextView(overlayCtx).apply {
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.2f)
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            isSingleLine = true
            ellipsize = TextUtils.TruncateAt.MARQUEE
            marqueeRepeatLimit = -1
            isSelected = true
            gravity = Gravity.CENTER
            setPadding(dp(8f), 0, dp(8f), 0)
        }
        compact.addView(
            compactText,
            LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f),
        )

        val compactSpec = IslandSpectrumView(overlayCtx)
        compact.addView(compactSpec, LinearLayout.LayoutParams(dp(18f), dp(14f)))

        compact.setOnClickListener {
            setExpandedLocked(true)
        }
        root.addView(compact, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))

        // ---- Expanded Apple Music Island Card ----
        val exp = LinearLayout(overlayCtx).apply {
            orientation = LinearLayout.VERTICAL
            visibility = View.GONE
            alpha = 0f
            setPadding(dp(16f), dp(14f), dp(16f), dp(12f))
        }

        // Row 1: Artwork + Title/Artist + Live Spectrum
        val topRow = LinearLayout(overlayCtx).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        val expArt = ImageView(overlayCtx).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            clipToOutline = true
            outlineProvider = object : ViewOutlineProvider() {
                override fun getOutline(view: View, outline: Outline) {
                    outline.setRoundRect(0, 0, view.width, view.height, dp(12f).toFloat())
                }
            }
            setBackgroundColor(0xFF1F2B56.toInt())
            setOnClickListener {
                setExpandedLocked(false)
                launchAppNowPlaying(appCtx)
            }
        }
        topRow.addView(expArt, LinearLayout.LayoutParams(dp(48f), dp(48f)))

        val metaCol = LinearLayout(overlayCtx).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(12f), 0, dp(10f), 0)
            setOnClickListener {
                setExpandedLocked(false)
                launchAppNowPlaying(appCtx)
            }
        }
        val expTitle = AppCompatTextView(overlayCtx).apply {
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            isSingleLine = true
            ellipsize = TextUtils.TruncateAt.END
        }
        val expArtist = AppCompatTextView(overlayCtx).apply {
            setTextColor(0xB3FFFFFF.toInt())
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            isSingleLine = true
            ellipsize = TextUtils.TruncateAt.END
        }
        metaCol.addView(expTitle)
        metaCol.addView(expArtist)
        topRow.addView(metaCol, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))

        val expSpec = IslandSpectrumView(overlayCtx)
        topRow.addView(expSpec, LinearLayout.LayoutParams(dp(24f), dp(18f)))
        exp.addView(topRow, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT))

        // Row 2: Active Synced Lyric Line
        val expLyric = AppCompatTextView(overlayCtx).apply {
            setTextColor(0xE6DCEAFF.toInt())
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.2f)
            isSingleLine = true
            ellipsize = TextUtils.TruncateAt.END
            gravity = Gravity.CENTER
            setPadding(0, dp(8f), 0, dp(2f))
        }
        exp.addView(expLyric, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT))

        // Row 3: Interactive Progress SeekBar + Timestamps
        val seekRow = LinearLayout(overlayCtx).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(0, dp(2f), 0, dp(2f))
        }
        val posText = AppCompatTextView(overlayCtx).apply {
            setTextColor(0x99FFFFFF.toInt())
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 10.5f)
            typeface = Typeface.MONOSPACE
            text = "0:00"
        }
        val durText = AppCompatTextView(overlayCtx).apply {
            setTextColor(0x99FFFFFF.toInt())
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 10.5f)
            typeface = Typeface.MONOSPACE
            text = "0:00"
        }
        val seekBar = SeekBar(overlayCtx).apply {
            max = 1000
            setPadding(dp(8f), 0, dp(8f), 0)
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(sb: SeekBar?, progress: Int, fromUser: Boolean) {
                    if (fromUser) {
                        val dur = lastSnapshot?.durationMs ?: 0L
                        if (dur > 0L) {
                            posText.text = formatTimestamp((dur * progress) / 1000L)
                        }
                        resetAutoCollapseTimer()
                    }
                }
                override fun onStartTrackingTouch(sb: SeekBar?) {
                    seeking = true
                    mainHandler.removeCallbacks(autoCollapseRunnable)
                }
                override fun onStopTrackingTouch(sb: SeekBar?) {
                    seeking = false
                    val dur = lastSnapshot?.durationMs ?: 0L
                    val pct = (sb?.progress ?: 0).coerceIn(0, 1000)
                    if (dur > 0L) {
                        EchoPlaybackService.activeService?.seekTo((dur * pct) / 1000L)
                    }
                    resetAutoCollapseTimer()
                }
            })
        }
        seekRow.addView(posText)
        seekRow.addView(seekBar, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        seekRow.addView(durText)
        exp.addView(seekRow, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT))

        // Row 4: 5-Button Native Transport Controls
        val ctrlRow = LinearLayout(overlayCtx).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            setPadding(0, dp(4f), 0, 0)
        }
        fun makeCtrlBtn(label: String, sizeSp: Float, onClick: () -> Unit): AppCompatTextView {
            return AppCompatTextView(overlayCtx).apply {
                text = label
                setTextColor(Color.WHITE)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, sizeSp)
                gravity = Gravity.CENTER
                setPadding(dp(10f), dp(4f), dp(10f), dp(4f))
                setOnClickListener {
                    resetAutoCollapseTimer()
                    onClick()
                }
            }
        }
        val favBtn = makeCtrlBtn("♡", 18f) {
            EchoPlaybackService.activeService?.handleWidgetToggleFav()
        }
        val prevBtn = makeCtrlBtn("⏮", 19f) {
            EchoPlaybackService.activeService?.handleWidgetPrev()
        }
        val playBtn = makeCtrlBtn("⏸", 22f) {
            EchoPlaybackService.activeService?.handleWidgetTogglePlay()
        }
        val nextBtn = makeCtrlBtn("⏭", 19f) {
            EchoPlaybackService.activeService?.handleWidgetNext()
        }
        val collapseBtn = makeCtrlBtn("⌃", 18f) {
            setExpandedLocked(false)
        }
        ctrlRow.addView(favBtn, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        ctrlRow.addView(prevBtn, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        ctrlRow.addView(playBtn, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        ctrlRow.addView(nextBtn, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        ctrlRow.addView(collapseBtn, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        exp.addView(ctrlRow, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT))

        root.addView(exp, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))

        // Swipe-up & outside-tap collapse
        root.setOnTouchListener { _, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_OUTSIDE -> {
                    if (expanded) setExpandedLocked(false)
                    true
                }
                MotionEvent.ACTION_DOWN -> {
                    touchDownY = event.rawY
                    false
                }
                MotionEvent.ACTION_UP -> {
                    if (expanded && (touchDownY - event.rawY) > dp(26f)) {
                        setExpandedLocked(false)
                        true
                    } else {
                        false
                    }
                }
                else -> false
            }
        }

        val (cutX, cutY) = detectCutoutAnchor(wm)
        val cfg = readConfig(appCtx)
        val placement = computeCutoutPlacement(
            screenWidthPx = overlayCtx.resources.displayMetrics.widthPixels,
            density = density,
            cutoutCenterXPx = cutX,
            cutoutTopPx = cutY,
            compactWidthDp = cfg.compactWidthDp,
            offsetXDp = cfg.offsetX,
            offsetYDp = cfg.offsetY,
            isExpanded = expanded,
        )

        val windowType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }

        val lp = WindowManager.LayoutParams(
            placement.widthPx,
            placement.heightPx,
            windowType,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS or
                WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = placement.xPx
            y = placement.yPx
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }

        try {
            wm.addView(root, lp)
            islandRoot = root
            layoutParams = lp
            compactContainer = compact
            compactArtView = compactArt
            compactTextView = compactText
            compactSpectrumView = compactSpec
            expandedContainer = exp
            expandedArtView = expArt
            expandedTitleView = expTitle
            expandedArtistView = expArtist
            expandedLyricView = expLyric
            expandedSpectrumView = expSpec
            expandedSeekBar = seekBar
            expandedPosView = posText
            expandedDurView = durText
            expandedFavBtn = favBtn
            expandedPlayBtn = playBtn
        } catch (_: Exception) {
            removeOverlayViewLocked()
        }
    }

    private fun setExpandedLocked(expand: Boolean) {
        if (expanded == expand) {
            if (expand) resetAutoCollapseTimer()
            return
        }
        expanded = expand
        mainHandler.removeCallbacks(autoCollapseRunnable)
        if (expanded) {
            resetAutoCollapseTimer()
        }
        updateLayoutGeometryLocked(animate = true)
    }

    private fun resetAutoCollapseTimer() {
        mainHandler.removeCallbacks(autoCollapseRunnable)
        mainHandler.postDelayed(autoCollapseRunnable, AUTO_COLLAPSE_MS)
    }

    private fun updateLayoutGeometryLocked(animate: Boolean) {
        val ctx = appContext ?: return
        val wm = windowManager ?: return
        val root = islandRoot ?: return
        val lp = layoutParams ?: return
        val bg = islandBgDrawable ?: return
        val density = root.resources.displayMetrics.density
        val cfg = readConfig(ctx)
        val (cutX, cutY) = detectCutoutAnchor(wm)
        val target = computeCutoutPlacement(
            screenWidthPx = root.resources.displayMetrics.widthPixels,
            density = density,
            cutoutCenterXPx = cutX,
            cutoutTopPx = cutY,
            compactWidthDp = cfg.compactWidthDp,
            offsetXDp = cfg.offsetX,
            offsetYDp = cfg.offsetY,
            isExpanded = expanded,
        )

        val startW = lp.width
        val startH = lp.height
        val startX = lp.x
        val startY = lp.y
        val startR = bg.cornerRadius
        val endR = (if (expanded) 34f else 18f) * density

        morphAnimator?.cancel()
        if (!animate) {
            lp.width = target.widthPx
            lp.height = target.heightPx
            lp.x = target.xPx
            lp.y = target.yPx
            bg.cornerRadius = endR
            compactContainer?.visibility = if (expanded) View.GONE else View.VISIBLE
            compactContainer?.alpha = if (expanded) 0f else 1f
            expandedContainer?.visibility = if (expanded) View.VISIBLE else View.GONE
            expandedContainer?.alpha = if (expanded) 1f else 0f
            root.invalidateOutline()
            try {
                wm.updateViewLayout(root, lp)
            } catch (_: Exception) {
            }
            return
        }

        if (expanded) {
            expandedContainer?.visibility = View.VISIBLE
        } else {
            compactContainer?.visibility = View.VISIBLE
        }

        morphAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = if (expanded) 340L else 260L
            interpolator = APPLE_SPRING
            addUpdateListener { anim ->
                val f = anim.animatedValue as Float
                lp.width = (startW + (target.widthPx - startW) * f).roundToInt()
                lp.height = (startH + (target.heightPx - startH) * f).roundToInt()
                lp.x = (startX + (target.xPx - startX) * f).roundToInt()
                lp.y = (startY + (target.yPx - startY) * f).roundToInt()
                bg.cornerRadius = startR + (endR - startR) * f
                if (expanded) {
                    compactContainer?.alpha = (1f - f * 2.2f).coerceIn(0f, 1f)
                    expandedContainer?.alpha = ((f - 0.25f) / 0.75f).coerceIn(0f, 1f)
                } else {
                    expandedContainer?.alpha = (1f - f * 2.4f).coerceIn(0f, 1f)
                    compactContainer?.alpha = ((f - 0.25f) / 0.75f).coerceIn(0f, 1f)
                }
                root.invalidateOutline()
                try {
                    wm.updateViewLayout(root, lp)
                } catch (_: Exception) {
                }
                if (f >= 0.999f) {
                    if (expanded) {
                        compactContainer?.visibility = View.GONE
                    } else {
                        expandedContainer?.visibility = View.GONE
                    }
                }
            }
            start()
        }
    }

    private fun bindSnapshotLocked(snap: DynamicIslandSnapshot) {
        val ctx = appContext ?: return
        val liveCfg = LiveIslandNotificationController.readConfig(ctx)
        val textMode = OemIslandProtocol.sanitizeTextMode(liveCfg.textMode)
        val compactLabel = OemIslandProtocol.formatIslandChipText(
            lyric = snap.lyric,
            title = snap.title,
            textMode = textMode,
            maxChars = 18,
        ).ifEmpty { snap.title.ifBlank { "弥音" } }

        if (compactLabel != lastCompactText) {
            lastCompactText = compactLabel
            compactTextView?.let { tv ->
                tv.animate().cancel()
                tv.alpha = 0.4f
                tv.text = compactLabel
                tv.animate().alpha(1f).setDuration(180L).start()
            }
        }

        if (snap.artwork != null && !snap.artwork.isRecycled) {
            compactArtView?.setImageBitmap(snap.artwork)
            expandedArtView?.setImageBitmap(snap.artwork)
        } else {
            compactArtView?.setImageResource(R.drawable.ic_stat_puretone)
            expandedArtView?.setImageResource(R.drawable.ic_stat_puretone)
        }

        compactSpectrumView?.setAccentColor(snap.accentColor)
        compactSpectrumView?.setPlaying(snap.isPlaying)
        expandedSpectrumView?.setAccentColor(snap.accentColor)
        expandedSpectrumView?.setPlaying(snap.isPlaying)

        expandedTitleView?.text = snap.title.ifBlank { "未知歌曲" }
        expandedArtistView?.text = snap.artist.ifBlank { "弥音 · MELUNE" }
        expandedLyricView?.text = snap.lyric.ifBlank { "音乐终会停止，余音却可以绵延" }
        expandedFavBtn?.text = if (snap.isFavorite) "♥" else "♡"
        expandedFavBtn?.setTextColor(if (snap.isFavorite) 0xFFFF3B5C.toInt() else Color.WHITE)
        expandedPlayBtn?.text = if (snap.isPlaying) "⏸" else "▶"

        if (!seeking) {
            expandedPosView?.text = formatTimestamp(snap.positionMs)
            expandedDurView?.text = formatTimestamp(snap.durationMs)
            val pct = if (snap.durationMs > 0L) {
                ((snap.positionMs.coerceIn(0L, snap.durationMs) * 1000L) / snap.durationMs).toInt()
            } else {
                0
            }
            expandedSeekBar?.progress = pct
        }
    }

    private fun launchAppNowPlaying(context: Context) {
        try {
            val intent = Intent(context, MainActivity::class.java).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                putExtra("openNowPlaying", true)
            }
            context.startActivity(intent)
        } catch (_: Exception) {
        }
    }

    private fun removeOverlayViewLocked() {
        val root = islandRoot
        if (root != null) {
            try {
                windowManager?.removeViewImmediate(root)
            } catch (_: Exception) {
                try {
                    windowManager?.removeView(root)
                } catch (_: Exception) {
                }
            }
        }
        islandRoot = null
        layoutParams = null
        islandBgDrawable = null
        compactContainer = null
        compactArtView = null
        compactTextView = null
        compactSpectrumView = null
        expandedContainer = null
        expandedArtView = null
        expandedTitleView = null
        expandedArtistView = null
        expandedLyricView = null
        expandedSpectrumView = null
        expandedSeekBar = null
        expandedPosView = null
        expandedDurView = null
        expandedFavBtn = null
        expandedPlayBtn = null
        lastCompactText = ""
    }
}
