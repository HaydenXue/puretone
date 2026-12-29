package com.xhd2005.puretone.v3.player

import android.media.MediaMetadata
import android.media.Rating
import android.media.session.MediaController
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.Parcel
import android.os.SystemClock
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.MediaSession
import androidx.media3.session.PlatformLyricsSessionAccess
import kotlin.math.abs

/**
 * Publishes standard & OEM platform MediaMetadata lyrics (`lyricInfo` JSON,
 * `android.media.metadata.LYRIC`, `ucar.media.metadata.LYRICS_WHOLE` + `LYRICS_STATUS=0`),
 * vivo OriginOS Atomic Walkman / Island capability bitmask (`vivomusicmix.media.metadata.support_event=4095`),
 * vivo `lrc_change` extras event, framework heart `RATING`, `ART_URI`, and duration fallback
 * (`METADATA_KEY_DURATION`) onto the active Android platform MediaSession across ALL OEMs
 * (OriginOS, ColorOS, HyperOS, Flyme, One UI, JoviInCar / CarLink / AVRCP), since Media3 strips
 * custom `MediaMetadata.extras` when bridging to the platform MediaSession.
 */
@OptIn(UnstableApi::class)
class ColorOsLyricsPublisher(
    session: MediaSession,
    private val enabled: Boolean = true,
    private val deviceRom: DeviceRom = DeviceRom.AOSP,
    initialSubtitleSyncEnabled: Boolean = true,
    initialPreferTitleForLiveLyric: Boolean = true,
) {
    private val platformSession: android.media.session.MediaSession? =
        if (enabled) runCatching { PlatformLyricsSessionAccess.get(session) }.getOrNull() else null
    private val controller: MediaController? = platformSession?.controller

    private var trackTitle: String = ""
    private var trackArtist: String = ""
    private var trackSongId: String = ""
    private var trackLiveLyric: String = ""
    private var lastPublishedTitle: String = ""
    private var subtitleSyncEnabled: Boolean = initialSubtitleSyncEnabled
    private var preferTitleForLiveLyric: Boolean = initialPreferTitleForLiveLyric
    private var isPlayingNow: Boolean = false
    private var trackDurationMs: Long = 0L
    private var trackCoverUrl: String? = null
    private var trackIsFavorite: Boolean = false
    private var lyricJson: String? = null
    private var plainLrc: String? = null
    private var lastPublishedSignature: String? = null
    private var lastVivoLrcSignature: String = ""
    private var lastVivoLrcPushElapsedMs: Long = 0L
    private var released = false

    private val callback = object : MediaController.Callback() {
        override fun onMetadataChanged(metadata: MediaMetadata?) {
            publishMetadata(force = false)
        }
    }

    init {
        val ctrl = controller
        if (ctrl != null) {
            runCatching {
                ctrl.registerCallback(callback, Handler(Looper.getMainLooper()))
            }
        }
    }

    /**
     * Must be called immediately on EVERY track switch (before or as the new MediaItem/Deck activates)
     * so ColorOS 15/16/17 Fluid Cloud (灵动岛) never retains the previous song's `songName` or lyrics.
     */
    fun onTrackChanged(
        title: String,
        artist: String,
        album: String = "",
        songId: String = "",
        durationMs: Long = 0L,
        coverUrl: String? = null,
        isFavorite: Boolean = false,
    ) {
        if (released || platformSession == null) return
        trackTitle = title.trim()
        trackArtist = artist.trim()
        trackSongId = songId.trim()
        trackLiveLyric = ""
        lastPublishedTitle = ""
        trackDurationMs = durationMs.coerceAtLeast(0L)
        trackCoverUrl = normalizeArtworkUriForMediaSession(coverUrl)
        trackIsFavorite = isFavorite
        plainLrc = null
        lyricJson = if (trackTitle.isNotEmpty()) {
            buildNoLyricInfoJson(trackTitle, trackArtist, album.trim(), trackSongId)
        } else {
            null
        }
        lastPublishedSignature = null
        lastVivoLrcSignature = ""
        lastVivoLrcPushElapsedMs = 0L
        publishMetadata(force = true)
    }

    fun updateLiveLyric(liveLyric: String, isPlaying: Boolean = isPlayingNow) {
        if (released || platformSession == null) return
        val nextLyric = liveLyric.trim()
        val changed = nextLyric != trackLiveLyric || isPlaying != isPlayingNow
        trackLiveLyric = nextLyric
        isPlayingNow = isPlaying
        if (changed && shouldMirrorLiveLyricToSubtitle(deviceRom)) {
            publishMetadata(force = false)
        }
    }

    fun setSubtitleLiveLyricState(
        enabled: Boolean,
        isPlaying: Boolean,
        preferTitle: Boolean = preferTitleForLiveLyric,
    ) {
        if (released || platformSession == null) return
        val changed = subtitleSyncEnabled != enabled ||
            isPlayingNow != isPlaying ||
            preferTitleForLiveLyric != preferTitle
        subtitleSyncEnabled = enabled
        isPlayingNow = isPlaying
        preferTitleForLiveLyric = preferTitle
        if (!enabled) {
            trackLiveLyric = ""
        }
        if (changed && shouldMirrorLiveLyricToSubtitle(deviceRom)) {
            publishMetadata(force = false)
        }
    }

    fun updateFavoriteState(favorite: Boolean) {
        if (released || platformSession == null) return
        if (trackIsFavorite == favorite) return
        trackIsFavorite = favorite
        publishMetadata(force = true)
    }

    fun updateTrackCover(coverUrl: String?) {
        if (released || platformSession == null) return
        val normalized = normalizeArtworkUriForMediaSession(coverUrl)
        if (normalized == null || normalized == trackCoverUrl) return
        trackCoverUrl = normalized
        publishMetadata(force = false)
    }

    fun republishIfNeeded() {
        if (released || platformSession == null) return
        publishMetadata(force = false)
    }

    /**
     * Gentle ~25s heartbeat for vivo Atomic Walkman / JoviInCar when a device connects mid-song.
     * Strictly no-op when no LRC is loaded (never clears extras with an empty Bundle).
     */
    fun republishVivoLyricsHeartbeatIfNeeded(nowElapsedMs: Long = SystemClock.elapsedRealtime()) {
        if (released || platformSession == null) return
        if (plainLrc.isNullOrBlank()) return
        if (nowElapsedMs - lastVivoLrcPushElapsedMs < VIVO_LRC_HEARTBEAT_INTERVAL_MS) return
        publishVivoLrcExtras(force = true, nowElapsedMs = nowElapsedMs)
    }

    fun updateTrackDuration(durationMs: Long) {
        if (released || platformSession == null) return
        val safe = durationMs.coerceAtLeast(0L)
        if (safe <= 0L || safe == trackDurationMs) return
        trackDurationMs = safe
        publishMetadata(force = false)
    }

    fun updateLyrics(
        title: String,
        artist: String,
        album: String,
        lines: List<NativeLyricLine>,
        durationMs: Long = 0L,
        songId: String = "",
    ) {
        if (released || platformSession == null) return
        val cleanTitle = title.trim()
        trackTitle = cleanTitle
        if (artist.isNotBlank()) trackArtist = artist.trim()
        if (songId.isNotBlank()) trackSongId = songId.trim()
        if (durationMs > 0L) trackDurationMs = durationMs
        val builtJson = buildLyricInfoJson(cleanTitle, artist, album, lines, trackSongId)
        lyricJson = builtJson ?: if (cleanTitle.isNotEmpty()) {
            buildNoLyricInfoJson(cleanTitle, artist.trim(), album.trim(), trackSongId)
        } else {
            null
        }
        plainLrc = buildPlainLrcText(lines)
        publishMetadata(force = true)
        publishVivoLrcExtras(force = true)
    }

    fun clear() {
        if (released || platformSession == null) return
        trackTitle = ""
        trackArtist = ""
        trackSongId = ""
        trackLiveLyric = ""
        lastPublishedTitle = ""
        trackDurationMs = 0L
        trackCoverUrl = null
        lyricJson = null
        plainLrc = null
        lastPublishedSignature = null
        lastVivoLrcSignature = ""
        lastVivoLrcPushElapsedMs = 0L
        publishMetadata(force = true)
    }

    fun release() {
        if (released) return
        released = true
        runCatching { controller?.unregisterCallback(callback) }
        lyricJson = null
        plainLrc = null
    }

    private fun publishVivoLrcExtras(
        force: Boolean = false,
        nowElapsedMs: Long = SystemClock.elapsedRealtime(),
    ) {
        if (released) return
        val session = platformSession ?: return
        val lrc = plainLrc?.takeIf { it.isNotBlank() } ?: return
        val activeMediaId = controller?.metadata
            ?.getString(MediaMetadata.METADATA_KEY_MEDIA_ID)
            ?.trim()
            ?.takeIf { it.isNotEmpty() }
            ?: trackSongId.ifEmpty { trackTitle }
        val params = buildVivoLrcChangeParams(lrc, activeMediaId) ?: return
        val sig = "$activeMediaId|${lrc.length}|${lrc.hashCode()}"
        if (!force && sig == lastVivoLrcSignature && nowElapsedMs - lastVivoLrcPushElapsedMs < VIVO_LRC_HEARTBEAT_INTERVAL_MS) {
            return
        }
        runCatching {
            val extras = Bundle().apply {
                for ((k, v) in params) {
                    putString(k, v)
                }
            }
            session.setExtras(extras)
            lastVivoLrcSignature = sig
            lastVivoLrcPushElapsedMs = nowElapsedMs
        }
    }

    private fun publishMetadata(force: Boolean = false) {
        if (released) return
        val session = platformSession ?: return
        val ctrl = controller ?: return
        runCatching {
            val original = ctrl.metadata ?: return
            val metaTitle = original.getString(MediaMetadata.METADATA_KEY_TITLE)?.trim().orEmpty()
            val titleMatches = shouldAttachLyricsToMetadata(metaTitle, trackTitle, trackLiveLyric, lastPublishedTitle)
            val existingDuration = original.getLong(MediaMetadata.METADATA_KEY_DURATION)
            val needDurationFix = titleMatches && trackDurationMs > 0L && (
                existingDuration <= 0L || abs(existingDuration - trackDurationMs) > 1_500L
            )
            val existingSupportEvent = if (original.containsKey(VIVO_SUPPORT_EVENT_KEY)) {
                original.getLong(VIVO_SUPPORT_EVENT_KEY)
            } else {
                0L
            }
            val needVivoSupportFix = existingSupportEvent != VIVO_SUPPORT_EVENT_ALL
            val existingRating = original.getRating(MediaMetadata.METADATA_KEY_RATING)
            val needRatingFix = titleMatches && (
                existingRating == null || !existingRating.isRated || existingRating.hasHeart() != trackIsFavorite
            )
            val existingArtUri = original.getString(MediaMetadata.METADATA_KEY_ART_URI)?.trim().orEmpty()
            val needArtUriFix = titleMatches && !trackCoverUrl.isNullOrEmpty() && existingArtUri != trackCoverUrl
            val currentJson = original.getString(LYRIC_INFO_KEY)
            val currentLrc = original.getString(ANDROID_LYRIC_KEY)
            val desiredJson = if (titleMatches) lyricJson else null
            val desiredLrc = if (titleMatches) plainLrc else null
            val needUcarStatusFix = desiredLrc != null && !original.containsKey(UCAR_LYRICS_STATUS_KEY)
            val existingDisplayTitle = original.getString(MediaMetadata.METADATA_KEY_DISPLAY_TITLE)?.trim().orEmpty()
            val existingArtist = original.getString(MediaMetadata.METADATA_KEY_ARTIST)?.trim().orEmpty()
            val existingDisplaySubtitle = original.getString(MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE)?.trim().orEmpty()
            val (desiredTitle, desiredArtistSubtitle) = resolvePlatformTitleAndSubtitle(
                rom = deviceRom,
                subtitleSyncEnabled = subtitleSyncEnabled,
                preferTitleForLiveLyric = preferTitleForLiveLyric,
                isPlaying = isPlayingNow,
                liveLyric = trackLiveLyric,
                trackTitle = trackTitle,
                fallbackArtist = trackArtist,
            )
            val needTitleFix = titleMatches &&
                shouldMirrorLiveLyricToSubtitle(deviceRom) &&
                desiredTitle.isNotEmpty() &&
                (desiredTitle != metaTitle || (existingDisplayTitle.isNotEmpty() && desiredTitle != existingDisplayTitle))
            val needSubtitleFix = titleMatches &&
                shouldMirrorLiveLyricToSubtitle(deviceRom) &&
                (desiredArtistSubtitle != existingArtist || desiredArtistSubtitle != existingDisplaySubtitle) &&
                (desiredArtistSubtitle.isNotEmpty() || existingArtist.isNotEmpty())
            val sig = "$desiredTitle|$trackSongId|$trackIsFavorite|$desiredArtistSubtitle|${desiredJson.orEmpty()}|${desiredLrc.orEmpty()}|${if (needDurationFix) trackDurationMs else existingDuration}|$VIVO_SUPPORT_EVENT_ALL"
            if (!force &&
                currentJson == desiredJson &&
                currentLrc == desiredLrc &&
                !needDurationFix &&
                !needVivoSupportFix &&
                !needRatingFix &&
                !needArtUriFix &&
                !needUcarStatusFix &&
                !needTitleFix &&
                !needSubtitleFix
            ) {
                return
            }

            val candidate = copyMetadata(original).apply {
                // Always stamp full vivo vivomusicmix capability bitmask (4095L = playback + lyrics + progress + heart + loop + 3 playlists)
                putLong(VIVO_SUPPORT_EVENT_KEY, VIVO_SUPPORT_EVENT_ALL)
                if (needDurationFix) {
                    putLong(MediaMetadata.METADATA_KEY_DURATION, trackDurationMs)
                }
                if (needRatingFix) {
                    val heart = Rating.newHeartRating(trackIsFavorite)
                    putRating(MediaMetadata.METADATA_KEY_RATING, heart)
                    putRating(MediaMetadata.METADATA_KEY_USER_RATING, heart)
                }
                if (needArtUriFix && !trackCoverUrl.isNullOrEmpty()) {
                    putString(MediaMetadata.METADATA_KEY_ART_URI, trackCoverUrl)
                    putString(MediaMetadata.METADATA_KEY_ALBUM_ART_URI, trackCoverUrl)
                }
                if (needTitleFix) {
                    putString(MediaMetadata.METADATA_KEY_TITLE, desiredTitle)
                    putString(MediaMetadata.METADATA_KEY_DISPLAY_TITLE, desiredTitle)
                }
                if (needSubtitleFix) {
                    putString(MediaMetadata.METADATA_KEY_ARTIST, desiredArtistSubtitle)
                    putString(MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE, desiredArtistSubtitle)
                }
                if (desiredJson != null) {
                    putString(LYRIC_INFO_KEY, desiredJson)
                }
                if (desiredLrc != null) {
                    putString(ANDROID_LYRIC_KEY, desiredLrc)
                    putString(UCAR_LYRICS_WHOLE_KEY, desiredLrc)
                    putLong(UCAR_LYRICS_STATUS_KEY, 0L)
                    if (trackTitle.isNotEmpty()) putString(UCAR_TITLE_KEY, trackTitle)
                    if (trackArtist.isNotEmpty()) putString(UCAR_ARTIST_KEY, trackArtist)
                }
            }.build()

            val parcel = Parcel.obtain()
            val fits = try {
                candidate.writeToParcel(parcel, 0)
                parcel.dataSize() <= MAX_METADATA_BYTES
            } finally {
                parcel.recycle()
            }
            if ((desiredJson != null || desiredLrc != null) && !fits) return
            session.setMetadata(candidate)
            if (needTitleFix) {
                lastPublishedTitle = desiredTitle
            }
            lastPublishedSignature = sig
            if (desiredLrc != null) {
                publishVivoLrcExtras(force = false)
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun copyMetadata(original: MediaMetadata): MediaMetadata.Builder {
        val parcel = Parcel.obtain()
        val values = try {
            original.writeToParcel(parcel, 0)
            parcel.setDataPosition(0)
            requireNotNull(parcel.readBundle(MediaMetadata::class.java.classLoader))
        } finally {
            parcel.recycle()
        }
        return MediaMetadata.Builder().apply {
            values.keySet().forEach { key ->
                if (key == LYRIC_INFO_KEY ||
                    key == ANDROID_LYRIC_KEY ||
                    key == UCAR_LYRICS_WHOLE_KEY ||
                    key == UCAR_LYRICS_STATUS_KEY ||
                    key == UCAR_TITLE_KEY ||
                    key == UCAR_ARTIST_KEY ||
                    key == VIVO_SUPPORT_EVENT_KEY
                ) {
                    return@forEach
                }
                when (val v = values.get(key)) {
                    is android.graphics.Bitmap -> putBitmap(key, v)
                    is Rating -> putRating(key, v)
                    is Long -> putLong(key, v)
                    is CharSequence -> putText(key, v)
                    null -> when (key) {
                        MediaMetadata.METADATA_KEY_ART,
                        MediaMetadata.METADATA_KEY_ALBUM_ART,
                        MediaMetadata.METADATA_KEY_DISPLAY_ICON -> putBitmap(key, null)
                        MediaMetadata.METADATA_KEY_RATING,
                        MediaMetadata.METADATA_KEY_USER_RATING -> putRating(key, null)
                        else -> putText(key, null)
                    }
                    else -> Unit
                }
            }
        }
    }

    companion object {
        const val LYRIC_INFO_KEY = "lyricInfo"
        const val ANDROID_LYRIC_KEY = "android.media.metadata.LYRIC"
        const val UCAR_LYRICS_WHOLE_KEY = "ucar.media.metadata.LYRICS_WHOLE"
        const val UCAR_LYRICS_STATUS_KEY = "ucar.media.metadata.LYRICS_STATUS"
        const val UCAR_TITLE_KEY = "ucar.media.metadata.UCAR_TITLE"
        const val UCAR_ARTIST_KEY = "ucar.media.metadata.UCAR_ARTIST"

        // vivo OriginOS Atomic Walkman / Atomic Island (com.vivo.musicwidgetmix CooperateController)
        const val VIVO_SUPPORT_EVENT_KEY = "vivomusicmix.media.metadata.support_event"
        /** Full capability bitmask: 1|2|4 (controls) | 8 (lyrics) | 16 (progress/seek) | 32 (color) | 64 (heart) | 128 (loop) | 256 (queue) | 512 (favorites) | 1024 (local) = 4095 */
        const val VIVO_SUPPORT_EVENT_ALL = 4095L
        // Exact vivo official key spellings ("meida" and "meidia_id" are intentional OEM protocol spellings!)
        const val VIVO_EXTRA_KEY_ACTION = "vivomusicmix.meida.extra.key.action"
        const val VIVO_ACTION_LRC_CHANGE = "vivomusicmix.extra.lrc_change"
        const val VIVO_EXTRA_KEY_LYRIC = "vivomusicmix.extra.key.lyric"
        const val VIVO_EXTRA_KEY_MEDIA_ID = "vivomusicmix.extra.key.meidia_id"
        const val VIVO_LRC_HEARTBEAT_INTERVAL_MS = 25_000L

        private const val MAX_METADATA_BYTES = 512 * 1024

        /**
         * Zero-Root smart tiered ROM policy (Issue #65):
         * - ColorOS (Fluid Cloud) and OriginOS (Atomic Island / Walkman) natively parse full-track LRC
         *   via `lyricInfo` / `vivomusicmix.extra.lrc_change`, so keep `METADATA_KEY_ARTIST` strictly as artist.
         * - HyperOS, MagicOS, One UI, HarmonyOS, Flyme & AOSP do not natively scroll third-party full LRC
         *   without root/whitelist; mirroring the active line onto platform MediaSession `ARTIST` / `DISPLAY_SUBTITLE`
         *   (without touching ExoPlayer MediaItem) enables live lyrics on Super Island expanded cards & lockscreen
         *   media cards with zero progress-bar jump, while preserving real artist on UCAR/lyricInfo & on pause.
         */
        fun shouldMirrorLiveLyricToSubtitle(rom: DeviceRom): Boolean {
            return when (rom) {
                DeviceRom.COLOR_OS, DeviceRom.ORIGIN_OS -> false
                else -> true
            }
        }

        fun resolvePlatformArtistSubtitle(
            rom: DeviceRom,
            subtitleSyncEnabled: Boolean,
            isPlaying: Boolean,
            liveLyric: String?,
            fallbackArtist: String?,
        ): String {
            val cleanArtist = fallbackArtist?.trim().orEmpty()
            if (!shouldMirrorLiveLyricToSubtitle(rom) || !subtitleSyncEnabled || !isPlaying) {
                return cleanArtist
            }
            val cleanLyric = liveLyric?.trim().orEmpty()
            return if (cleanLyric.isNotEmpty()) cleanLyric else cleanArtist
        }

        /**
         * Resolves (title, subtitle/artist) for OEM MediaSession live lyrics (Issue #65 + #72):
         * - When `preferTitleForLiveLyric` is true (default), places the active lyric line in the prominent
         *   top Title slot and `"Song · Artist"` in the secondary Subtitle slot so lyrics are large & readable
         *   on HyperOS Super Island / lockscreen media cards.
         * - When false, keeps song title on top and puts live lyric on the subtitle line.
         * - On pause / ColorOS / OriginOS / disabled / empty lyric, always restores real `(trackTitle, fallbackArtist)`.
         */
        fun resolvePlatformTitleAndSubtitle(
            rom: DeviceRom,
            subtitleSyncEnabled: Boolean,
            preferTitleForLiveLyric: Boolean,
            isPlaying: Boolean,
            liveLyric: String?,
            trackTitle: String?,
            fallbackArtist: String?,
        ): Pair<String, String> {
            val cleanTitle = trackTitle?.trim().orEmpty()
            val cleanArtist = fallbackArtist?.trim().orEmpty()
            if (!shouldMirrorLiveLyricToSubtitle(rom) || !subtitleSyncEnabled || !isPlaying) {
                return Pair(cleanTitle, cleanArtist)
            }
            val cleanLyric = liveLyric?.trim().orEmpty()
            if (cleanLyric.isEmpty()) {
                return Pair(cleanTitle, cleanArtist)
            }
            return if (preferTitleForLiveLyric) {
                val sub = when {
                    cleanTitle.isNotEmpty() && cleanArtist.isNotEmpty() -> "$cleanTitle · $cleanArtist"
                    cleanTitle.isNotEmpty() -> cleanTitle
                    else -> cleanArtist
                }
                Pair(cleanLyric, sub)
            } else {
                Pair(cleanTitle, cleanLyric)
            }
        }

        /**
         * Normalizes cover artwork URL for system widget / island `artUri` consumers:
         * requires http(s), upgrades http -> https, and replaces `{size}` with `480` to avoid large-image timeouts.
         */
        fun normalizeArtworkUriForMediaSession(rawUrl: String?): String? {
            val trimmed = rawUrl?.trim().orEmpty()
            if (trimmed.isEmpty()) return null
            val lower = trimmed.lowercase()
            if (!lower.startsWith("http://") && !lower.startsWith("https://")) return null
            val sized = trimmed.replace("{size}", "480", ignoreCase = true)
            return if (sized.startsWith("http://", ignoreCase = true)) {
                "https://" + sized.substring("http://".length)
            } else {
                sized
            }
        }

        /**
         * Pure JVM-testable builder for vivo `vivomusicmix.extra.lrc_change` MediaSession extras payload.
         * Returns `null` when lyrics are blank so callers never wipe existing extras with an empty Bundle.
         */
        fun buildVivoLrcChangeParams(lrc: String?, mediaId: String?): Map<String, String>? {
            val cleanLrc = lrc?.trim().orEmpty()
            if (cleanLrc.isEmpty()) return null
            val cleanId = mediaId?.trim().orEmpty()
            return linkedMapOf(
                VIVO_EXTRA_KEY_ACTION to VIVO_ACTION_LRC_CHANGE,
                VIVO_EXTRA_KEY_LYRIC to cleanLrc,
                VIVO_EXTRA_KEY_MEDIA_ID to cleanId,
            )
        }

        /**
         * Builds standard line-timed LRC text (`[mm:ss.SSS]line`) for OriginOS Atomic Player,
         * HyperOS, Android automotive / CarLink & universal OEM media consumers.
         */
        fun buildPlainLrcText(lines: List<NativeLyricLine>): String? {
            val validLines = lines.filter { it.text.isNotBlank() }
            if (validLines.isEmpty()) return null
            val sb = StringBuilder(validLines.size * 32)
            for (line in validLines) {
                if (sb.isNotEmpty()) sb.append('\n')
                sb.append(formatLrcTimestamp(line.startMs)).append(line.text.trim())
            }
            return sb.toString().takeIf { it.isNotBlank() }
        }

        /**
         * Guards against cross-track lyric bleed (Issue #20): never stamp cached Song A `lyricInfo`
         * onto Song B's platform `MediaMetadata` if the titles disagree, while still allowing
         * Bluetooth AVRCP live-lyric title mode (Issue #45) to keep ColorOS 17 lockscreen lyrics intact.
         */
        fun shouldAttachLyricsToMetadata(
            metaTitle: String?,
            expectedTitle: String,
            activeLiveLyric: String = "",
            lastPublishedTitle: String = "",
        ): Boolean {
            val cleanExpected = expectedTitle.trim()
            if (cleanExpected.isEmpty()) return false
            val cleanMeta = metaTitle?.trim().orEmpty()
            if (cleanMeta.isEmpty()) return true
            if (cleanMeta.equals(cleanExpected, ignoreCase = true)) return true
            val cleanLast = lastPublishedTitle.trim()
            if (cleanLast.isNotEmpty() && cleanMeta.equals(cleanLast, ignoreCase = true)) return true
            val cleanLyric = activeLiveLyric.trim()
            return cleanLyric.isNotEmpty() && cleanMeta.equals(cleanLyric, ignoreCase = true)
        }

        /**
         * Builds a clean no-lyric placeholder JSON immediately on track change so ColorOS 15/16/17
         * Fluid Cloud updates the island song title & `songId` right away without waiting for network lyrics.
         */
        fun buildNoLyricInfoJson(
            title: String,
            artist: String,
            album: String = "",
            songId: String = "",
        ): String {
            val sb = StringBuilder(160)
            sb.append('{')
            sb.append("\"songName\":\"").append(escapeJson(title.trim())).append('"')
            sb.append(",\"artist\":\"").append(escapeJson(artist.trim())).append('"')
            if (album.isNotBlank()) {
                sb.append(",\"album\":\"").append(escapeJson(album.trim())).append('"')
            }
            if (songId.isNotBlank()) {
                sb.append(",\"songId\":\"").append(escapeJson(songId.trim())).append('"')
            }
            sb.append(",\"lyricType\":0,\"lyric\":\"\",\"noLyric\":true}")
            return sb.toString()
        }

        /**
         * Pure JVM-testable ColorOS `lyricInfo` JSON encoder producing standard line-timed LRC
         * (`[mm:ss.SSS]text`) + optional translation lane + `songId` for ColorOS 17 Fluid Cloud sync.
         */
        fun buildLyricInfoJson(
            title: String,
            artist: String,
            album: String,
            lines: List<NativeLyricLine>,
            songId: String = "",
        ): String? {
            val validLines = lines.filter { it.text.isNotBlank() }
            if (validLines.isEmpty()) return null
            val lyricSb = StringBuilder()
            val transSb = StringBuilder()
            for (line in validLines) {
                val ts = formatLrcTimestamp(line.startMs)
                if (lyricSb.isNotEmpty()) lyricSb.append('\n')
                lyricSb.append(ts).append(line.text.trim())
                val tr = line.translation.trim()
                if (tr.isNotEmpty()) {
                    if (transSb.isNotEmpty()) transSb.append('\n')
                    transSb.append(ts).append(tr)
                }
            }
            if (lyricSb.isEmpty()) return null
            val sb = StringBuilder(lyricSb.length + transSb.length + 160)
            sb.append('{')
            sb.append("\"songName\":\"").append(escapeJson(title.trim())).append('"')
            sb.append(",\"artist\":\"").append(escapeJson(artist.trim())).append('"')
            if (album.isNotBlank()) {
                sb.append(",\"album\":\"").append(escapeJson(album.trim())).append('"')
            }
            if (songId.isNotBlank()) {
                sb.append(",\"songId\":\"").append(escapeJson(songId.trim())).append('"')
            }
            val escapedLrc = escapeJson(lyricSb.toString())
            sb.append(",\"lyricType\":0,\"noLyric\":false")
            sb.append(",\"lyric\":\"").append(escapedLrc).append('"')
            sb.append(",\"rawLyric\":\"").append(escapedLrc).append('"')
            if (transSb.isNotEmpty()) {
                sb.append(",\"translation\":\"").append(escapeJson(transSb.toString())).append('"')
            }
            sb.append('}')
            return sb.toString()
        }

        private fun escapeJson(raw: String): String {
            val sb = StringBuilder(raw.length + 16)
            for (ch in raw) {
                when (ch) {
                    '\\' -> sb.append("\\\\")
                    '"' -> sb.append("\\\"")
                    '\n' -> sb.append("\\n")
                    '\r' -> sb.append("\\r")
                    '\t' -> sb.append("\\t")
                    else -> if (ch.code < 0x20) {
                        sb.append("\\u%04x".format(ch.code))
                    } else {
                        sb.append(ch)
                    }
                }
            }
            return sb.toString()
        }

        fun formatLrcTimestamp(ms: Long): String {
            val safe = ms.coerceAtLeast(0L)
            val minutes = safe / 60_000L
            val seconds = (safe % 60_000L) / 1_000L
            val millis = safe % 1_000L
            return "[%02d:%02d.%03d]".format(minutes, seconds, millis)
        }
    }
}
