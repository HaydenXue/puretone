package com.xhd2005.puretone

import com.xhd2005.puretone.overlay.DynamicIslandOverlayManager
import com.xhd2005.puretone.player.DeviceRom
import com.xhd2005.puretone.player.EchoPlaybackService
import com.xhd2005.puretone.player.EffectiveIslandEngine
import com.xhd2005.puretone.player.IslandEnginePreference
import com.xhd2005.puretone.player.IslandTextMode
import com.xhd2005.puretone.player.NativeCatalogTrack
import com.xhd2005.puretone.player.NativeTrackResolver
import com.xhd2005.puretone.player.OemIslandProtocol
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class NativePlaybackAndIslandTest {

    @Test
    fun nativeTrackResolver_md5SignaturesMatchKuGouHelperSpec() {
        // Known standard MD5 reference vector
        assertEquals("900150983cd24fb0d6963f7d28e17f72", NativeTrackResolver.md5Hex("abc"))

        // signKey(hash, mid, userid, appid, isLite=true) == md5(hash + LITE_KEY_SALT + appid + mid + userid)
        val expectedLiteKey = NativeTrackResolver.md5Hex(
            "abcdef0123456789abcdef0123456789185672dd44712f60bb1736df5a377e823116mid123456789",
        )
        assertEquals(
            expectedLiteKey,
            NativeTrackResolver.signKey("abcdef0123456789abcdef0123456789", "mid1234", "56789", "3116", isLite = true),
        )

        // Blank userid defaults to "0"
        val expectedZeroUid = NativeTrackResolver.md5Hex(
            "h123185672dd44712f60bb1736df5a377e823116m990",
        )
        assertEquals(expectedZeroUid, NativeTrackResolver.signKey("h123", "m99", "", "3116", isLite = true))

        // signParamsKey == md5(appid + LITE_ANDROID_SALT + clientver + data)
        val expectedParamsKey = NativeTrackResolver.md5Hex(
            "3116LnT6xpN3khm36zse0QzvmgTZ3waWdRSA116211700000000000",
        )
        assertEquals(expectedParamsKey, NativeTrackResolver.signParamsKey("1700000000000", "3116", "11621", isLite = true))

        // signatureAndroidParams sorts keys alphabetically regardless of insertion order
        val p1 = linkedMapOf("z" to "9", "a" to "1", "m" to "5")
        val p2 = linkedMapOf("a" to "1", "m" to "5", "z" to "9")
        val sig1 = NativeTrackResolver.signatureAndroidParams(p1, """{"ok":1}""", isLite = true)
        val sig2 = NativeTrackResolver.signatureAndroidParams(p2, """{"ok":1}""", isLite = true)
        assertEquals(sig1, sig2)
        val expectedSig = NativeTrackResolver.md5Hex(
            """LnT6xpN3khm36zse0QzvmgTZ3waWdRSAa=1m=5z=9{"ok":1}LnT6xpN3khm36zse0QzvmgTZ3waWdRSA""",
        )
        assertEquals(expectedSig, sig1)
    }

    @Test
    fun nativeTrackResolver_qualityFallbackOrderAndCacheKeyGuard() {
        val track = NativeCatalogTrack(
            id = "kg_1",
            hash = "11111111111111111111111111111111",
            hash320 = "22222222222222222222222222222222",
            hashFlac = "33333333333333333333333333333333",
            hashHigh = "44444444444444444444444444444444",
            title = "晴天",
            artist = "周杰伦",
            durationMs = 269_000L,
        )
        val highOrder = NativeTrackResolver.buildQualityFallbackOrder("high", track)
        assertEquals(listOf("high", "flac", "320", "128"), highOrder.map { it.first })

        val flacOrder = NativeTrackResolver.buildQualityFallbackOrder("flac", track)
        assertEquals(listOf("flac", "320", "128"), flacOrder.map { it.first })

        val q320Order = NativeTrackResolver.buildQualityFallbackOrder("320", track)
        assertEquals(listOf("320", "128"), q320Order.map { it.first })

        // Trial streams must NEVER receive a cacheKey
        assertNull(NativeTrackResolver.buildNativeCacheKey(track, "320", isTrial = true))
        assertEquals(
            "v2:11111111111111111111111111111111:flac:official",
            NativeTrackResolver.buildNativeCacheKey(track, "flac", isTrial = false),
        )
    }

    @Test
    fun oemIslandProtocol_detectsMajorRomsAndSchedulesMutuallyExclusiveEngines() {
        assertEquals(DeviceRom.COLOR_OS, OemIslandProtocol.detectDeviceRom("OPPO", "OPPO", "CPH2651_17.0.1.200"))
        assertEquals(DeviceRom.COLOR_OS, OemIslandProtocol.detectDeviceRom("OnePlus", "OnePlus", ""))
        assertEquals(DeviceRom.COLOR_OS, OemIslandProtocol.detectDeviceRom("realme", "realme", ""))
        assertEquals(DeviceRom.ORIGIN_OS, OemIslandProtocol.detectDeviceRom("vivo", "vivo", "OriginOS 6"))
        assertEquals(DeviceRom.ORIGIN_OS, OemIslandProtocol.detectDeviceRom("vivo", "iQOO", ""))
        assertEquals(DeviceRom.HYPER_OS, OemIslandProtocol.detectDeviceRom("Xiaomi", "Redmi", "HyperOS 3"))
        assertEquals(DeviceRom.MAGIC_OS, OemIslandProtocol.detectDeviceRom("HONOR", "HONOR", "MagicOS 9"))
        assertEquals(DeviceRom.FLYME, OemIslandProtocol.detectDeviceRom("Meizu", "meizu", "Flyme 11"))
        assertEquals(DeviceRom.ONE_UI, OemIslandProtocol.detectDeviceRom("samsung", "samsung", ""))
        assertEquals(DeviceRom.HARMONY_EMUI, OemIslandProtocol.detectDeviceRom("HUAWEI", "HUAWEI", ""))
        assertEquals(DeviceRom.AOSP, OemIslandProtocol.detectDeviceRom("Google", "google", "Pixel 10"))

        // AUTO mutual exclusion matrix (zero double-island overlap!)
        assertEquals(
            EffectiveIslandEngine.SYSTEM_LIVE_UPDATE,
            OemIslandProtocol.resolveEffectiveIslandEngine(
                preference = IslandEnginePreference.AUTO,
                sdkInt = 36,
                canPostPromoted = true,
                hasOverlayPermission = true,
            ),
        )
        assertEquals(
            EffectiveIslandEngine.MELUNE_DYNAMIC_ISLAND,
            OemIslandProtocol.resolveEffectiveIslandEngine(
                preference = IslandEnginePreference.AUTO,
                sdkInt = 36,
                canPostPromoted = false,
                hasOverlayPermission = true,
            ),
        )
        assertEquals(
            EffectiveIslandEngine.MELUNE_DYNAMIC_ISLAND,
            OemIslandProtocol.resolveEffectiveIslandEngine(
                preference = IslandEnginePreference.AUTO,
                sdkInt = 34,
                canPostPromoted = true,
                hasOverlayPermission = true,
            ),
        )
        assertEquals(
            EffectiveIslandEngine.NONE,
            OemIslandProtocol.resolveEffectiveIslandEngine(
                preference = IslandEnginePreference.AUTO,
                sdkInt = 35,
                canPostPromoted = false,
                hasOverlayPermission = false,
            ),
        )
        assertEquals(
            EffectiveIslandEngine.NONE,
            OemIslandProtocol.resolveEffectiveIslandEngine(
                preference = IslandEnginePreference.OFF,
                sdkInt = 37,
                canPostPromoted = true,
                hasOverlayPermission = true,
            ),
        )
        assertEquals(
            EffectiveIslandEngine.MELUNE_DYNAMIC_ISLAND,
            OemIslandProtocol.resolveEffectiveIslandEngine(
                preference = IslandEnginePreference.BUILTIN,
                sdkInt = 37,
                canPostPromoted = true,
                hasOverlayPermission = true,
            ),
        )
    }

    @Test
    fun oemIslandProtocol_chipFormatterThrottleAndFlymeFlags() {
        // Lyric priority with graceful 14-char truncation
        assertEquals(
            "故事的小黄花",
            OemIslandProtocol.formatIslandChipText("故事的小黄花", "晴天", IslandTextMode.LYRIC, 14),
        )
        val clipped = OemIslandProtocol.formatIslandChipText(
            "从出生那年就飘着童年的荡秋千随记忆一直晃到现在",
            "晴天",
            IslandTextMode.LYRIC,
            14,
        )
        assertTrue(clipped.length <= 14)
        assertTrue(clipped.endsWith("…"))

        // Blank lyric falls back cleanly to title; TITLE mode ignores lyric
        assertEquals("晴天", OemIslandProtocol.formatIslandChipText("   ", "晴天", IslandTextMode.LYRIC, 14))
        assertEquals("晴天", OemIslandProtocol.formatIslandChipText("故事的小黄花", "晴天", IslandTextMode.TITLE, 14))

        // 1.5s chip update throttle allows track/state changes immediately
        assertTrue(OemIslandProtocol.shouldThrottleChipUpdate(nowMs = 10_800L, lastUpdatedMs = 10_000L, isTrackOrPlayStateChange = false))
        assertFalse(OemIslandProtocol.shouldThrottleChipUpdate(nowMs = 11_600L, lastUpdatedMs = 10_000L, isTrackOrPlayStateChange = false))
        assertFalse(OemIslandProtocol.shouldThrottleChipUpdate(nowMs = 10_100L, lastUpdatedMs = 10_000L, isTrackOrPlayStateChange = true))

        // Flyme ticker flags
        val initial = OemIslandProtocol.computeFlymeTickerFlags(0, onlyUpdateTicker = false)
        assertEquals(OemIslandProtocol.FLYME_FLAG_ALWAYS_SHOW_TICKER, initial)
        val tickOnly = OemIslandProtocol.computeFlymeTickerFlags(initial, onlyUpdateTicker = true)
        assertEquals(
            OemIslandProtocol.FLYME_FLAG_ALWAYS_SHOW_TICKER or OemIslandProtocol.FLYME_FLAG_ONLY_UPDATE_TICKER,
            tickOnly,
        )
    }

    @Test
    fun dynamicIslandOverlayManager_cutoutPlacementAndTimestampFormatting() {
        // Centered front camera cutout on 1080px (3.0 density) phone
        val compact = DynamicIslandOverlayManager.computeCutoutPlacement(
            screenWidthPx = 1080,
            density = 3.0f,
            cutoutCenterXPx = 540,
            cutoutTopPx = 24,
            compactWidthDp = 228,
            offsetXDp = 0,
            offsetYDp = 0,
            isExpanded = false,
        )
        assertEquals(684, compact.widthPx)
        assertEquals(108, compact.heightPx)
        assertEquals(198, compact.xPx) // (1080 - 684) / 2
        assertEquals(24, compact.yPx)

        // Expanded card always centers cleanly within screen margins
        val expanded = DynamicIslandOverlayManager.computeCutoutPlacement(
            screenWidthPx = 1080,
            density = 3.0f,
            cutoutCenterXPx = 120,
            cutoutTopPx = 24,
            compactWidthDp = 228,
            offsetXDp = 50,
            offsetYDp = 4,
            isExpanded = true,
        )
        assertEquals(1008, expanded.widthPx) // min(344*3=1032, 1080 - 24*3=1008)
        assertEquals(528, expanded.heightPx) // 176 * 3
        assertEquals(36, expanded.xPx)
        assertEquals(36, expanded.yPx)

        assertEquals("0:00", DynamicIslandOverlayManager.formatTimestamp(0L))
        assertEquals("3:05", DynamicIslandOverlayManager.formatTimestamp(185_000L))
    }

    @Test
    fun playbackService_backgroundReliabilityConstantsAndPurePolicies() {
        assertEquals(45_000L, EchoPlaybackService.BACKGROUND_LOCK_GRACE_MS)
        assertEquals(6_000L, EchoPlaybackService.RECOVERY_FALLBACK_TIMEOUT_MS)
        assertEquals(4 * 60_000L, EchoPlaybackService.URL_STALE_TTL_MS)
        assertEquals(28_000L, EchoPlaybackService.STANDBY_PREPARE_LEAD_MS)
        assertEquals(5_000L, EchoPlaybackService.START_OF_TRACK_FAILURE_MS)

        // 4-min URL freshness check
        assertFalse(EchoPlaybackService.isQueuedEntryStale(resolvedAtMs = 0L, nowMs = 500_000L))
        assertFalse(EchoPlaybackService.isQueuedEntryStale(resolvedAtMs = 100_000L, nowMs = 300_000L))
        assertTrue(EchoPlaybackService.isQueuedEntryStale(resolvedAtMs = 100_000L, nowMs = 350_000L))

        // Just-In-Time standby deck prepare (~28s before track end, NEVER at t = 0s!)
        assertFalse(EchoPlaybackService.shouldPrepareStandbyNow(durationMs = 240_000L, positionMs = 0L))
        assertFalse(EchoPlaybackService.shouldPrepareStandbyNow(durationMs = 240_000L, positionMs = 180_000L))
        assertTrue(EchoPlaybackService.shouldPrepareStandbyNow(durationMs = 240_000L, positionMs = 215_000L))
        assertFalse(EchoPlaybackService.shouldPrepareStandbyNow(durationMs = 0L, positionMs = 0L))

        // Start-of-track (< 5s) vs mid-song (>= 5s)
        assertTrue(EchoPlaybackService.isStartOfTrackFailure(0L))
        assertTrue(EchoPlaybackService.isStartOfTrackFailure(4_999L))
        assertFalse(EchoPlaybackService.isStartOfTrackFailure(5_000L))
        assertFalse(EchoPlaybackService.isStartOfTrackFailure(90_000L))
    }
}
