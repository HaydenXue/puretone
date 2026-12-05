package com.xhd2005.puretone

import androidx.media3.common.HeartRating
import androidx.media3.common.StarRating
import com.xhd2005.puretone.player.ColorOsLyricsPublisher
import com.xhd2005.puretone.player.DeviceRom
import com.xhd2005.puretone.player.DeviceRomDetector
import com.xhd2005.puretone.player.EchoPlaybackService
import com.xhd2005.puretone.player.NativeCatalogTrack
import com.xhd2005.puretone.player.NativeLyricLine
import com.xhd2005.puretone.player.NativeTrackResolver
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class NativePlaybackAndIslandTest {

    @Test
    fun nativeTrackResolver_md5SignaturesMatchKuGouHelperSpec() {
        assertEquals("900150983cd24fb0d6963f7d28e17f72", NativeTrackResolver.md5Hex("abc"))

        val expectedLiteKey = NativeTrackResolver.md5Hex(
            "abcdef0123456789abcdef0123456789185672dd44712f60bb1736df5a377e823116mid123456789",
        )
        assertEquals(
            expectedLiteKey,
            NativeTrackResolver.signKey("abcdef0123456789abcdef0123456789", "mid1234", "56789", "3116", isLite = true),
        )

        val expectedZeroUid = NativeTrackResolver.md5Hex(
            "h123185672dd44712f60bb1736df5a377e823116m990",
        )
        assertEquals(expectedZeroUid, NativeTrackResolver.signKey("h123", "m99", "", "3116", isLite = true))

        val expectedParamsKey = NativeTrackResolver.md5Hex(
            "3116LnT6xpN3khm36zse0QzvmgTZ3waWdRSA116211700000000000",
        )
        assertEquals(expectedParamsKey, NativeTrackResolver.signParamsKey("1700000000000", "3116", "11621", isLite = true))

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
        assertEquals(listOf("high", "flac", "320", "128"), NativeTrackResolver.buildQualityFallbackOrder("high", track).map { it.first })
        assertEquals(listOf("flac", "320", "128"), NativeTrackResolver.buildQualityFallbackOrder("flac", track).map { it.first })
        assertEquals(listOf("320", "128"), NativeTrackResolver.buildQualityFallbackOrder("320", track).map { it.first })

        assertNull(NativeTrackResolver.buildNativeCacheKey(track, "320", isTrial = true))
        assertEquals(
            "v2:11111111111111111111111111111111:flac:official",
            NativeTrackResolver.buildNativeCacheKey(track, "flac", isTrial = false),
        )
    }

    @Test
    fun deviceRomDetector_identifiesMajorAndroidOemsAndLegacyChannelsCleaned() {
        assertEquals(DeviceRom.COLOR_OS, DeviceRomDetector.detectDeviceRom("OPPO", "OPPO", "CPH2651_17.0.1.200"))
        assertEquals(DeviceRom.COLOR_OS, DeviceRomDetector.detectDeviceRom("OnePlus", "OnePlus", ""))
        assertEquals(DeviceRom.COLOR_OS, DeviceRomDetector.detectDeviceRom("realme", "realme", ""))
        assertEquals(DeviceRom.ORIGIN_OS, DeviceRomDetector.detectDeviceRom("vivo", "vivo", "OriginOS 6"))
        assertEquals(DeviceRom.ORIGIN_OS, DeviceRomDetector.detectDeviceRom("vivo", "iQOO", ""))
        assertEquals(DeviceRom.HYPER_OS, DeviceRomDetector.detectDeviceRom("Xiaomi", "Redmi", "HyperOS 3"))
        assertEquals(DeviceRom.MAGIC_OS, DeviceRomDetector.detectDeviceRom("HONOR", "HONOR", "MagicOS 9"))
        assertEquals(DeviceRom.FLYME, DeviceRomDetector.detectDeviceRom("Meizu", "meizu", "Flyme 11"))
        assertEquals(DeviceRom.ONE_UI, DeviceRomDetector.detectDeviceRom("samsung", "samsung", ""))
        assertEquals(DeviceRom.HARMONY_EMUI, DeviceRomDetector.detectDeviceRom("HUAWEI", "HUAWEI", ""))
        assertEquals(DeviceRom.AOSP, DeviceRomDetector.detectDeviceRom("Google", "google", "Pixel 10"))

        val legacyChannels = EchoPlaybackService.LEGACY_NOTIFICATION_CHANNELS
        assertTrue(legacyChannels.contains("puretone_media_playback"))
        assertTrue(legacyChannels.contains("melune_live_island_v1"))
        assertTrue(legacyChannels.contains("melune_live_island_v2"))
        assertTrue(legacyChannels.contains("puretone_daily_vip_reminder"))
        assertFalse(legacyChannels.contains(EchoPlaybackService.MEDIA_CHANNEL_ID))
    }

    @Test
    fun mediaSessionStandardSpec_heartRatingAndBinderSafeArtworkSizing() {
        // Explicit HeartRating(true / false) maps directly; unrated HeartRating toggles current state
        assertTrue(EchoPlaybackService.resolveHeartRatingFavorite(HeartRating(true), currentFavorite = false))
        assertFalse(EchoPlaybackService.resolveHeartRatingFavorite(HeartRating(false), currentFavorite = true))
        assertTrue(EchoPlaybackService.resolveHeartRatingFavorite(HeartRating(), currentFavorite = false))
        assertFalse(EchoPlaybackService.resolveHeartRatingFavorite(HeartRating(), currentFavorite = true))
        assertTrue(EchoPlaybackService.resolveHeartRatingFavorite(StarRating(5), currentFavorite = false))

        // Square artwork target size caps at 640x640 while preserving smaller images
        assertEquals(640 to 640, EchoPlaybackService.computeMediaSessionArtworkTargetSize(2000, 1500))
        assertEquals(640 to 640, EchoPlaybackService.computeMediaSessionArtworkTargetSize(1200, 1200))
        assertEquals(480 to 480, EchoPlaybackService.computeMediaSessionArtworkTargetSize(480, 600))
        assertEquals(300 to 300, EchoPlaybackService.computeMediaSessionArtworkTargetSize(300, 300))
    }

    @Test
    fun colorOsLyricsPublisher_formatsValidLrcJsonWithOptionalTranslation() {
        assertNull(ColorOsLyricsPublisher.buildLyricInfoJson("晴天", "周杰伦", "叶惠美", emptyList()))

        val json = ColorOsLyricsPublisher.buildLyricInfoJson(
            title = "Lemon",
            artist = "米津玄師",
            album = "Lemon",
            lines = listOf(
                NativeLyricLine(startMs = 1_250L, text = "夢ならばどれほどよかったでしょう", translation = "如果这是一场梦该有多好"),
                NativeLyricLine(startMs = 65_005L, text = "未だにあなたのことを夢にみる", translation = "至今仍会梦见你的身影"),
            ),
        )
        assertNotNull(json)
        val body = json!!
        assertTrue(body.contains("\"songName\":\"Lemon\""))
        assertTrue(body.contains("\"artist\":\"米津玄師\""))
        assertTrue(body.contains("\"album\":\"Lemon\""))
        assertTrue(body.contains("[00:01.250]夢ならばどれほどよかったでしょう\\n[01:05.005]未だにあなたのことを夢にみる"))
        assertTrue(body.contains("\"translation\":\"[00:01.250]如果这是一场梦该有多好\\n[01:05.005]至今仍会梦见你的身影\""))
    }

    @Test
    fun playbackService_backgroundReliabilityConstantsAndPurePolicies() {
        assertEquals(45_000L, EchoPlaybackService.BACKGROUND_LOCK_GRACE_MS)
        assertEquals(6_000L, EchoPlaybackService.RECOVERY_FALLBACK_TIMEOUT_MS)
        assertEquals(4 * 60_000L, EchoPlaybackService.URL_STALE_TTL_MS)
        assertEquals(28_000L, EchoPlaybackService.STANDBY_PREPARE_LEAD_MS)
        assertEquals(5_000L, EchoPlaybackService.START_OF_TRACK_FAILURE_MS)

        assertFalse(EchoPlaybackService.isQueuedEntryStale(resolvedAtMs = 0L, nowMs = 500_000L))
        assertFalse(EchoPlaybackService.isQueuedEntryStale(resolvedAtMs = 100_000L, nowMs = 300_000L))
        assertTrue(EchoPlaybackService.isQueuedEntryStale(resolvedAtMs = 100_000L, nowMs = 350_000L))

        assertFalse(EchoPlaybackService.shouldPrepareStandbyNow(durationMs = 240_000L, positionMs = 0L))
        assertFalse(EchoPlaybackService.shouldPrepareStandbyNow(durationMs = 240_000L, positionMs = 180_000L))
        assertTrue(EchoPlaybackService.shouldPrepareStandbyNow(durationMs = 240_000L, positionMs = 215_000L))
        assertFalse(EchoPlaybackService.shouldPrepareStandbyNow(durationMs = 0L, positionMs = 0L))

        assertTrue(EchoPlaybackService.isStartOfTrackFailure(0L))
        assertTrue(EchoPlaybackService.isStartOfTrackFailure(4_999L))
        assertFalse(EchoPlaybackService.isStartOfTrackFailure(5_000L))
        assertFalse(EchoPlaybackService.isStartOfTrackFailure(90_000L))
    }
}
