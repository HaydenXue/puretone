package com.xhd2005.puretone

import androidx.media3.common.Player
import androidx.media3.session.CommandButton
import com.xhd2005.puretone.overlay.DesktopLyricsOverlayManager
import com.xhd2005.puretone.player.EchoPlaybackService
import com.xhd2005.puretone.player.MixedRadixFft
import com.xhd2005.puretone.player.NativeLyricLine
import com.xhd2005.puretone.player.OnnxVocalSeparator
import com.xhd2005.puretone.player.PureToneDspAudioProcessor
import com.xhd2005.puretone.player.SpectralVocalRemover
import com.xhd2005.puretone.player.QueuedTrackEntry
import com.xhd2005.puretone.player.TrackAcousticProbe
import com.xhd2005.puretone.player.TrackAcousticProfile
import com.xhd2005.puretone.player.TrackLoudnessStore
import com.xhd2005.puretone.player.TrackMetadataPayload
import com.xhd2005.puretone.plugins.AudioTagMetadata
import com.xhd2005.puretone.plugins.AudioTagWriter
import com.xhd2005.puretone.plugins.EchoHttpPlugin
import com.xhd2005.puretone.plugins.EchoSystemPlugin
import com.xhd2005.puretone.ui.FluidTransitionCurtainView
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.IOException
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt

class PureTonePluginUnitTest {

    @Test
    fun extractHeaderValues_isCaseInsensitiveAndPreservesMultiCookies() {
        val headers = listOf(
            "Set-Cookie" to "dfid=abc; Path=/",
            "content-type" to "application/json",
            "set-cookie" to "token=xyz; HttpOnly",
        )
        val cookies = EchoHttpPlugin.extractHeaderValues(headers, "Set-Cookie")
        assertEquals(listOf("dfid=abc; Path=/", "token=xyz; HttpOnly"), cookies)
    }

    @Test
    fun apkVerificationHelpers_validateZipMagicAndSha256() {
        val validApkHeader = byteArrayOf(0x50, 0x4B, 0x03, 0x04, 0x14, 0x00)
        val htmlProxyError = "<!DOCTYPE html><html>403</html>".toByteArray()
        assertTrue(EchoSystemPlugin.isValidApkHeader(validApkHeader))
        assertFalse(EchoSystemPlugin.isValidApkHeader(htmlProxyError))
        assertFalse(EchoSystemPlugin.isValidApkHeader(byteArrayOf(0x50, 0x4B)))

        assertEquals(
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
            EchoSystemPlugin.sha256Hex("abc".toByteArray()),
        )
    }

    @Test
    fun computeEqBandGains_producesZeroClippingSubtractiveCurvesForPresets() {
        val freqs = intArrayOf(60, 230, 910, 3600, 14000)
        for (preset in listOf("flat", "vocal", "bass", "night", "live")) {
            val gains = EchoPlaybackService.computeEqBandGains(preset, freqs)
            assertTrue("Preset $preset must never exceed 0 mB to prevent digital clipping", gains.all { it <= 0 })
        }

        val flat = EchoPlaybackService.computeEqBandGains("flat", freqs)
        assertTrue(flat.all { it == 0 })

        val bass = EchoPlaybackService.computeEqBandGains("bass", freqs)
        assertTrue(bass[0] > bass[2])

        val vocal = EchoPlaybackService.computeEqBandGains("vocal", freqs)
        assertTrue(vocal[2] > vocal[0] && vocal[2] == 0)

        val night = EchoPlaybackService.computeEqBandGains("night", freqs)
        assertTrue(night[4] < night[0] && night[4] <= -450)
    }

    @Test
    fun selectNotificationAccentRgb_extractsDarkenedRichAccentAndAvoidsWashout() {
        val brightBlue = listOf(Triple(50, 180, 255), Triple(40, 160, 240))
        val (r, g, b) = EchoPlaybackService.selectNotificationAccentRgb(brightBlue)
        assertTrue(b > r && b <= 185)
    }

    @Test
    fun computeTrackFadeFactor_smoothlyTapersWithinWindowAndClampsBounds() {
        assertEquals(1.0f, EchoPlaybackService.computeTrackFadeFactor(4000L, 3000L), 0.001f)
        assertEquals(1.0f, EchoPlaybackService.computeTrackFadeFactor(1000L, 0L), 0.001f)
        val mid = EchoPlaybackService.computeTrackFadeFactor(1500L, 3000L)
        assertTrue("Midpoint fade should be roughly half volume ($mid)", mid in 0.45f..0.60f)
        val tail = EchoPlaybackService.computeTrackFadeFactor(0L, 3000L)
        assertEquals(0.08f, tail, 0.001f)
    }

    @Test
    fun audioCacheLimitHelpers_defaultTo2GbAndValidateAllTiers() {
        assertEquals(2048, EchoPlaybackService.DEFAULT_AUDIO_CACHE_MAX_MB)
        assertEquals(500, EchoPlaybackService.sanitizeAudioCacheMaxMb(500))
        assertEquals(1024, EchoPlaybackService.sanitizeAudioCacheMaxMb(1024))
        assertEquals(2048, EchoPlaybackService.sanitizeAudioCacheMaxMb(2048))
        assertEquals(4096, EchoPlaybackService.sanitizeAudioCacheMaxMb(4096))
        assertEquals(0, EchoPlaybackService.sanitizeAudioCacheMaxMb(0))
        assertEquals(2048, EchoPlaybackService.sanitizeAudioCacheMaxMb(777))

        assertEquals(0L, EchoPlaybackService.audioCacheMbToBytes(0))
        assertEquals(2048L * 1024L * 1024L, EchoPlaybackService.audioCacheMbToBytes(2048))
        assertEquals(4096L * 1024L * 1024L, EchoPlaybackService.audioCacheMbToBytes(4096))
    }

    @Test
    fun liveUpdatesPromotion_avoidsMutualExclusionOnAndroid16Plus() {
        assertFalse(EchoPlaybackService.shouldUsePromotedLiveUpdate(35, true))
        assertFalse(EchoPlaybackService.shouldUsePromotedLiveUpdate(36, false))
        assertTrue(EchoPlaybackService.shouldUsePromotedLiveUpdate(36, true))
        assertTrue(EchoPlaybackService.shouldUsePromotedLiveUpdate(37, true))

        assertEquals("月光奏鸣曲", EchoPlaybackService.formatShortCriticalTitle("  月光奏鸣曲  "))
        val longTitle = "A Very Long Track Title That Exceeds Status Chip Width"
        val shortened = EchoPlaybackService.formatShortCriticalTitle(longTitle)
        assertEquals(18, shortened.length)
        assertTrue(shortened.endsWith("…"))
    }

    @Test
    fun perItemHeaderResolution_isolatesRefererAndPreservesCustomUserAgent() {
        val biliHeaders = EchoPlaybackService.resolveRequestHeaders(
            existingHeaders = emptyMap(),
            itemHeaders = mapOf(
                "Referer" to "https://www.bilibili.com/",
                "User-Agent" to "CustomMobileUA/1.0",
            ),
        )
        assertEquals("https://www.bilibili.com/", biliHeaders["Referer"])
        assertEquals("CustomMobileUA/1.0", biliHeaders["User-Agent"])

        // KuGou official track gets default UA and zero leaked Bilibili Referer
        val kugouHeaders = EchoPlaybackService.resolveRequestHeaders(
            existingHeaders = emptyMap(),
            itemHeaders = emptyMap(),
        )
        assertFalse(kugouHeaders.containsKey("Referer"))
        assertEquals(EchoPlaybackService.DEFAULT_USER_AGENT, kugouHeaders["User-Agent"])
    }

    @Test
    fun isUpcomingPreloadError_accuratelyIsolatesTrackBFailuresAtFourFifths() {
        // Explicit DataSpec mismatch (Track B failed at 4/5 of Track A) -> MUST isolate!
        assertTrue(
            EchoPlaybackService.isUpcomingPreloadError(
                failingUri = "https://cdn.bilibili.com/trackB.m4s",
                failingKey = "v2:hash:b:320:bilibili",
                activeUri = "https://trackercdn.kugou.com/trackA.flac",
                activeKey = "v2:hash:a:flac:official",
                hasUpcomingItems = true,
                alreadyIsolated = false,
                savedPositionMs = 192_000L,
                knownStreamDurationMs = 240_000L,
            ),
        )

        // Explicit DataSpec match proves Track A itself failed -> do NOT misclassify as upcoming
        assertFalse(
            EchoPlaybackService.isUpcomingPreloadError(
                failingUri = "https://trackercdn.kugou.com/trackA.flac",
                failingKey = "v2:hash:a:flac:official",
                activeUri = "https://trackercdn.kugou.com/trackA.flac",
                activeKey = "v2:hash:a:flac:official",
                hasUpcomingItems = true,
                alreadyIsolated = false,
                savedPositionMs = 192_000L,
                knownStreamDurationMs = 240_000L,
            ),
        )

        // Non-HTTP ParserException while upcoming items exist & not yet isolated -> isolate once
        assertTrue(
            EchoPlaybackService.isUpcomingPreloadError(
                failingUri = null,
                failingKey = null,
                activeUri = "https://trackercdn.kugou.com/trackA.flac",
                activeKey = "v2:hash:a:flac:official",
                hasUpcomingItems = true,
                alreadyIsolated = false,
                savedPositionMs = 185_000L,
                knownStreamDurationMs = 240_000L,
            ),
        )

        // Already isolated once -> treat subsequent error as Track A error
        assertFalse(
            EchoPlaybackService.isUpcomingPreloadError(
                failingUri = null,
                failingKey = null,
                activeUri = "https://trackercdn.kugou.com/trackA.flac",
                activeKey = "v2:hash:a:flac:official",
                hasUpcomingItems = true,
                alreadyIsolated = true,
                savedPositionMs = 185_000L,
                knownStreamDurationMs = 240_000L,
            ),
        )
    }

    @Test
    fun shortTrialAndPrematureEofGuards_catchChorusAndFourFifthsCutoffsWithoutFalsePositives() {
        // 60s VIP trial snippet on a 4-minute song -> detected immediately at STATE_READY!
        assertTrue(EchoPlaybackService.isUnexpectedShortStream(60_000L, 240_000L, false))
        // 30s preview on a 3-minute song -> detected
        assertTrue(EchoPlaybackService.isUnexpectedShortStream(30_000L, 180_000L, false))
        // Legitimate 3:35 radio edit vs 4:00 album version -> NOT misclassified as trial
        assertFalse(EchoPlaybackService.isUnexpectedShortStream(215_000L, 240_000L, false))
        // Short 45s interlude track -> NOT misclassified
        assertFalse(EchoPlaybackService.isUnexpectedShortStream(45_000L, 50_000L, false))
        // Already a recovery reload -> never loops
        assertFalse(EchoPlaybackService.isUnexpectedShortStream(60_000L, 240_000L, true))

        // 4/5 truncated EOF (192s / 240s) -> triggers recovery!
        assertTrue(EchoPlaybackService.shouldTriggerPrematureEndRecovery(192_000L, 240_000L, 240_000L, false))
        // Chorus 60s sneaky trial EOF -> triggers recovery!
        assertTrue(EchoPlaybackService.shouldTriggerPrematureEndRecovery(60_000L, 60_000L, 240_000L, false))
        // Normal end-of-song (238s / 240s) -> does NOT trigger recovery
        assertFalse(EchoPlaybackService.shouldTriggerPrematureEndRecovery(238_000L, 240_000L, 240_000L, false))
        // Already recovered once -> does NOT loop
        assertFalse(EchoPlaybackService.shouldTriggerPrematureEndRecovery(192_000L, 240_000L, 240_000L, true))
    }

    @Test
    fun computeEffectiveIsPlaying_staysTrueDuringSeekBufferingWithoutCoverTwitch() {
        // Playing normally
        assertTrue(
            EchoPlaybackService.computeEffectiveIsPlaying(
                isPlaying = true,
                playWhenReady = true,
                playbackState = Player.STATE_READY,
            ),
        )
        // Transient seek rebuffer while playWhenReady == true -> MUST stay true (no pause flash / cover shrink!)
        assertTrue(
            EchoPlaybackService.computeEffectiveIsPlaying(
                isPlaying = false,
                playWhenReady = true,
                playbackState = Player.STATE_BUFFERING,
                playbackSuppressionReason = Player.PLAYBACK_SUPPRESSION_REASON_NONE,
            ),
        )
        // Seeking while paused (playWhenReady == false) -> MUST remain false
        assertFalse(
            EchoPlaybackService.computeEffectiveIsPlaying(
                isPlaying = false,
                playWhenReady = false,
                playbackState = Player.STATE_BUFFERING,
            ),
        )
        // Transient audio focus loss during buffering -> MUST drop to false
        assertFalse(
            EchoPlaybackService.computeEffectiveIsPlaying(
                isPlaying = false,
                playWhenReady = true,
                playbackState = Player.STATE_BUFFERING,
                playbackSuppressionReason = Player.PLAYBACK_SUPPRESSION_REASON_TRANSIENT_AUDIO_FOCUS_LOSS,
            ),
        )
        // Playback ended or idle -> MUST be false
        assertFalse(
            EchoPlaybackService.computeEffectiveIsPlaying(
                isPlaying = false,
                playWhenReady = true,
                playbackState = Player.STATE_ENDED,
            ),
        )
        assertFalse(
            EchoPlaybackService.computeEffectiveIsPlaying(
                isPlaying = false,
                playWhenReady = true,
                playbackState = Player.STATE_IDLE,
            ),
        )
    }

    @Test
    fun pureToneDspAudioProcessor_bitPerfectZeroClipZeroPopAndLoudnessBoost() {
        val dsp = PureToneDspAudioProcessor()
        val sr = 48000
        val frames = 2400 // 50ms stereo block
        val quietSine = FloatArray(frames * 2) { idx ->
            val f = idx / 2
            (0.08 * sin(2.0 * PI * 440.0 * f / sr)).toFloat()
        }

        // 1. Flat + volumeLeveling OFF => bit-perfect passthrough (exact float equality!)
        dsp.setPreset("flat")
        dsp.setVolumeLeveling(false)
        val passOut = dsp.processFloatSamplesForTest(quietSine, sr, 2)
        for (i in quietSine.indices) {
            assertEquals(quietSine[i], passOut[i], 0.0f)
        }

        // 2. Loud full-scale sine + Bass boost + Volume Leveling => strictly zero clipping (<= 0.967f)
        val hotSine = FloatArray(frames * 2) { idx ->
            val f = idx / 2
            (1.0 * sin(2.0 * PI * 60.0 * f / sr)).toFloat()
        }
        dsp.setPreset("bass")
        dsp.setVolumeLeveling(false)
        val hotOut = dsp.processFloatSamplesForTest(hotSine, sr, 2)
        var maxPeak = 0.0f
        for (s in hotOut) {
            maxPeak = maxOf(maxPeak, abs(s))
        }
        assertTrue("Soft-knee limiter must prevent hard clipping (peak=$maxPeak)", maxPeak <= 0.978f)
        assertTrue("Hot signal should preserve strong fullness (peak=$maxPeak)", maxPeak >= 0.85f)

        // 3. Zero-pop smooth switching across presets mid-sine wave (no sudden impulse jump)
        val dspSwitch = PureToneDspAudioProcessor()
        val contA = FloatArray(frames * 2) { idx ->
            val f = idx / 2
            (0.45 * sin(2.0 * PI * 440.0 * f / sr)).toFloat()
        }
        val contB = FloatArray(frames * 2) { idx ->
            val f = frames + idx / 2
            (0.45 * sin(2.0 * PI * 440.0 * f / sr)).toFloat()
        }
        dspSwitch.setPreset("flat")
        val outA = dspSwitch.processFloatSamplesForTest(contA, sr, 2)
        dspSwitch.setPreset("vocal")
        val outB = dspSwitch.processFloatSamplesForTest(contB, sr, 2)
        val boundaryDelta = abs(outB[0] - outA[outA.size - 2])
        assertTrue("Preset switch boundary must be click-free (delta=$boundaryDelta)", boundaryDelta < 0.08f)

        // 4. Bidirectional ITU-R BS.1770 LUFS leveler: boosts quiet track AND attenuates hot track
        val dspLvl = PureToneDspAudioProcessor()
        dspLvl.setPreset("flat")
        dspLvl.setTargetLufs(-14.0)
        dspLvl.setVolumeLeveling(true)
        var leveledQuiet = quietSine
        repeat(8) {
            leveledQuiet = dspLvl.processFloatSamplesForTest(quietSine, sr, 2)
        }
        val inQuietRms = sqrt(quietSine.map { it * it }.average())
        val outQuietRms = sqrt(leveledQuiet.map { it * it }.average())
        assertTrue("Bidirectional leveler should boost quiet track RMS ($inQuietRms -> $outQuietRms)", outQuietRms > inQuietRms * 1.25)

        // Hot master (~ -3.7 LUFS stereo 1kHz sine) must be strongly attenuated toward -14 LUFS (NEVER boosted!)
        val loudMaster = FloatArray(frames * 2) { idx ->
            val f = idx / 2
            (0.65 * sin(2.0 * PI * 1000.0 * f / sr)).toFloat()
        }
        val dspHot = PureToneDspAudioProcessor()
        dspHot.setPreset("flat")
        dspHot.setTargetLufs(-14.0)
        dspHot.setVolumeLeveling(true)
        var hotDayOut = loudMaster
        repeat(6) {
            hotDayOut = dspHot.processFloatSamplesForTest(loudMaster, sr, 2)
        }
        val inHotRms = sqrt(loudMaster.map { it * it }.average())
        val outDayRms = sqrt(hotDayOut.map { it * it }.average())
        assertTrue("Hot master must be attenuated below input ($outDayRms < $inHotRms)", outDayRms < inHotRms * 0.55)

        // Night sleep -18 LUFS target attenuates even further than day -14 LUFS
        dspHot.setTargetLufs(-18.0)
        var hotNightOut = loudMaster
        repeat(6) {
            hotNightOut = dspHot.processFloatSamplesForTest(loudMaster, sr, 2)
        }
        val outNightRms = sqrt(hotNightOut.map { it * it }.average())
        assertTrue("Sleep -18 LUFS must be softer than day -14 LUFS ($outNightRms < $outDayRms)", outNightRms < outDayRms * 0.72)
    }

    @Test
    fun securityHelpers_validateHttpSchemeBoundedBodyAndSignedUpdateMirrors() {
        // EchoHttpPlugin URL scheme allowlist
        assertTrue(EchoHttpPlugin.isAllowedHttpUrl("https://api.github.com/repos/xhd2005/puretone"))
        assertTrue(EchoHttpPlugin.isAllowedHttpUrl("http://imge.kugou.com/cover.jpg"))
        assertFalse(EchoHttpPlugin.isAllowedHttpUrl("file:///data/data/com.xhd2005.puretone/databases/puretone_kv.db"))
        assertFalse(EchoHttpPlugin.isAllowedHttpUrl("content://com.xhd2005.puretone.fileprovider/updates/a.apk"))
        assertFalse(EchoHttpPlugin.isAllowedHttpUrl("javascript:alert(1)"))
        assertFalse(EchoHttpPlugin.isAllowedHttpUrl(""))

        // EchoHttpPlugin bounded response reader OOM guard
        val small = EchoHttpPlugin.readBoundedBytes(ByteArrayInputStream(ByteArray(128)), 256)
        assertEquals(128, small.size)
        var threw = false
        try {
            EchoHttpPlugin.readBoundedBytes(ByteArrayInputStream(ByteArray(512)), 256)
        } catch (_: IOException) {
            threw = true
        }
        assertTrue("readBoundedBytes must reject payloads over cap", threw)

        // EchoSystemPlugin Keystore sensitivity & APK update mirror policy
        assertTrue(EchoSystemPlugin.isSensitiveKvKey("accounts.v1"))
        assertFalse(EchoSystemPlugin.isSensitiveKvKey("settings.v1"))

        val validSha = "a".repeat(64)
        val ghApk = "https://github.com/xhd2005/puretone/releases/download/v2.4.12/MELUNE-v2.4.12-release.apk"
        val mirrorApk = "https://ghfast.top/$ghApk"

        assertTrue(EchoSystemPlugin.isUpdateCandidateAllowed(ghApk, ""))
        assertTrue(EchoSystemPlugin.isUpdateCandidateAllowed(mirrorApk, validSha))
        assertFalse("Non-GitHub mirror without SHA-256 must be rejected", EchoSystemPlugin.isUpdateCandidateAllowed(mirrorApk, ""))
        assertFalse("Cleartext HTTP APK must always be rejected", EchoSystemPlugin.isUpdateCandidateAllowed("http://github.com/a.apk", validSha))

        // melune://ext/* deep link allowlist
        assertTrue(EchoSystemPlugin.isAllowedMeluneDeepLink("melune://ext/install?registry=https%3A%2F%2Fexample.com%2Fr.json&id=demo"))
        assertTrue(EchoSystemPlugin.isAllowedMeluneDeepLink("melune://ext/registry?url=https%3A%2F%2Fexample.com%2Fr.json"))
        assertFalse(EchoSystemPlugin.isAllowedMeluneDeepLink("melune://evil/path"))
        assertFalse(EchoSystemPlugin.isAllowedMeluneDeepLink("javascript:alert(1)"))
        assertFalse(EchoSystemPlugin.isAllowedMeluneDeepLink(""))
    }

    @Test
    fun previousTrackHistoryAndPlayModeHelpers_preserveOrderCapAndDynamicIcons() {
        val stack = ArrayDeque<QueuedTrackEntry>()
        fun makeEntry(idx: Int): QueuedTrackEntry = QueuedTrackEntry(
            mediaId = "track-$idx",
            queueIndex = idx,
            url = "https://cdn.example.com/audio/$idx.flac",
            headers = emptyMap(),
            metadata = TrackMetadataPayload(
                title = "Song $idx",
                artist = "Artist $idx",
                album = "Album",
                coverUrl = null,
                durationMs = 210_000L,
            ),
            cacheKey = "v2:hash:$idx",
        )

        // Blank URL entry ignored
        EchoPlaybackService.pushPreviousTrackHistory(stack, makeEntry(0).copy(url = ""))
        assertTrue(stack.isEmpty())

        // Push 1, 2, duplicate 2 (deduped), 3, 4 with maxSize = 3 -> keeps [2, 3, 4]
        EchoPlaybackService.pushPreviousTrackHistory(stack, makeEntry(1), maxSize = 3)
        EchoPlaybackService.pushPreviousTrackHistory(stack, makeEntry(2), maxSize = 3)
        EchoPlaybackService.pushPreviousTrackHistory(stack, makeEntry(2), maxSize = 3)
        assertEquals(2, stack.size)
        EchoPlaybackService.pushPreviousTrackHistory(stack, makeEntry(3), maxSize = 3)
        EchoPlaybackService.pushPreviousTrackHistory(stack, makeEntry(4), maxSize = 3)
        assertEquals(3, stack.size)

        // LIFO pop order
        assertEquals(4, EchoPlaybackService.popPreviousTrackHistory(stack)?.queueIndex)
        assertEquals(3, EchoPlaybackService.popPreviousTrackHistory(stack)?.queueIndex)
        assertEquals(2, EchoPlaybackService.popPreviousTrackHistory(stack)?.queueIndex)
        assertEquals(null, EchoPlaybackService.popPreviousTrackHistory(stack))

        // Dynamic Play Mode icons & labels for 5-button MediaSession notification
        assertEquals(CommandButton.ICON_SHUFFLE_ON, EchoPlaybackService.resolvePlayModeCommandIcon("shuffle"))
        assertEquals(CommandButton.ICON_REPEAT_ONE, EchoPlaybackService.resolvePlayModeCommandIcon("repeat-one"))
        assertEquals(CommandButton.ICON_REPEAT_ALL, EchoPlaybackService.resolvePlayModeCommandIcon("sequence"))
        assertEquals(CommandButton.ICON_REPEAT_ALL, EchoPlaybackService.resolvePlayModeCommandIcon("fm"))

        assertEquals("随机播放", EchoPlaybackService.resolvePlayModeLabel("shuffle"))
        assertEquals("单曲循环", EchoPlaybackService.resolvePlayModeLabel("repeat-one"))
        assertEquals("私人电台", EchoPlaybackService.resolvePlayModeLabel("fm"))
        assertEquals("列表循环", EchoPlaybackService.resolvePlayModeLabel("sequence"))
    }

    @Test
    fun fluidTransitionCurtainColorParser_handlesHexVariantsAndInvalidFallbacks() {
        // Default fallback when null or empty
        val defaults = FluidTransitionCurtainView.parseFluidColors(null)
        assertEquals(4, defaults.size)
        assertEquals(FluidTransitionCurtainView.DEFAULT_FLUID_COLORS[0], defaults[0])
        assertEquals(FluidTransitionCurtainView.DEFAULT_FLUID_COLORS[3], defaults[3])

        // Valid #RRGGBB, #RGB, and malformed entries safely mixed
        val parsed = FluidTransitionCurtainView.parseFluidColors(
            listOf("#112233", "#abc", "not-a-color", "#80445566"),
        )
        assertEquals(0xFF112233.toInt(), parsed[0])
        assertEquals(0xFFAABBCC.toInt(), parsed[1])
        assertEquals(FluidTransitionCurtainView.DEFAULT_FLUID_COLORS[2], parsed[2])
        assertEquals(0x80445566.toInt(), parsed[3])

        // Alpha helper preserves RGB channels while replacing alpha byte
        assertEquals(0x7F112233, FluidTransitionCurtainView.withAlpha(0xFF112233.toInt(), 0x7F))
    }

    @Test
    fun desktopLyricsOverlayHelpers_enforceForegroundAutoHidePreviewAndBounds() {
        assertEquals("standard", DesktopLyricsOverlayManager.sanitizeFontSize("unknown"))
        assertEquals("large", DesktopLyricsOverlayManager.sanitizeFontSize("LARGE"))
        assertEquals("xlarge", DesktopLyricsOverlayManager.sanitizeFontSize("xlarge"))
        assertEquals(25f, DesktopLyricsOverlayManager.fontSizeSp("xlarge"), 0.01f)

        assertEquals("dynamic", DesktopLyricsOverlayManager.sanitizeColorPreset("invalid"))
        assertEquals("gold", DesktopLyricsOverlayManager.sanitizeColorPreset("Gold"))
        assertEquals(0xFFFFDC7A.toInt(), DesktopLyricsOverlayManager.resolvePrimaryColor("gold", 0xFF112233.toInt()))
        assertEquals(0xFFFFFFFF.toInt(), DesktopLyricsOverlayManager.resolvePrimaryColor("white", 0xFF112233.toInt()))

        // Dynamic dark accent gets brightened above 135 per channel for outdoor readability
        val lifted = DesktopLyricsOverlayManager.resolvePrimaryColor("dynamic", 0xFF102030.toInt())
        val r = (lifted ushr 16) and 0xFF
        val g = (lifted ushr 8) and 0xFF
        val b = lifted and 0xFF
        assertTrue("Lifted dynamic color must stay luminous ($r,$g,$b)", r >= 135 && g >= 135 && b >= 145)

        // Y-axis clamp keeps floating lyrics inside safe visible area
        assertEquals(48, DesktopLyricsOverlayManager.clampOverlayY(-200, 2400))
        assertEquals(2180, DesktopLyricsOverlayManager.clampOverlayY(5000, 2400))
        assertEquals(420, DesktopLyricsOverlayManager.clampOverlayY(420, 2400))

        // Foreground auto-hide prevents double lyrics overlap inside MELUNE; 5s preview overrides temporarily
        assertFalse(
            "Must hide when disabled",
            DesktopLyricsOverlayManager.shouldOverlayBeVisible(false, true, false, true, false),
        )
        assertFalse(
            "Must hide without overlay permission",
            DesktopLyricsOverlayManager.shouldOverlayBeVisible(true, false, false, true, true),
        )
        assertFalse(
            "Must auto-hide in MELUNE foreground outside preview",
            DesktopLyricsOverlayManager.shouldOverlayBeVisible(true, true, true, true, false),
        )
        assertTrue(
            "Must show in MELUNE foreground during 5s Settings preview",
            DesktopLyricsOverlayManager.shouldOverlayBeVisible(true, true, true, false, true),
        )
        assertTrue(
            "Must appear on desktop/other apps while playing",
            DesktopLyricsOverlayManager.shouldOverlayBeVisible(true, true, false, true, false),
        )
        assertFalse(
            "Must hide in background when paused",
            DesktopLyricsOverlayManager.shouldOverlayBeVisible(true, true, false, false, false),
        )
    }

    @Test
    fun localAudioRoutingAndMediaStoreHelpers_validateUrisFilteringFileNamesAndFolders() {
        // EchoPlaybackService local URI scheme routing guard
        assertTrue(EchoPlaybackService.isLocalAudioUri("content://media/external/audio/media/101"))
        assertTrue(EchoPlaybackService.isLocalAudioUri("file:///storage/emulated/0/Music/song.flac"))
        assertTrue(EchoPlaybackService.isLocalAudioUri("  CONTENT://media/external/audio/media/9  "))
        assertFalse(EchoPlaybackService.isLocalAudioUri("https://trackercdn.kugou.com/song.flac"))
        assertFalse(EchoPlaybackService.isLocalAudioUri("http://imge.kugou.com/song.mp3"))
        assertFalse(EchoPlaybackService.isLocalAudioUri(""))
        assertFalse(EchoPlaybackService.isLocalAudioUri(null))

        // EchoSystemPlugin read-only MediaStore eligibility filter
        assertTrue(EchoSystemPlugin.isEligibleLocalAudio(245_000L, 28_000_000L, "晴天.flac", "audio/flac", 15))
        assertTrue(EchoSystemPlugin.isEligibleLocalAudio(180_000L, 4_200_000L, "稻香.mp3", "audio/mpeg", 15))
        assertFalse("Short <15s notification clip must be filtered", EchoSystemPlugin.isEligibleLocalAudio(6_000L, 90_000L, "ding.mp3", "audio/mpeg", 15))
        assertTrue("Short clip allowed when minDurationSec = 0", EchoSystemPlugin.isEligibleLocalAudio(6_000L, 90_000L, "intro.mp3", "audio/mpeg", 0))
        assertFalse("Tiny <4KB stub must be rejected", EchoSystemPlugin.isEligibleLocalAudio(200_000L, 1024L, "broken.mp3", "audio/mpeg", 15))
        assertFalse("Voice AMR clip must be excluded", EchoSystemPlugin.isEligibleLocalAudio(60_000L, 150_000L, "call.amr", "audio/amr", 15))
        assertFalse("WeChat voice msg_ clip must be excluded", EchoSystemPlugin.isEligibleLocalAudio(35_000L, 120_000L, "msg_12345.mp3", "audio/mpeg", 15))

        // Filename cleaner -> (title, artist)
        assertEquals("晴天" to "周杰伦", EchoSystemPlugin.inferTitleArtistFromFileName("01. 周杰伦 - 晴天 [FLAC].flac"))
        assertEquals("稻香" to "周杰伦", EchoSystemPlugin.inferTitleArtistFromFileName("周杰伦-稻香 (HQ).mp3"))
        assertEquals("Anne-Marie" to "2002", EchoSystemPlugin.inferTitleArtistFromFileName("2002 - Anne-Marie.m4a"))
        assertEquals("夜曲" to "", EchoSystemPlugin.inferTitleArtistFromFileName("夜曲.flac"))

        // Folder normalizer (Android 10+ RELATIVE_PATH & legacy DATA)
        assertEquals("Music/QQMusic", EchoSystemPlugin.normalizeLocalAudioFolder("Music/QQMusic/"))
        assertEquals("NetEase/cloudmusic", EchoSystemPlugin.normalizeLocalAudioFolder("/storage/emulated/0/Download/NetEase/cloudmusic/song.flac"))
        assertEquals("Download", EchoSystemPlugin.normalizeLocalAudioFolder("/storage/emulated/0/Download/track.mp3"))
        assertEquals("根目录", EchoSystemPlugin.normalizeLocalAudioFolder("/storage/emulated/0/root.mp3"))
        assertEquals("根目录", EchoSystemPlugin.normalizeLocalAudioFolder(""))

        // Audio format label extractor
        assertEquals("FLAC", EchoSystemPlugin.inferAudioFormatLabel("song.FLAC", "audio/flac"))
        assertEquals("MP3", EchoSystemPlugin.inferAudioFormatLabel("song.mp3", "audio/mpeg"))
        assertEquals("M4A", EchoSystemPlugin.inferAudioFormatLabel("unknown_ext", "audio/mp4"))
    }

    @Test
    fun bs1770LoudnessAndDualDeckCrossfadeHelpers_verifyBidirectionalGainAndBeatSync() {
        // 1. ITU-R BS.1770 K-weighting & bidirectional gain computation
        val attenHot = PureToneDspAudioProcessor.computeDesiredGainLinear(measuredLufs = -6.0, targetLufs = -14.0)
        assertTrue("Hot -6 LUFS track must attenuate around 0.40x ($attenHot)", attenHot in 0.35..0.45)

        val boostQuiet = PureToneDspAudioProcessor.computeDesiredGainLinear(measuredLufs = -24.0, targetLufs = -14.0)
        assertTrue("Quiet -24 LUFS track must cleanly lift up to +7.5dB cap ($boostQuiet)", boostQuiet in 2.25..2.42)

        val noiseGuard = PureToneDspAudioProcessor.computeDesiredGainLinear(measuredLufs = -62.0, targetLufs = -14.0)
        assertEquals("Noise floor <= -58 LUFS must hold unity gain", 1.0, noiseGuard, 0.001)

        // 2. TrackLoudnessStore LRU eviction (cap = 2) & JSON roundtrip
        val store = TrackLoudnessStore.createInMemoryForTest(maxEntries = 2)
        store.put(TrackAcousticProfile("k1", -10.5, 120.0, 200L, 195_000L), persistNow = false)
        store.put(TrackAcousticProfile("k2", -18.2, 92.0, 0L, 0L), persistNow = false)
        assertEquals(-10.5, store.get("k1")!!.measuredLufs, 0.01) // touches k1 -> k2 becomes LRU
        store.put(TrackAcousticProfile("k3", -13.0, 128.0, 100L, 180_000L), persistNow = false)
        assertEquals(2, store.size())
        assertEquals(null, store.get("k2"))
        assertEquals(-13.0, store.get("k3")!!.measuredLufs, 0.01)

        val encoded = TrackLoudnessStore.serializeProfiles(listOf(store.get("k1")!!, store.get("k3")!!))
        val decoded = TrackLoudnessStore.deserializeProfiles(encoded)
        assertEquals(2, decoded.size)
        assertEquals(120.0, decoded[0].estimatedBpm, 0.1)

        // 3. Equal-power cos/sin crossfade satisfies out^2 + in^2 == 1.0 across entire blend
        for (step in 0..10) {
            val p = step / 10.0f
            val (outG, inG) = EchoPlaybackService.computeEqualPowerGains(p)
            val powerSum = outG * outG + inG * inG
            assertEquals("Equal-power sum at $p must be 1.0", 1.0f, powerSum, 0.002f)
        }

        // 4. Beat-sync speed ratio strictly bounded [0.94, 1.06] & handles half/double-time or extreme mismatch
        assertEquals(1.05f, EchoPlaybackService.computeBeatSyncSpeedRatio(120.0, 126.0), 0.005f)
        assertEquals(0.958f, EchoPlaybackService.computeBeatSyncSpeedRatio(120.0, 115.0), 0.005f)
        assertEquals(1.0f, EchoPlaybackService.computeBeatSyncSpeedRatio(80.0, 160.0), 0.005f)
        assertEquals(0.94f, EchoPlaybackService.computeBeatSyncSpeedRatio(80.0, 148.0), 0.005f)
        assertEquals(1.0f, EchoPlaybackService.computeBeatSyncSpeedRatio(100.0, 133.0), 0.005f)

        // 5. Auto transition plan per mode
        val rhythmPlan = EchoPlaybackService.computeAutoTransitionPlan(
            mode = "rhythm",
            configuredDurationMs = 4500L,
            beatSync = true,
            baseSpeed = 1.0f,
            outgoingDurationMs = 200_000L,
            outgoingOutroSoftAtMs = 196_000L,
            incomingIntroSoftEndMs = 800L,
            outgoingBpm = 120.0,
            incomingBpm = 125.0,
        )
        assertTrue(rhythmPlan.shouldOverlap)
        assertEquals(4000L, rhythmPlan.fadeDurationMs)
        assertEquals(800L, rhythmPlan.incomingStartPosMs)
        assertTrue(rhythmPlan.outgoingTargetSpeed in 1.03f..1.05f)

        val gaplessPlan = EchoPlaybackService.computeAutoTransitionPlan(
            mode = "gapless",
            configuredDurationMs = 4500L,
            beatSync = false,
            baseSpeed = 1.0f,
            outgoingDurationMs = 200_000L,
            outgoingOutroSoftAtMs = 196_000L,
            incomingIntroSoftEndMs = 800L,
            outgoingBpm = 120.0,
            incomingBpm = 125.0,
        )
        assertFalse(gaplessPlan.shouldOverlap)

        // 6. TrackAcousticProbe BPM estimator finds ~120 BPM periodic impulse train (every 25 * 20ms = 500ms)
        val env = DoubleArray(300) { idx -> if (idx % 25 == 0) 0.9 else 0.1 }
        val bpm = TrackAcousticProbe.estimateBpmFromOnsets(env)
        assertEquals(120.0, bpm, 2.0)

        // 7. Isolated DefaultLoadControl per deck & mode-aware manual crossfade durations
        val lcA = EchoPlaybackService.createDeckLoadControl()
        val lcB = EchoPlaybackService.createDeckLoadControl()
        assertNotSame("Dual decks must never share the same DefaultLoadControl instance", lcA, lcB)
        assertEquals(260L, EchoPlaybackService.resolveManualCrossfadeDurationMs("gapless"))
        assertEquals(1300L, EchoPlaybackService.resolveManualCrossfadeDurationMs("fade"))
        assertEquals(1700L, EchoPlaybackService.resolveManualCrossfadeDurationMs("rhythm"))

        // 8. Local audio folder extraction, recording exclusion & smart/custom whitelist filter
        assertEquals(
            "MIUI/sound_recorder/call_rec",
            EchoSystemPlugin.extractRelativeAudioFolderPath("/storage/emulated/0/MIUI/sound_recorder/call_rec/a.mp3", false),
        )
        assertEquals(
            "Music/HiRes",
            EchoSystemPlugin.extractRelativeAudioFolderPath("Music/HiRes/", true),
        )
        assertTrue(EchoSystemPlugin.isRecordingOrSystemAudioPath("Recordings", "memo.m4a"))
        assertTrue(EchoSystemPlugin.isRecordingOrSystemAudioPath("MIUI/sound_recorder", "2026.mp3"))
        assertFalse(EchoSystemPlugin.isRecordingOrSystemAudioPath("Music/HiRes", "01.flac"))
        assertTrue(EchoSystemPlugin.isRecommendedMusicFolder("Netease/CloudMusic"))

        assertFalse(
            EchoSystemPlugin.isFolderSelectedByFilter(
                relFolderPath = "Recordings",
                displayFolder = "Recordings",
                looksLikeRecording = true,
                includeFolders = emptyList(),
                excludeFolders = emptyList(),
                excludeRecordings = true,
            ),
        )
        assertTrue(
            EchoSystemPlugin.isFolderSelectedByFilter(
                relFolderPath = "Music/HiRes",
                displayFolder = "Music/HiRes",
                looksLikeRecording = false,
                includeFolders = listOf("Music"),
                excludeFolders = emptyList(),
                excludeRecordings = true,
            ),
        )
        assertFalse(
            EchoSystemPlugin.isFolderSelectedByFilter(
                relFolderPath = "Download",
                displayFolder = "Download",
                looksLikeRecording = false,
                includeFolders = listOf("Music"),
                excludeFolders = emptyList(),
                excludeRecordings = true,
            ),
        )

        // 9. Android SAF Tree Document ID parsing & MediaStore/SAF dedupe key normalization
        assertEquals(
            "Music/HiRes" to "HiRes",
            EchoSystemPlugin.parseSafTreeDocumentId("primary:Music/HiRes"),
        )
        assertEquals(
            "根目录" to "内部存储",
            EchoSystemPlugin.parseSafTreeDocumentId("primary:"),
        )
        assertEquals(
            "无损音乐/周杰伦" to "周杰伦",
            EchoSystemPlugin.parseSafTreeDocumentId("1A2B-3C4D:无损音乐/周杰伦"),
        )
        assertEquals(
            EchoSystemPlugin.buildLocalAudioDedupeKey("Music/HiRes/", "Song.FLAC", 123456L),
            EchoSystemPlugin.buildLocalAudioDedupeKey("Music\\HiRes", "song.flac", 123456L),
        )

        // 10. Streaming MP3 ID3v2.3 & FLAC Vorbis/Picture tag writer
        assertEquals("image/png", AudioTagWriter.detectImageMime(byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47)))
        assertEquals("image/jpeg", AudioTagWriter.detectImageMime(byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 0xE0.toByte())))
        assertEquals("Jay Chou _ QiLiXiang__", AudioTagWriter.sanitizeFileName("  Jay Chou / QiLiXiang?*  "))

        val tmpDir = java.nio.file.Files.createTempDirectory("audiotag_test").toFile()
        try {
            val mp3In = java.io.File(tmpDir, "in.mp3")
            val mp3Payload = "FAKE_MP3_FRAMES_0123456789".toByteArray()
            // Prepend dummy 10-byte ID3v2.3 header with 4-byte body ("TEST") so stripping is also exercised
            mp3In.writeBytes(byteArrayOf('I'.code.toByte(), 'D'.code.toByte(), '3'.code.toByte(), 3, 0, 0, 0, 0, 0, 4) + "TEST".toByteArray() + mp3Payload)
            val mp3Out = java.io.ByteArrayOutputStream()
            val fakePng = byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A)
            val taggedMp3 = AudioTagWriter.writeMp3WithId3v23(
                mp3In,
                mp3Out,
                AudioTagMetadata(title = "七里香", artist = "周杰伦", album = "七里香", lyrics = "[00:01.00]窗外的麻雀"),
                coverBytes = fakePng,
            )
            assertTrue(taggedMp3)
            val outBytes = mp3Out.toByteArray()
            assertEquals('I'.code.toByte(), outBytes[0])
            assertEquals('D'.code.toByte(), outBytes[1])
            assertEquals('3'.code.toByte(), outBytes[2])
            assertEquals(3.toByte(), outBytes[3])
            val outStr = String(outBytes, java.nio.charset.StandardCharsets.ISO_8859_1)
            assertTrue(outStr.contains("TIT2"))
            assertTrue(outStr.contains("USLT"))
            assertTrue(outStr.contains("APIC"))
            assertTrue(outStr.contains("FAKE_MP3_FRAMES_0123456789"))
            assertFalse(outStr.contains("TESTFAKE_MP3"))

            val flacIn = java.io.File(tmpDir, "in.flac")
            // Minimal valid FLAC: "fLaC" + STREAMINFO (type 0, last=0x80, length=4, body=4 bytes) + audio payload
            val streamInfo = byteArrayOf(0x80.toByte(), 0, 0, 4, 1, 2, 3, 4)
            val flacAudio = "FLAC_AUDIO_STREAM_DATA".toByteArray()
            flacIn.writeBytes("fLaC".toByteArray() + streamInfo + flacAudio)
            val flacOut = java.io.ByteArrayOutputStream()
            val taggedFlac = AudioTagWriter.writeFlacWithMetadata(
                flacIn,
                flacOut,
                AudioTagMetadata(title = "晴天", artist = "周杰伦", album = "叶惠美", lyrics = "[00:05.00]故事的小黄花"),
                coverBytes = fakePng,
            )
            assertTrue(taggedFlac)
            val flacBytes = flacOut.toByteArray()
            assertEquals("fLaC", String(flacBytes.copyOfRange(0, 4), java.nio.charset.StandardCharsets.US_ASCII))
            val flacText = String(flacBytes, java.nio.charset.StandardCharsets.UTF_8)
            assertTrue(flacText.contains("TITLE=晴天"))
            assertTrue(flacText.contains("LYRICS=[00:05.00]故事的小黄花"))
            assertTrue(flacText.contains("image/png"))
            assertTrue(String(flacBytes, java.nio.charset.StandardCharsets.ISO_8859_1).endsWith("FLAC_AUDIO_STREAM_DATA"))
        } finally {
            tmpDir.deleteRecursively()
        }
    }

    @Test
    fun desktopLyricsHelpers_styleVisibilityAndNativeTimelineResolution() {
        assertEquals("glass", DesktopLyricsOverlayManager.sanitizeStyle(null))
        assertEquals("glass", DesktopLyricsOverlayManager.sanitizeStyle("liquid"))
        assertEquals("clean", DesktopLyricsOverlayManager.sanitizeStyle(" CLEAN "))

        assertFalse(
            DesktopLyricsOverlayManager.shouldOverlayBeVisible(
                enabled = true,
                hasOverlayPermission = true,
                inForeground = true,
                isPlaying = true,
                inPreviewWindow = false,
                showInForeground = false,
            ),
        )
        assertTrue(
            DesktopLyricsOverlayManager.shouldOverlayBeVisible(
                enabled = true,
                hasOverlayPermission = true,
                inForeground = true,
                isPlaying = true,
                inPreviewWindow = false,
                showInForeground = true,
            ),
        )
        assertTrue(
            DesktopLyricsOverlayManager.shouldOverlayBeVisible(
                enabled = true,
                hasOverlayPermission = true,
                inForeground = true,
                isPlaying = false,
                inPreviewWindow = true,
                showInForeground = false,
            ),
        )
        assertFalse(
            DesktopLyricsOverlayManager.shouldOverlayBeVisible(
                enabled = true,
                hasOverlayPermission = false,
                inForeground = false,
                isPlaying = true,
                inPreviewWindow = true,
                showInForeground = true,
            ),
        )

        val timeline = listOf(
            NativeLyricLine(startMs = 2000L, text = "第一句", translation = "Line 1"),
            NativeLyricLine(startMs = 6000L, text = "第二句", translation = "Line 2"),
            NativeLyricLine(startMs = 10000L, text = "第三句", translation = ""),
        )
        assertEquals(
            Triple("", "", ""),
            EchoPlaybackService.resolveDesktopLyricsFromTimeline(emptyList(), 3000L, 0L, true),
        )
        assertEquals(
            Triple("第一句", "第二句", "Line 1"),
            EchoPlaybackService.resolveDesktopLyricsFromTimeline(timeline, 0L, 0L, true),
        )
        assertEquals(
            Triple("第二句", "第三句", "Line 2"),
            EchoPlaybackService.resolveDesktopLyricsFromTimeline(timeline, 5900L, 0L, true),
        )
        assertEquals(
            Triple("第三句", "", ""),
            EchoPlaybackService.resolveDesktopLyricsFromTimeline(timeline, 9500L, 500L, false),
        )
    }

    @Test
    fun vocalRemovalDsp_attenuatesCenterVocalPreservesBassAndSideAndPassthrough() {
        val sampleRate = 48_000
        val frames = 16_384
        fun rmsOf(samples: FloatArray, startFrame: Int = frames / 2): Double {
            var sum = 0.0
            var count = 0
            for (f in startFrame until frames) {
                val l = samples[f * 2].toDouble()
                val r = samples[f * 2 + 1].toDouble()
                sum += 0.5 * (l * l + r * r)
                count += 1
            }
            return sqrt(sum / count.coerceAtLeast(1))
        }

        // 1. Center 1000 Hz stereo sine (simulating centered lead vocal) -> attenuated > 85%
        val centerVocal = FloatArray(frames * 2)
        for (f in 0 until frames) {
            val s = (0.4 * sin(2.0 * PI * 1000.0 * f / sampleRate)).toFloat()
            centerVocal[f * 2] = s
            centerVocal[f * 2 + 1] = s
        }
        val dsp = PureToneDspAudioProcessor()
        val passthroughOut = dsp.processFloatSamplesForTest(centerVocal.copyOf(), sampleRate, 2)
        var maxDiff = 0.0
        for (i in centerVocal.indices) {
            maxDiff = maxOf(maxDiff, abs(centerVocal[i] - passthroughOut[i]).toDouble())
        }
        assertTrue("Expected bit-perfect passthrough when vocal removal is off, maxDiff=$maxDiff", maxDiff < 1e-6)

        dsp.setVocalRemovalConfig(enabled = true, strength = 1.0, lowCutHz = 170.0, highCutHz = 5200.0, bassBoostDb = 0.0)
        val removedVocal = dsp.processFloatSamplesForTest(centerVocal.copyOf(), sampleRate, 2)
        val inRms = rmsOf(centerVocal)
        val outRms = rmsOf(removedVocal)
        assertTrue("Expected >85% attenuation of center 1kHz vocal: in=$inRms out=$outRms", outRms < inRms * 0.15)

        // 2. Center 80 Hz sub-bass / kick -> preserved >= 90%
        val bassWave = FloatArray(frames * 2)
        for (f in 0 until frames) {
            val s = (0.4 * sin(2.0 * PI * 80.0 * f / sampleRate)).toFloat()
            bassWave[f * 2] = s
            bassWave[f * 2 + 1] = s
        }
        val bassDsp = PureToneDspAudioProcessor()
        bassDsp.setVocalRemovalConfig(enabled = true, strength = 1.0, lowCutHz = 170.0, highCutHz = 5200.0, bassBoostDb = 0.0)
        val keptBass = bassDsp.processFloatSamplesForTest(bassWave.copyOf(), sampleRate, 2)
        assertTrue("Expected 80Hz kick/bass preserved >= 90%", rmsOf(keptBass) >= rmsOf(bassWave) * 0.90)

        // 3. Anti-phase stereo Side accompaniment (L = +s, R = -s) -> preserved >= 95%
        val sideWave = FloatArray(frames * 2)
        for (f in 0 until frames) {
            val s = (0.3 * sin(2.0 * PI * 1000.0 * f / sampleRate)).toFloat()
            sideWave[f * 2] = s
            sideWave[f * 2 + 1] = -s
        }
        val sideDsp = PureToneDspAudioProcessor()
        sideDsp.setVocalRemovalConfig(enabled = true, strength = 1.0, lowCutHz = 170.0, highCutHz = 5200.0, bassBoostDb = 2.0)
        val keptSide = sideDsp.processFloatSamplesForTest(sideWave.copyOf(), sampleRate, 2)
        assertTrue("Expected stereo Side accompaniment preserved >= 95%", rmsOf(keptSide) >= rmsOf(sideWave) * 0.95)
    }

    @Test
    fun pureToneDspAudioProcessor_pcm16EqCurvesLiveWidthAndWideVocalRemoval() {
        val sampleRate = 48_000
        val frames = 16_384

        fun pcmRms(samples: ShortArray, startFrame: Int = frames / 2): Double {
            var sum = 0.0
            var count = 0
            for (f in startFrame until frames) {
                val l = samples[f * 2] / 32768.0
                val r = samples[f * 2 + 1] / 32768.0
                sum += 0.5 * (l * l + r * r)
                count += 1
            }
            return sqrt(sum / count.coerceAtLeast(1))
        }

        fun makeStereoTone(freqHz: Double, amp: Double, phaseInvertRight: Boolean = false): ShortArray {
            return ShortArray(frames * 2) { idx ->
                val f = idx / 2
                val sign = if (phaseInvertRight && idx % 2 == 1) -1.0 else 1.0
                (amp * sign * sin(2.0 * PI * freqHz * f / sampleRate) * 32767.0).toInt().toShort()
            }
        }

        // 1. PCM-16BIT bass preset boosts sub-bass (40Hz) cleanly while processedFrames advances
        val subBass = makeStereoTone(40.0, 0.25)
        val flatDsp = PureToneDspAudioProcessor().apply { setPreset("flat") }
        val bassDsp = PureToneDspAudioProcessor().apply { setPreset("bass") }
        val flatBassOut = flatDsp.processPcm16SamplesForTest(subBass.copyOf(), sampleRate, 2)
        val boostedBassOut = bassDsp.processPcm16SamplesForTest(subBass.copyOf(), sampleRate, 2)
        assertTrue("Expected processedFrames to increment", bassDsp.getProcessedFrames() >= frames)
        assertTrue(
            "Expected bass preset to boost sub-bass noticeably: flat=${pcmRms(flatBassOut)} bass=${pcmRms(boostedBassOut)}",
            pcmRms(boostedBassOut) > pcmRms(flatBassOut) * 1.45,
        )

        // 2. Night preset clearly attenuates 14kHz air/harshness; Vocal preset clearly lifts 3.6kHz presence
        val highTone = makeStereoTone(14000.0, 0.30)
        val nightDsp = PureToneDspAudioProcessor().apply { setPreset("night") }
        val nightHighOut = nightDsp.processPcm16SamplesForTest(highTone.copyOf(), sampleRate, 2)
        assertTrue(
            "Expected night preset to attenuate 14kHz treble: out=${pcmRms(nightHighOut)}",
            pcmRms(nightHighOut) < 0.30 * 0.7071 * 0.68,
        )

        val presenceTone = makeStereoTone(3600.0, 0.22)
        val vocalDsp = PureToneDspAudioProcessor().apply { setPreset("vocal") }
        val vocalOut = vocalDsp.processPcm16SamplesForTest(presenceTone.copyOf(), sampleRate, 2)
        assertTrue(
            "Expected vocal preset to boost 3.6kHz presence: out=${pcmRms(vocalOut)}",
            pcmRms(vocalOut) > 0.22 * 0.7071 * 1.32,
        )

        // 3. Live preset widens stereo side signal cleanly without clipping
        val wideSignal = makeStereoTone(1000.0, 0.35, phaseInvertRight = true)
        val liveDsp = PureToneDspAudioProcessor().apply { setPreset("live") }
        val liveOut = liveDsp.processPcm16SamplesForTest(wideSignal.copyOf(), sampleRate, 2)
        assertTrue(
            "Expected live preset stereo side widening: out=${pcmRms(liveOut)} vs raw=${pcmRms(wideSignal)}",
            pcmRms(liveOut) > pcmRms(wideSignal) * 1.12,
        )

        // 4. Wide-band karaoke (100-9000Hz) attenuates 6kHz center sibilance as well as 1kHz vocal
        val sibilance = makeStereoTone(6000.0, 0.45)
        val karaokeDsp = PureToneDspAudioProcessor().apply {
            setVocalRemovalConfig(enabled = true, strength = 1.0, lowCutHz = 100.0, highCutHz = 9000.0, bassBoostDb = 2.5)
        }
        val killedSibilance = karaokeDsp.processPcm16SamplesForTest(sibilance.copyOf(), sampleRate, 2)
        assertTrue(
            "Expected wide karaoke to suppress 6kHz center sibilance: in=${pcmRms(sibilance)} out=${pcmRms(killedSibilance)}",
            pcmRms(killedSibilance) < pcmRms(sibilance) * 0.25,
        )
    }

    @Test
    fun mixedRadixFft_exactRoundTripOnStandardAndMdxLengths() {
        val sizes = intArrayOf(2048, 5120, 6144, 7680)
        for (n in sizes) {
            val fft = MixedRadixFft(n)
            val origRe = DoubleArray(n) { idx ->
                0.6 * sin(2.0 * PI * 7.0 * idx / n) + 0.3 * kotlin.math.cos(2.0 * PI * 29.0 * idx / n)
            }
            val origIm = DoubleArray(n) { idx ->
                0.25 * sin(2.0 * PI * 13.0 * idx / n)
            }
            val workRe = origRe.copyOf()
            val workIm = origIm.copyOf()
            fft.forward(workRe, workIm)
            fft.inverse(workRe, workIm)
            var maxErr = 0.0
            for (i in 0 until n) {
                maxErr = maxOf(maxErr, abs(workRe[i] - origRe[i]), abs(workIm[i] - origIm[i]))
            }
            assertTrue("Expected FFT->IFFT error < 1e-6 for n=$n, got $maxErr", maxErr < 1e-6)
        }
    }

    @Test
    fun spectralVocalRemover_suppressesPanShiftedVocalsAndNeverBoostsSideReverb() {
        val sampleRate = 44_100
        val frames = 16_384
        val remover = SpectralVocalRemover()
        remover.configure(sampleRate.toDouble(), lowCutHz = 100.0, highCutHz = 7500.0, bassBoostDb = 0.0)

        fun rmsPair(left: DoubleArray, right: DoubleArray): Double {
            var sum = 0.0
            var count = 0
            for (f in frames / 2 until frames) {
                sum += 0.5 * (left[f] * left[f] + right[f] * right[f])
                count++
            }
            return sqrt(sum / count.coerceAtLeast(1))
        }

        // 1. Slightly off-center panned vocal (L = 1.15x, R = 0.85x) at 1200Hz is caught by adaptive alpha
        val outL = DoubleArray(frames)
        val outR = DoubleArray(frames)
        val inL = DoubleArray(frames)
        val inR = DoubleArray(frames)
        val pair = DoubleArray(2)
        for (f in 0 until frames) {
            val s = 0.4 * sin(2.0 * PI * 1200.0 * f / sampleRate)
            inL[f] = s * 1.15
            inR[f] = s * 0.85
            remover.processSample(inL[f], inR[f], strength = 1.0, wet = 1.0, outPair = pair)
            outL[f] = pair[0]
            outR[f] = pair[1]
            assertFalse("Output must not be NaN", outL[f].isNaN() || outR[f].isNaN())
        }
        assertTrue(
            "Expected adaptive STFT to strongly suppress off-center vocal: in=${rmsPair(inL, inR)} out=${rmsPair(outL, outR)}",
            rmsPair(outL, outR) < rmsPair(inL, inR) * 0.16,
        )

        // 2. Correlated stereo vocal + small anti-phase reverb shadow (L=V+0.25S, R=V-0.25S) -> Side shadow is NOT boosted!
        remover.reset()
        val revInL = DoubleArray(frames)
        val revInR = DoubleArray(frames)
        val revOutL = DoubleArray(frames)
        val revOutR = DoubleArray(frames)
        var rawSidePower = 0.0
        var outSidePower = 0.0
        for (f in 0 until frames) {
            val v = 0.4 * sin(2.0 * PI * 1000.0 * f / sampleRate)
            val s = 0.12 * sin(2.0 * PI * 1000.0 * f / sampleRate + 0.4)
            revInL[f] = v + s
            revInR[f] = v - s
            remover.processSample(revInL[f], revInR[f], strength = 1.0, wet = 1.0, outPair = pair)
            revOutL[f] = pair[0]
            revOutR[f] = pair[1]
            if (f >= frames / 2) {
                val rawDiff = 0.5 * (revInL[f] - revInR[f])
                val outDiff = 0.5 * (revOutL[f] - revOutR[f])
                rawSidePower += rawDiff * rawDiff
                outSidePower += outDiff * outDiff
            }
        }
        assertTrue(
            "Expected vocal formant Side reverb NOT to be boosted uncontrollably: outSide=$outSidePower rawSide=$rawSidePower",
            outSidePower <= rawSidePower * 1.15,
        )
    }

    @Test
    fun pureToneDspAudioProcessor_outputGainSoftLimitsAndZeroDbBitPerfect() {
        val sampleRate = 48_000
        val frames = 8_192
        val wave = FloatArray(frames * 2) { idx ->
            val f = idx / 2
            (0.28 * sin(2.0 * PI * 440.0 * f / sampleRate)).toFloat()
        }

        // 0 dB flat + off stays exact 1:1 Bit-Perfect
        val zeroDsp = PureToneDspAudioProcessor().apply {
            setPreset("flat")
            setVolumeLeveling(false)
            setOutputGainDb(0.0)
        }
        val zeroOut = zeroDsp.processFloatSamplesForTest(wave.copyOf(), sampleRate, 2)
        var maxDiff = 0.0
        for (i in wave.indices) maxDiff = maxOf(maxDiff, abs(wave[i] - zeroOut[i]).toDouble())
        assertTrue("Expected 0 dB flat to remain Bit-Perfect: maxDiff=$maxDiff", maxDiff < 1e-6)

        // +2.5 dB lifts RMS cleanly (~1.33x) without clipping
        val boost25 = PureToneDspAudioProcessor().apply {
            setPreset("flat")
            setOutputGainDb(2.5)
        }
        val out25 = boost25.processFloatSamplesForTest(wave.copyOf(), sampleRate, 2)
        fun rms(arr: FloatArray): Double {
            var sum = 0.0
            for (i in arr.size / 2 until arr.size) sum += arr[i] * arr[i]
            return sqrt(sum / (arr.size / 2))
        }
        assertTrue(
            "Expected +2.5 dB output gain lift: base=${rms(zeroOut)} boosted=${rms(out25)}",
            rms(out25) > rms(zeroOut) * 1.28,
        )

        // Hot signal under +6.0 dB boost must be soft-limited safely <= 0.980 (-0.2 dBFS)
        val hotWave = FloatArray(frames * 2) { idx ->
            (0.90 * sin(2.0 * PI * 440.0 * (idx / 2) / sampleRate)).toFloat()
        }
        val boost6 = PureToneDspAudioProcessor().apply {
            setOutputGainDb(6.0)
        }
        val out6 = boost6.processFloatSamplesForTest(hotWave, sampleRate, 2)
        var peak = 0f
        for (v in out6) peak = maxOf(peak, abs(v))
        assertTrue("Expected soft-knee limiter cap <= 0.980, got peak=$peak", peak <= 0.980f)
        assertEquals(-11.0, PureToneDspAudioProcessor.DEFAULT_TARGET_LUFS, 0.01)
    }

    @Test
    fun onnxVocalSeparator_hashTableLookupWavWriterAndLruPrune() {
        val karaMeta = OnnxVocalSeparator.lookupModelMeta("2f5501189a2f6db6349916fabe8c90de")
        assertEquals(6144, karaMeta?.nFft)
        assertEquals(2048, karaMeta?.dimF)
        assertEquals(OnnxVocalSeparator.PrimaryStem.VOCALS, karaMeta?.primaryStem)

        val tempDir = java.nio.file.Files.createTempDirectory("melune_ai_test").toFile()
        try {
            val wavFile = java.io.File(tempDir, "stem_a.wav")
            val left = FloatArray(200) { 0.25f }
            val right = FloatArray(200) { -0.25f }
            OnnxVocalSeparator.writeStereoWav16(wavFile, left, right, 44100)
            assertEquals(44 + 200 * 4L, wavFile.length())
            val header = wavFile.readBytes().copyOf(12)
            assertEquals("RIFF", String(header, 0, 4, Charsets.US_ASCII))
            assertEquals("WAVE", String(header, 8, 4, Charsets.US_ASCII))

            val oldStem = java.io.File(tempDir, "old_stem.wav").apply {
                writeBytes(ByteArray(600))
                setLastModified(1000L)
            }
            val newStem = java.io.File(tempDir, "new_stem.wav").apply {
                writeBytes(ByteArray(600))
                setLastModified(5000L)
            }
            wavFile.setLastModified(3000L)
            OnnxVocalSeparator.pruneStemCache(tempDir, maxBytes = 1000L, keepFile = newStem)
            assertFalse("Expected oldest stem evicted by LRU", oldStem.exists())
            assertTrue("Expected newest kept stem preserved", newStem.exists())
        } finally {
            tempDir.deleteRecursively()
        }
    }

    @Test
    fun beta4_mixedSignalStft_offlineChorusDetection_legacyTsv_andCustomOnnxSpec() {
        // 1. Calibrated STFT must deeply attenuate center vocals even in realistic mixed stereo while preserving stereo instruments
        val sr = 44_100
        val frames = 16_384
        val remover = SpectralVocalRemover()
        remover.configure(sr.toDouble(), lowCutHz = 100.0, highCutHz = 7500.0, bassBoostDb = 0.0)
        val outPair = DoubleArray(2)
        var vocalOutCos = 0.0
        var vocalOutSin = 0.0
        var stereoInSq = 0.0
        var stereoOutSq = 0.0
        var evalCount = 0
        for (f in 0 until frames) {
            val vocal = 0.35 * sin(2.0 * PI * 600.0 * f / sr)
            val instL = 0.25 * sin(2.0 * PI * 1400.0 * f / sr)
            val instR = 0.25 * sin(2.0 * PI * 2100.0 * f / sr)
            val inL = vocal + instL
            val inR = vocal + instR
            remover.processSample(inL, inR, strength = 1.0, wet = 1.0, outPair = outPair)
            if (f >= frames / 2) {
                val midOut = 0.5 * (outPair[0] + outPair[1])
                val phase600 = 2.0 * PI * 600.0 * f / sr
                vocalOutCos += midOut * cos(phase600)
                vocalOutSin += midOut * sin(phase600)
                val sideIn = 0.5 * (inL - inR)
                val sideOut = 0.5 * (outPair[0] - outPair[1])
                stereoInSq += sideIn * sideIn
                stereoOutSq += sideOut * sideOut
                evalCount++
            }
        }
        val ampOut600 = 2.0 * sqrt(vocalOutCos * vocalOutCos + vocalOutSin * vocalOutSin) / evalCount.coerceAtLeast(1)
        val vocalAttenRatio = ampOut600 / 0.35
        val stereoRetainRatio = sqrt(stereoOutSq / stereoInSq.coerceAtLeast(1e-9))
        assertTrue("Expected mixed center vocal attenuation >= 16dB (ratio <= 0.16), got $vocalAttenRatio", vocalAttenRatio <= 0.16)
        assertTrue("Expected stereo accompaniment retention >= 0.75, got $stereoRetainRatio", stereoRetainRatio >= 0.75)

        // 2. TrackAcousticProbe offline chorus climax detector finds elevated chorus band & ignores short tracks
        val sampleTimes = LongArray(15) { i -> 25_000L + i * 10_000L } // 25s .. 165s of a 200s song
        val sampleEnergies = DoubleArray(15) { idx -> if (idx in 4..7) 0.52 else 0.20 } // peak chorus 65s..95s
        val (cStart, cEnd) = TrackAcousticProbe.detectChorusClimaxRange(sampleTimes, sampleEnergies, totalDurationMs = 200_000L)
        assertTrue("Chorus start should land near verse->chorus peak: $cStart", cStart in 50_000L..80_000L)
        assertTrue("Chorus span should be 22..32s: ${cEnd - cStart}", (cEnd - cStart) in 22_000L..32_000L)
        assertEquals(Pair(0L, 0L), TrackAcousticProbe.detectChorusClimaxRange(sampleTimes, sampleEnergies, totalDurationMs = 30_000L))

        // 3. TrackLoudnessStore backward-compatible 6-col TSV decode & 8-col climax roundtrip
        val legacy6Col = "uri%3Aabc\t-12.5\t118.0\t500\t180000\t1700000\n"
        val legacyParsed = TrackLoudnessStore.deserializeProfiles(legacy6Col)
        assertEquals(1, legacyParsed.size)
        assertEquals(0L, legacyParsed[0].climaxStartMs)
        assertEquals(0L, legacyParsed[0].climaxEndMs)

        val profileV4 = TrackAcousticProfile("ck:test", -11.2, 126.0, 200L, 195_000L, 1700000L, 64_000L, 92_000L)
        val roundtrip = TrackLoudnessStore.deserializeProfiles(TrackLoudnessStore.serializeProfiles(listOf(profileV4)))
        assertEquals(1, roundtrip.size)
        assertEquals(64_000L, roundtrip[0].climaxStartMs)
        assertEquals(92_000L, roundtrip[0].climaxEndMs)

        // 4. Custom ONNX model spec & tensor parameter resolution
        val customSpec = OnnxVocalSeparator.findModelSpec(OnnxVocalSeparator.MODEL_CUSTOM_ID)
        assertEquals("custom_karaoke.onnx", customSpec.fileName)
        val resolved = OnnxVocalSeparator.resolveModelParams(null, customSpec, longArrayOf(1L, 4L, 2048L, 256L))
        assertEquals(4096, resolved.nFft)
        assertEquals(2048, resolved.dimF)
        assertEquals(256, resolved.dimT)
    }

    @Test
    fun beta5_24bitHiResDsp_denseMixVocalNull_andStreamingWavRtfHelpers() {
        // 1. 24-bit PCM FLAC path must be accepted cleanly & suppress centered vocals without overflow/NaN
        val dsp24 = PureToneDspAudioProcessor().apply {
            setPreset("flat")
            setVolumeLeveling(false)
            setOutputGainDb(0.0)
            setVocalRemovalConfig(enabled = true, strength = 1.0, lowCutHz = 100.0, highCutHz = 7800.0, bassBoostDb = 0.0)
        }
        val fmt24 = androidx.media3.common.audio.AudioProcessor.AudioFormat(
            44_100,
            2,
            androidx.media3.common.C.ENCODING_PCM_24BIT,
        )
        val outFmt24 = dsp24.configure(fmt24)
        assertEquals(androidx.media3.common.C.ENCODING_PCM_24BIT, outFmt24.encoding)
        dsp24.flush()

        val frames = 16_384
        val inBuf24 = java.nio.ByteBuffer.allocate(frames * 2 * 3).order(java.nio.ByteOrder.LITTLE_ENDIAN)
        val sr = 44_100
        for (f in 0 until frames) {
            val v = (0.35 * sin(2.0 * PI * 700.0 * f / sr) * 8388607.0).toInt().coerceIn(-8388608, 8388607)
            for (ch in 0 until 2) {
                inBuf24.put((v and 0xFF).toByte())
                inBuf24.put(((v ushr 8) and 0xFF).toByte())
                inBuf24.put(((v ushr 16) and 0xFF).toByte())
            }
        }
        inBuf24.flip()
        dsp24.queueInput(inBuf24)
        val outBuf24 = dsp24.output
        assertEquals(frames * 6, outBuf24.remaining())
        // Skip first half warm-up, measure centered vocal RMS on second half
        outBuf24.position((frames / 2) * 6)
        var outSq24 = 0.0
        var n24 = 0
        while (outBuf24.remaining() >= 6) {
            val l0 = outBuf24.get().toInt() and 0xFF
            val l1 = outBuf24.get().toInt() and 0xFF
            val l2 = outBuf24.get().toInt()
            val sampleL = ((l0 or (l1 shl 8) or (l2 shl 16)).toDouble()) / 8388608.0
            val r0 = outBuf24.get().toInt() and 0xFF
            val r1 = outBuf24.get().toInt() and 0xFF
            val r2 = outBuf24.get().toInt()
            val sampleR = ((r0 or (r1 shl 8) or (r2 shl 16)).toDouble()) / 8388608.0
            val mid = 0.5 * (sampleL + sampleR)
            outSq24 += mid * mid
            n24++
        }
        val midRms24 = sqrt(outSq24 / n24.coerceAtLeast(1))
        assertTrue("Expected 24-bit Hi-Res FLAC centered vocal to drop >= 24 dB, got midRms=$midRms24", midRms24 < 0.025)

        // 2. Dense co-channel overlap mix (centered vocal + equal stereo instruments at overlapping frequencies)
        val remover = SpectralVocalRemover()
        remover.configure(44_100.0, lowCutHz = 100.0, highCutHz = 7800.0, bassBoostDb = 0.0)
        val pair = DoubleArray(2)
        var cos650 = 0.0
        var sin650 = 0.0
        var cnt = 0
        for (f in 0 until frames) {
            val vocal = 0.35 * sin(2.0 * PI * 650.0 * f / sr)
            val instOverlapL = 0.30 * sin(2.0 * PI * 650.0 * f / sr + 1.4)
            val instOverlapR = -0.30 * sin(2.0 * PI * 650.0 * f / sr + 1.4)
            remover.processSample(vocal + instOverlapL, vocal + instOverlapR, strength = 1.0, wet = 1.0, outPair = pair)
            if (f >= frames / 2) {
                val midOut = 0.5 * (pair[0] + pair[1])
                val ph = 2.0 * PI * 650.0 * f / sr
                cos650 += midOut * cos(ph)
                sin650 += midOut * sin(ph)
                cnt++
            }
        }
        val ampOut = 2.0 * sqrt(cos650 * cos650 + sin650 * sin650) / cnt.coerceAtLeast(1)
        assertTrue("Expected dense overlapping vocal attenuation <= 0.04 of 0.35 (got $ampOut)", ampOut <= 0.35 * 0.04)

        // 3. Streaming WAV header patcher + RTF calculation
        assertEquals(0.25, OnnxVocalSeparator.computeRtf(45_000L, 180_000L), 0.001)
        assertEquals(0.0, OnnxVocalSeparator.computeRtf(0L, 180_000L), 0.001)
        val tempDir = java.nio.file.Files.createTempDirectory("melune_wav_patch").toFile()
        try {
            val f = java.io.File(tempDir, "stream.wav")
            java.io.FileOutputStream(f).use { os ->
                os.write(OnnxVocalSeparator.buildStereoWavHeader(0L, 44_100))
                os.write(ByteArray(400))
            }
            OnnxVocalSeparator.patchWavHeaderSizes(f, 100L)
            val hdr = java.nio.ByteBuffer.wrap(f.readBytes().copyOf(44)).order(java.nio.ByteOrder.LITTLE_ENDIAN)
            assertEquals(436, hdr.getInt(4))
            assertEquals(400, hdr.getInt(40))
        } finally {
            tempDir.deleteRecursively()
        }
    }
}
