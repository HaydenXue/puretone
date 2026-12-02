package com.xhd2005.puretone.ui

import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Shader
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.SeekBar
import android.widget.TextView
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import com.xhd2005.puretone.player.EchoPlaybackService
import com.xhd2005.puretone.player.NativeLyricLine
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.abs

/**
 * Native Immersive Lockscreen Multi-Line Lyrics Activity (`SHOW_WHEN_LOCKED`).
 * Renders blurred album art backdrop, top date/clock, smooth multi-line scrolling lyrics,
 * and a frosted glass transport control card without requiring root or OEM SystemUI whitelist.
 */
class LockscreenLyricsActivity : Activity() {

    private val mainHandler = Handler(Looper.getMainLooper())
    private val dateFmt = SimpleDateFormat("M月d日 EEEE", Locale.CHINESE)
    private val timeFmt = SimpleDateFormat("HH:mm", Locale.getDefault())

    private lateinit var bgImageView: ImageView
    private lateinit var dateTextView: TextView
    private lateinit var clockTextView: TextView
    private lateinit var lyricsWallView: LockscreenLyricsWallView
    private lateinit var titleTextView: TextView
    private lateinit var artistTextView: TextView
    private lateinit var elapsedTextView: TextView
    private lateinit var durationTextView: TextView
    private lateinit var seekBar: SeekBar
    private lateinit var playPauseBtn: TextView

    private var lastArtworkRef: Bitmap? = null
    private var blurredArtwork: Bitmap? = null
    private var userScrubbing = false
    private var swipeStartX = 0f
    private var swipeStartY = 0f
    private var lastKnownDurationMs = 0L

    private val unlockReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == Intent.ACTION_USER_PRESENT) {
                finishSilently()
            }
        }
    }

    private val uiTicker = object : Runnable {
        override fun run() {
            refreshFromService()
            mainHandler.postDelayed(this, 100L)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED)
        }
        WindowCompat.setDecorFitsSystemWindows(window, false)
        window.statusBarColor = Color.TRANSPARENT
        window.navigationBarColor = Color.TRANSPARENT

        setContentView(buildContentView())

        ContextCompat.registerReceiver(
            this,
            unlockReceiver,
            IntentFilter(Intent.ACTION_USER_PRESENT),
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        refreshFromService()
    }

    override fun onResume() {
        super.onResume()
        mainHandler.removeCallbacks(uiTicker)
        mainHandler.post(uiTicker)
    }

    override fun onPause() {
        mainHandler.removeCallbacks(uiTicker)
        super.onPause()
    }

    override fun onDestroy() {
        mainHandler.removeCallbacks(uiTicker)
        try {
            unregisterReceiver(unlockReceiver)
        } catch (_: Exception) {
        }
        blurredArtwork?.recycle()
        blurredArtwork = null
        super.onDestroy()
    }

    private fun finishSilently() {
        finish()
        @Suppress("DEPRECATION")
        overridePendingTransition(0, 0)
    }

    private fun dp(v: Float): Int = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_DIP,
        v,
        resources.displayMetrics,
    ).toInt()

    private fun buildContentView(): View {
        val root = FrameLayout(this).apply {
            setBackgroundColor(Color.rgb(16, 18, 26))
        }

        // 1. Blurred Album Artwork Backdrop
        bgImageView = ImageView(this).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
        }
        root.addView(bgImageView)

        // 2. Soft Dark Scrim for guaranteed legibility on bright covers
        val scrim = View(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
            background = GradientDrawable(
                GradientDrawable.Orientation.TOP_BOTTOM,
                intArrayOf(
                    Color.argb(148, 12, 14, 20),
                    Color.argb(102, 12, 14, 20),
                    Color.argb(176, 10, 12, 18),
                ),
            )
        }
        root.addView(scrim)

        // 3. Main Vertical Content Column
        val column = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(dp(20f), dp(54f), dp(20f), dp(34f))
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
        }

        // Top Bar: Date + Clock (centered)
        dateTextView = TextView(this).apply {
            setTextColor(Color.argb(215, 255, 255, 255))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            gravity = Gravity.CENTER
            typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
        }
        clockTextView = TextView(this).apply {
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 52f)
            gravity = Gravity.CENTER
            typeface = Typeface.create("sans-serif-medium", Typeface.BOLD)
            setPadding(0, dp(2f), 0, dp(10f))
        }
        column.addView(dateTextView)
        column.addView(clockTextView)

        // Center: Smooth Multi-Line Scrolling Lyrics Wall
        lyricsWallView = LockscreenLyricsWallView(this).apply {
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                0,
                1f,
            ).apply {
                topMargin = dp(8f)
                bottomMargin = dp(18f)
            }
        }
        column.addView(lyricsWallView)

        // Bottom: Frosted Glass Media Transport Card
        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(18f), dp(16f), dp(18f), dp(16f))
            background = GradientDrawable().apply {
                setColor(Color.argb(108, 24, 28, 40))
                cornerRadius = dp(26f).toFloat()
                setStroke(dp(1f), Color.argb(66, 255, 255, 255))
            }
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            )
        }

        titleTextView = TextView(this).apply {
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 17f)
            typeface = Typeface.create("sans-serif-medium", Typeface.BOLD)
            gravity = Gravity.CENTER
            maxLines = 1
        }
        artistTextView = TextView(this).apply {
            setTextColor(Color.argb(190, 255, 255, 255))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            gravity = Gravity.CENTER
            maxLines = 1
            setPadding(0, dp(3f), 0, dp(12f))
        }
        card.addView(titleTextView)
        card.addView(artistTextView)

        // Progress Row: 01:46 [======] 04:15
        val progressRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            )
        }
        elapsedTextView = TextView(this).apply {
            text = "00:00"
            setTextColor(Color.argb(185, 255, 255, 255))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f)
            minWidth = dp(40f)
        }
        seekBar = SeekBar(this).apply {
            max = 1000
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(sb: SeekBar?, progress: Int, fromUser: Boolean) {
                    if (fromUser && lastKnownDurationMs > 0L) {
                        val previewMs = (lastKnownDurationMs * progress) / 1000L
                        elapsedTextView.text = formatMmSs(previewMs)
                    }
                }

                override fun onStartTrackingTouch(sb: SeekBar?) {
                    userScrubbing = true
                }

                override fun onStopTrackingTouch(sb: SeekBar?) {
                    userScrubbing = false
                    if (lastKnownDurationMs > 0L && sb != null) {
                        val targetMs = (lastKnownDurationMs * sb.progress) / 1000L
                        EchoPlaybackService.activeService?.seekTo(targetMs)
                    }
                }
            })
        }
        durationTextView = TextView(this).apply {
            text = "00:00"
            setTextColor(Color.argb(185, 255, 255, 255))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f)
            gravity = Gravity.END
            minWidth = dp(40f)
        }
        progressRow.addView(elapsedTextView)
        progressRow.addView(seekBar)
        progressRow.addView(durationTextView)
        card.addView(progressRow)

        // Transport Buttons Row
        val controlsRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            setPadding(0, dp(10f), 0, dp(2f))
        }
        val prevBtn = TextView(this).apply {
            text = "⏮"
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 22f)
            gravity = Gravity.CENTER
            setPadding(dp(22f), dp(10f), dp(22f), dp(10f))
            setOnClickListener { EchoPlaybackService.activeService?.handleWidgetPrev() }
        }
        playPauseBtn = TextView(this).apply {
            text = "⏸"
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 24f)
            gravity = Gravity.CENTER
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.argb(66, 255, 255, 255))
            }
            layoutParams = LinearLayout.LayoutParams(dp(56f), dp(56f)).apply {
                marginStart = dp(18f)
                marginEnd = dp(18f)
            }
            setOnClickListener { EchoPlaybackService.activeService?.handleWidgetTogglePlay() }
        }
        val nextBtn = TextView(this).apply {
            text = "⏭"
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 22f)
            gravity = Gravity.CENTER
            setPadding(dp(22f), dp(10f), dp(22f), dp(10f))
            setOnClickListener { EchoPlaybackService.activeService?.handleWidgetNext() }
        }
        controlsRow.addView(prevBtn)
        controlsRow.addView(playPauseBtn)
        controlsRow.addView(nextBtn)
        card.addView(controlsRow)

        column.addView(card)
        root.addView(column)

        // Top-right Close / Dismiss Pill
        val closeBtn = TextView(this).apply {
            text = "关闭"
            setTextColor(Color.argb(215, 255, 255, 255))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
            setPadding(dp(12f), dp(6f), dp(12f), dp(6f))
            background = GradientDrawable().apply {
                setColor(Color.argb(80, 0, 0, 0))
                cornerRadius = dp(16f).toFloat()
            }
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.TOP or Gravity.END,
            ).apply {
                topMargin = dp(46f)
                marginEnd = dp(18f)
            }
            setOnClickListener { finishSilently() }
        }
        root.addView(closeBtn)

        // Right-swipe gesture anywhere on lyrics/background dismisses lockscreen page
        root.setOnTouchListener { _, ev ->
            when (ev.action) {
                MotionEvent.ACTION_DOWN -> {
                    swipeStartX = ev.rawX
                    swipeStartY = ev.rawY
                    false
                }
                MotionEvent.ACTION_UP -> {
                    val dx = ev.rawX - swipeStartX
                    val dy = ev.rawY - swipeStartY
                    if (dx > dp(96f) && abs(dy) < dp(72f)) {
                        finishSilently()
                        true
                    } else {
                        false
                    }
                }
                else -> false
            }
        }

        return root
    }

    private fun refreshFromService() {
        val now = Date()
        dateTextView.text = dateFmt.format(now)
        clockTextView.text = timeFmt.format(now)

        val svc = EchoPlaybackService.activeService
        val snap = svc?.buildLockscreenLyricsSnapshot()
        if (snap == null) {
            return
        }

        titleTextView.text = snap.title.ifBlank { "MELUNE" }
        artistTextView.text = snap.artist.ifBlank { "轻享纯音" }
        playPauseBtn.text = if (snap.isPlaying) "⏸" else "▶"

        lastKnownDurationMs = snap.durationMs.coerceAtLeast(0L)
        durationTextView.text = formatMmSs(lastKnownDurationMs)
        if (!userScrubbing) {
            elapsedTextView.text = formatMmSs(snap.positionMs)
            val ratio = if (lastKnownDurationMs > 0L) {
                ((snap.positionMs * 1000L) / lastKnownDurationMs).toInt().coerceIn(0, 1000)
            } else {
                0
            }
            seekBar.progress = ratio
        }

        if (snap.artworkBitmap !== lastArtworkRef) {
            lastArtworkRef = snap.artworkBitmap
            blurredArtwork?.recycle()
            blurredArtwork = snap.artworkBitmap?.let { createSoftBlurredBitmap(it) }
            if (blurredArtwork != null) {
                bgImageView.setImageBitmap(blurredArtwork)
            } else {
                bgImageView.setImageDrawable(null)
            }
        }

        lyricsWallView.updateState(
            lines = snap.timeline,
            positionMs = snap.positionMs + snap.offsetMs,
            showTranslation = snap.showTranslation,
        )
    }

    companion object {
        fun formatMmSs(ms: Long): String {
            val totalSec = (ms / 1000L).coerceAtLeast(0L)
            val m = totalSec / 60L
            val s = totalSec % 60L
            return String.format(Locale.US, "%02d:%02d", m, s)
        }

        /**
         * Fast box-blur on a downscaled copy (zero RenderScript deprecation, instant <6ms on any Android GPU/CPU).
         */
        private fun createSoftBlurredBitmap(src: Bitmap): Bitmap? {
            return try {
                val w = 72
                val h = ((src.height.toFloat() / src.width.coerceAtLeast(1)) * w).toInt().coerceIn(54, 128)
                val scaled = Bitmap.createScaledBitmap(src, w, h, true)
                val pix = IntArray(w * h)
                scaled.getPixels(pix, 0, w, 0, 0, w, h)
                val tmp = IntArray(w * h)
                val radius = 5
                repeat(2) {
                    // Horizontal pass
                    for (y in 0 until h) {
                        val row = y * w
                        for (x in 0 until w) {
                            var rSum = 0
                            var gSum = 0
                            var bSum = 0
                            var cnt = 0
                            for (dx in -radius..radius) {
                                val nx = (x + dx).coerceIn(0, w - 1)
                                val c = pix[row + nx]
                                rSum += (c shr 16) and 0xFF
                                gSum += (c shr 8) and 0xFF
                                bSum += c and 0xFF
                                cnt++
                            }
                            tmp[row + x] = Color.rgb(rSum / cnt, gSum / cnt, bSum / cnt)
                        }
                    }
                    // Vertical pass
                    for (x in 0 until w) {
                        for (y in 0 until h) {
                            var rSum = 0
                            var gSum = 0
                            var bSum = 0
                            var cnt = 0
                            for (dy in -radius..radius) {
                                val ny = (y + dy).coerceIn(0, h - 1)
                                val c = tmp[ny * w + x]
                                rSum += (c shr 16) and 0xFF
                                gSum += (c shr 8) and 0xFF
                                bSum += c and 0xFF
                                cnt++
                            }
                            pix[y * w + x] = Color.rgb(rSum / cnt, gSum / cnt, bSum / cnt)
                        }
                    }
                }
                val out = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
                out.setPixels(pix, 0, w, 0, 0, w, h)
                if (scaled !== src) scaled.recycle()
                out
            } catch (_: Exception) {
                null
            }
        }
    }
}

/**
 * Custom Canvas multi-line scrolling lyrics renderer matching the blurred lockscreen reference:
 * highlights active line in crisp large bold white with surrounding lines softly tapered in opacity.
 */
private class LockscreenLyricsWallView(context: Context) : View(context) {
    private var lines: List<NativeLyricLine> = emptyList()
    private var activeIdx: Int = -1
    private var showTranslation: Boolean = true

    private val density = resources.displayMetrics.density
    private val activePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        textSize = 25f * density
        typeface = Typeface.create("sans-serif-medium", Typeface.BOLD)
    }
    private val transPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.argb(200, 255, 255, 255)
        textSize = 15f * density
    }
    private val inactivePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.argb(128, 255, 255, 255)
        textSize = 18.5f * density
        typeface = Typeface.create("sans-serif", Typeface.NORMAL)
    }
    private val emptyPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.argb(150, 255, 255, 255)
        textSize = 16f * density
        textAlign = Paint.Align.CENTER
    }

    fun updateState(lines: List<NativeLyricLine>, positionMs: Long, showTranslation: Boolean) {
        val nextIdx = findActiveIndex(lines, positionMs)
        val changed = this.lines !== lines || this.activeIdx != nextIdx || this.showTranslation != showTranslation
        this.lines = lines
        this.activeIdx = nextIdx
        this.showTranslation = showTranslation
        if (changed) {
            invalidate()
        }
    }

    private fun findActiveIndex(list: List<NativeLyricLine>, posMs: Long): Int {
        if (list.isEmpty()) return -1
        var lo = 0
        var hi = list.lastIndex
        var ans = 0
        while (lo <= hi) {
            val mid = (lo + hi) ushr 1
            if (list[mid].startMs <= posMs + 140L) {
                ans = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return ans
    }

    private fun makeLayout(text: String, paint: TextPaint, widthPx: Int): StaticLayout {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            StaticLayout.Builder.obtain(text, 0, text.length, paint, widthPx.coerceAtLeast(60))
                .setAlignment(Layout.Alignment.ALIGN_CENTER)
                .setLineSpacing(4f * density, 1.0f)
                .setIncludePad(false)
                .build()
        } else {
            @Suppress("DEPRECATION")
            StaticLayout(text, paint, widthPx.coerceAtLeast(60), Layout.Alignment.ALIGN_CENTER, 1.0f, 4f * density, false)
        }
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val w = width
        val h = height
        if (w <= 0 || h <= 0) return

        val contentW = (w - (28f * density)).toInt().coerceAtLeast(100)
        val padX = (w - contentW) / 2f

        if (lines.isEmpty()) {
            canvas.drawText("暂无滚动歌词", w / 2f, h * 0.45f, emptyPaint)
            return
        }

        val cur = activeIdx.coerceIn(0, lines.lastIndex)
        val curLine = lines[cur]
        val activeLayout = makeLayout(curLine.text.ifBlank { "♪" }, activePaint, contentW)
        val transLayout = if (showTranslation && curLine.translation.isNotBlank()) {
            makeLayout(curLine.translation, transPaint, contentW)
        } else {
            null
        }

        val activeTop = h * 0.24f
        val lineGap = 18f * density

        // Draw 1 line above active line (faded)
        if (cur - 1 >= 0) {
            inactivePaint.alpha = 95
            val prevLayout = makeLayout(lines[cur - 1].text, inactivePaint, contentW)
            val prevTop = activeTop - lineGap - prevLayout.height
            if (prevTop + prevLayout.height > 0f) {
                canvas.save()
                canvas.translate(padX, prevTop)
                prevLayout.draw(canvas)
                canvas.restore()
            }
        }

        // Draw Active Line (bright crisp white)
        canvas.save()
        canvas.translate(padX, activeTop)
        activeLayout.draw(canvas)
        canvas.restore()

        var cursorY = activeTop + activeLayout.height
        if (transLayout != null) {
            cursorY += 8f * density
            canvas.save()
            canvas.translate(padX, cursorY)
            transLayout.draw(canvas)
            canvas.restore()
            cursorY += transLayout.height
        }

        // Draw up to 4 upcoming lines below with graceful opacity fade
        val alphas = intArrayOf(145, 118, 92, 66)
        for (offset in 1..4) {
            val idx = cur + offset
            if (idx > lines.lastIndex) break
            val nextText = lines[idx].text.trim()
            if (nextText.isEmpty()) continue
            cursorY += lineGap
            inactivePaint.alpha = alphas[(offset - 1).coerceAtMost(alphas.lastIndex)]
            val layout = makeLayout(nextText, inactivePaint, contentW)
            if (cursorY + layout.height > h) break
            canvas.save()
            canvas.translate(padX, cursorY)
            layout.draw(canvas)
            canvas.restore()
            cursorY += layout.height
        }
    }
}
