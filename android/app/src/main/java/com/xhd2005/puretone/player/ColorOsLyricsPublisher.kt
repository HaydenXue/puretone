package com.xhd2005.puretone.player

import android.media.MediaMetadata
import android.media.Rating
import android.media.session.MediaController
import android.os.Handler
import android.os.Looper
import android.os.Parcel
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.MediaSession
import androidx.media3.session.PlatformLyricsSessionAccess

/**
 * Publishes standard ColorOS `lyricInfo` JSON onto the active platform MediaSession metadata on
 * OPPO / OnePlus / realme devices so ColorOS native lockscreen & Fluid Cloud lyrics work cleanly.
 */
@OptIn(UnstableApi::class)
class ColorOsLyricsPublisher(
    session: MediaSession,
    private val enabled: Boolean = DeviceRomDetector.detectDeviceRom(
        android.os.Build.MANUFACTURER,
        android.os.Build.BRAND,
        android.os.Build.DISPLAY,
    ) == DeviceRom.COLOR_OS,
) {
    private val platformSession: android.media.session.MediaSession? =
        if (enabled) runCatching { PlatformLyricsSessionAccess.get(session) }.getOrNull() else null
    private val controller: MediaController? = platformSession?.controller

    private var trackTitle: String = ""
    private var lyricJson: String? = null
    private var lastPublished: String? = null
    private var released = false

    private val callback = object : MediaController.Callback() {
        override fun onMetadataChanged(metadata: MediaMetadata?) {
            publishMetadata()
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

    fun updateLyrics(
        title: String,
        artist: String,
        album: String,
        lines: List<NativeLyricLine>,
    ) {
        if (released || platformSession == null) return
        trackTitle = title.trim()
        lyricJson = buildLyricInfoJson(title, artist, album, lines)
        publishMetadata()
    }

    fun clear() {
        if (released || platformSession == null) return
        trackTitle = ""
        lyricJson = null
        publishMetadata()
    }

    fun release() {
        if (released) return
        released = true
        runCatching { controller?.unregisterCallback(callback) }
        lyricJson = null
    }

    private fun publishMetadata() {
        if (released) return
        val session = platformSession ?: return
        val ctrl = controller ?: return
        runCatching {
            val original = ctrl.metadata ?: return
            val current = original.getString(LYRIC_INFO_KEY)
            val desired = lyricJson
            if (current == desired) return
            if (desired == null && (lastPublished == null || current != lastPublished)) return

            val candidate = copyMetadata(original).apply {
                if (desired != null) {
                    putString(LYRIC_INFO_KEY, desired)
                }
            }.build()

            val parcel = Parcel.obtain()
            val fits = try {
                candidate.writeToParcel(parcel, 0)
                parcel.dataSize() <= MAX_METADATA_BYTES
            } finally {
                parcel.recycle()
            }
            if (desired != null && !fits) return
            session.setMetadata(candidate)
            lastPublished = desired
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
                if (key == LYRIC_INFO_KEY) return@forEach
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
        private const val MAX_METADATA_BYTES = 512 * 1024

        /**
         * Pure JVM-testable ColorOS `lyricInfo` JSON encoder producing standard line-timed LRC
         * (`[mm:ss.SSS]text`) + optional translation lane.
         */
        fun buildLyricInfoJson(
            title: String,
            artist: String,
            album: String,
            lines: List<NativeLyricLine>,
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
            val sb = StringBuilder(lyricSb.length + transSb.length + 128)
            sb.append('{')
            sb.append("\"songName\":\"").append(escapeJson(title.trim())).append('"')
            sb.append(",\"artist\":\"").append(escapeJson(artist.trim())).append('"')
            if (album.isNotBlank()) {
                sb.append(",\"album\":\"").append(escapeJson(album.trim())).append('"')
            }
            sb.append(",\"lyric\":\"").append(escapeJson(lyricSb.toString())).append('"')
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
