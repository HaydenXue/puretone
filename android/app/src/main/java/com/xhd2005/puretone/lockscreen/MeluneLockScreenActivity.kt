package com.xhd2005.puretone.lockscreen

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Outline
import android.graphics.Paint
import android.graphics.RadialGradient
import android.graphics.Shader
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewOutlineProvider
import android.view.WindowManager
import android.view.animation.DecelerateInterpolator
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.SeekBar
import android.widget.TextView
import androidx.appcompat.app.AppCompatActivity
import androidx.core.content.ContextCompat
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import com.xhd2005.puretone.R
import com.xhd2005.puretone.player.EchoPlaybackService
import com.xhd2005.puretone.player.LockScreenStateListener
import com.xhd2005.puretone.player.LockScreenStateSnapshot
import com.xhd2005.puretone.plugins.EchoSystemPlugin
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Pure-native hardware-accelerated full-screen editorial lock screen for MELUNE (弥音).
 * Zero WebView overhead, 0ms instant wake, cover-derived atmospheric gradient, editorial clock,
 * independent dual-line synced lyrics, interactive scrubber, 5-button Liquid Glass controls,
 * and smooth 1:1 finger-tracked swipe-up / swipe-right to unlock.
 */
class MeluneLockScreenActivity : AppCompatActivity(), LockScreenStateListener {

    private lateinit var rootContainer: FrameLayout
    private lateinit var backdropView: FluidLockBackdropView
    private lateinit var contentColumn: LinearLayout
    private lateinit var clockView: TextView
    private lateinit var dateView: TextView
    private lateinit var coverFrame: FrameLayout
    private lateinit var coverImage: ImageView
    private lateinit var titleView: TextView
    private lateinit var artistView: TextView
    private lateinit var lyricCurrentView: TextView
    private lateinit var lyricNextView: TextView
    private lateinit var seekBar: SeekBar
    private lateinit var elapsedView: TextView
    private lateinit var remainingView: TextView
    private lateinit var btnPlayMode: ImageButton
    private lateinit var btnPrev: ImageButton
    private lateinit var btnPlayPause: ImageButton
    private lateinit var btnNext: ImageButton
    private lateinit var btnHeart: ImageButton
    private lateinit var unlockHintRow: LinearLayout

    private var isPreviewMode: Boolean = false
    private var isScrubbing: Boolean = false
    private var lastDurationMs: Long = 0L
    private var lastArtworkRef: Bitmap? = null
    private var lastLyricCurrent: String = ""
    private var lastPlayingState: Boolean? = null

    // Swipe-to-unlock gesture state
    private var touchSlop: Int = 24
    private var dragStartX: Float = 0f
    private var dragStartY: Float = 0f
    private var dragMode: Int = DRAG_NONE // 0=none, 1=vertical-up, 2=horizontal-right
    private var velocityTracker: VelocityTracker? = null
    private var isDismissing: Boolean = false
    private var receiversRegistered: Boolean = false

    private val systemEventReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                Intent.ACTION_TIME_TICK,
                Intent.ACTION_TIME_CHANGED,
                Intent.ACTION_TIMEZONE_CHANGED,
                -> updateClockAndDate()
                Intent.ACTION_USER_PRESENT -> {
                    if (!isPreviewMode) {
                        finishSilently()
                    }
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        isPreviewMode = intent?.getBooleanExtra(EXTRA_PREVIEW, false) == true
        touchSlop = ViewConfiguration.get(this).scaledTouchSlop

        configureLockScreenWindow()
        buildUi()
        updateClockAndDate()
        bindInitialState()
        registerSystemReceivers()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        isPreviewMode = intent.getBooleanExtra(EXTRA_PREVIEW, false)
        bindInitialState()
    }

    override fun onStart() {
        super.onStart()
        EchoPlaybackService.addLockScreenListener(this)
        bindInitialState()
        updateClockAndDate()
    }

    override fun onStop() {
        EchoPlaybackService.removeLockScreenListener(this)
        super.onStop()
    }

    override fun onDestroy() {
        EchoPlaybackService.removeLockScreenListener(this)
        if (receiversRegistered) {
            try {
                unregisterReceiver(systemEventReceiver)
            } catch (_: Exception) {
            }
            receiversRegistered = false
        }
        velocityTracker?.recycle()
        velocityTracker = null
        super.onDestroy()
    }

    private fun configureLockScreenWindow() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED)
        }
        WindowCompat.setDecorFitsSystemWindows(window, false)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val lp = window.attributes
            lp.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            window.attributes = lp
        }
        val controller = WindowCompat.getInsetsController(window, window.decorView)
        controller.isAppearanceLightStatusBars = false
        controller.isAppearanceLightNavigationBars = false
    }

    private fun registerSystemReceivers() {
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_TIME_TICK)
            addAction(Intent.ACTION_TIME_CHANGED)
            addAction(Intent.ACTION_TIMEZONE_CHANGED)
            addAction(Intent.ACTION_USER_PRESENT)
        }
        ContextCompat.registerReceiver(this, systemEventReceiver, filter, ContextCompat.RECEIVER_NOT_EXPORTED)
        receiversRegistered = true
    }

    private fun dp(value: Float): Int {
        return TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value, resources.displayMetrics).roundToInt()
    }

    private fun buildUi() {
        rootContainer = FrameLayout(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            )
            setBackgroundColor(Color.TRANSPARENT)
        }

        backdropView = FluidLockBackdropView(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            )
        }
        rootContainer.addView(backdropView)

        contentColumn = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            )
            setPadding(dp(26f), dp(42f), dp(26f), dp(24f))
        }
        rootContainer.addView(contentColumn)

        // Apply exact safe-area insets for notches and gesture bar
        ViewCompat.setOnApplyWindowInsetsListener(rootContainer) { _, insets ->
            val bars = insets.getInsets(
                WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout(),
            )
            contentColumn.setPadding(
                dp(26f) + bars.left,
                dp(22f) + bars.top,
                dp(26f) + bars.right,
                dp(18f) + bars.bottom,
            )
            insets
        }

        // Top Bar (Preview Badge when launched from Settings)
        if (isPreviewMode) {
            val previewRow = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ).apply {
                    bottomMargin = dp(6f)
                }
            }
            val badge = TextView(this).apply {
                text = "锁屏预览 · 滑动或轻点退出"
                setTextColor(Color.argb(235, 255, 255, 255))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
                typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
                setPadding(dp(14f), dp(6f), dp(14f), dp(6f))
                background = GradientDrawable().apply {
                    cornerRadius = dp(999f).toFloat()
                    setColor(Color.argb(56, 255, 255, 255))
                    setStroke(dp(0.75f).coerceAtLeast(1), Color.argb(66, 255, 255, 255))
                }
                setOnClickListener {
                    performHaptic(HapticFeedbackConstants.KEYBOARD_TAP)
                    dismissWithAnimation(upward = true)
                }
            }
            previewRow.addView(badge)
            contentColumn.addView(previewRow)
        }

        // Editorial Clock + Date Header
        clockView = TextView(this).apply {
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 62f)
            typeface = Typeface.create("sans-serif-thin", Typeface.NORMAL)
            letterSpacing = -0.02f
            fontFeatureSettings = "tnum"
            includeFontPadding = false
            gravity = Gravity.CENTER
            setShadowLayer(16f, 0f, 4f, Color.argb(72, 0, 0, 0))
        }
        contentColumn.addView(clockView)

        dateView = TextView(this).apply {
            setTextColor(Color.argb(200, 255, 255, 255))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
            typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = dp(4f)
            }
        }
        contentColumn.addView(dateView)

        // Flexible Centerpiece: Album Artwork + Track Meta + Dual-Line Synced Lyrics
        val centerSpacerTop = View(this).apply {
            layoutParams = LinearLayout.LayoutParams(1, 0, 0.7f)
        }
        contentColumn.addView(centerSpacerTop)

        val screenH = resources.displayMetrics.heightPixels
        val coverSizePx = min(dp(228f), (screenH * 0.27f).roundToInt().coerceAtLeast(dp(168f)))
        coverFrame = FrameLayout(this).apply {
            layoutParams = LinearLayout.LayoutParams(coverSizePx, coverSizePx)
            elevation = dp(18f).toFloat()
            outlineProvider = object : ViewOutlineProvider() {
                override fun getOutline(view: View, outline: Outline) {
                    outline.setRoundRect(0, 0, view.width, view.height, dp(22f).toFloat())
                }
            }
            clipToOutline = true
            background = GradientDrawable().apply {
                cornerRadius = dp(22f).toFloat()
                setColor(Color.argb(38, 255, 255, 255))
            }
        }
        coverImage = ImageView(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            )
            scaleType = ImageView.ScaleType.CENTER_CROP
            setImageResource(R.mipmap.ic_launcher_melune)
        }
        coverFrame.addView(coverImage)
        contentColumn.addView(coverFrame)

        titleView = TextView(this).apply {
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 20f)
            typeface = Typeface.create("sans-serif-medium", Typeface.BOLD)
            gravity = Gravity.CENTER
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = dp(20f)
            }
        }
        contentColumn.addView(titleView)

        artistView = TextView(this).apply {
            setTextColor(Color.argb(182, 255, 255, 255))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
            typeface = Typeface.create("sans-serif", Typeface.NORMAL)
            gravity = Gravity.CENTER
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = dp(4f)
            }
        }
        contentColumn.addView(artistView)

        // Independent Dual-Line Synced Lyrics Container
        val lyricBox = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = dp(18f)
            }
            minimumHeight = dp(58f)
        }

        lyricCurrentView = TextView(this).apply {
            setTextColor(Color.argb(245, 255, 255, 255))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15.5f)
            typeface = Typeface.create("sans-serif-medium", Typeface.BOLD)
            gravity = Gravity.CENTER
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
            setLineSpacing(dp(2f).toFloat(), 1.1f)
        }
        lyricBox.addView(lyricCurrentView)

        lyricNextView = TextView(this).apply {
            setTextColor(Color.argb(135, 255, 255, 255))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
            typeface = Typeface.create("sans-serif", Typeface.NORMAL)
            gravity = Gravity.CENTER
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = dp(5f)
            }
        }
        lyricBox.addView(lyricNextView)
        contentColumn.addView(lyricBox)

        val centerSpacerBottom = View(this).apply {
            layoutParams = LinearLayout.LayoutParams(1, 0, 1f)
        }
        contentColumn.addView(centerSpacerBottom)

        // Interactive Scrubber + Timestamps
        seekBar = SeekBar(this).apply {
            max = 1000
            progress = 0
            splitTrack = false
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            )
            progressTintList = android.content.res.ColorStateList.valueOf(Color.WHITE)
            progressBackgroundTintList = android.content.res.ColorStateList.valueOf(Color.argb(72, 255, 255, 255))
            thumbTintList = android.content.res.ColorStateList.valueOf(Color.WHITE)
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(sb: SeekBar?, progress: Int, fromUser: Boolean) {
                    if (fromUser && lastDurationMs > 0L) {
                        val pos = (lastDurationMs * progress) / 1000L
                        elapsedView.text = formatDuration(pos)
                        remainingView.text = "-${formatDuration((lastDurationMs - pos).coerceAtLeast(0L))}"
                    }
                }

                override fun onStartTrackingTouch(sb: SeekBar?) {
                    isScrubbing = true
                    performHaptic(HapticFeedbackConstants.CLOCK_TICK)
                }

                override fun onStopTrackingTouch(sb: SeekBar?) {
                    isScrubbing = false
                    val dur = lastDurationMs
                    val prog = sb?.progress ?: 0
                    if (dur > 0L) {
                        val targetMs = (dur * prog) / 1000L
                        EchoPlaybackService.activeService?.seekTo(targetMs)
                    }
                }
            })
        }
        contentColumn.addView(seekBar)

        val timeRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = dp(2f)
                bottomMargin = dp(14f)
            }
        }
        elapsedView = TextView(this).apply {
            text = "0:00"
            setTextColor(Color.argb(165, 255, 255, 255))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
            fontFeatureSettings = "tnum"
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
        }
        remainingView = TextView(this).apply {
            text = "-0:00"
            setTextColor(Color.argb(165, 255, 255, 255))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
            fontFeatureSettings = "tnum"
            gravity = Gravity.END
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
        }
        timeRow.addView(elapsedView)
        timeRow.addView(remainingView)
        contentColumn.addView(timeRow)

        // 5-Button Liquid Glass Transport Deck
        val transportRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                bottomMargin = dp(22f)
            }
        }

        btnPlayMode = makeGlassIconButton(dp(44f), dp(21f), R.drawable.ic_ls_repeat_all, false) {
            performHaptic(HapticFeedbackConstants.CLOCK_TICK)
            EchoPlaybackService.activeService?.handleLockScreenCyclePlayMode()
        }
        btnPrev = makeGlassIconButton(dp(50f), dp(26f), R.drawable.ic_widget_prev, false) {
            performHaptic(HapticFeedbackConstants.KEYBOARD_TAP)
            EchoPlaybackService.activeService?.handleWidgetPrev()
        }
        btnPlayPause = makeGlassIconButton(dp(64f), dp(30f), R.drawable.ic_widget_play, true) {
            performHaptic(HapticFeedbackConstants.KEYBOARD_TAP)
            EchoPlaybackService.activeService?.handleWidgetTogglePlay()
        }
        btnNext = makeGlassIconButton(dp(50f), dp(26f), R.drawable.ic_widget_next, false) {
            performHaptic(HapticFeedbackConstants.KEYBOARD_TAP)
            EchoPlaybackService.activeService?.handleWidgetNext()
        }
        btnHeart = makeGlassIconButton(dp(44f), dp(22f), R.drawable.ic_widget_heart, false) {
            performHaptic(HapticFeedbackConstants.CLOCK_TICK)
            EchoPlaybackService.activeService?.handleWidgetToggleFav()
        }

        fun addTransportButton(btn: View, weight: Float = 1f) {
            val holder = FrameLayout(this).apply {
                layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, weight)
            }
            holder.addView(
                btn,
                FrameLayout.LayoutParams(btn.layoutParams.width, btn.layoutParams.height, Gravity.CENTER),
            )
            transportRow.addView(holder)
        }

        addTransportButton(btnPlayMode, 0.9f)
        addTransportButton(btnPrev, 1f)
        addTransportButton(btnPlayPause, 1.3f)
        addTransportButton(btnNext, 1f)
        addTransportButton(btnHeart, 0.9f)
        contentColumn.addView(transportRow)

        // Bottom Swipe-to-Unlock Affordance
        unlockHintRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            )
            setPadding(dp(12f), dp(4f), dp(12f), dp(4f))
        }
        val chevron = ImageView(this).apply {
            setImageResource(R.drawable.ic_ls_chevron_up)
            layoutParams = LinearLayout.LayoutParams(dp(16f), dp(16f)).apply {
                marginEnd = dp(4f)
            }
        }
        val hintText = TextView(this).apply {
            text = "向上或向右滑动解锁"
            setTextColor(Color.argb(156, 255, 255, 255))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
        }
        unlockHintRow.addView(chevron)
        unlockHintRow.addView(hintText)
        contentColumn.addView(unlockHintRow)

        setContentView(rootContainer)
    }

    private fun makeGlassIconButton(
        sizePx: Int,
        iconSizePx: Int,
        iconRes: Int,
        primary: Boolean,
        onClick: () -> Unit,
    ): ImageButton {
        val pad = ((sizePx - iconSizePx) / 2).coerceAtLeast(dp(6f))
        return ImageButton(this).apply {
            layoutParams = LinearLayout.LayoutParams(sizePx, sizePx)
            setImageResource(iconRes)
            scaleType = ImageView.ScaleType.FIT_CENTER
            setPadding(pad, pad, pad, pad)
            if (primary) {
                background = GradientDrawable().apply {
                    shape = GradientDrawable.OVAL
                    setColor(Color.argb(242, 255, 255, 255))
                }
                setColorFilter(Color.rgb(16, 23, 42))
                elevation = dp(8f).toFloat()
            } else {
                background = GradientDrawable().apply {
                    shape = GradientDrawable.OVAL
                    setColor(Color.argb(28, 255, 255, 255))
                    setStroke(dp(0.5f).coerceAtLeast(1), Color.argb(42, 255, 255, 255))
                }
                setColorFilter(Color.WHITE)
            }
            setOnClickListener {
                animate().scaleX(0.90f).scaleY(0.90f).setDuration(80L).withEndAction {
                    animate().scaleX(1f).scaleY(1f).setDuration(140L).start()
                }.start()
                onClick()
            }
        }
    }

    private fun performHaptic(constant: Int) {
        if (!EchoSystemPlugin.isHapticsEnabled(applicationContext)) return
        try {
            @Suppress("DEPRECATION")
            rootContainer.performHapticFeedback(constant, HapticFeedbackConstants.FLAG_IGNORE_GLOBAL_SETTING)
        } catch (_: Exception) {
        }
    }

    private fun bindInitialState() {
        val snap = EchoPlaybackService.activeService?.buildLockScreenSnapshot()
        if (snap != null) {
            applySnapshot(snap)
        } else {
            titleView.text = getString(R.string.app_name)
            artistView.text = "音乐终会停止，余音却可以绵延。"
            lyricCurrentView.text = ""
            lyricNextView.text = ""
        }
    }

    override fun onLockScreenStateChanged(snapshot: LockScreenStateSnapshot) {
        runOnUiThread {
            if (!isFinishing && !isDestroyed) {
                applySnapshot(snapshot)
            }
        }
    }

    private fun applySnapshot(s: LockScreenStateSnapshot) {
        titleView.text = s.title.ifBlank { getString(R.string.app_name) }
        artistView.text = s.artist.ifBlank { "MELUNE" }
        backdropView.setAccentColor(s.accentColor)

        if (s.artwork !== lastArtworkRef) {
            lastArtworkRef = s.artwork
            if (s.artwork != null && !s.artwork.isRecycled) {
                coverImage.setImageBitmap(s.artwork)
            } else {
                coverImage.setImageResource(R.mipmap.ic_launcher_melune)
            }
        }

        if (lastPlayingState != s.isPlaying) {
            lastPlayingState = s.isPlaying
            btnPlayPause.setImageResource(
                if (s.isPlaying) R.drawable.ic_widget_pause else R.drawable.ic_widget_play,
            )
            val targetScale = if (s.isPlaying) 1.0f else 0.90f
            coverFrame.animate()
                .scaleX(targetScale)
                .scaleY(targetScale)
                .setDuration(300L)
                .setInterpolator(DecelerateInterpolator())
                .start()
        }

        // Play Mode dynamic icon
        val modeIcon = when (s.playMode) {
            "shuffle" -> R.drawable.ic_ls_shuffle
            "repeat-one" -> R.drawable.ic_ls_repeat_one
            else -> R.drawable.ic_ls_repeat_all
        }
        btnPlayMode.setImageResource(modeIcon)

        // Heart dynamic icon & tint
        if (s.isFavorite) {
            btnHeart.setImageResource(R.drawable.ic_widget_heart_filled)
            btnHeart.setColorFilter(Color.rgb(255, 55, 95))
        } else {
            btnHeart.setImageResource(R.drawable.ic_widget_heart)
            btnHeart.setColorFilter(Color.WHITE)
        }

        // Independent Dual-Line Synced Lyrics
        val curLyric = s.lyricCurrent.trim()
        if (curLyric != lastLyricCurrent) {
            lastLyricCurrent = curLyric
            lyricCurrentView.animate().cancel()
            lyricCurrentView.alpha = 0.55f
            lyricCurrentView.text = curLyric
            lyricCurrentView.animate().alpha(1f).setDuration(220L).start()
        }
        lyricNextView.text = s.lyricNext.trim()

        // Progress Scrubber
        lastDurationMs = s.durationMs.coerceAtLeast(0L)
        if (!isScrubbing) {
            val dur = lastDurationMs
            val pos = s.positionMs.coerceIn(0L, if (dur > 0L) dur else Long.MAX_VALUE)
            elapsedView.text = formatDuration(pos)
            remainingView.text = "-${formatDuration((dur - pos).coerceAtLeast(0L))}"
            seekBar.progress = if (dur > 0L) ((pos * 1000L) / dur).toInt().coerceIn(0, 1000) else 0
        }
    }

    private fun updateClockAndDate() {
        val now = Date()
        clockView.text = SimpleDateFormat("HH:mm", Locale.getDefault()).format(now)
        val locale = Locale.getDefault()
        val datePattern = if (locale.language.startsWith("zh")) "M月d日 · EEEE" else "EEEE, MMM d"
        dateView.text = SimpleDateFormat(datePattern, locale).format(now)
    }

    private fun isTouchInsideView(ev: MotionEvent, target: View): Boolean {
        val loc = IntArray(2)
        target.getLocationOnScreen(loc)
        val x = ev.rawX
        val y = ev.rawY
        return x >= loc[0] && x <= loc[0] + target.width && y >= loc[1] && y <= loc[1] + target.height
    }

    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        if (isDismissing) return true
        // Let SeekBar scrubbing pass untouched without stealing horizontal drag
        if (ev.actionMasked == MotionEvent.ACTION_DOWN && isTouchInsideView(ev, seekBar)) {
            dragMode = DRAG_NONE
            return super.dispatchTouchEvent(ev)
        }

        when (ev.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                dragStartX = ev.rawX
                dragStartY = ev.rawY
                dragMode = DRAG_NONE
                velocityTracker?.recycle()
                velocityTracker = VelocityTracker.obtain()?.apply { addMovement(ev) }
            }
            MotionEvent.ACTION_MOVE -> {
                velocityTracker?.addMovement(ev)
                val dx = ev.rawX - dragStartX
                val dy = ev.rawY - dragStartY
                if (dragMode == DRAG_NONE && !isScrubbing) {
                    if (dy < -touchSlop * 1.4f && abs(dy) > abs(dx) * 1.25f) {
                        dragMode = DRAG_UP
                        val cancel = MotionEvent.obtain(ev).apply { action = MotionEvent.ACTION_CANCEL }
                        super.dispatchTouchEvent(cancel)
                        cancel.recycle()
                    } else if (dx > touchSlop * 1.4f && abs(dx) > abs(dy) * 1.25f) {
                        dragMode = DRAG_RIGHT
                        val cancel = MotionEvent.obtain(ev).apply { action = MotionEvent.ACTION_CANCEL }
                        super.dispatchTouchEvent(cancel)
                        cancel.recycle()
                    }
                }
                if (dragMode == DRAG_UP) {
                    val ty = min(0f, dy)
                    val ratio = (abs(ty) / max(1, rootContainer.height)).coerceIn(0f, 1f)
                    rootContainer.translationY = ty
                    rootContainer.alpha = (1f - ratio * 0.78f).coerceIn(0.2f, 1f)
                    return true
                } else if (dragMode == DRAG_RIGHT) {
                    val tx = max(0f, dx)
                    val ratio = (tx / max(1, rootContainer.width)).coerceIn(0f, 1f)
                    rootContainer.translationX = tx
                    rootContainer.alpha = (1f - ratio * 0.78f).coerceIn(0.2f, 1f)
                    return true
                }
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                if (dragMode != DRAG_NONE) {
                    velocityTracker?.addMovement(ev)
                    velocityTracker?.computeCurrentVelocity(1000)
                    val vx = velocityTracker?.xVelocity ?: 0f
                    val vy = velocityTracker?.yVelocity ?: 0f
                    velocityTracker?.recycle()
                    velocityTracker = null

                    val dismissUp = dragMode == DRAG_UP && (
                        abs(rootContainer.translationY) > rootContainer.height * 0.20f || vy < -1100f
                        )
                    val dismissRight = dragMode == DRAG_RIGHT && (
                        rootContainer.translationX > rootContainer.width * 0.24f || vx > 1100f
                        )

                    if (dismissUp) {
                        dismissWithAnimation(upward = true)
                    } else if (dismissRight) {
                        dismissWithAnimation(upward = false)
                    } else {
                        rootContainer.animate()
                            .translationX(0f)
                            .translationY(0f)
                            .alpha(1f)
                            .setDuration(220L)
                            .setInterpolator(DecelerateInterpolator())
                            .start()
                    }
                    dragMode = DRAG_NONE
                    return true
                }
                velocityTracker?.recycle()
                velocityTracker = null
            }
        }
        return super.dispatchTouchEvent(ev)
    }

    private fun dismissWithAnimation(upward: Boolean) {
        if (isDismissing) return
        isDismissing = true
        performHaptic(HapticFeedbackConstants.CLOCK_TICK)
        val anim = rootContainer.animate()
            .alpha(0f)
            .setDuration(190L)
            .setInterpolator(DecelerateInterpolator())
        if (upward) {
            anim.translationY(-rootContainer.height * 0.42f)
        } else {
            anim.translationX(rootContainer.width * 0.52f)
        }
        anim.withEndAction { finishSilently() }.start()
    }

    private fun finishSilently() {
        finish()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            overrideActivityTransition(OVERRIDE_TRANSITION_CLOSE, 0, 0)
        } else {
            @Suppress("DEPRECATION")
            overridePendingTransition(0, 0)
        }
    }

    private fun formatDuration(ms: Long): String {
        val sec = (ms / 1000L).coerceAtLeast(0L)
        val m = sec / 60L
        val s = sec % 60L
        return String.format(Locale.US, "%d:%02d", m, s)
    }

    companion object {
        const val EXTRA_PREVIEW = "preview"
        private const val DRAG_NONE = 0
        private const val DRAG_UP = 1
        private const val DRAG_RIGHT = 2
    }
}

/**
 * Hardware-accelerated atmospheric fluid backdrop derived from the album's dominant accent color.
 */
private class FluidLockBackdropView(context: Context) : View(context) {
    private var accentColor: Int = 0xFF1A2D70.toInt()
    private val basePaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val orbPaintA = Paint(Paint.ANTI_ALIAS_FLAG)
    private val orbPaintB = Paint(Paint.ANTI_ALIAS_FLAG)
    private val veilPaint = Paint().apply {
        color = Color.argb(92, 5, 8, 18)
    }

    fun setAccentColor(color: Int) {
        if (accentColor == color) return
        accentColor = color
        rebuildShaders(width, height)
        invalidate()
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        rebuildShaders(w, h)
    }

    private fun rebuildShaders(w: Int, h: Int) {
        if (w <= 0 || h <= 0) return
        val r = Color.red(accentColor)
        val g = Color.green(accentColor)
        val b = Color.blue(accentColor)

        val topColor = Color.rgb(
            (r * 0.62f + 14f).roundToInt().coerceIn(14, 150),
            (g * 0.62f + 16f).roundToInt().coerceIn(16, 150),
            (b * 0.68f + 26f).roundToInt().coerceIn(22, 175),
        )
        val midColor = Color.rgb(
            (r * 0.34f + 10f).roundToInt().coerceIn(10, 96),
            (g * 0.34f + 12f).roundToInt().coerceIn(12, 96),
            (b * 0.40f + 18f).roundToInt().coerceIn(16, 118),
        )
        val botColor = Color.rgb(
            (r * 0.14f + 6f).roundToInt().coerceIn(6, 36),
            (g * 0.14f + 8f).roundToInt().coerceIn(8, 38),
            (b * 0.20f + 14f).roundToInt().coerceIn(12, 52),
        )

        basePaint.shader = LinearGradient(
            0f,
            0f,
            w * 0.35f,
            h.toFloat(),
            intArrayOf(topColor, midColor, botColor),
            floatArrayOf(0f, 0.52f, 1f),
            Shader.TileMode.CLAMP,
        )

        val glowA = Color.argb(
            135,
            (r * 1.15f + 24f).roundToInt().coerceIn(40, 235),
            (g * 1.15f + 24f).roundToInt().coerceIn(40, 235),
            (b * 1.15f + 32f).roundToInt().coerceIn(56, 250),
        )
        orbPaintA.shader = RadialGradient(
            w * 0.22f,
            h * 0.28f,
            max(w, h) * 0.55f,
            intArrayOf(glowA, Color.TRANSPARENT),
            floatArrayOf(0f, 1f),
            Shader.TileMode.CLAMP,
        )

        val glowB = Color.argb(
            105,
            (b * 0.9f + 28f).roundToInt().coerceIn(32, 210),
            (g * 0.85f + 20f).roundToInt().coerceIn(28, 195),
            (r * 0.95f + 36f).roundToInt().coerceIn(42, 230),
        )
        orbPaintB.shader = RadialGradient(
            w * 0.82f,
            h * 0.66f,
            max(w, h) * 0.52f,
            intArrayOf(glowB, Color.TRANSPARENT),
            floatArrayOf(0f, 1f),
            Shader.TileMode.CLAMP,
        )
    }

    override fun onDraw(canvas: Canvas) {
        val wf = width.toFloat()
        val hf = height.toFloat()
        canvas.drawRect(0f, 0f, wf, hf, basePaint)
        canvas.drawRect(0f, 0f, wf, hf, orbPaintA)
        canvas.drawRect(0f, 0f, wf, hf, orbPaintB)
        canvas.drawRect(0f, 0f, wf, hf, veilPaint)
    }
}
