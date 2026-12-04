package com.xhd2005.puretone.player

import android.app.PendingIntent
import android.content.Intent
import android.os.Bundle

enum class DeviceRom(val id: String, val displayNameCn: String, val islandLabelCn: String) {
    COLOR_OS("coloros", "OPPO / 一加 / 真我 ColorOS", "流体云"),
    ORIGIN_OS("originos", "vivo / iQOO OriginOS", "原子岛 / 原子随身听"),
    HYPER_OS("hyperos", "小米 / Redmi HyperOS", "超级岛"),
    MAGIC_OS("magicos", "荣耀 MagicOS", "灵动胶囊"),
    FLYME("flyme", "魅族 Flyme", "状态栏歌词 / 实况胶囊"),
    ONE_UI("oneui", "三星 One UI", "Now Bar 实时窗"),
    HARMONY_EMUI("harmony", "华为 HarmonyOS / EMUI", "实况窗"),
    AOSP("aosp", "Android 原生 / 其他系统", "系统实况胶囊"),
}

enum class IslandEnginePreference(val id: String) {
    AUTO("auto"),
    SYSTEM("system"),
    BUILTIN("builtin"),
    OFF("off"),
}

enum class IslandTextMode(val id: String) {
    LYRIC("lyric"),
    TITLE("title"),
}

enum class EffectiveIslandEngine(val id: String) {
    SYSTEM_LIVE_UPDATE("system"),
    MELUNE_DYNAMIC_ISLAND("builtin"),
    NONE("off"),
}

/**
 * Pure JVM-testable OEM Dynamic Island, Android 16/17 Live Updates, Flyme Ticker,
 * vivo OriginOS SuperX & open-source SuperLyric/LyricGetter protocol coordinator.
 */
object OemIslandProtocol {

    // Meizu Flyme native status-bar lyric flags (also honored by several open-source ROMs & lyric modules)
    const val FLYME_FLAG_ALWAYS_SHOW_TICKER: Int = 0x01000000
    const val FLYME_FLAG_ONLY_UPDATE_TICKER: Int = 0x02000000

    // Android 16 (API 36+) standard Live Updates extras
    const val EXTRA_REQUEST_PROMOTED_ONGOING = "android.requestPromotedOngoing"
    const val EXTRA_SHORT_CRITICAL_TEXT = "android.shortCriticalText"

    // Open-source lyric bridge broadcast action (opt-in, zero extra permissions)
    const val ACTION_OPEN_LYRIC_SYNC = "com.xhd2005.puretone.ACTION_LYRIC_SYNC"
    const val ACTION_LYRIC_GETTER_LEGACY = "Lyric_Server"

    const val DEFAULT_CHIP_MAX_CHARS = 14
    const val MIN_LIVE_CHIP_UPDATE_INTERVAL_MS = 1500L

    fun detectDeviceRom(
        manufacturer: String?,
        brand: String?,
        display: String? = null,
    ): DeviceRom {
        val m = (manufacturer ?: "").trim().lowercase()
        val b = (brand ?: "").trim().lowercase()
        val d = (display ?: "").trim().lowercase()
        val combined = "$m $b $d"
        return when {
            m.contains("oppo") || b.contains("oppo") ||
                m.contains("oneplus") || b.contains("oneplus") ||
                m.contains("realme") || b.contains("realme") ||
                combined.contains("coloros") -> DeviceRom.COLOR_OS
            m.contains("vivo") || b.contains("vivo") ||
                m.contains("iqoo") || b.contains("iqoo") ||
                combined.contains("originos") -> DeviceRom.ORIGIN_OS
            m.contains("xiaomi") || b.contains("xiaomi") ||
                m.contains("redmi") || b.contains("redmi") ||
                m.contains("poco") || b.contains("poco") ||
                combined.contains("hyperos") || combined.contains("miui") -> DeviceRom.HYPER_OS
            m.contains("honor") || b.contains("honor") ||
                combined.contains("magicos") -> DeviceRom.MAGIC_OS
            m.contains("meizu") || b.contains("meizu") ||
                combined.contains("flyme") -> DeviceRom.FLYME
            m.contains("samsung") || b.contains("samsung") -> DeviceRom.ONE_UI
            m.contains("huawei") || b.contains("huawei") ||
                combined.contains("harmony") -> DeviceRom.HARMONY_EMUI
            else -> DeviceRom.AOSP
        }
    }

    fun sanitizePreference(raw: String?): IslandEnginePreference {
        return when (raw?.trim()?.lowercase()) {
            "system" -> IslandEnginePreference.SYSTEM
            "builtin" -> IslandEnginePreference.BUILTIN
            "off" -> IslandEnginePreference.OFF
            else -> IslandEnginePreference.AUTO
        }
    }

    fun sanitizeTextMode(raw: String?): IslandTextMode {
        return if (raw?.trim()?.lowercase() == "title") IslandTextMode.TITLE else IslandTextMode.LYRIC
    }

    /**
     * Mutually-exclusive island scheduler preventing double-island overlap:
     * - AUTO: Android 16/17 with Promoted Ongoing granted -> SYSTEM_LIVE_UPDATE;
     *         otherwise if Overlay permission granted -> MELUNE_DYNAMIC_ISLAND;
     *         otherwise NONE (with Settings guiding one-tap grant).
     * - SYSTEM: strictly prefers system Live Update / OEM notification channel.
     * - BUILTIN: strictly uses MELUNE's hardware-cutout Dynamic Island overlay.
     */
    fun resolveEffectiveIslandEngine(
        preference: IslandEnginePreference,
        sdkInt: Int,
        canPostPromoted: Boolean,
        hasOverlayPermission: Boolean,
    ): EffectiveIslandEngine {
        return when (preference) {
            IslandEnginePreference.OFF -> EffectiveIslandEngine.NONE
            IslandEnginePreference.SYSTEM -> {
                if (sdkInt >= 36 && canPostPromoted) {
                    EffectiveIslandEngine.SYSTEM_LIVE_UPDATE
                } else {
                    EffectiveIslandEngine.NONE
                }
            }
            IslandEnginePreference.BUILTIN -> {
                if (hasOverlayPermission) {
                    EffectiveIslandEngine.MELUNE_DYNAMIC_ISLAND
                } else {
                    EffectiveIslandEngine.NONE
                }
            }
            IslandEnginePreference.AUTO -> {
                when {
                    sdkInt >= 36 && canPostPromoted -> EffectiveIslandEngine.SYSTEM_LIVE_UPDATE
                    hasOverlayPermission -> EffectiveIslandEngine.MELUNE_DYNAMIC_ISLAND
                    else -> EffectiveIslandEngine.NONE
                }
            }
        }
    }

    /**
     * Formats compact chip text for Android 16/17 Live Updates (ColorOS Fluid Cloud /
     * HyperOS Super Island / OriginOS Atomic Island): prefers concise active lyric
     * (gracefully clipped within [maxChars]) and cleanly falls back to track title.
     */
    fun formatIslandChipText(
        lyric: String?,
        title: String?,
        textMode: IslandTextMode = IslandTextMode.LYRIC,
        maxChars: Int = DEFAULT_CHIP_MAX_CHARS,
    ): String {
        val safeMax = maxChars.coerceIn(6, 24)
        val cleanLyric = (lyric ?: "").replace(Regex("\\s+"), " ").trim()
        val cleanTitle = (title ?: "").replace(Regex("\\s+"), " ").trim()
        val chosen = when (textMode) {
            IslandTextMode.TITLE -> cleanTitle.ifEmpty { cleanLyric }
            IslandTextMode.LYRIC -> cleanLyric.ifEmpty { cleanTitle }
        }
        if (chosen.isEmpty()) return ""
        if (chosen.length <= safeMax) return chosen
        return chosen.take(safeMax - 1).trimEnd() + "…"
    }

    fun shouldThrottleChipUpdate(
        nowMs: Long,
        lastUpdatedMs: Long,
        isTrackOrPlayStateChange: Boolean,
        minIntervalMs: Long = MIN_LIVE_CHIP_UPDATE_INTERVAL_MS,
    ): Boolean {
        if (isTrackOrPlayStateChange) return false
        if (lastUpdatedMs <= 0L) return false
        return (nowMs - lastUpdatedMs) < minIntervalMs
    }

    /**
     * Builds vivo OriginOS SuperX local capsule extras (`notification.superx.*`)
     * for devices running OriginOS 5+. Operation: 0 = create, 1 = update, 2 = end.
     */
    fun buildVivoSuperXExtras(
        operation: Int,
        title: String,
        content: String,
        clickIntent: PendingIntent? = null,
    ): Bundle {
        val op = operation.coerceIn(0, 2)
        val baseInfo = Bundle().apply {
            putCharSequence("notification.superx.baseInfos.title", title)
            putCharSequence("notification.superx.baseInfos.content", content)
        }
        return Bundle().apply {
            putInt("notification.superx.operation", op)
            putBoolean("notification.superx.showNotify", op != 2)
            putInt("notification.superx.template", 1)
            putString("notification.superx.scene", "MEDIA_PLAYBACK")
            if (clickIntent != null) {
                putParcelable("notification.superx.clickResp", clickIntent)
            }
            putBundle("notification.superx.baseInfos", baseInfo)
        }
    }

    /**
     * Computes Flyme ticker notification flags for Meizu / StatusBarLyric-compatible ROMs.
     */
    fun computeFlymeTickerFlags(existingFlags: Int, onlyUpdateTicker: Boolean): Int {
        var flags = existingFlags or FLYME_FLAG_ALWAYS_SHOW_TICKER
        flags = if (onlyUpdateTicker) {
            flags or FLYME_FLAG_ONLY_UPDATE_TICKER
        } else {
            flags and FLYME_FLAG_ONLY_UPDATE_TICKER.inv()
        }
        return flags
    }

    /**
     * Builds lightweight opt-in broadcast intent for open-source island/lyric bridge modules
     * (SuperLyric / LyricGetter / HyperLyric / AstraFlow / StatusBarLyric).
     */
    fun buildOpenLyricSyncIntent(
        packageName: String,
        lyric: String,
        title: String,
        artist: String,
        isPlaying: Boolean,
        positionMs: Long,
        durationMs: Long,
        delayMs: Int = 0,
    ): Intent {
        return Intent(ACTION_OPEN_LYRIC_SYNC).apply {
            putExtra("packageName", packageName)
            putExtra("lyric", lyric)
            putExtra("title", title)
            putExtra("artist", artist)
            putExtra("isPlaying", isPlaying)
            putExtra("positionMs", positionMs)
            putExtra("durationMs", durationMs)
            putExtra("delayMs", delayMs)
        }
    }
}
