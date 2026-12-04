package com.xhd2005.puretone.player

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.os.Build
import android.os.Bundle
import androidx.core.app.NotificationCompat
import com.xhd2005.puretone.MainActivity
import com.xhd2005.puretone.R

data class LiveIslandConfig(
    val enginePreference: String = IslandEnginePreference.AUTO.id,
    val textMode: String = IslandTextMode.LYRIC.id,
    val flymeTickerEnabled: Boolean = false,
    val openLyricBridgeEnabled: Boolean = false,
    val vivoSuperXEnabled: Boolean = true,
)

data class LiveIslandRenderState(
    val title: String,
    val artist: String,
    val lyric: String,
    val isPlaying: Boolean,
    val positionMs: Long,
    val durationMs: Long,
    val artwork: Bitmap?,
    val accentColor: Int,
)

/**
 * Handles Prev / Play-Pause / Next buttons inside the Android 16/17 Live Island companion notification
 * directly in native Kotlin — zero WebView dependency even when the UI process is frozen in background.
 */
class LiveIslandActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context?, intent: Intent?) {
        val action = intent?.action ?: return
        val svc = EchoPlaybackService.activeService ?: return
        when (action) {
            LiveIslandNotificationController.ACTION_ISLAND_PREV -> svc.handleWidgetPrev()
            LiveIslandNotificationController.ACTION_ISLAND_TOGGLE -> svc.handleWidgetTogglePlay()
            LiveIslandNotificationController.ACTION_ISLAND_NEXT -> svc.handleWidgetNext()
        }
    }
}

/**
 * Engine A — Dedicated Android 16/17 Promoted Live Update (ColorOS 16/17 Fluid Cloud, HyperOS 3
 * Super Island, OriginOS 6 Atomic Island, OneUI Now Bar, Pixel Live Updates) + Meizu Flyme
 * status-bar ticker + opt-in SuperLyric/LyricGetter open-source bridge.
 *
 * Why Dual-Notification?
 * Android 16/17 `Notification.hasPromotableCharacteristics()` explicitly REJECTS `MediaStyle`
 * and `EXTRA_COLORIZED=true`. Keeping Media3's `MediaStyle` notification pure (Notification A)
 * for Lockscreen/Control Center/vivo Atomic Player while posting this clean Standard/ProgressStyle
 * companion notification (Notification B) unlocks genuine system Dynamic Island promotion without root!
 */
object LiveIslandNotificationController {

    const val LIVE_ISLAND_CHANNEL_ID = "melune_live_island_v1"
    const val LIVE_ISLAND_NOTIFICATION_ID = 4118

    const val ACTION_ISLAND_PREV = "com.xhd2005.puretone.ACTION_ISLAND_PREV"
    const val ACTION_ISLAND_TOGGLE = "com.xhd2005.puretone.ACTION_ISLAND_TOGGLE"
    const val ACTION_ISLAND_NEXT = "com.xhd2005.puretone.ACTION_ISLAND_NEXT"

    private const val PREFS_NAME = "melune_live_island_prefs"
    private const val KEY_ENGINE_PREF = "engine_pref"
    private const val KEY_TEXT_MODE = "text_mode"
    private const val KEY_FLYME_TICKER = "flyme_ticker"
    private const val KEY_OPEN_LYRIC_BRIDGE = "open_lyric_bridge"
    private const val KEY_VIVO_SUPERX = "vivo_superx"

    @Volatile
    var lastHasPromotableCharacteristics: Boolean = false
        private set

    @Volatile
    var isCurrentlyPosted: Boolean = false
        private set

    private var lastPostedAtMs: Long = 0L
    private var lastPostedKey: String = ""
    private var lastTrackKey: String = ""
    private var lastPlayingState: Boolean = false
    private var lastBroadcastLyric: String = ""
    private var vivoSuperXActive: Boolean = false

    fun readConfig(context: Context): LiveIslandConfig {
        val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val rom = OemIslandProtocol.detectDeviceRom(Build.MANUFACTURER, Build.BRAND, Build.DISPLAY)
        val defaultFlyme = rom == DeviceRom.FLYME
        return LiveIslandConfig(
            enginePreference = OemIslandProtocol.sanitizePreference(prefs.getString(KEY_ENGINE_PREF, "auto")).id,
            textMode = OemIslandProtocol.sanitizeTextMode(prefs.getString(KEY_TEXT_MODE, "lyric")).id,
            flymeTickerEnabled = prefs.getBoolean(KEY_FLYME_TICKER, defaultFlyme),
            openLyricBridgeEnabled = prefs.getBoolean(KEY_OPEN_LYRIC_BRIDGE, false),
            vivoSuperXEnabled = prefs.getBoolean(KEY_VIVO_SUPERX, true),
        )
    }

    fun updateConfig(
        context: Context,
        enginePreference: String? = null,
        textMode: String? = null,
        flymeTickerEnabled: Boolean? = null,
        openLyricBridgeEnabled: Boolean? = null,
        vivoSuperXEnabled: Boolean? = null,
    ): LiveIslandConfig {
        val cur = readConfig(context)
        val next = LiveIslandConfig(
            enginePreference = enginePreference?.let { OemIslandProtocol.sanitizePreference(it).id } ?: cur.enginePreference,
            textMode = textMode?.let { OemIslandProtocol.sanitizeTextMode(it).id } ?: cur.textMode,
            flymeTickerEnabled = flymeTickerEnabled ?: cur.flymeTickerEnabled,
            openLyricBridgeEnabled = openLyricBridgeEnabled ?: cur.openLyricBridgeEnabled,
            vivoSuperXEnabled = vivoSuperXEnabled ?: cur.vivoSuperXEnabled,
        )
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_ENGINE_PREF, next.enginePreference)
            .putString(KEY_TEXT_MODE, next.textMode)
            .putBoolean(KEY_FLYME_TICKER, next.flymeTickerEnabled)
            .putBoolean(KEY_OPEN_LYRIC_BRIDGE, next.openLyricBridgeEnabled)
            .putBoolean(KEY_VIVO_SUPERX, next.vivoSuperXEnabled)
            .apply()
        return next
    }

    fun canPostPromotedNotifications(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < 36) return false
        return try {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return false
            val method = nm.javaClass.getMethod("canPostPromotedNotifications")
            (method.invoke(nm) as? Boolean) == true
        } catch (_: Exception) {
            false
        }
    }

    fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        val channel = NotificationChannel(
            LIVE_ISLAND_CHANNEL_ID,
            "弥音实况胶囊与状态栏歌词",
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            description = "用于 Android 16/17 系统实况胶囊（流体云 / 超级岛 / 原子岛）与状态栏实时歌词显示"
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            setShowBadge(false)
            setSound(null, null)
            enableVibration(false)
        }
        nm.createNotificationChannel(channel)
    }

    fun syncState(context: Context, state: LiveIslandRenderState, force: Boolean = false) {
        val appCtx = context.applicationContext
        val cfg = readConfig(appCtx)
        val rom = OemIslandProtocol.detectDeviceRom(Build.MANUFACTURER, Build.BRAND, Build.DISPLAY)
        val canPromoted = canPostPromotedNotifications(appCtx)
        val hasOverlay = com.xhd2005.puretone.overlay.DynamicIslandOverlayManager.hasOverlayPermission(appCtx)
        val pref = OemIslandProtocol.sanitizePreference(cfg.enginePreference)
        val effective = OemIslandProtocol.resolveEffectiveIslandEngine(
            preference = pref,
            sdkInt = Build.VERSION.SDK_INT,
            canPostPromoted = canPromoted,
            hasOverlayPermission = hasOverlay,
        )

        // Opt-in open-source lyric module bridge works independently when enabled
        if (cfg.openLyricBridgeEnabled) {
            emitOpenLyricBridgeIfChanged(appCtx, state)
        }

        val wantsSystemNotification =
            effective == EffectiveIslandEngine.SYSTEM_LIVE_UPDATE ||
                cfg.flymeTickerEnabled ||
                (pref != IslandEnginePreference.OFF && pref != IslandEnginePreference.BUILTIN && rom == DeviceRom.ORIGIN_OS && cfg.vivoSuperXEnabled && Build.VERSION.SDK_INT >= 34)

        if (!wantsSystemNotification || !state.isPlaying || state.title.isBlank()) {
            if (isCurrentlyPosted || vivoSuperXActive) {
                dismiss(appCtx)
            }
            return
        }

        val now = System.currentTimeMillis()
        val trackKey = "${state.title}|${state.artist}"
        val isMajorChange = force || trackKey != lastTrackKey || state.isPlaying != lastPlayingState
        val textMode = OemIslandProtocol.sanitizeTextMode(cfg.textMode)
        val chipText = OemIslandProtocol.formatIslandChipText(
            lyric = state.lyric,
            title = state.title,
            textMode = textMode,
            maxChars = OemIslandProtocol.DEFAULT_CHIP_MAX_CHARS,
        )
        val progressMax = 1000
        val progressVal = if (state.durationMs > 0L) {
            ((state.positionMs.coerceIn(0L, state.durationMs) * progressMax) / state.durationMs).toInt()
        } else {
            0
        }
        val bucketedProgress = (progressVal / 25) * 25
        val renderKey = "$trackKey|$chipText|${state.isPlaying}|$bucketedProgress"
        if (!isMajorChange && renderKey == lastPostedKey) return
        if (!isMajorChange && OemIslandProtocol.shouldThrottleChipUpdate(now, lastPostedAtMs, false)) {
            return
        }

        ensureChannel(appCtx)
        val nm = appCtx.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return

        val contentIntent = PendingIntent.getActivity(
            appCtx,
            4118,
            Intent(appCtx, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra("openNowPlaying", true)
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val prevPending = buildActionPendingIntent(appCtx, ACTION_ISLAND_PREV, 4119)
        val togglePending = buildActionPendingIntent(appCtx, ACTION_ISLAND_TOGGLE, 4120)
        val nextPending = buildActionPendingIntent(appCtx, ACTION_ISLAND_NEXT, 4121)

        val contentText = when {
            state.lyric.isNotBlank() && state.artist.isNotBlank() -> "${state.lyric} · ${state.artist}"
            state.lyric.isNotBlank() -> state.lyric
            else -> state.artist.ifBlank { "弥音 · 正在播放" }
        }

        val notification = buildPromotableLiveNotification(
            context = appCtx,
            title = state.title,
            contentText = contentText,
            chipText = chipText,
            tickerText = state.lyric.ifBlank { state.title },
            artwork = state.artwork,
            progressMax = progressMax,
            progressVal = progressVal,
            isPlaying = state.isPlaying,
            contentIntent = contentIntent,
            prevIntent = prevPending,
            toggleIntent = togglePending,
            nextIntent = nextPending,
            enablePromotedOngoing = (Build.VERSION.SDK_INT >= 36 && canPromoted),
            enableFlymeTicker = cfg.flymeTickerEnabled,
            flymeOnlyUpdateTicker = cfg.flymeTickerEnabled && !isMajorChange && isCurrentlyPosted,
            enableVivoSuperX = rom == DeviceRom.ORIGIN_OS && cfg.vivoSuperXEnabled && Build.VERSION.SDK_INT >= 34 && !canPromoted,
            vivoOperation = if (vivoSuperXActive) 1 else 0,
        )

        lastHasPromotableCharacteristics = checkHasPromotableCharacteristics(notification)
        try {
            nm.notify(LIVE_ISLAND_NOTIFICATION_ID, notification)
            isCurrentlyPosted = true
            lastPostedAtMs = now
            lastPostedKey = renderKey
            lastTrackKey = trackKey
            lastPlayingState = state.isPlaying
            if (rom == DeviceRom.ORIGIN_OS && cfg.vivoSuperXEnabled && !canPromoted) {
                vivoSuperXActive = true
            }
        } catch (_: Exception) {
            // Non-fatal if user revoked notification permission mid-session
        }
    }

    fun dismiss(context: Context) {
        val appCtx = context.applicationContext
        val nm = appCtx.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        try {
            if (vivoSuperXActive && nm != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val closeExtras = OemIslandProtocol.buildVivoSuperXExtras(2, "弥音", "已暂停", null)
                val endNotif = NotificationCompat.Builder(appCtx, LIVE_ISLAND_CHANNEL_ID)
                    .setSmallIcon(R.drawable.ic_stat_puretone)
                    .setContentTitle("弥音")
                    .setContentText("已暂停")
                    .setSilent(true)
                    .addExtras(closeExtras)
                    .build()
                nm.notify(LIVE_ISLAND_NOTIFICATION_ID, endNotif)
            }
            nm?.cancel(LIVE_ISLAND_NOTIFICATION_ID)
        } catch (_: Exception) {
        }
        isCurrentlyPosted = false
        vivoSuperXActive = false
        lastPostedKey = ""
        lastPlayingState = false
    }

    private fun buildActionPendingIntent(context: Context, action: String, reqCode: Int): PendingIntent {
        val intent = Intent(context, LiveIslandActionReceiver::class.java).apply {
            this.action = action
        }
        return PendingIntent.getBroadcast(
            context,
            reqCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun buildPromotableLiveNotification(
        context: Context,
        title: String,
        contentText: String,
        chipText: String,
        tickerText: String,
        artwork: Bitmap?,
        progressMax: Int,
        progressVal: Int,
        isPlaying: Boolean,
        contentIntent: PendingIntent,
        prevIntent: PendingIntent,
        toggleIntent: PendingIntent,
        nextIntent: PendingIntent,
        enablePromotedOngoing: Boolean,
        enableFlymeTicker: Boolean,
        flymeOnlyUpdateTicker: Boolean,
        enableVivoSuperX: Boolean,
        vivoOperation: Int,
    ): Notification {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val builder = Notification.Builder(context, LIVE_ISLAND_CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_stat_puretone)
                .setContentTitle(title)
                .setContentText(contentText)
                .setContentIntent(contentIntent)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setCategory(Notification.CATEGORY_PROGRESS)
                .setTicker(tickerText)

            if (artwork != null && !artwork.isRecycled) {
                builder.setLargeIcon(artwork)
            }

            // Standard promotable actions (Prev / Play-Pause / Next)
            builder.addAction(
                Notification.Action.Builder(
                    android.graphics.drawable.Icon.createWithResource(context, android.R.drawable.ic_media_previous),
                    "上一曲",
                    prevIntent,
                ).build(),
            )
            builder.addAction(
                Notification.Action.Builder(
                    android.graphics.drawable.Icon.createWithResource(
                        context,
                        if (isPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play,
                    ),
                    if (isPlaying) "暂停" else "播放",
                    toggleIntent,
                ).build(),
            )
            builder.addAction(
                Notification.Action.Builder(
                    android.graphics.drawable.Icon.createWithResource(context, android.R.drawable.ic_media_next),
                    "下一曲",
                    nextIntent,
                ).build(),
            )

            // Try Android 16 official Notification.ProgressStyle via reflection; cleanly fall back to standard progress
            var appliedProgressStyle = false
            if (Build.VERSION.SDK_INT >= 36 && enablePromotedOngoing) {
                appliedProgressStyle = tryApplyAndroid16ProgressStyle(builder, progressVal)
            }
            if (!appliedProgressStyle) {
                builder.setProgress(progressMax, progressVal, false)
            }

            // Reflectively invoke official Android 16/17 Live Update APIs while keeping compileSdk 35 clean
            if (Build.VERSION.SDK_INT >= 36 && enablePromotedOngoing) {
                try {
                    builder.javaClass.getMethod("setRequestPromotedOngoing", Boolean::class.javaPrimitiveType)
                        .invoke(builder, true)
                } catch (_: Exception) {
                }
                if (chipText.isNotEmpty()) {
                    try {
                        builder.javaClass.getMethod("setShortCriticalText", CharSequence::class.java)
                            .invoke(builder, chipText)
                    } catch (_: Exception) {
                    }
                }
            }

            val extras = Bundle()
            // Explicitly ensure EXTRA_COLORIZED is false (Android 16 rejects colorized Live Updates!)
            extras.putBoolean(Notification.EXTRA_COLORIZED, false)
            if (enablePromotedOngoing) {
                extras.putBoolean(OemIslandProtocol.EXTRA_REQUEST_PROMOTED_ONGOING, true)
                if (chipText.isNotEmpty()) {
                    extras.putCharSequence(OemIslandProtocol.EXTRA_SHORT_CRITICAL_TEXT, chipText)
                }
            }
            if (enableFlymeTicker) {
                extras.putInt("ticker_icon", R.drawable.ic_stat_puretone)
                extras.putBoolean("ticker_icon_switch", true)
            }
            if (enableVivoSuperX) {
                extras.putAll(
                    OemIslandProtocol.buildVivoSuperXExtras(
                        operation = vivoOperation,
                        title = title,
                        content = chipText.ifEmpty { contentText },
                        clickIntent = contentIntent,
                    ),
                )
            }
            builder.addExtras(extras)

            val notif = builder.build()
            notif.flags = notif.flags or Notification.FLAG_ONGOING_EVENT
            if (enableFlymeTicker) {
                notif.flags = OemIslandProtocol.computeFlymeTickerFlags(notif.flags, flymeOnlyUpdateTicker)
            }
            return notif
        }

        // Legacy API < 26 fallback
        val compat = NotificationCompat.Builder(context, LIVE_ISLAND_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_puretone)
            .setContentTitle(title)
            .setContentText(contentText)
            .setContentIntent(contentIntent)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setTicker(tickerText)
            .setProgress(progressMax, progressVal, false)
            .build()
        if (enableFlymeTicker) {
            compat.flags = OemIslandProtocol.computeFlymeTickerFlags(compat.flags, flymeOnlyUpdateTicker)
        }
        return compat
    }

    private fun tryApplyAndroid16ProgressStyle(builder: Notification.Builder, progressPermille: Int): Boolean {
        return try {
            val styleClass = Class.forName("android.app.Notification\$ProgressStyle")
            val styleObj = styleClass.getDeclaredConstructor().newInstance()
            val clamped = progressPermille.coerceIn(0, 1000)
            try {
                styleClass.getMethod("setProgress", Int::class.javaPrimitiveType).invoke(styleObj, clamped)
            } catch (_: Exception) {
            }
            try {
                styleClass.getMethod("setStyledByProgress", Boolean::class.javaPrimitiveType).invoke(styleObj, true)
            } catch (_: Exception) {
            }
            // Add a single 1000-unit segment so ProgressStyle.getProgressMax() == 1000
            try {
                val segClass = Class.forName("android.app.Notification\$ProgressStyle\$Segment")
                val segObj = segClass.getDeclaredConstructor(Int::class.javaPrimitiveType).newInstance(1000)
                styleClass.getMethod("addProgressSegment", segClass).invoke(styleObj, segObj)
            } catch (_: Exception) {
            }
            builder.setStyle(styleObj as Notification.Style)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun checkHasPromotableCharacteristics(notification: Notification): Boolean {
        if (Build.VERSION.SDK_INT < 36) return false
        return try {
            val m = notification.javaClass.getMethod("hasPromotableCharacteristics")
            (m.invoke(notification) as? Boolean) == true
        } catch (_: Exception) {
            false
        }
    }

    private fun emitOpenLyricBridgeIfChanged(context: Context, state: LiveIslandRenderState) {
        val key = "${state.title}|${state.lyric}|${state.isPlaying}"
        if (key == lastBroadcastLyric) return
        lastBroadcastLyric = key
        try {
            val syncIntent = OemIslandProtocol.buildOpenLyricSyncIntent(
                packageName = context.packageName,
                lyric = state.lyric,
                title = state.title,
                artist = state.artist,
                isPlaying = state.isPlaying,
                positionMs = state.positionMs,
                durationMs = state.durationMs,
            )
            context.sendBroadcast(syncIntent)

            val legacyIntent = Intent(OemIslandProtocol.ACTION_LYRIC_GETTER_LEGACY).apply {
                putExtra("Lyric_Type", if (state.isPlaying && state.lyric.isNotBlank()) "app" else "app_stop")
                putExtra("Lyric_PackName", context.packageName)
                putExtra("Lyric_Data", state.lyric)
                putExtra("Lyric_UseOwnMusicIcon", false)
            }
            context.sendBroadcast(legacyIntent)
        } catch (_: Exception) {
        }
    }
}
