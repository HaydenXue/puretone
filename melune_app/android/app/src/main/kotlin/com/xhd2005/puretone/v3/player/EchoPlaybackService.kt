package com.xhd2005.puretone.v3.player

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioMixerAttributes
import androidx.annotation.RequiresApi
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.util.LruCache
import androidx.annotation.OptIn
import androidx.core.content.ContextCompat
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.ForwardingPlayer
import androidx.media3.common.HeartRating
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.Rating
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.TransferListener
import androidx.media3.datasource.cache.Cache
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.CacheEvictor
import androidx.media3.datasource.cache.CacheSpan
import androidx.media3.datasource.cache.CacheWriter
import androidx.media3.datasource.cache.ContentMetadata
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.datasource.okhttp.OkHttpDataSource
import java.util.TreeSet
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArraySet
import org.json.JSONObject
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy
import androidx.media3.extractor.DefaultExtractorsFactory
import androidx.media3.extractor.ExtractorsFactory
import androidx.media3.extractor.mp3.Mp3Extractor
import okhttp3.ConnectionPool
import androidx.media3.session.CommandButton
import androidx.media3.session.DefaultMediaNotificationProvider
import androidx.media3.session.LibraryResult
import androidx.media3.session.MediaLibraryService
import androidx.media3.session.MediaNotification
import androidx.media3.session.MediaSession
import androidx.media3.session.SessionCommand
import androidx.media3.session.SessionResult
import com.google.common.collect.ImmutableList
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import com.xhd2005.puretone.v3.BuildConfig
import com.xhd2005.puretone.v3.MainActivity
import com.xhd2005.puretone.v3.R
import com.xhd2005.puretone.v3.overlay.DesktopLyricsOverlayManager
import com.xhd2005.puretone.v3.widget.PureToneWidgetProvider
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin

data class TrackMetadataPayload(
    val title: String,
    val artist: String,
    val album: String,
    val coverUrl: String?,
    val durationMs: Long,
)

data class QueuedTrackEntry(
    val mediaId: String,
    val queueIndex: Int,
    val url: String,
    val headers: Map<String, String>,
    val metadata: TrackMetadataPayload,
    val cacheKey: String?,
    val variantId: String = "",
    val audioTrackIndex: Int = -1,
    val resolvedAtMs: Long = System.currentTimeMillis(),
    val songId: String = "",
    val hash: String = "",
    val albumId: String = "",
    val mixSongId: Long = 0L,
)

data class NativeLyricWord(
    val startMs: Long,
    val endMs: Long,
    val text: String,
)

data class NativeLyricLine(
    val startMs: Long,
    val text: String,
    val translation: String = "",
    val endMs: Long = 0L,
    val phonetic: String = "",
    val words: List<NativeLyricWord> = emptyList(),
)

data class DesktopLyricsSnapshot(
    val title: String,
    val artist: String,
    val isPlaying: Boolean,
    val accentColor: Int,
    val lyricCurrent: String,
    val lyricNext: String,
    val lyricTranslation: String = "",
)

interface DesktopLyricsStateListener {
    fun onDesktopLyricsStateChanged(snapshot: DesktopLyricsSnapshot)
}

interface PlayerBridgeListener {
    fun onServiceReady(service: EchoPlaybackService) {}
    fun onTimeUpdate(currentTimeMs: Long, durationMs: Long, isPlaying: Boolean, trackSeq: Int)
    fun onStateChange(isPlaying: Boolean, isBuffering: Boolean, ended: Boolean, trackSeq: Int)
    fun onError(code: String, message: String, trackSeq: Int)
    fun onMediaCommand(command: String, positionMs: Long?, trackSeq: Int? = null)
    fun onNativeTrackAdvanced(queueIndex: Int, trackSeq: Int)
    fun onPlaybackRecoveryNeeded(
        reason: String,
        positionMs: Long,
        errorCode: String,
        message: String,
        trackSeq: Int,
    )
    fun onLoudnessStats(
        measuredLufs: Double,
        targetLufs: Double,
        appliedGainDb: Double,
        integratedLufs: Double,
        levelingEnabled: Boolean,
    )
    fun onSleepTimerEnded(mode: String) {}
    fun onAudioSpec(
        codec: String,
        sampleRate: Int,
        bitDepth: Int,
        bitrateKbps: Int,
        channels: Int,
        outputSampleRate: Int,
        trackSeq: Int,
    ) {}
    fun onExclusiveAudioStatus(status: JSONObject) {}
}

@OptIn(UnstableApi::class)
private class PureToneMediaNotificationProvider(
    private val context: Context,
    private val accentColorProvider: () -> Int,
    private val titleProvider: () -> String,
    private val liveLyricProvider: () -> String = { "" },
) : MediaNotification.Provider {

    private val delegate = DefaultMediaNotificationProvider.Builder(context)
        .setChannelId(EchoPlaybackService.MEDIA_CHANNEL_ID)
        .setChannelName(R.string.app_name)
        .build()
        .apply {
            setSmallIcon(R.drawable.ic_stat_puretone)
        }

    private fun canPostPromotedOngoing(): Boolean {
        if (Build.VERSION.SDK_INT < 36) return false
        return try {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return false
            val method = nm.javaClass.getMethod("canPostPromotedNotifications")
            (method.invoke(nm) as? Boolean) == true
        } catch (_: Exception) {
            false
        }
    }

    override fun createNotification(
        mediaSession: MediaSession,
        customLayout: ImmutableList<CommandButton>,
        actionFactory: MediaNotification.ActionFactory,
        onNotificationChangedCallback: MediaNotification.Provider.Callback,
    ): MediaNotification {
        val mediaNotification = delegate.createNotification(
            mediaSession,
            customLayout,
            actionFactory,
            onNotificationChangedCallback,
        )
        val n = mediaNotification.notification
        n.color = accentColorProvider()
        n.visibility = Notification.VISIBILITY_PUBLIC
        n.category = Notification.CATEGORY_TRANSPORT

        // Restore Android 16+ native system Dynamic Island / Live Capsule promotion
        // (HyperOS Super Island, OriginOS Atomic Island, ColorOS Fluid Cloud, One UI Now Bar)
        // with strictly mutually-exclusive EXTRA_COLORIZED flag while preserving HeartRating!
        // When live lyric sync is enabled, feed the active lyric line into both the promoted island
        // shortCriticalText and Flyme/HyperOS status-bar tickerText cleanly.
        val activeIslandLyric = liveLyricProvider().trim()
        val shortCritical = EchoPlaybackService.resolveIslandCriticalText(
            liveLyric = activeIslandLyric,
            fallbackTitle = titleProvider(),
            liveLyricEnabled = activeIslandLyric.isNotEmpty(),
        )
        if (EchoPlaybackService.shouldUsePromotedLiveUpdate(Build.VERSION.SDK_INT, canPostPromotedOngoing())) {
            n.flags = n.flags or Notification.FLAG_ONGOING_EVENT
            n.extras.putBoolean(Notification.EXTRA_COLORIZED, false)
            n.extras.putBoolean("android.requestPromotedOngoing", true)
            if (shortCritical.isNotEmpty()) {
                n.extras.putCharSequence("android.shortCriticalText", shortCritical)
            }
        } else {
            n.extras.putBoolean(Notification.EXTRA_COLORIZED, true)
            n.extras.remove("android.requestPromotedOngoing")
        }
        val tickerMask = EchoPlaybackService.FLAG_ALWAYS_SHOW_TICKER or EchoPlaybackService.FLAG_ONLY_UPDATE_TICKER
        if (activeIslandLyric.isNotEmpty()) {
            n.tickerText = activeIslandLyric
            n.flags = n.flags or tickerMask
        } else {
            n.flags = n.flags and tickerMask.inv()
        }
        return mediaNotification
    }

    override fun handleCustomCommand(session: MediaSession, action: String, extras: Bundle): Boolean {
        return delegate.handleCustomCommand(session, action, extras)
    }
}

@OptIn(UnstableApi::class)
private class DynamicLruCacheEvictor(initialMaxBytes: Long) : CacheEvictor {
    private val leastRecentlyUsed = TreeSet<CacheSpan> { lhs, rhs ->
        val d = lhs.lastTouchTimestamp - rhs.lastTouchTimestamp
        if (d == 0L) lhs.compareTo(rhs) else if (d < 0L) -1 else 1
    }

    @Volatile
    private var maxBytes: Long = initialMaxBytes.coerceAtLeast(0L)
    private var currentSize: Long = 0L

    override fun requiresCacheSpanTouches(): Boolean = true

    override fun onCacheInitialized() = Unit

    @Synchronized
    override fun onStartFile(cache: Cache, key: String, position: Long, length: Long) {
        if (length != C.LENGTH_UNSET.toLong()) {
            evictCache(cache, length)
        }
    }

    @Synchronized
    override fun onSpanAdded(cache: Cache, span: CacheSpan) {
        leastRecentlyUsed.add(span)
        currentSize += span.length
        evictCache(cache, 0L)
    }

    @Synchronized
    override fun onSpanRemoved(cache: Cache, span: CacheSpan) {
        leastRecentlyUsed.remove(span)
        currentSize = (currentSize - span.length).coerceAtLeast(0L)
    }

    @Synchronized
    override fun onSpanTouched(cache: Cache, oldSpan: CacheSpan, newSpan: CacheSpan) {
        onSpanRemoved(cache, oldSpan)
        onSpanAdded(cache, newSpan)
    }

    @Synchronized
    fun setMaxBytes(newMaxBytes: Long, cache: Cache?) {
        maxBytes = newMaxBytes.coerceAtLeast(0L)
        if (cache != null) {
            evictCache(cache, 0L)
        }
    }

    private fun evictCache(cache: Cache, requiredSpace: Long) {
        val limit = maxBytes
        // limit == 0L represents Unlimited cache mode
        if (limit <= 0L) return
        while (currentSize + requiredSpace > limit && leastRecentlyUsed.isNotEmpty()) {
            val oldest = leastRecentlyUsed.first()
            try {
                cache.removeSpan(oldest)
            } catch (_: Exception) {
                leastRecentlyUsed.remove(oldest)
                currentSize = (currentSize - oldest.length).coerceAtLeast(0L)
            }
        }
    }
}

@OptIn(UnstableApi::class)
private class PerItemHeaderDataSource(
    private val delegate: DataSource,
    private val headerLookup: (cacheKey: String?, uri: String?) -> Map<String, String>,
) : DataSource {
    override fun addTransferListener(transferListener: TransferListener) {
        delegate.addTransferListener(transferListener)
    }

    override fun open(dataSpec: DataSpec): Long {
        val merged = EchoPlaybackService.resolveRequestHeaders(
            existingHeaders = dataSpec.httpRequestHeaders,
            itemHeaders = headerLookup(dataSpec.key, dataSpec.uri.toString()),
        )
        val updated = dataSpec.buildUpon()
            .setHttpRequestHeaders(merged)
            .build()
        return delegate.open(updated)
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        return delegate.read(buffer, offset, length)
    }

    override fun getUri(): Uri? = delegate.uri

    override fun getResponseHeaders(): Map<String, List<String>> = delegate.responseHeaders

    override fun close() = delegate.close()
}

/**
 * Transparently slices unbounded HTTP requests into bounded 512KB Range chunks
 * (`Range: bytes=start-end`) for DASH-throttled CDNs such as `googlevideo.com`
 * (or any upstream that rejects unbounded full-file GET with HTTP 403).
 * Exposes the exact full stream byte length parsed from `Content-Range` so Media3's
 * `CacheDataSource` and seeking work seamlessly with zero 403 / 30s throttle stalls.
 */
@OptIn(UnstableApi::class)
internal class ChunkedRangeDataSource(
    private val delegate: DataSource,
    private val chunkSizeBytes: Long = DEFAULT_CHUNK_SIZE_BYTES,
) : DataSource {
    companion object {
        const val DEFAULT_CHUNK_SIZE_BYTES: Long = 512L * 1024L

        fun requiresProactiveChunking(rawUrl: String?): Boolean {
            val clean = rawUrl?.trim().orEmpty()
            if (clean.isEmpty()) return false
            val host = try {
                java.net.URI(clean).host?.trim()?.lowercase().orEmpty()
            } catch (_: Exception) {
                ""
            }
            return host == "googlevideo.com" || host.endsWith(".googlevideo.com")
        }

        fun requiresProactiveChunking(uri: Uri?): Boolean =
            requiresProactiveChunking(uri?.toString())

        fun computeNextChunkLength(
            nextOffset: Long,
            remainingRequested: Long,
            knownTotalBytes: Long,
            chunkSizeBytes: Long = DEFAULT_CHUNK_SIZE_BYTES,
        ): Long {
            if (remainingRequested == 0L) return 0L
            if (knownTotalBytes != C.LENGTH_UNSET.toLong() && nextOffset >= knownTotalBytes) {
                return 0L
            }
            var sliceLen = chunkSizeBytes
            if (remainingRequested != C.LENGTH_UNSET.toLong() && remainingRequested < sliceLen) {
                sliceLen = remainingRequested
            }
            if (knownTotalBytes != C.LENGTH_UNSET.toLong()) {
                val left = (knownTotalBytes - nextOffset).coerceAtLeast(0L)
                if (left <= 0L) return 0L
                if (left < sliceLen) sliceLen = left
            }
            return sliceLen
        }

        fun parseContentRangeTotal(headers: Map<String, List<String>>): Long {
            for ((k, values) in headers) {
                if (!k.equals("Content-Range", ignoreCase = true)) continue
                for (raw in values) {
                    val slash = raw.lastIndexOf('/')
                    if (slash <= 0 || slash >= raw.length - 1) continue
                    val totalStr = raw.substring(slash + 1).trim()
                    if (totalStr == "*" || totalStr.isEmpty()) continue
                    val parsed = totalStr.toLongOrNull()
                    if (parsed != null && parsed > 0L) return parsed
                }
            }
            return C.LENGTH_UNSET.toLong()
        }
    }

    private var chunkedActive = false
    private var baseSpec: DataSpec? = null
    private var nextOffset = 0L
    private var remainingRequested = C.LENGTH_UNSET.toLong()
    private var knownTotalBytes = C.LENGTH_UNSET.toLong()
    private var chunkOpen = false
    private var lastResponseHeaders: Map<String, List<String>> = emptyMap()

    override fun addTransferListener(transferListener: TransferListener) {
        delegate.addTransferListener(transferListener)
    }

    override fun open(dataSpec: DataSpec): Long {
        closeQuietly()
        val needsProactive = requiresProactiveChunking(dataSpec.uri) &&
            (dataSpec.length == C.LENGTH_UNSET.toLong() || dataSpec.length > chunkSizeBytes)
        if (!needsProactive) {
            try {
                chunkedActive = false
                val len = delegate.open(dataSpec)
                chunkOpen = true
                lastResponseHeaders = delegate.responseHeaders
                return len
            } catch (ex: HttpDataSource.InvalidResponseCodeException) {
                val canFallback = ex.responseCode == 403 &&
                    (dataSpec.length == C.LENGTH_UNSET.toLong() || dataSpec.length > chunkSizeBytes)
                if (!canFallback) throw ex
                closeQuietly()
            }
        }

        chunkedActive = true
        baseSpec = dataSpec
        nextOffset = dataSpec.position
        remainingRequested = dataSpec.length
        knownTotalBytes = C.LENGTH_UNSET.toLong()
        val opened = openNextChunk()
        if (!opened) return 0L
        return when {
            remainingRequested != C.LENGTH_UNSET.toLong() -> remainingRequested
            knownTotalBytes != C.LENGTH_UNSET.toLong() -> (knownTotalBytes - dataSpec.position).coerceAtLeast(0L)
            else -> C.LENGTH_UNSET.toLong()
        }
    }

    private fun openNextChunk(): Boolean {
        closeCurrentChunk()
        val spec = baseSpec ?: return false
        val sliceLen = computeNextChunkLength(
            nextOffset = nextOffset,
            remainingRequested = remainingRequested,
            knownTotalBytes = knownTotalBytes,
            chunkSizeBytes = chunkSizeBytes,
        )
        if (sliceLen <= 0L) return false
        val chunkSpec = spec.buildUpon()
            .setPosition(nextOffset)
            .setLength(sliceLen)
            .build()
        return try {
            val openedLen = delegate.open(chunkSpec)
            chunkOpen = true
            lastResponseHeaders = delegate.responseHeaders
            val totalFromRange = parseContentRangeTotal(lastResponseHeaders)
            if (totalFromRange > 0L) {
                knownTotalBytes = totalFromRange
            } else if (knownTotalBytes == C.LENGTH_UNSET.toLong() && openedLen in 0 until sliceLen) {
                knownTotalBytes = nextOffset + openedLen
            }
            openedLen != 0L
        } catch (ex: HttpDataSource.InvalidResponseCodeException) {
            if (ex.responseCode == 416) {
                knownTotalBytes = nextOffset
                false
            } else {
                throw ex
            }
        }
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        if (!chunkedActive) {
            return delegate.read(buffer, offset, length)
        }
        while (true) {
            if (!chunkOpen && !openNextChunk()) {
                return C.RESULT_END_OF_INPUT
            }
            val n = delegate.read(buffer, offset, length)
            if (n > 0) {
                nextOffset += n.toLong()
                if (remainingRequested != C.LENGTH_UNSET.toLong()) {
                    remainingRequested = (remainingRequested - n.toLong()).coerceAtLeast(0L)
                }
                return n
            }
            // Current bounded chunk reached EOF — close and advance to next 512KB slice
            closeCurrentChunk()
            if (remainingRequested == 0L) return C.RESULT_END_OF_INPUT
            if (knownTotalBytes != C.LENGTH_UNSET.toLong() && nextOffset >= knownTotalBytes) {
                return C.RESULT_END_OF_INPUT
            }
        }
    }

    override fun getUri(): Uri? = delegate.uri ?: baseSpec?.uri

    override fun getResponseHeaders(): Map<String, List<String>> =
        if (chunkOpen) delegate.responseHeaders else lastResponseHeaders

    private fun closeCurrentChunk() {
        if (chunkOpen) {
            try {
                delegate.close()
            } finally {
                chunkOpen = false
            }
        }
    }

    private fun closeQuietly() {
        try {
            closeCurrentChunk()
        } catch (_: Exception) {
        }
    }

    override fun close() {
        try {
            closeCurrentChunk()
        } finally {
            chunkedActive = false
            baseSpec = null
        }
    }
}

/**
 * Routes local device URIs (`content://`, `file://`) directly through Media3's `DefaultDataSource`
 * (bypassing `OkHttpDataSource` and `SimpleCache` so local files play at 0ms offline without
 * duplicating bytes on disk), while remote `http(s)://` streams keep the full cache + per-item
 * header pipeline untouched.
 */
@OptIn(UnstableApi::class)
private class SchemeRoutingDataSource(
    private val localFactory: () -> DataSource,
    private val lanFactory: () -> DataSource,
    private val directRemoteFactory: () -> DataSource,
    private val remoteFactory: () -> DataSource,
    private val bypassCacheCheck: () -> Boolean,
) : DataSource {
    private val transferListeners = ArrayList<TransferListener>()
    private var activeDelegate: DataSource? = null
    private var localSource: DataSource? = null
    private var lanSource: DataSource? = null
    private var directRemoteSource: DataSource? = null
    private var remoteSource: DataSource? = null

    override fun addTransferListener(transferListener: TransferListener) {
        transferListeners.add(transferListener)
        localSource?.addTransferListener(transferListener)
        lanSource?.addTransferListener(transferListener)
        directRemoteSource?.addTransferListener(transferListener)
        remoteSource?.addTransferListener(transferListener)
    }

    override fun open(dataSpec: DataSpec): Long {
        val delegate = if (EchoPlaybackService.isLocalAudioUri(dataSpec.uri.toString())) {
            localSource ?: localFactory().also { src ->
                transferListeners.forEach { src.addTransferListener(it) }
                localSource = src
            }
        } else if (LanStreamDataSource.isLanNasStreamUri(dataSpec.uri)) {
            lanSource ?: lanFactory().also { src ->
                transferListeners.forEach { src.addTransferListener(it) }
                lanSource = src
            }
        } else if (bypassCacheCheck()) {
            directRemoteSource ?: directRemoteFactory().also { src ->
                transferListeners.forEach { src.addTransferListener(it) }
                directRemoteSource = src
            }
        } else {
            remoteSource ?: remoteFactory().also { src ->
                transferListeners.forEach { src.addTransferListener(it) }
                remoteSource = src
            }
        }
        activeDelegate = delegate
        return delegate.open(dataSpec)
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        return activeDelegate?.read(buffer, offset, length) ?: C.RESULT_END_OF_INPUT
    }

    override fun getUri(): Uri? = activeDelegate?.uri

    override fun getResponseHeaders(): Map<String, List<String>> =
        activeDelegate?.responseHeaders ?: emptyMap()

    override fun close() {
        try {
            activeDelegate?.close()
        } finally {
            activeDelegate = null
        }
    }
}

@OptIn(UnstableApi::class)
private class ResilientAudioLoadErrorPolicy : DefaultLoadErrorHandlingPolicy(5) {
    override fun getRetryDelayMsFor(loadErrorInfo: LoadErrorHandlingPolicy.LoadErrorInfo): Long {
        val ex = loadErrorInfo.exception
        if (ex is HttpDataSource.InvalidResponseCodeException) {
            // Do not waste seconds retrying expired/forbidden CDN or PC NAS URLs (401/403/404/410/503) —
            // fail fast so onPlayerError triggers immediate fresh-URL recovery or clean user notice.
            if (ex.responseCode in setOf(401, 403, 404, 410, 416, 451, 503)) {
                return C.TIME_UNSET
            }
        }
        if (loadErrorInfo.errorCount > 5) return C.TIME_UNSET
        return (loadErrorInfo.errorCount * 600L).coerceAtMost(3000L)
    }
}

@OptIn(UnstableApi::class)
class EchoPlaybackService : MediaLibraryService() {

    private val mainHandler = Handler(Looper.getMainLooper())
    private val serviceScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private val okHttpClient: OkHttpClient = OkHttpClient.Builder()
        .connectionPool(ConnectionPool(4, 30, TimeUnit.SECONDS))
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .retryOnConnectionFailure(true)
        .followRedirects(true)
        .followSslRedirects(true)
        .build()

    private inner class PlaybackDeck(
        val deckIndex: Int,
        val slotName: String,
        val dsp: PureToneDspAudioProcessor,
        val player: ExoPlayer,
        val sessionForwardingPlayer: CastSessionPlayer,
    ) {
        var currentEntry: QueuedTrackEntry? = null
        var trackKey: String = ""
        var profile: TrackAcousticProfile? = null
    }

    /**
     * MediaSession-facing player proxy. In cast mode it reports the remote renderer's
     * playback state/position/metadata so notification, Live Island, Bluetooth and car
     * controls follow the cast session instead of the paused local ExoPlayer.
     */
    private inner class CastSessionPlayer(
        private val wrapped: ExoPlayer,
    ) : ForwardingPlayer(wrapped) {
        private val registeredListeners = CopyOnWriteArraySet<Player.Listener>()

        override fun addListener(listener: Player.Listener) {
            registeredListeners.add(listener)
            super.addListener(listener)
        }

        override fun removeListener(listener: Player.Listener) {
            registeredListeners.remove(listener)
            super.removeListener(listener)
        }

        private fun castSnapshot(): DlnaCastState? {
            if (!castModeActive) return null
            val state = dlnaCastController?.currentState ?: return null
            return state.takeIf { it.casting }
        }

        override fun getPlaybackState(): Int {
            val cast = castSnapshot()
            if (cast != null) {
                return when (cast.phase) {
                    DlnaPhase.CONNECTING, DlnaPhase.BUFFERING -> Player.STATE_BUFFERING
                    else -> Player.STATE_READY
                }
            }
            val raw = super.getPlaybackState()
            // FGS Shield: keep Media3 MediaNotificationManager in foreground (STATE_BUFFERING)
            // during brief autonomous track-switch / recovery windows so Android 12-16 never
            // calls stopForeground() and fails with ForegroundServiceStartNotAllowedException!
            if ((raw == Player.STATE_ENDED || raw == Player.STATE_IDLE) && isBackgroundTransitionActive()) {
                return Player.STATE_BUFFERING
            }
            return raw
        }

        override fun getPlayWhenReady(): Boolean {
            val cast = castSnapshot()
            if (cast != null) {
                return cast.phase == DlnaPhase.PLAYING ||
                    cast.phase == DlnaPhase.BUFFERING ||
                    cast.phase == DlnaPhase.CONNECTING
            }
            return super.getPlayWhenReady()
        }

        override fun isPlaying(): Boolean {
            val cast = castSnapshot()
            if (cast != null) return cast.phase == DlnaPhase.PLAYING
            return super.isPlaying()
        }

        override fun getCurrentPosition(): Long {
            val cast = castSnapshot()
            if (cast != null) return cast.positionMs.coerceAtLeast(0L)
            return super.getCurrentPosition()
        }

        override fun getDuration(): Long {
            val cast = castSnapshot()
            if (cast != null && cast.durationMs > 0L) return cast.durationMs
            val raw = super.getDuration()
            if (cast == null && raw != C.TIME_UNSET && raw > 0L) return raw
            return currentMetadata?.durationMs?.takeIf { it > 0L } ?: C.TIME_UNSET
        }

        override fun getMediaMetadata(): MediaMetadata {
            val cast = castSnapshot()
            if (cast != null) {
                currentMetadata?.let { meta ->
                    return buildMediaMetadata(meta, currentArtworkBytes)
                }
            }
            return super.getMediaMetadata()
        }

        fun dispatchCastPlaybackChanged(metadataChanged: Boolean = false) {
            if (!isPlayerReady()) return
            if (registeredListeners.isEmpty()) return
            val playbackState = getPlaybackState()
            val playWhenReady = getPlayWhenReady()
            val playing = isPlaying()
            val metadata = if (metadataChanged) getMediaMetadata() else null
            for (listener in registeredListeners) {
                try {
                    listener.onPlaybackStateChanged(playbackState)
                    listener.onPlayWhenReadyChanged(
                        playWhenReady,
                        Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST,
                    )
                    listener.onIsPlayingChanged(playing)
                    if (metadata != null) listener.onMediaMetadataChanged(metadata)
                } catch (_: Exception) {
                }
            }
        }

        override fun getPlaybackParameters(): PlaybackParameters =
            if (castModeActive) PlaybackParameters.DEFAULT else super.getPlaybackParameters()

        override fun getContentPosition(): Long = castSnapshot()?.positionMs ?: super.getContentPosition()

        override fun play() {
            if (!routeToCast { it.play() }) super.play()
        }

        override fun pause() {
            if (!routeToCast { it.pause() }) super.pause()
        }

        override fun stop() {
            if (!routeToCast { it.disconnect(resumeLocal = false) }) super.stop()
        }

        override fun setPlayWhenReady(playWhenReady: Boolean) {
            if (!castModeActive) super.setPlayWhenReady(playWhenReady)
            else if (playWhenReady) play() else pause()
        }

        override fun seekTo(positionMs: Long) {
            if (!routeToCast { it.seek(positionMs) }) super.seekTo(positionMs)
        }

        override fun seekTo(mediaItemIndex: Int, positionMs: Long) {
            if (!routeToCast { it.seek(positionMs) }) super.seekTo(mediaItemIndex, positionMs)
        }

        override fun seekBack() {
            if (!routeToCast { it.seek(it.currentState.positionMs - seekBackIncrement) }) super.seekBack()
        }

        override fun seekForward() {
            if (!routeToCast { it.seek(it.currentState.positionMs + seekForwardIncrement) }) super.seekForward()
        }

        override fun isCurrentMediaItemSeekable(): Boolean {
            if (castModeActive) return true
            return super.isCurrentMediaItemSeekable() || (currentMetadata?.durationMs ?: 0L) > 0L
        }

        override fun hasNextMediaItem(): Boolean {
            if (castModeActive) return queuedTracks.size > 1 || nativeQueueCatalog.size > 1
            return super.hasNextMediaItem() || nativeQueueCatalog.size > 1 || queuedTracks.size > 1
        }

        override fun hasPreviousMediaItem(): Boolean {
            if (castModeActive) return queuedTracks.size > 1 || nativeQueueCatalog.size > 1
            return super.hasPreviousMediaItem() ||
                previousTracksHistory.isNotEmpty() ||
                nativeQueueCatalog.size > 1 ||
                queuedTracks.size > 1
        }

        override fun getAvailableCommands(): Player.Commands {
            return super.getAvailableCommands().buildUpon()
                .apply { if (castModeActive) remove(Player.COMMAND_SET_SPEED_AND_PITCH) }
                .add(Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM)
                .add(Player.COMMAND_SEEK_TO_NEXT)
                .add(Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM)
                .add(Player.COMMAND_SEEK_TO_PREVIOUS)
                .add(Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM)
                .add(Player.COMMAND_SET_REPEAT_MODE)
                .add(Player.COMMAND_SET_SHUFFLE_MODE)
                .build()
        }

        override fun isCommandAvailable(command: Int): Boolean {
            if (castModeActive && command == Player.COMMAND_SET_SPEED_AND_PITCH) return false
            return when (command) {
                Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM,
                Player.COMMAND_SEEK_TO_NEXT,
                Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM,
                Player.COMMAND_SEEK_TO_PREVIOUS,
                Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM,
                Player.COMMAND_SET_REPEAT_MODE,
                Player.COMMAND_SET_SHUFFLE_MODE,
                -> true
                else -> super.isCommandAvailable(command)
            }
        }

        override fun setRepeatMode(repeatMode: Int) {
            super.setRepeatMode(repeatMode)
            val targetMode = when (repeatMode) {
                Player.REPEAT_MODE_ONE -> "repeat-one"
                else -> if (currentPlayMode == "shuffle") "shuffle" else "sequence"
            }
            if (currentPlayMode != targetMode) {
                currentPlayMode = targetMode
                applyUpcomingQueuePlan()
                refreshCustomNotificationButtons()
                bridgeListener?.onMediaCommand("cyclePlayMode", null)
            }
        }

        override fun setShuffleModeEnabled(shuffleModeEnabled: Boolean) {
            super.setShuffleModeEnabled(shuffleModeEnabled)
            val targetMode = if (shuffleModeEnabled) "shuffle" else "sequence"
            if (currentPlayMode != targetMode) {
                currentPlayMode = targetMode
                if (shuffleModeEnabled) {
                    super.setRepeatMode(Player.REPEAT_MODE_OFF)
                }
                applyUpcomingQueuePlan()
                refreshCustomNotificationButtons()
                bridgeListener?.onMediaCommand("cyclePlayMode", null)
            }
        }

        override fun seekToNext() {
            handleSkipNextNative()
        }

        override fun seekToNextMediaItem() {
            handleSkipNextNative()
        }

        override fun seekToPrevious() {
            handleSkipPreviousNative()
        }

        override fun seekToPreviousMediaItem() {
            handleSkipPreviousNative()
        }
    }

    // Thread-safe per-track HTTP header registry (keyed by "ck:<cacheKey>" and "uri:<url>") so
    // pre-buffering Track B (e.g. Bilibili Referer) NEVER collides with playing Track A (e.g. KuGou).
    private val itemHeadersByKey = ConcurrentHashMap<String, Map<String, String>>()
    private lateinit var decks: Array<PlaybackDeck>
    private var activeDeckIndex: Int = 0
    private var fadingOutDeckIndex: Int = -1
    private val activeDeck: PlaybackDeck get() = decks[activeDeckIndex]
    private val standbyDeck: PlaybackDeck get() = decks[1 - activeDeckIndex]
    private val exoPlayer: ExoPlayer get() = activeDeck.player
    private val dspAudioProcessor: PureToneDspAudioProcessor get() = activeDeck.dsp
    private fun isPlayerReady(): Boolean = ::decks.isInitialized

    private var mediaSession: MediaLibrarySession? = null
    private var colorOsLyricsPublisher: ColorOsLyricsPublisher? = null

    // Thin DLNA cast bridge: local ExoPlayer stays loaded (paused) while the renderer plays.
    @Volatile
    private var dlnaCastController: DlnaCastController? = null
    @Volatile
    private var castModeActive: Boolean = false
    private var castSavedPositionMs: Long = 0L
    private var castSavedWasPlaying: Boolean = false
    private var lastCastPhase: DlnaPhase? = null
    private var lastCastPositionDispatchedMs: Long = -1L
    private var castNetworkCallback: ConnectivityManager.NetworkCallback? = null

    /** Enter the controller mutex in UI command order. The transport itself runs on IO. */
    private fun routeToCast(command: suspend (DlnaCastController) -> Boolean): Boolean {
        val controller = dlnaCastController ?: return false
        if (!castModeActive && !controller.isCasting) return false
        serviceScope.launch(Dispatchers.Main.immediate) { command(controller) }
        return true
    }

    private val dlnaCastListener = object : DlnaCastController.Listener {
        override fun onStateChanged(state: DlnaCastState) {
            mainHandler.post { handleDlnaCastStateChanged(state) }
        }

        override fun onProgress(progress: DlnaProgress) {
            mainHandler.post { handleDlnaCastProgress(progress) }
        }

        override fun onNearEnd(state: DlnaCastState) {
            mainHandler.post {
                if (castModeActive && dlnaCastController?.isCasting == true &&
                    (state.trackSeq <= 0 || state.trackSeq == currentTrackSeq)
                ) {
                    if (sleepTimerMode == "track") {
                        sleepTimerMode = "off"
                        bridgeListener?.onSleepTimerEnded("track")
                        routeToCast { it.disconnect(resumeLocal = false) }
                    } else {
                        MainActivity.ensureWebViewAwakeForPlayback()
                        bridgeListener?.onMediaCommand("castAutoNext", null, state.trackSeq)
                    }
                }
            }
        }
    }

    private fun currentCastForwardingPlayer(): CastSessionPlayer? =
        if (isPlayerReady()) activeDeck.sessionForwardingPlayer else null

    private fun isCastPlaying(): Boolean =
        castModeActive && dlnaCastController?.currentState?.phase == DlnaPhase.PLAYING

    private fun applyCastDspBypass(active: Boolean) {
        if (!isPlayerReady()) return
        for (deck in decks) {
            deck.dsp.setExclusiveBypass(active || exclusiveAudioActive)
        }
    }

    private fun registerCastNetworkMonitor() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N || castNetworkCallback != null) return
        try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
            val callback = object : ConnectivityManager.NetworkCallback() {
                override fun onLost(network: Network) {
                    mainHandler.postDelayed({
                        if (castNetworkCallback !== this || !castModeActive) return@postDelayed
                        val active = cm.activeNetwork
                        val caps = active?.let { cm.getNetworkCapabilities(it) }
                        val lanAvailable = caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true ||
                            caps?.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) == true
                        if (!lanAvailable) {
                            PlaybackFlightRecorder.record(
                                applicationContext,
                                "DLNA_CAST_NETWORK_LOST",
                                "seq=$currentTrackSeq",
                            )
                            routeToCast { it.abortForNetworkLoss() }
                        }
                    }, 1200L)
                }
            }
            cm.registerDefaultNetworkCallback(callback)
            castNetworkCallback = callback
        } catch (_: Exception) {
        }
    }

    private fun unregisterCastNetworkMonitor() {
        val callback = castNetworkCallback ?: return
        castNetworkCallback = null
        try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            cm?.unregisterNetworkCallback(callback)
        } catch (_: Exception) {
        }
    }

    private fun syncCastMetadata(state: DlnaCastState): Boolean {
        if (!state.casting || state.title.isBlank()) return false
        val previous = currentMetadata
        val changedTrack = state.trackSeq != currentTrackSeq ||
            previous?.title != state.title || previous.artist != state.artist ||
            previous.album != state.album || previous.coverUrl.orEmpty() != state.coverUrl
        if (!changedTrack && previous.durationMs == state.durationMs) return false
        currentTrackSeq = state.trackSeq
        currentMetadata = TrackMetadataPayload(
            title = state.title,
            artist = state.artist,
            album = state.album,
            coverUrl = state.coverUrl.ifBlank { null },
            durationMs = state.durationMs,
        )
        if (state.durationMs > 0L) lastKnownStreamDurationMs = state.durationMs
        // A renderer can refine the duration after starting. Keep the lyrics and artwork.
        if (!changedTrack) return true
        currentLiveLyric = ""
        desktopLyricCurrent = ""
        desktopLyricNext = ""
        desktopLyricTranslation = ""
        desktopLyricTimeline = emptyList()
        lastLiveLyricUpdatedAt = 0L
        val cached = seedArtworkFromMemoryCache(state.coverUrl)
        if (cached == null && state.coverUrl.isNotBlank()) {
            fetchCastArtwork(state.coverUrl, currentTrackSeq)
        }
        colorOsLyricsPublisher?.onTrackChanged(
            title = state.title,
            artist = state.artist,
            album = state.album,
            songId = currentTrackSeq.toString(),
            durationMs = state.durationMs,
            coverUrl = state.coverUrl,
            isFavorite = isCurrentFavorite,
        )
        externalLyricsBridge?.onTrackChanged()
        return true
    }

    private fun fetchCastArtwork(coverUrl: String, expectedSeq: Int) {
        val hdUrl = normalizeArtworkUrl(coverUrl)
        if (hdUrl.isEmpty()) return
        serviceScope.launch {
            val artwork = loadAndCacheArtworkSync(hdUrl) ?: return@launch
            mainHandler.post {
                if (!castModeActive || expectedSeq != currentTrackSeq || currentMetadata?.coverUrl != coverUrl) return@post
                currentArtworkBytes = artwork.bytes
                currentArtworkBitmap = artwork.bitmap
                currentAccentColor = artwork.accentColor
                currentCastForwardingPlayer()?.dispatchCastPlaybackChanged(metadataChanged = true)
                forceRefreshNotification()
            }
        }
    }

    internal fun hasLocalTrack(request: DlnaCastRequest): Boolean {
        if (!isPlayerReady() || request.trackSeq <= 0 || currentTrackSeq != request.trackSeq) return false
        val active = queuedTracks.firstOrNull() ?: return false
        return active.songId == request.songId && exoPlayer.currentMediaItem?.mediaId == active.mediaId
    }

    private fun enterDlnaCastMode() {
        if (castModeActive) return
        castModeActive = true
        lastCastPositionDispatchedMs = -1L
        castSavedWasPlaying = isPlayerReady() && exoPlayer.isPlaying
        castSavedPositionMs = if (isPlayerReady()) exoPlayer.currentPosition.coerceAtLeast(0L) else 0L
        cancelFade()
        cleanupFadingOutDeck()
        briefFocusRecoverRunnable?.let { mainHandler.removeCallbacks(it) }
        briefFocusRecoverRunnable = null
        cancelDelayedLockRelease()
        cancelRetry()
        cancelRecoveryFallback()
        cancelEofAutonomousFallback()
        upcomingPrecacheJob?.cancel()
        nativeAutonomousJob?.cancel()
        proactiveLookaheadJob?.cancel()
        if (isPlayerReady()) {
            try {
                exoPlayer.pause()
            } catch (_: Exception) {
            }
        }
        stopTimeTicker()
        acquireContinuousPlaybackLocks()
        abandonServiceAudioFocus()
        applyCastDspBypass(true)
        registerCastNetworkMonitor()
        forceRefreshNotification()
        syncWidgetState()
        currentCastForwardingPlayer()?.dispatchCastPlaybackChanged(metadataChanged = true)
        PlaybackFlightRecorder.record(
            applicationContext,
            "DLNA_CAST_START",
            "seq=$currentTrackSeq pos=$castSavedPositionMs wasPlaying=$castSavedWasPlaying",
        )
    }

    private fun exitDlnaCastMode(state: DlnaCastState) {
        // The controller owns the committed position, song and playback phase.
        // An initial connection failure is the only exit without a remote snapshot.
        val switchedTrack = state.reloadLocal
        val resumeLocal = state.resumeLocal ?: castSavedWasPlaying
        val savedPos = if (state.resumeLocal != null) state.positionMs else castSavedPositionMs
        castModeActive = false
        lastCastPhase = null
        lastCastPositionDispatchedMs = -1L
        castSavedWasPlaying = false
        castSavedPositionMs = 0L
        unregisterCastNetworkMonitor()
        applyCastDspBypass(false)
        if (switchedTrack) {
            // Local deck still holds the pre-cast track; the frontend reloads the
            // current cast track and resumes it locally at the last cast position.
            if (isPlayerReady()) {
                try {
                    exoPlayer.pause()
                } catch (_: Exception) {
                }
            }
            releaseContinuousPlaybackLocks()
            if (isPlayerReady()) {
                bridgeListener?.onStateChange(false, false, false, currentTrackSeq)
            }
            forceRefreshNotification()
        } else {
            if (isPlayerReady() && exoPlayer.currentMediaItem != null) {
                try {
                    exoPlayer.seekTo(savedPos)
                } catch (_: Exception) {
                }
            }
            if (resumeLocal) {
                play()
            } else {
                releaseContinuousPlaybackLocks()
                if (isPlayerReady()) {
                    bridgeListener?.onStateChange(false, false, false, currentTrackSeq)
                    val endDurationMs = lastKnownStreamDurationMs.takeIf { it > 0L }
                        ?: (currentMetadata?.durationMs ?: 0L)
                    bridgeListener?.onTimeUpdate(savedPos, endDurationMs, false, currentTrackSeq)
                }
                forceRefreshNotification()
            }
        }
        currentCastForwardingPlayer()?.dispatchCastPlaybackChanged(metadataChanged = true)
        PlaybackFlightRecorder.record(
            applicationContext,
            "DLNA_CAST_END",
            "seq=$currentTrackSeq code=${state.errorCode} resumeLocal=$resumeLocal switched=$switchedTrack",
        )
    }

    private fun handleDlnaCastStateChanged(state: DlnaCastState) {
        // Ignore lagging notifications from an older track so currentTrackSeq and
        // metadata never regress after a switch (otherwise timeUpdate events carry
        // the wrong trackSeq and the UI progress/lyrics freeze forever).
        if (castModeActive && state.casting && state.phase != DlnaPhase.CONNECTING &&
            lastCastPhase != DlnaPhase.CONNECTING && state.trackSeq < currentTrackSeq
        ) {
            return
        }
        if (state.casting && !castModeActive) {
            enterDlnaCastMode()
        }
        if (!state.casting) {
            if (castModeActive) exitDlnaCastMode(state)
            return
        }
        val metadataChanged = state.phase != DlnaPhase.CONNECTING && syncCastMetadata(state)
        val previousPhase = lastCastPhase
        lastCastPhase = state.phase
        if (previousPhase != state.phase) {
            val playing = state.phase == DlnaPhase.PLAYING
            val buffering = state.phase == DlnaPhase.BUFFERING || state.phase == DlnaPhase.CONNECTING
            bridgeListener?.onStateChange(playing, buffering, false, currentTrackSeq)
            if (playing) {
                bridgeListener?.onTimeUpdate(state.positionMs, state.durationMs, true, currentTrackSeq)
            }
            currentCastForwardingPlayer()?.dispatchCastPlaybackChanged(metadataChanged)
            forceRefreshNotification()
        } else if (metadataChanged) {
            currentCastForwardingPlayer()?.dispatchCastPlaybackChanged(metadataChanged = true)
            forceRefreshNotification()
        }
    }

    private fun handleDlnaCastProgress(progress: DlnaProgress) {
        if (!castModeActive) return
        if (progress.trackSeq > 0 && currentTrackSeq > 0 && progress.trackSeq < currentTrackSeq) return
        val seq = progress.trackSeq.takeIf { it > 0 } ?: currentTrackSeq
        val playing = progress.state == DlnaTransportState.PLAYING
        lastPlayingPositionMs = progress.positionMs
        if (progress.durationMs > 0L) {
            lastKnownStreamDurationMs = progress.durationMs
        }
        bridgeListener?.onTimeUpdate(progress.positionMs, progress.durationMs, playing, seq)
        val jumped = lastCastPositionDispatchedMs >= 0L &&
            kotlin.math.abs(progress.positionMs - lastCastPositionDispatchedMs) > 1500L
        lastCastPositionDispatchedMs = progress.positionMs
        if (jumped) {
            currentCastForwardingPlayer()?.dispatchCastPlaybackChanged()
        }
    }
    private var externalLyricsBridge: ExternalLyricsBridge? = null
    private var audioCacheDataSourceFactory: CacheDataSource.Factory? = null
    private var transitionWakeLock: PowerManager.WakeLock? = null
    private var playbackWakeLock: PowerManager.WakeLock? = null
    private var playbackWifiLock: WifiManager.WifiLock? = null
    private var delayedLockReleaseRunnable: Runnable? = null
    private var lastWakeLockRenewElapsedMs: Long = 0L
    @Volatile
    private var ignoreBriefAudioFocusLoss: Boolean = false
    private var briefFocusRecoverRunnable: Runnable? = null

    // Pure-Kotlin autonomous background fallback state (RAM-only, zero plaintext persistence)
    @Volatile
    private var nativeSession: NativeKugouSession = NativeKugouSession()
    private val nativeQueueCatalog = mutableListOf<NativeCatalogTrack>()
    private var nativeQueueCursor: Int = -1
    private val nativeFavoritesCatalog = mutableListOf<NativeCatalogTrack>()
    private val nativeLocalCatalog = mutableListOf<NativeCatalogTrack>()
    private val nativeAppendedFmTracks = mutableListOf<NativeCatalogTrack>()
    private var pendingStandbyEntry: QueuedTrackEntry? = null
    private var standbyPreparedMediaId: String = ""
    private var upcomingRefreshRequestedForSeq: Int = -1
    private var upcomingPrecacheJob: Job? = null
    private var nativeAutonomousJob: Job? = null
    private var proactiveLookaheadJob: Job? = null
    private var proactiveLookaheadForSeq: Int = -1
    private var eofAutonomousRunnable: Runnable? = null
    private var consecutiveNativeSkips: Int = 0
    @Volatile
    private var isScreenOn: Boolean = true
    @Volatile
    private var isAppInForeground: Boolean = true
    private var timeTickerScheduled: Boolean = false

    private data class CachedArtwork(
        val bytes: ByteArray,
        val bitmap: Bitmap?,
        val accentColor: Int,
    )

    // 16-entry RAM cache so upcoming tracks already have decoded artwork bytes at track-switch time
    private val artworkMemoryCache = LruCache<String, CachedArtwork>(16)
    private val artworkInFlight = ConcurrentHashMap.newKeySet<String>()
    private var lastTrackChangedAt: Long = 0L

    // Service-level single AudioFocus coordinator so Deck B never steals focus from Deck A mid-crossfade.
    private var audioManager: AudioManager? = null
    private var activeFocusRequest: AudioFocusRequest? = null
    private var hasAudioFocus: Boolean = false
    private var pausedByTransientFocusLoss: Boolean = false
    private var focusDuckFactor: Float = 1.0f

    data class AudioSpecSnapshot(
        val codec: String,
        val sampleRate: Int,
        val bitDepth: Int,
        val bitrateKbps: Int,
        val channels: Int,
        val outputSampleRate: Int,
        val trackSeq: Int,
    )

    @Volatile
    private var latestAudioSpec: AudioSpecSnapshot? = null

    fun getLatestAudioSpec(): AudioSpecSnapshot? = latestAudioSpec

    private fun mapFormatToCodec(format: Format): String {
        val mime = (format.sampleMimeType ?: format.containerMimeType ?: "").lowercase()
        val codecs = (format.codecs ?: "").lowercase()
        return when {
            mime == MimeTypes.AUDIO_FLAC || codecs.contains("flac") -> "FLAC"
            mime == MimeTypes.AUDIO_ALAC || codecs.contains("alac") -> "ALAC"
            mime == MimeTypes.AUDIO_MPEG || mime == MimeTypes.AUDIO_MPEG_L2 || codecs.contains("mp3") -> "MP3"
            mime == MimeTypes.AUDIO_AAC || codecs.contains("mp4a") -> "AAC"
            mime == MimeTypes.AUDIO_OPUS || codecs.contains("opus") -> "OPUS"
            mime == MimeTypes.AUDIO_VORBIS || mime == MimeTypes.AUDIO_OGG || codecs.contains("vorbis") -> "OGG"
            mime == MimeTypes.AUDIO_RAW || mime == MimeTypes.AUDIO_WAV -> {
                val activeUrl = decks[activeDeckIndex].currentEntry?.url ?: ""
                if (activeUrl.endsWith(".dsf", ignoreCase = true) || activeUrl.endsWith(".dff", ignoreCase = true)) {
                    "DSD"
                } else {
                    "PCM"
                }
            }
            mime.startsWith("audio/") -> mime.removePrefix("audio/").uppercase()
            else -> ""
        }
    }

    private fun mapPcmEncodingToBitDepth(pcmEncoding: Int, codec: String): Int {
        return when (pcmEncoding) {
            C.ENCODING_PCM_24BIT, C.ENCODING_PCM_24BIT_BIG_ENDIAN -> 24
            C.ENCODING_PCM_32BIT, C.ENCODING_PCM_32BIT_BIG_ENDIAN, C.ENCODING_PCM_FLOAT -> 32
            C.ENCODING_PCM_16BIT, C.ENCODING_PCM_16BIT_BIG_ENDIAN -> 16
            C.ENCODING_PCM_8BIT -> 8
            else -> if (codec == "FLAC" || codec == "ALAC" || codec == "WAV" || codec == "PCM") 16 else 0
        }
    }

    private fun emitActiveAudioSpecFromPlayer(player: ExoPlayer) {
        try {
            var chosen: Format? = null
            for (group in player.currentTracks.groups) {
                if (group.type == C.TRACK_TYPE_AUDIO && group.isSelected) {
                    for (i in 0 until group.length) {
                        if (group.isTrackSelected(i)) {
                            chosen = group.getTrackFormat(i)
                            break
                        }
                    }
                    if (chosen != null) break
                }
            }
            val fmt = chosen ?: player.audioFormat ?: return
            val codec = mapFormatToCodec(fmt)
            if (codec.isBlank()) return
            val sampleRate = if (fmt.sampleRate != Format.NO_VALUE && fmt.sampleRate > 0) fmt.sampleRate else 0
            val channels = if (fmt.channelCount != Format.NO_VALUE && fmt.channelCount > 0) fmt.channelCount else 2
            val rawBr = when {
                fmt.bitrate != Format.NO_VALUE && fmt.bitrate > 0 -> fmt.bitrate
                fmt.averageBitrate != Format.NO_VALUE && fmt.averageBitrate > 0 -> fmt.averageBitrate
                else -> 0
            }
            val bitrateKbps = if (rawBr > 0) (rawBr + 500) / 1000 else 0
            val bitDepth = mapPcmEncodingToBitDepth(fmt.pcmEncoding, codec)
            val snap = AudioSpecSnapshot(
                codec = codec,
                sampleRate = sampleRate,
                bitDepth = bitDepth,
                bitrateKbps = bitrateKbps,
                channels = channels,
                outputSampleRate = if (exclusiveAudioActive && exclusiveOutputSampleRate > 0) exclusiveOutputSampleRate else sampleRate,
                trackSeq = currentTrackSeq,
            )
            if (snap == latestAudioSpec) return
            latestAudioSpec = snap
            val specChangedForExclusive =
                sampleRate > 0 &&
                    (sampleRate != lastExclusiveTargetSampleRate ||
                        bitDepth != lastExclusiveTargetBitDepth)
            if (exclusiveAudioEnabled && specChangedForExclusive) {
                lastExclusiveTargetSampleRate = sampleRate
                lastExclusiveTargetBitDepth = bitDepth
                // Re-negotiate Android 14+ Bit-Perfect format & rebind AudioTrack on SR/bit-depth change (#148)
                applyExclusiveAudioRoute(rebindAudioTrack = true)
            }
            bridgeListener?.onAudioSpec(
                codec = snap.codec,
                sampleRate = snap.sampleRate,
                bitDepth = snap.bitDepth,
                bitrateKbps = snap.bitrateKbps,
                channels = snap.channels,
                outputSampleRate = snap.outputSampleRate,
                trackSeq = snap.trackSeq,
            )
        } catch (_: Exception) {
            // non-fatal telemetry
        }
    }

    private fun effectiveIsPlaying(): Boolean {
        if (castModeActive) return isCastPlaying()
        if (!isPlayerReady()) return false
        return computeEffectiveIsPlaying(
            isPlaying = exoPlayer.isPlaying,
            playWhenReady = exoPlayer.playWhenReady,
            playbackState = exoPlayer.playbackState,
            playbackSuppressionReason = exoPlayer.playbackSuppressionReason,
        )
    }

    private fun isCurrentlyActive(): Boolean {
        if (castModeActive || dlnaCastController?.isCasting == true) return true
        return try {
            isPlayerReady() && (
                exoPlayer.isPlaying ||
                    (exoPlayer.playWhenReady &&
                        exoPlayer.playbackState != Player.STATE_ENDED &&
                        exoPlayer.playbackState != Player.STATE_IDLE) ||
                    isBackgroundTransitionActive()
                )
        } catch (_: Exception) {
            false
        }
    }

    private var currentTrackSeq: Int = 0
    private var currentMetadata: TrackMetadataPayload? = null
    private var currentArtworkBytes: ByteArray? = null
    private var currentArtworkBitmap: Bitmap? = null
    private var currentAccentColor: Int = DEFAULT_NOTIFICATION_ACCENT
    private var currentLiveLyric: String = ""
    private var lastLiveLyricUpdatedAt: Long = 0L
    @Volatile
    private var lockScreenLyricsEnabled: Boolean = true
    @Volatile
    private var lockScreenLyricsPreferTitle: Boolean = true
    @Volatile
    private var bluetoothCarLyricsEnabled: Boolean = false
    private var desktopLyricCurrent: String = ""
    private var desktopLyricNext: String = ""
    private var desktopLyricTranslation: String = ""
    private var desktopLyricTimeline: List<NativeLyricLine> = emptyList()
    private var desktopLyricOffsetMs: Long = 0L
    private var desktopLyricShowTranslation: Boolean = true
    private var lastSyncedLyricsTrackSeq: Int = -1
    private var lastSyncedLyricsTimeline: List<NativeLyricLine> = emptyList()
    private var lastSyncedLyricsOffsetMs: Long = 0L
    private var lastSyncedLyricsShowTranslation: Boolean = true
    private var lastSyncedLyricsAtElapsedMs: Long = 0L
    @Volatile
    private var pendingLoadTrackSeq: Int = -1
    private var isCurrentFavorite: Boolean = false
    private var currentPlayMode: String = "sequence"
    private var targetVolume: Float = 1.0f
    private var activeDeckRawVol: Float = 1.0f
    private var fadingDeckRawVol: Float = 0.0f
    private var currentBaseSpeed: Float = 1.0f
    private var pendingNativeSeekTargetMs: Long = -1L
    private var pendingNativeSeekUntilMs: Long = 0L
    private var seekFallbackJob: Job? = null
    private var seekFallbackFile: File? = null
    private var pendingFallbackSeekMs: Long = -1L

    // EchoMusic Dual-Deck Transition & BS.1770 LUFS Settings
    private var transitionMode: String = "rhythm"
    private var transitionDurationMs: Long = 4500L
    private var transitionBeatSync: Boolean = false
    private var playbackFadeInEnabled: Boolean = true
    private var playbackFadeInMs: Long = 1000L
    private var transitionFadeMs: Long = 1500L
    private var volumeLevelingEnabled: Boolean = false
    private var volumeTargetLufs: Double = PureToneDspAudioProcessor.DEFAULT_TARGET_LUFS
    private var outputGainDb: Double = 2.5
    private var eqPresetName: String = "flat"
    private var customEqBands: DoubleArray? = null
    private var spatialEffectId: String = ""
    private var spatialEffectBytes: ByteArray? = null
    private var spatialWetMix: Double = 0.85

    // Cloud Track Variant Hot-Swap & Multi-Track MKV Audio Selection State
    private var variantOriginalEntry: QueuedTrackEntry? = null
    private var activeVariantId: String = ""
    private var activeVariantTrackSeq: Int = -1
    private var activeVariantUrl: String = ""
    private var desiredVariantAudioTrackIndex: Int = -1

    private var fadeRunnable: Runnable? = null
    private var retryRunnable: Runnable? = null
    private var recoveryFallbackRunnable: Runnable? = null
    private var sleepTimerRunnable: Runnable? = null
    @Volatile private var sleepTimerMode: String = "off"
    @Volatile private var sleepDeadlineElapsedMs: Long = 0L
    private var retriedCurrentError: Boolean = false
    private var isolatedUpcomingForSeq: Int = -1
    private var recoveredPrematureEofForSeq: Int = -1
    private var checkedShortTrialForSeq: Int = -1
    private var isCurrentLoadRecovery: Boolean = false
    private var lastPlayingPositionMs: Long = 0L
    private var lastKnownStreamDurationMs: Long = 0L
    private var originalCatalogDurationMs: Long = 0L
    private var isExplicitLoading: Boolean = false

    private val loudnessStore by lazy { TrackLoudnessStore.getInstance(applicationContext) }
    private val climaxBackfillAttemptedKeys = ConcurrentHashMap.newKeySet<String>()
    private var lastLoudnessBroadcastAt: Long = 0L
    private var lastLoudnessSaveAt: Long = 0L

    // Mirrors ExoPlayer's active queue head & lookahead items so both gapless & dual-deck crossfade stay in sync.
    private val queuedTracks = mutableListOf<QueuedTrackEntry>()
    // Recent played track history stack for 0ms lock-screen / Bluetooth / widget previous-track switching.
    private val previousTracksHistory = ArrayDeque<QueuedTrackEntry>()

    fun setIgnoreBriefAudioFocusLoss(enabled: Boolean) {
        ignoreBriefAudioFocusLoss = enabled
        PlaybackFlightRecorder.record(applicationContext, "AUDIOFOCUS_POLICY", "ignoreBriefLoss=$enabled")
    }

    private val audioFocusChangeListener = AudioManager.OnAudioFocusChangeListener { focusChange ->
        mainHandler.post {
            when (focusChange) {
                AudioManager.AUDIOFOCUS_LOSS -> {
                    if (ignoreBriefAudioFocusLoss && isPlayerReady() && exoPlayer.isPlaying) {
                        // Car head-unit / OEM ROM resilience: duck briefly instead of permanently halting music
                        // when short navigation chimes or system toasts mis-fire AUDIOFOCUS_LOSS.
                        hasAudioFocus = false
                        focusDuckFactor = 0.25f
                        applyDeckVolumesWithFocus()
                        PlaybackFlightRecorder.record(
                            applicationContext,
                            "AUDIOFOCUS_LOSS_GUARDED",
                            "Ducking & re-acquiring focus (ignoreBriefLoss=true)",
                        )
                        briefFocusRecoverRunnable?.let { mainHandler.removeCallbacks(it) }
                        val recover = Runnable {
                            briefFocusRecoverRunnable = null
                            if (isPlayerReady() && (exoPlayer.isPlaying || exoPlayer.playWhenReady)) {
                                requestServiceAudioFocus(forceRefresh = true)
                                focusDuckFactor = 1.0f
                                applyDeckVolumesWithFocus()
                            }
                        }
                        briefFocusRecoverRunnable = recover
                        mainHandler.postDelayed(recover, 2600L)
                        return@post
                    }
                    hasAudioFocus = false
                    pausedByTransientFocusLoss = false
                    focusDuckFactor = 1.0f
                    PlaybackFlightRecorder.record(applicationContext, "AUDIOFOCUS_LOSS", "Permanent focus loss -> pausing")
                    pauseAllDecksForInterrupt(notifyJs = true)
                }
                AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
                    val wasActive = isPlayerReady() && exoPlayer.playWhenReady
                    pausedByTransientFocusLoss = wasActive
                    PlaybackFlightRecorder.record(applicationContext, "AUDIOFOCUS_TRANSIENT", "wasActive=$wasActive")
                    if (wasActive) {
                        pauseAllDecksForInterrupt(notifyJs = true)
                    }
                }
                AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> {
                    focusDuckFactor = 0.25f
                    applyDeckVolumesWithFocus()
                }
                AudioManager.AUDIOFOCUS_GAIN -> {
                    hasAudioFocus = true
                    focusDuckFactor = 1.0f
                    if (pausedByTransientFocusLoss && isPlayerReady()) {
                        pausedByTransientFocusLoss = false
                        PlaybackFlightRecorder.record(applicationContext, "AUDIOFOCUS_GAIN", "Resuming after transient loss")
                        // Bug 3 Fix: Always re-acquire WakeLock + WifiLock after transient interruption
                        // (phone call / navigation prompt / voice message), otherwise screen-off Doze kills audio!
                        acquireContinuousPlaybackLocks()
                        exoPlayer.play()
                        ensureTimeTickerRunning()
                        applyDeckVolumesWithFocus()
                        bridgeListener?.onStateChange(true, false, false, currentTrackSeq)
                        syncWidgetState()
                    } else {
                        applyDeckVolumesWithFocus()
                    }
                }
            }
        }
    }

    private var audioDeviceCallback: AudioDeviceCallback? = null
    private var audioDeviceCallbackRegisteredAtMs: Long = 0L

    // USB DAC Exclusive / Android 14+ Bit-Perfect state
    @Volatile private var exclusiveAudioEnabled: Boolean = false
    @Volatile private var exclusiveAudioActive: Boolean = false
    @Volatile private var exclusiveOutputSampleRate: Int = 0
    @Volatile private var exclusiveOutputBitDepth: Int = 0
    @Volatile private var exclusiveOutputMode: String = "shared"
    @Volatile private var exclusiveOutputDeviceName: String = ""
    @Volatile private var exclusiveIsUsbDevice: Boolean = false
    @Volatile private var exclusiveFallbackReason: String? = null
    @Volatile private var lastExclusiveTargetSampleRate: Int = 0
    @Volatile private var lastExclusiveTargetBitDepth: Int = 0
    private var pinnedBitPerfectUsbDevice: AudioDeviceInfo? = null

    @RequiresApi(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
    private object Android14BitPerfectHelper {
        data class BitPerfectResult(
            val ok: Boolean,
            val sampleRate: Int = 0,
            val bitDepth: Int = 0,
            val reason: String? = null,
        )

        fun tryApply(
            am: AudioManager,
            device: AudioDeviceInfo,
            desiredSampleRate: Int,
            desiredBitDepth: Int = 16,
        ): BitPerfectResult {
            return try {
                val attrs = android.media.AudioAttributes.Builder()
                    .setUsage(android.media.AudioAttributes.USAGE_MEDIA)
                    .setContentType(android.media.AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build()
                val supported = am.getSupportedMixerAttributes(device)
                val bitPerfectList = supported.filter {
                    it.mixerBehavior == AudioMixerAttributes.MIXER_BEHAVIOR_BIT_PERFECT
                }
                if (bitPerfectList.isEmpty()) {
                    return BitPerfectResult(
                        ok = false,
                        reason = "当前 USB DAC 驱动未声明 Bit-Perfect 通道，已启用定向直通并旁路内置 DSP",
                    )
                }
                // Match ExoPlayer's actual DefaultAudioSink PCM format (float disabled -> 16-bit or 24-bit packed)!
                // Blindly picking PCM_32BIT/384kHz causes Android 14/15/16 AudioFlinger to silently reject
                // Bit-Perfect and fall back to the 48kHz shared mixer (Fixes Issue #148 on HyperOS 4!).
                val wantHiResBits = desiredBitDepth >= 24
                fun encodingRank(enc: Int): Int = if (wantHiResBits) {
                    when (enc) {
                        AudioFormat.ENCODING_PCM_24BIT_PACKED -> 6
                        AudioFormat.ENCODING_PCM_32BIT -> 5
                        AudioFormat.ENCODING_PCM_16BIT -> 4
                        AudioFormat.ENCODING_PCM_FLOAT -> 2
                        else -> 1
                    }
                } else {
                    when (enc) {
                        AudioFormat.ENCODING_PCM_16BIT -> 6
                        AudioFormat.ENCODING_PCM_24BIT_PACKED -> 4
                        AudioFormat.ENCODING_PCM_32BIT -> 3
                        AudioFormat.ENCODING_PCM_FLOAT -> 2
                        else -> 1
                    }
                }
                fun sampleRateRank(sr: Int): Int = when {
                    desiredSampleRate > 0 && sr == desiredSampleRate -> 4
                    desiredSampleRate > 0 && sr == desiredSampleRate * 2 -> 3
                    desiredSampleRate > 0 && sr % desiredSampleRate == 0 -> 2
                    sr == 48000 || sr == 44100 -> 1
                    else -> 0
                }
                fun bitDepthForEncoding(enc: Int): Int = when (enc) {
                    AudioFormat.ENCODING_PCM_32BIT, AudioFormat.ENCODING_PCM_FLOAT -> 32
                    AudioFormat.ENCODING_PCM_24BIT_PACKED -> 24
                    else -> 16
                }
                val chosen = bitPerfectList.maxWithOrNull(
                    compareBy<AudioMixerAttributes>(
                        { sampleRateRank(it.format.sampleRate) },
                        { encodingRank(it.format.encoding) },
                        { -kotlin.math.abs(it.format.sampleRate - (if (desiredSampleRate > 0) desiredSampleRate else 48000)) },
                    ),
                ) ?: bitPerfectList.first()

                val applied = am.setPreferredMixerAttributes(attrs, device, chosen)
                if (applied) {
                    BitPerfectResult(
                        ok = true,
                        sampleRate = chosen.format.sampleRate,
                        bitDepth = bitDepthForEncoding(chosen.format.encoding),
                    )
                } else {
                    BitPerfectResult(
                        ok = false,
                        reason = "系统未能授予 USB Bit-Perfect 独占（可能被其他音频占用），已回退定向直通",
                    )
                }
            } catch (e: Exception) {
                BitPerfectResult(
                    ok = false,
                    reason = "USB Bit-Perfect 协商受限 (${e.message ?: "HAL"})，已回退定向直通",
                )
            }
        }

        fun clear(am: AudioManager, device: AudioDeviceInfo?) {
            if (device == null) return
            try {
                val attrs = android.media.AudioAttributes.Builder()
                    .setUsage(android.media.AudioAttributes.USAGE_MEDIA)
                    .setContentType(android.media.AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build()
                am.clearPreferredMixerAttributes(attrs, device)
            } catch (_: Exception) {
            }
        }
    }

    private fun findConnectedUsbOutputDevice(): AudioDeviceInfo? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return null
        val am = audioManager ?: (getSystemService(Context.AUDIO_SERVICE) as? AudioManager)?.also { audioManager = it }
            ?: return null
        return try {
            val outputs = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
            outputs.firstOrNull { d ->
                d.isSink && (
                    d.type == AudioDeviceInfo.TYPE_USB_DEVICE ||
                        d.type == AudioDeviceInfo.TYPE_USB_HEADSET ||
                        d.type == AudioDeviceInfo.TYPE_USB_ACCESSORY
                    )
            }
        } catch (_: Exception) {
            null
        }
    }

    fun getExclusiveAudioStatusJson(): JSONObject {
        return JSONObject()
            .put("requested", exclusiveAudioEnabled)
            .put("active", exclusiveAudioActive)
            .put("mode", exclusiveOutputMode)
            .put("deviceName", exclusiveOutputDeviceName)
            .put("sampleRate", exclusiveOutputSampleRate)
            .put("bitDepth", exclusiveOutputBitDepth)
            .put("isUsbDevice", exclusiveIsUsbDevice)
            .put("dspBypassed", exclusiveAudioActive)
            .put("fallbackReason", exclusiveFallbackReason ?: JSONObject.NULL)
    }

    fun setExclusiveAudioMode(enabled: Boolean): JSONObject {
        exclusiveAudioEnabled = enabled
        mainHandler.post {
            applyExclusiveAudioRoute(rebindAudioTrack = true)
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            applyExclusiveAudioRoute(rebindAudioTrack = true)
        }
        return getExclusiveAudioStatusJson()
    }

    private fun setAllDecksExclusiveBypass(bypass: Boolean, preferredUsb: AudioDeviceInfo?) {
        if (!isPlayerReady()) return
        for (deck in decks) {
            deck.dsp.setExclusiveBypass(bypass || castModeActive)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                try {
                    deck.player.setPreferredAudioDevice(preferredUsb)
                } catch (_: Exception) {
                }
            }
        }
    }

    private fun applyExclusiveAudioRoute(rebindAudioTrack: Boolean) {
        val am = audioManager ?: (getSystemService(Context.AUDIO_SERVICE) as? AudioManager)?.also { audioManager = it }
        val usbDevice = findConnectedUsbOutputDevice()
        val desiredSr = latestAudioSpec?.sampleRate?.takeIf { it > 0 } ?: 0
        val desiredBits = latestAudioSpec?.bitDepth?.takeIf { it > 0 } ?: 16

        if (!exclusiveAudioEnabled) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE && am != null) {
                Android14BitPerfectHelper.clear(am, pinnedBitPerfectUsbDevice)
            }
            pinnedBitPerfectUsbDevice = null
            setAllDecksExclusiveBypass(bypass = false, preferredUsb = null)
            exclusiveAudioActive = false
            exclusiveOutputMode = "shared"
            exclusiveOutputDeviceName = usbDevice?.productName?.toString()?.trim().orEmpty().ifEmpty { "系统默认音频输出" }
            exclusiveOutputSampleRate = desiredSr.takeIf { it > 0 } ?: 48000
            exclusiveOutputBitDepth = latestAudioSpec?.bitDepth?.takeIf { it > 0 } ?: 16
            exclusiveIsUsbDevice = usbDevice != null
            exclusiveFallbackReason = null
            bridgeListener?.onExclusiveAudioStatus(getExclusiveAudioStatusJson())
            return
        }

        if (usbDevice == null) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE && am != null) {
                Android14BitPerfectHelper.clear(am, pinnedBitPerfectUsbDevice)
            }
            pinnedBitPerfectUsbDevice = null
            setAllDecksExclusiveBypass(bypass = false, preferredUsb = null)
            exclusiveAudioActive = false
            exclusiveOutputMode = "shared"
            exclusiveOutputDeviceName = "未检测到 USB DAC / 小尾巴"
            exclusiveOutputSampleRate = desiredSr.takeIf { it > 0 } ?: 48000
            exclusiveOutputBitDepth = latestAudioSpec?.bitDepth?.takeIf { it > 0 } ?: 16
            exclusiveIsUsbDevice = false
            exclusiveFallbackReason = "等待插入 USB DAC / 小尾巴，插入后将自动启用位完美直通"
            bridgeListener?.onExclusiveAudioStatus(getExclusiveAudioStatusJson())
            return
        }

        val usbName = usbDevice.productName?.toString()?.trim().orEmpty().ifEmpty { "USB DAC" }
        val maxRate = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val rates = usbDevice.sampleRates
                when {
                    rates.isEmpty() -> desiredSr.takeIf { it > 0 } ?: 48000
                    desiredSr > 0 && rates.contains(desiredSr) -> desiredSr
                    else -> rates.maxOrNull() ?: 48000
                }
            } else {
                48000
            }
        } catch (_: Exception) {
            48000
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE && am != null) {
            val res = Android14BitPerfectHelper.tryApply(am, usbDevice, desiredSr, desiredBits)
            if (res.ok) {
                pinnedBitPerfectUsbDevice = usbDevice
                setAllDecksExclusiveBypass(bypass = true, preferredUsb = usbDevice)
                exclusiveAudioActive = true
                exclusiveOutputMode = "android-bit-perfect"
                exclusiveOutputDeviceName = usbName
                exclusiveOutputSampleRate = if (res.sampleRate > 0) res.sampleRate else maxRate
                exclusiveOutputBitDepth = if (res.bitDepth > 0) res.bitDepth else 24
                exclusiveIsUsbDevice = true
                exclusiveFallbackReason = null
            } else {
                pinnedBitPerfectUsbDevice = null
                setAllDecksExclusiveBypass(bypass = true, preferredUsb = usbDevice)
                exclusiveAudioActive = true
                exclusiveOutputMode = "android-usb-direct"
                exclusiveOutputDeviceName = usbName
                exclusiveOutputSampleRate = maxRate
                exclusiveOutputBitDepth = latestAudioSpec?.bitDepth?.takeIf { it > 0 } ?: 24
                exclusiveIsUsbDevice = true
                exclusiveFallbackReason = res.reason
            }
        } else {
            pinnedBitPerfectUsbDevice = null
            setAllDecksExclusiveBypass(bypass = true, preferredUsb = usbDevice)
            exclusiveAudioActive = true
            exclusiveOutputMode = "android-usb-direct"
            exclusiveOutputDeviceName = usbName
            exclusiveOutputSampleRate = maxRate
            exclusiveOutputBitDepth = latestAudioSpec?.bitDepth?.takeIf { it > 0 } ?: 24
            exclusiveIsUsbDevice = true
            exclusiveFallbackReason = "Android ${Build.VERSION.RELEASE} 不支持 API 34 原生位完美接口，已启用 USB DAC 定向直通并旁路内置 DSP"
        }

        if (rebindAudioTrack && isPlayerReady() && (exoPlayer.isPlaying || exoPlayer.playWhenReady) && fadingOutDeckIndex < 0) {
            try {
                val newSessionId = am?.generateAudioSessionId() ?: AudioManager.ERROR
                if (newSessionId != AudioManager.ERROR && newSessionId > 0) {
                    exoPlayer.audioSessionId = newSessionId
                }
            } catch (_: Exception) {
            }
        }

        PlaybackFlightRecorder.record(
            applicationContext,
            "EXCLUSIVE_AUDIO_ROUTE",
            "mode=$exclusiveOutputMode, device=$exclusiveOutputDeviceName, sr=$exclusiveOutputSampleRate, bits=$exclusiveOutputBitDepth",
        )
        bridgeListener?.onExclusiveAudioStatus(getExclusiveAudioStatusJson())
    }
    private var audioRouteRecoveryRunnable: Runnable? = null

    private fun requestServiceAudioFocus(forceRefresh: Boolean = false): Boolean {
        val am = audioManager ?: (getSystemService(Context.AUDIO_SERVICE) as? AudioManager)?.also { audioManager = it }
            ?: return true
        if (hasAudioFocus && !forceRefresh) {
            if (focusDuckFactor < 0.99f) {
                focusDuckFactor = 1.0f
                applyDeckVolumesWithFocus()
            }
            return true
        }
        if (forceRefresh && hasAudioFocus) {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    activeFocusRequest?.let { am.abandonAudioFocusRequest(it) }
                } else {
                    @Suppress("DEPRECATION")
                    am.abandonAudioFocus(audioFocusChangeListener)
                }
            } catch (_: Exception) {
            }
            hasAudioFocus = false
        }
        focusDuckFactor = 1.0f
        val res = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val attrs = android.media.AudioAttributes.Builder()
                .setUsage(android.media.AudioAttributes.USAGE_MEDIA)
                .setContentType(android.media.AudioAttributes.CONTENT_TYPE_MUSIC)
                .build()
            val req = activeFocusRequest ?: AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(attrs)
                .setAcceptsDelayedFocusGain(false)
                .setWillPauseWhenDucked(false)
                .setOnAudioFocusChangeListener(audioFocusChangeListener)
                .build().also { activeFocusRequest = it }
            am.requestAudioFocus(req)
        } else {
            @Suppress("DEPRECATION")
            am.requestAudioFocus(audioFocusChangeListener, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN)
        }
        hasAudioFocus = res == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        applyDeckVolumesWithFocus()
        return hasAudioFocus
    }

    private fun registerExternalAudioRouteMonitor() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        val am = audioManager ?: (getSystemService(Context.AUDIO_SERVICE) as? AudioManager)?.also { audioManager = it }
            ?: return
        audioDeviceCallbackRegisteredAtMs = System.currentTimeMillis()
        val cb = object : AudioDeviceCallback() {
            override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>?) {
                if (addedDevices.isNullOrEmpty()) return
                // Ignore the initial enumeration burst fired immediately upon registration.
                if (System.currentTimeMillis() - audioDeviceCallbackRegisteredAtMs < 1_200L) return
                val externalSinks = addedDevices.filter { it.isSink && isExternalMusicOutputDeviceType(it.type) }
                if (externalSinks.isEmpty()) return
                val label = externalSinks.joinToString(",") { d ->
                    val name = d.productName?.toString()?.trim().orEmpty()
                    if (name.isNotEmpty()) "$name(t=${d.type})" else "type=${d.type}"
                }
                scheduleAudioRouteRecovery(label)
                if (exclusiveAudioEnabled && externalSinks.any {
                        it.type == AudioDeviceInfo.TYPE_USB_DEVICE ||
                            it.type == AudioDeviceInfo.TYPE_USB_HEADSET ||
                            it.type == AudioDeviceInfo.TYPE_USB_ACCESSORY
                    }
                ) {
                    mainHandler.postDelayed({ applyExclusiveAudioRoute(rebindAudioTrack = true) }, 450L)
                }
                if (bluetoothCarLyricsEnabled && isBluetoothAudioSinkConnected()) {
                    val pos = if (isPlayerReady()) exoPlayer.currentPosition.coerceAtLeast(0L) else lastPlayingPositionMs
                    if (desktopLyricTimeline.isNotEmpty()) {
                        syncDesktopLyricFromTimeline(pos, forceNotify = true)
                    } else {
                        currentMetadata?.let { applyMetadataToActiveItem(it, currentArtworkBytes) }
                    }
                }
            }

            override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>?) {
                if (removedDevices.isNullOrEmpty()) return
                if (exclusiveAudioEnabled && removedDevices.any {
                        it.isSink && (
                            it.type == AudioDeviceInfo.TYPE_USB_DEVICE ||
                                it.type == AudioDeviceInfo.TYPE_USB_HEADSET ||
                                it.type == AudioDeviceInfo.TYPE_USB_ACCESSORY
                            )
                    }
                ) {
                    applyExclusiveAudioRoute(rebindAudioTrack = true)
                }
                if (!bluetoothCarLyricsEnabled) return
                val hadBluetooth = removedDevices.any { it.isSink && isBluetoothMusicOutputDeviceType(it.type) }
                if (hadBluetooth && !isBluetoothAudioSinkConnected()) {
                    if (!lockScreenLyricsEnabled) currentLiveLyric = ""
                    currentMetadata?.let { applyMetadataToActiveItem(it, currentArtworkBytes) }
                }
            }
        }
        audioDeviceCallback = cb
        try {
            am.registerAudioDeviceCallback(cb, mainHandler)
        } catch (_: Exception) {
            audioDeviceCallback = null
        }
    }

    private fun unregisterExternalAudioRouteMonitor() {
        audioRouteRecoveryRunnable?.let { mainHandler.removeCallbacks(it) }
        audioRouteRecoveryRunnable = null
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        val cb = audioDeviceCallback ?: return
        audioDeviceCallback = null
        try {
            audioManager?.unregisterAudioDeviceCallback(cb)
        } catch (_: Exception) {
        }
    }

    private fun scheduleAudioRouteRecovery(deviceLabel: String) {
        audioRouteRecoveryRunnable?.let { mainHandler.removeCallbacks(it) }
        val r = Runnable {
            audioRouteRecoveryRunnable = null
            recoverAudioRouteForExternalOutput(deviceLabel)
        }
        audioRouteRecoveryRunnable = r
        // Debounce 350ms so Bluetooth A2DP + AVRCP + HFP handshakes finish before re-binding AudioTrack
        mainHandler.postDelayed(r, 350L)
    }

    /**
     * Recovers normal full media volume & AVRCP hardware volume control when Bluetooth headphones,
     * BLE audio, USB DAC, or wired headphones connect mid-playback:
     * 1. Clears any stuck transient focus ducking (`focusDuckFactor = 1.0f`)
     * 2. Resets stuck `MODE_IN_COMMUNICATION` / SCO voice-call routing back to `MODE_NORMAL`
     * 3. Force-refreshes `USAGE_MEDIA` AudioFocus
     * 4. Re-binds Media3 `DefaultAudioSink`'s `AudioTrack` in-place via fresh AudioSessionId
     *    without losing playback position or dropping active streams.
     */
    private fun recoverAudioRouteForExternalOutput(deviceLabel: String) {
        val am = audioManager ?: (getSystemService(Context.AUDIO_SERVICE) as? AudioManager)?.also { audioManager = it }
        focusDuckFactor = 1.0f

        var resetVoiceMode = false
        if (am != null) {
            try {
                if (shouldResetStuckAudioMode(am.mode)) {
                    am.mode = AudioManager.MODE_NORMAL
                    resetVoiceMode = true
                }
                @Suppress("DEPRECATION")
                if (am.isBluetoothScoOn) {
                    @Suppress("DEPRECATION")
                    am.stopBluetoothSco()
                    @Suppress("DEPRECATION")
                    am.isBluetoothScoOn = false
                    resetVoiceMode = true
                }
            } catch (_: Exception) {
            }
        }

        if (!isPlayerReady()) {
            PlaybackFlightRecorder.record(
                applicationContext,
                "AUDIO_ROUTE_ADDED",
                "device=$deviceLabel, ready=false, resetVoiceMode=$resetVoiceMode",
            )
            return
        }

        val wasPlaying = exoPlayer.isPlaying || exoPlayer.playWhenReady
        if (wasPlaying || pausedByTransientFocusLoss) {
            requestServiceAudioFocus(forceRefresh = true)
        }

        var reboundTrack = false
        if (wasPlaying && fadingOutDeckIndex < 0) {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    exoPlayer.setPreferredAudioDevice(if (exclusiveAudioActive) pinnedBitPerfectUsbDevice else null)
                }
                val newSessionId = am?.generateAudioSessionId() ?: AudioManager.ERROR
                if (newSessionId != AudioManager.ERROR && newSessionId > 0) {
                    // Triggers DefaultAudioSink.reset() -> releases stale speaker/HFP AudioTrack
                    // and opens a clean A2DP/Bluetooth AudioTrack in-place at exact current position!
                    exoPlayer.audioSessionId = newSessionId
                    reboundTrack = true
                }
            } catch (_: Exception) {
            }
            setActiveDeckRawVolume(targetVolume)
            animateVolume(0f, targetVolume, 80L)
        } else {
            applyDeckVolumesWithFocus()
        }

        PlaybackFlightRecorder.record(
            applicationContext,
            "AUDIO_ROUTE_RECOVERED",
            "device=$deviceLabel, wasPlaying=$wasPlaying, resetVoiceMode=$resetVoiceMode, reboundTrack=$reboundTrack",
        )
    }

    private fun abandonServiceAudioFocus() {
        val am = audioManager ?: return
        hasAudioFocus = false
        pausedByTransientFocusLoss = false
        focusDuckFactor = 1.0f
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                activeFocusRequest?.let { am.abandonAudioFocusRequest(it) }
            } else {
                @Suppress("DEPRECATION")
                am.abandonAudioFocus(audioFocusChangeListener)
            }
        } catch (_: Exception) {
        }
    }

    private fun applyDeckVolumesWithFocus() {
        if (!isPlayerReady()) return
        val duck = focusDuckFactor.coerceIn(0f, 1f)
        activeDeck.player.volume = (activeDeckRawVol * duck).coerceIn(0f, 1f)
        val fIdx = fadingOutDeckIndex
        if (fIdx in decks.indices && fIdx != activeDeckIndex) {
            decks[fIdx].player.volume = (fadingDeckRawVol * duck).coerceIn(0f, 1f)
        }
    }

    private fun setActiveDeckRawVolume(vol: Float) {
        activeDeckRawVol = vol.coerceIn(0f, 1f)
        if (isPlayerReady()) {
            activeDeck.player.volume = (activeDeckRawVol * focusDuckFactor).coerceIn(0f, 1f)
        }
    }

    private fun setFadingDeckRawVolume(deckIdx: Int, vol: Float) {
        fadingDeckRawVol = vol.coerceIn(0f, 1f)
        if (isPlayerReady() && deckIdx in decks.indices) {
            decks[deckIdx].player.volume = (fadingDeckRawVol * focusDuckFactor).coerceIn(0f, 1f)
        }
    }

    private fun pauseAllDecksForInterrupt(notifyJs: Boolean) {
        if (!isPlayerReady()) return
        cancelFade()
        cleanupFadingOutDeck()
        exoPlayer.pause()
        releaseContinuousPlaybackLocks()
        setActiveDeckRawVolume(targetVolume)
        if (notifyJs) {
            bridgeListener?.onStateChange(false, false, false, currentTrackSeq)
        }
        syncWidgetState()
    }

    private val noisyReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) {
                mainHandler.post {
                    if (isPlayerReady() && (exoPlayer.isPlaying || fadingOutDeckIndex >= 0)) {
                        pausedByTransientFocusLoss = false
                        PlaybackFlightRecorder.record(applicationContext, "BECOMING_NOISY", "Output disconnected -> pausing")
                        pauseAllDecksForInterrupt(notifyJs = true)
                        bridgeListener?.onMediaCommand("pause", null)
                    }
                }
            }
        }
    }

    private val screenStateReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                Intent.ACTION_SCREEN_OFF -> mainHandler.post {
                    isScreenOn = false
                    PlaybackFlightRecorder.record(
                        applicationContext,
                        "SCREEN_OFF",
                        "queued=${queuedTracks.size}, catalog=${nativeQueueCatalog.size}, mode=$transitionMode",
                    )
                    // Switch cleanly to single-deck native gapless playlist while screen is off
                    if (isPlayerReady() && fadeRunnable == null && fadingOutDeckIndex < 0) {
                        applyUpcomingQueuePlan()
                    }
                }
                Intent.ACTION_SCREEN_ON -> mainHandler.post {
                    isScreenOn = true
                    PlaybackFlightRecorder.record(
                        applicationContext,
                        "SCREEN_ON",
                        "playing=${effectiveIsPlaying()}, seq=$currentTrackSeq",
                    )
                    if (isCurrentlyActive()) {
                        ensureTimeTickerRunning(immediate = true)
                    }
                }
            }
        }
    }

    fun onAppForegroundChanged(inForeground: Boolean) {
        isAppInForeground = inForeground
        mainHandler.post {
            if (!inForeground) {
                if (isPlayerReady() && fadeRunnable == null && fadingOutDeckIndex < 0 && effectiveIsPlaying()) {
                    applyUpcomingQueuePlan()
                }
            } else if (isCurrentlyActive()) {
                ensureTimeTickerRunning(immediate = true)
            }
        }
    }

    private fun ensureTimeTickerRunning(immediate: Boolean = false) {
        if (immediate) {
            mainHandler.removeCallbacks(timeTicker)
            timeTickerScheduled = false
        }
        if (timeTickerScheduled) return
        val interval = computeTickerIntervalMs(
            isActive = isCurrentlyActive(),
            isAppInForeground = isAppInForeground,
            isScreenOn = isScreenOn,
            hasDesktopLyrics = desktopLyricsListeners.isNotEmpty() ||
                (externalLyricsBridge?.isLyricGetterActive() == true) ||
                ((lockScreenLyricsEnabled || bluetoothCarLyricsEnabled) && desktopLyricTimeline.isNotEmpty()),
        )
        if (interval <= 0L) return
        timeTickerScheduled = true
        mainHandler.postDelayed(timeTicker, if (immediate) 40L else interval)
    }

    private fun stopTimeTicker() {
        mainHandler.removeCallbacks(timeTicker)
        timeTickerScheduled = false
    }

    private val timeTicker = object : Runnable {
        override fun run() {
            timeTickerScheduled = false
            val active = isCurrentlyActive()
            val foregroundUiVisible = isAppInForeground && isScreenOn
            if (isPlayerReady() && exoPlayer.isPlaying) {
                // Hard dual-deck mutual-exclusion invariant (v2.9.0-beta.4):
                // When no active crossfade is running, the standby deck must NEVER remain playing
                // (prevents Honor MagicOS 11 / slow external-plugin overlapping dual-track audio!).
                if (fadeRunnable == null && fadingOutDeckIndex < 0) {
                    val standby = standbyDeck.player
                    if (standby.isPlaying || standby.playWhenReady) {
                        try {
                            standby.volume = 0f
                            standby.pause()
                            standby.stop()
                            standby.clearMediaItems()
                        } catch (_: Exception) {
                        }
                        standbyDeck.currentEntry = null
                        standbyPreparedMediaId = ""
                    }
                }
                if (checkNativeSleepTimerDue()) {
                    return
                }
                // Auto-renew the 15-minute Partial WakeLock lease every 5 minutes during uninterrupted playback
                // so long tracks or continuous background listening never expire mid-session under OEM Doze.
                val elapsedNow = SystemClock.elapsedRealtime()
                if (elapsedNow - lastWakeLockRenewElapsedMs >= 5 * 60_000L) {
                    acquireContinuousPlaybackLocks()
                }
                val pos = exoPlayer.currentPosition.coerceAtLeast(0L)
                val exoDur = exoPlayer.duration.takeIf { it != C.TIME_UNSET && it > 0L } ?: 0L
                val dur = exoDur.takeIf { it > 0L } ?: (currentMetadata?.durationMs ?: 0L)
                lastPlayingPositionMs = pos
                if (exoDur > 0L) {
                    lastKnownStreamDurationMs = exoDur
                }
                colorOsLyricsPublisher?.republishVivoLyricsHeartbeatIfNeeded(elapsedNow)

                val nowMs = System.currentTimeMillis()
                // Drive desktop overlay lyrics (when screen-on) AND native Kotlin lockscreen/Bluetooth AVRCP
                // live lyrics (even when backgrounded or screen-off!) directly from the synced timeline.
                if (isScreenOn || lockScreenLyricsEnabled || bluetoothCarLyricsEnabled || (externalLyricsBridge?.isLyricGetterActive() == true)) {
                    syncDesktopLyricFromTimeline(pos)
                }
                // Silence 160ms/320ms WebView JS bridge spam when backgrounded or screen-off so OEMs never
                // flag Chromium renderer for high background CPU drain!
                if (foregroundUiVisible && nowMs - lastLoudnessBroadcastAt >= 320L) {
                    lastLoudnessBroadcastAt = nowMs
                    emitLoudnessTelemetry(activeDeck.dsp)
                    val snap = activeDeck.dsp.getLoudnessSnapshot()
                    if (pos >= 5_000L && nowMs - lastLoudnessSaveAt >= 8_000L && snap.integratedLufs > -60.0) {
                        lastLoudnessSaveAt = nowMs
                        loudnessStore.updateMeasuredLufs(activeDeck.trackKey, snap.integratedLufs)
                    }
                } else if (!foregroundUiVisible && pos >= 5_000L && nowMs - lastLoudnessSaveAt >= 12_000L) {
                    val snap = activeDeck.dsp.getLoudnessSnapshot()
                    if (snap.integratedLufs > -60.0) {
                        lastLoudnessSaveAt = nowMs
                        loudnessStore.updateMeasuredLufs(activeDeck.trackKey, snap.integratedLufs)
                    }
                }

                // 4-min URL Freshness Heartbeat (only wake foreground WebView; screen-off uses native lookahead!)
                if (foregroundUiVisible &&
                    queuedTracks.size >= 2 &&
                    dur > 15_000L &&
                    shouldPrepareStandbyNow(dur, pos, STANDBY_PREPARE_LEAD_MS + 8_000L) &&
                    upcomingRefreshRequestedForSeq != currentTrackSeq
                ) {
                    val nextEntry = queuedTracks[1]
                    val nextCached = !nextEntry.cacheKey.isNullOrBlank() &&
                        isTrackCached(applicationContext, nextEntry.cacheKey)
                    if (!isLocalAudioUri(nextEntry.url) &&
                        !nextCached &&
                        isQueuedEntryStale(nextEntry.resolvedAtMs, nowMs)
                    ) {
                        upcomingRefreshRequestedForSeq = currentTrackSeq
                        bridgeListener?.onPlaybackRecoveryNeeded(
                            reason = "upcoming_refresh",
                            positionMs = pos,
                            errorCode = "UPCOMING_URL_STALE",
                            message = "下一首播放地址临近过期，自动静默刷新",
                            trackSeq = currentTrackSeq,
                        )
                    }
                }

                // Proactive 35s Native Lookahead: resolves & appends Track N+1 into exoPlayer BEFORE Track N
                // ever hits STATE_ENDED so Media3 never demotes foreground service between tracks!
                if (exoPlayer.repeatMode != Player.REPEAT_MODE_ONE && dur > 0L) {
                    val nextUp = queuedTracks.getOrNull(1)
                    val nextUpCached = nextUp != null && (
                        isLocalAudioUri(nextUp.url) ||
                            (!nextUp.cacheKey.isNullOrBlank() && isTrackCached(applicationContext, nextUp.cacheKey))
                        )
                    val nextUpStale = nextUp != null && !nextUpCached && isQueuedEntryStale(nextUp.resolvedAtMs, nowMs)
                    if (shouldTriggerProactiveNativeLookahead(
                            durationMs = dur,
                            positionMs = pos,
                            queuedCount = queuedTracks.size,
                            nextEntryStale = nextUpStale,
                            alreadyTriggeredForSeq = proactiveLookaheadForSeq == currentTrackSeq,
                        )
                    ) {
                        proactiveLookaheadForSeq = currentTrackSeq
                        launchProactiveNativeLookahead(currentTrackSeq, replaceStaleSecond = nextUpStale)
                    }
                }

                // Dual-Deck Just-In-Time Prepare (only active when foreground + screen-on!)
                if (isDualDeckOverlapMode() &&
                    fadeRunnable == null &&
                    fadingOutDeckIndex < 0 &&
                    exoPlayer.repeatMode != Player.REPEAT_MODE_ONE &&
                    dur > 12_000L &&
                    shouldPrepareStandbyNow(dur, pos)
                ) {
                    val targetEntry = pendingStandbyEntry ?: queuedTracks.getOrNull(1)
                    if (targetEntry != null && standbyPreparedMediaId != targetEntry.mediaId) {
                        val isCached = !targetEntry.cacheKey.isNullOrBlank() &&
                            isTrackCached(applicationContext, targetEntry.cacheKey)
                        if (!isLocalAudioUri(targetEntry.url) &&
                            !isCached &&
                            isQueuedEntryStale(targetEntry.resolvedAtMs, nowMs) &&
                            nativeSession.hasValidDeviceIdentity()
                        ) {
                            standbyPreparedMediaId = targetEntry.mediaId
                            refreshStaleStandbyEntryNatively(targetEntry, currentTrackSeq)
                        } else {
                            prepareStandbyDeckNow(targetEntry)
                        }
                    }
                }

                // Dual-Deck Ping-Pong auto transition check (foreground + screen-on only)
                if (isDualDeckOverlapMode() &&
                    fadeRunnable == null &&
                    fadingOutDeckIndex < 0 &&
                    exoPlayer.repeatMode != Player.REPEAT_MODE_ONE &&
                    queuedTracks.size >= 2 &&
                    standbyDeck.currentEntry != null &&
                    dur > 12_000L
                ) {
                    val standbyState = standbyDeck.player.playbackState
                    val standbyReady = standbyState == Player.STATE_READY ||
                        (standbyState == Player.STATE_BUFFERING && dur - pos <= 1800L)
                    if (standbyReady) {
                        val incomingEntry = queuedTracks[1]
                        val plan = computeAutoTransitionPlan(
                            mode = transitionMode,
                            configuredDurationMs = transitionDurationMs,
                            beatSync = transitionBeatSync,
                            baseSpeed = currentBaseSpeed,
                            outgoingDurationMs = dur,
                            outgoingOutroSoftAtMs = activeDeck.profile?.outroSoftAtMs ?: 0L,
                            incomingIntroSoftEndMs = standbyDeck.profile?.introSoftEndMs ?: 0L,
                            outgoingBpm = activeDeck.profile?.estimatedBpm ?: 0.0,
                            incomingBpm = standbyDeck.profile?.estimatedBpm ?: 0.0,
                        )
                        val remaining = dur - pos
                        if (plan.shouldOverlap && remaining in 80L..plan.cueLeadMs) {
                            triggerAutoDualDeckCrossfade(incomingEntry, plan)
                        }
                    }
                }

                val nowWall = System.currentTimeMillis()
                val suppressStaleSeekTick = pendingNativeSeekTargetMs >= 0L &&
                    nowWall < pendingNativeSeekUntilMs &&
                    (exoPlayer.playbackState == Player.STATE_BUFFERING || abs(pos - pendingNativeSeekTargetMs) > 1500L)
                if (pendingNativeSeekTargetMs >= 0L &&
                    exoPlayer.playbackState == Player.STATE_READY &&
                    abs(pos - pendingNativeSeekTargetMs) <= 1500L
                ) {
                    pendingNativeSeekTargetMs = -1L
                    pendingNativeSeekUntilMs = 0L
                }

                if (foregroundUiVisible && !suppressStaleSeekTick) {
                    bridgeListener?.onTimeUpdate(pos, dur, true, currentTrackSeq)
                }
            }

            val nextDelay = computeTickerIntervalMs(
                isActive = active,
                isAppInForeground = isAppInForeground,
                isScreenOn = isScreenOn,
                hasDesktopLyrics = desktopLyricsListeners.isNotEmpty() ||
                    (externalLyricsBridge?.isLyricGetterActive() == true) ||
                    ((lockScreenLyricsEnabled || bluetoothCarLyricsEnabled) && desktopLyricTimeline.isNotEmpty()),
            )
            if (nextDelay > 0L) {
                timeTickerScheduled = true
                mainHandler.postDelayed(this, nextDelay)
            }
        }
    }

    private val sessionCallback = object : MediaLibrarySession.Callback {
        @Volatile
        private var lastMediaButtonKeyCode: Int = 0
        @Volatile
        private var lastMediaButtonHandledAtMs: Long = 0L

        override fun onMediaButtonEvent(
            session: MediaSession,
            controllerInfo: MediaSession.ControllerInfo,
            intent: Intent,
        ): Boolean {
            val keyEvent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(Intent.EXTRA_KEY_EVENT, android.view.KeyEvent::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(Intent.EXTRA_KEY_EVENT)
            }
            if (keyEvent != null) {
                val code = keyEvent.keyCode
                val isTrackOrPlayKey =
                    code == android.view.KeyEvent.KEYCODE_MEDIA_NEXT ||
                        code == android.view.KeyEvent.KEYCODE_MEDIA_SKIP_FORWARD ||
                        code == android.view.KeyEvent.KEYCODE_MEDIA_PREVIOUS ||
                        code == android.view.KeyEvent.KEYCODE_MEDIA_SKIP_BACKWARD ||
                        code == android.view.KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE ||
                        code == android.view.KeyEvent.KEYCODE_MEDIA_PLAY ||
                        code == android.view.KeyEvent.KEYCODE_MEDIA_PAUSE ||
                        code == android.view.KeyEvent.KEYCODE_HEADSETHOOK
                if (isTrackOrPlayKey) {
                    val now = SystemClock.elapsedRealtime()
                    if (keyEvent.action == android.view.KeyEvent.ACTION_DOWN && keyEvent.repeatCount == 0) {
                        lastMediaButtonKeyCode = code
                        lastMediaButtonHandledAtMs = now
                        handleHardwareMediaKey(code)
                        return true
                    }
                    // Some automotive CAN-bus bridges (e.g. BYD DiLink steering wheel — Discussion #79)
                    // dispatch ACTION_UP without a preceding ACTION_DOWN. Handle cleanly with 350ms dedup!
                    if (keyEvent.action == android.view.KeyEvent.ACTION_UP) {
                        val recentlyHandledDown =
                            lastMediaButtonKeyCode == code && (now - lastMediaButtonHandledAtMs) < 350L
                        if (!recentlyHandledDown) {
                            lastMediaButtonKeyCode = code
                            lastMediaButtonHandledAtMs = now
                            handleHardwareMediaKey(code)
                        }
                        return true
                    }
                }
            }
            return super.onMediaButtonEvent(session, controllerInfo, intent)
        }

        override fun onConnect(
            session: MediaSession,
            controller: MediaSession.ControllerInfo,
        ): MediaSession.ConnectionResult {
            val base = super.onConnect(session, controller)
            val cmds = base.availableSessionCommands.buildUpon()
                .add(SessionCommand(SessionCommand.COMMAND_CODE_SESSION_SET_RATING))
                .add(CMD_TOGGLE_FAVORITE)
                .add(CMD_CYCLE_PLAY_MODE)
                .add(CMD_UNLOCK_DESKTOP_LYRICS)
                .build()
            val playerCmds = base.availablePlayerCommands.buildUpon()
                .add(Player.COMMAND_PLAY_PAUSE)
                .add(Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM)
                .add(Player.COMMAND_SEEK_TO_NEXT)
                .add(Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM)
                .add(Player.COMMAND_SEEK_TO_PREVIOUS)
                .add(Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM)
                .add(Player.COMMAND_SET_REPEAT_MODE)
                .add(Player.COMMAND_SET_SHUFFLE_MODE)
                .build()
            return MediaSession.ConnectionResult.AcceptedResultBuilder(session)
                .setAvailableSessionCommands(cmds)
                .setAvailablePlayerCommands(playerCmds)
                .build()
        }

        override fun onSetRating(
            session: MediaSession,
            controller: MediaSession.ControllerInfo,
            rating: Rating,
        ): ListenableFuture<SessionResult> {
            applyRatingFromController(rating)
            return Futures.immediateFuture(SessionResult(SessionResult.RESULT_SUCCESS))
        }

        override fun onSetRating(
            session: MediaSession,
            controller: MediaSession.ControllerInfo,
            mediaId: String,
            rating: Rating,
        ): ListenableFuture<SessionResult> {
            applyRatingFromController(rating)
            return Futures.immediateFuture(SessionResult(SessionResult.RESULT_SUCCESS))
        }

        override fun onCustomCommand(
            session: MediaSession,
            controller: MediaSession.ControllerInfo,
            customCommand: SessionCommand,
            args: Bundle,
        ): ListenableFuture<SessionResult> {
            when (customCommand.customAction) {
                ACTION_TOGGLE_FAVORITE -> {
                    isCurrentFavorite = !isCurrentFavorite
                    colorOsLyricsPublisher?.updateFavoriteState(isCurrentFavorite)
                    refreshCustomNotificationButtons()
                    currentMetadata?.let { applyMetadataToActiveItem(it, currentArtworkBytes) }
                    syncWidgetState()
                    bridgeListener?.onMediaCommand("toggleFavorite", null)
                }
                ACTION_CYCLE_PLAY_MODE -> {
                    cyclePlayModeFromController()
                }
                ACTION_UNLOCK_DESKTOP_LYRICS -> {
                    DesktopLyricsOverlayManager.setLocked(applicationContext, false)
                    refreshCustomNotificationButtons()
                }
            }
            return Futures.immediateFuture(SessionResult(SessionResult.RESULT_SUCCESS))
        }

        override fun onGetLibraryRoot(
            session: MediaLibrarySession,
            browser: MediaSession.ControllerInfo,
            params: LibraryParams?,
        ): ListenableFuture<LibraryResult<MediaItem>> {
            val rootItem = buildBrowsableFolderItem(LIBRARY_ROOT_ID, getString(R.string.app_name))
            return Futures.immediateFuture(LibraryResult.ofItem(rootItem, params))
        }

        override fun onGetChildren(
            session: MediaLibrarySession,
            browser: MediaSession.ControllerInfo,
            parentId: String,
            page: Int,
            pageSize: Int,
            params: LibraryParams?,
        ): ListenableFuture<LibraryResult<ImmutableList<MediaItem>>> {
            val safePage = page.coerceAtLeast(0)
            val safeSize = pageSize.coerceIn(1, 200)
            val allItems: List<MediaItem> = when (parentId) {
                LIBRARY_ROOT_ID -> listOf(
                    buildBrowsableFolderItem(LIBRARY_QUEUE_ID, "当前播放队列"),
                    buildBrowsableFolderItem(LIBRARY_FAVORITES_ID, "我喜欢的音乐"),
                    buildPlayableStationItem(LIBRARY_DAILY_ID, "每日推荐", "根据你的听歌品味精选 30 首"),
                    buildPlayableStationItem(LIBRARY_FM_ID, "私人 FM", "一键开启随心漫游电台"),
                    buildPlayableStationItem(LIBRARY_CLOUD_ID, "音乐云盘", "流式畅听酷狗私有云盘曲库"),
                    buildBrowsableFolderItem(LIBRARY_HISTORY_ID, "最近播放"),
                    buildBrowsableFolderItem(LIBRARY_LOCAL_ID, "本地音乐"),
                )
                LIBRARY_QUEUE_ID, VIVO_CURRENT_LIST_ID -> buildLibraryQueueItems()
                LIBRARY_FAVORITES_ID, VIVO_FAVORITE_LIST_ID -> buildLibraryCatalogItems(nativeFavoritesCatalog, LIBRARY_FAV_ITEM_PREFIX)
                LIBRARY_HISTORY_ID -> buildLibraryHistoryItems()
                LIBRARY_LOCAL_ID, VIVO_LOCAL_LIST_ID -> buildLibraryCatalogItems(nativeLocalCatalog, LIBRARY_LOCAL_ITEM_PREFIX)
                else -> emptyList()
            }
            val from = (safePage * safeSize).coerceAtMost(allItems.size)
            val to = (from + safeSize).coerceAtMost(allItems.size)
            return Futures.immediateFuture(
                LibraryResult.ofItemList(ImmutableList.copyOf(allItems.subList(from, to)), params),
            )
        }

        override fun onGetItem(
            session: MediaLibrarySession,
            browser: MediaSession.ControllerInfo,
            mediaId: String,
        ): ListenableFuture<LibraryResult<MediaItem>> {
            val found = when {
                mediaId == LIBRARY_ROOT_ID -> buildBrowsableFolderItem(LIBRARY_ROOT_ID, getString(R.string.app_name))
                mediaId == LIBRARY_QUEUE_ID || mediaId == VIVO_CURRENT_LIST_ID -> buildBrowsableFolderItem(mediaId, "当前播放队列")
                mediaId == LIBRARY_FAVORITES_ID || mediaId == VIVO_FAVORITE_LIST_ID -> buildBrowsableFolderItem(mediaId, "我喜欢的音乐")
                mediaId == LIBRARY_DAILY_ID -> buildPlayableStationItem(LIBRARY_DAILY_ID, "每日推荐", "根据你的听歌品味精选 30 首")
                mediaId == LIBRARY_FM_ID -> buildPlayableStationItem(LIBRARY_FM_ID, "私人 FM", "一键开启随心漫游电台")
                mediaId == LIBRARY_CLOUD_ID -> buildPlayableStationItem(LIBRARY_CLOUD_ID, "音乐云盘", "流式畅听酷狗私有云盘曲库")
                mediaId == LIBRARY_HISTORY_ID -> buildBrowsableFolderItem(LIBRARY_HISTORY_ID, "最近播放")
                mediaId == LIBRARY_LOCAL_ID || mediaId == VIVO_LOCAL_LIST_ID -> buildBrowsableFolderItem(mediaId, "本地音乐")
                mediaId.startsWith(LIBRARY_QUEUE_ITEM_PREFIX) -> {
                    val idx = mediaId.removePrefix(LIBRARY_QUEUE_ITEM_PREFIX).toIntOrNull()
                    if (idx != null) buildLibraryQueueItems().getOrNull(idx) else null
                }
                mediaId.startsWith(LIBRARY_FAV_ITEM_PREFIX) -> {
                    val idx = mediaId.removePrefix(LIBRARY_FAV_ITEM_PREFIX).toIntOrNull()
                    if (idx != null) buildLibraryCatalogItems(nativeFavoritesCatalog, LIBRARY_FAV_ITEM_PREFIX).getOrNull(idx) else null
                }
                mediaId.startsWith(LIBRARY_LOCAL_ITEM_PREFIX) -> {
                    val idx = mediaId.removePrefix(LIBRARY_LOCAL_ITEM_PREFIX).toIntOrNull()
                    if (idx != null) buildLibraryCatalogItems(nativeLocalCatalog, LIBRARY_LOCAL_ITEM_PREFIX).getOrNull(idx) else null
                }
                mediaId.startsWith(LIBRARY_HISTORY_ITEM_PREFIX) -> {
                    val idx = mediaId.removePrefix(LIBRARY_HISTORY_ITEM_PREFIX).toIntOrNull()
                    if (idx != null) buildLibraryHistoryItems().getOrNull(idx) else null
                }
                else -> null
            }
            return if (found != null) {
                Futures.immediateFuture(LibraryResult.ofItem(found, null))
            } else {
                Futures.immediateFuture(LibraryResult.ofError(LibraryResult.RESULT_ERROR_BAD_VALUE))
            }
        }

        override fun onSetMediaItems(
            mediaSession: MediaSession,
            controller: MediaSession.ControllerInfo,
            mediaItems: MutableList<MediaItem>,
            startIndex: Int,
            startPositionMs: Long,
        ): ListenableFuture<MediaSession.MediaItemsWithStartPosition> {
            val firstId = mediaItems.firstOrNull()?.mediaId.orEmpty()
            if (dispatchExternalLibraryMediaId(firstId)) {
                val keepCurrent = if (isPlayerReady()) exoPlayer.currentMediaItem else null
                val keepList = if (keepCurrent != null) listOf(keepCurrent) else emptyList()
                val keepPos = if (isPlayerReady()) exoPlayer.currentPosition.coerceAtLeast(0L) else 0L
                return Futures.immediateFuture(
                    MediaSession.MediaItemsWithStartPosition(keepList, 0, keepPos),
                )
            }
            return super.onSetMediaItems(mediaSession, controller, mediaItems, startIndex, startPositionMs)
        }

        override fun onAddMediaItems(
            mediaSession: MediaSession,
            controller: MediaSession.ControllerInfo,
            mediaItems: MutableList<MediaItem>,
        ): ListenableFuture<MutableList<MediaItem>> {
            val firstId = mediaItems.firstOrNull()?.mediaId.orEmpty()
            dispatchExternalLibraryMediaId(firstId)
            return Futures.immediateFuture(mediaItems)
        }
    }

    private fun dispatchExternalLibraryMediaId(firstId: String): Boolean {
        return when {
            firstId.startsWith(LIBRARY_QUEUE_ITEM_PREFIX) -> {
                val idx = firstId.removePrefix(LIBRARY_QUEUE_ITEM_PREFIX).toIntOrNull()
                if (idx != null && idx >= 0) {
                    mainHandler.post { playCatalogIndexFromExternalController(idx) }
                    true
                } else {
                    false
                }
            }
            firstId.startsWith(LIBRARY_FAV_ITEM_PREFIX) -> {
                val idx = firstId.removePrefix(LIBRARY_FAV_ITEM_PREFIX).toIntOrNull()
                if (idx != null && idx >= 0) {
                    mainHandler.post { playCollectionFromExternalController(nativeFavoritesCatalog, idx) }
                    true
                } else {
                    false
                }
            }
            firstId.startsWith(LIBRARY_LOCAL_ITEM_PREFIX) -> {
                val idx = firstId.removePrefix(LIBRARY_LOCAL_ITEM_PREFIX).toIntOrNull()
                if (idx != null && idx >= 0) {
                    mainHandler.post { playCollectionFromExternalController(nativeLocalCatalog, idx) }
                    true
                } else {
                    false
                }
            }
            firstId == LIBRARY_FM_ID -> {
                mainHandler.post {
                    val listener = bridgeListener
                    if (listener != null) {
                        listener.onMediaCommand("startPersonalFm", null)
                    } else {
                        currentPlayMode = "fm"
                        launchNativeAutonomousNextFromCatalog(currentTrackSeq)
                    }
                }
                true
            }
            firstId == LIBRARY_DAILY_ID -> {
                mainHandler.post { bridgeListener?.onMediaCommand("playDailyRecommend", null) }
                true
            }
            firstId == LIBRARY_CLOUD_ID -> {
                mainHandler.post { bridgeListener?.onMediaCommand("playCloudDisk", null) }
                true
            }
            firstId.startsWith(LIBRARY_HISTORY_ITEM_PREFIX) -> {
                val idx = firstId.removePrefix(LIBRARY_HISTORY_ITEM_PREFIX).toIntOrNull()
                val hist = previousTracksHistory.toList().reversed().getOrNull(idx ?: -1)
                if (hist != null) {
                    mainHandler.post { commitNativeDirectEntry(hist, queuedTracks.toList()) }
                    true
                } else {
                    false
                }
            }
            else -> false
        }
    }

    private fun buildPlayableStationItem(id: String, title: String, subtitle: String): MediaItem {
        val meta = MediaMetadata.Builder()
            .setTitle(title)
            .setDisplayTitle(title)
            .setSubtitle(subtitle)
            .setIsBrowsable(false)
            .setIsPlayable(true)
            .setMediaType(MediaMetadata.MEDIA_TYPE_RADIO_STATION)
            .build()
        return MediaItem.Builder()
            .setMediaId(id)
            .setMediaMetadata(meta)
            .build()
    }

    private fun buildLibraryCatalogItems(
        list: List<NativeCatalogTrack>,
        prefix: String,
    ): List<MediaItem> {
        return list.mapIndexed { idx, track ->
            val titleLabel = track.title.ifBlank { "未知歌曲" }
            val artistLabel = track.artist.ifBlank { "未知歌手" }
            val meta = MediaMetadata.Builder()
                .setTitle(titleLabel)
                .setDisplayTitle(titleLabel)
                .setSubtitle(artistLabel)
                .setArtist(artistLabel)
                .setAlbumTitle(track.album)
                .setDescription(track.album.ifBlank { artistLabel })
                .setIsBrowsable(false)
                .setIsPlayable(true)
                .setMediaType(MediaMetadata.MEDIA_TYPE_MUSIC)
                .apply {
                    if (track.durationMs > 0L) setDurationMs(track.durationMs)
                    if (!track.coverUrl.isNullOrBlank()) {
                        setArtworkUri(Uri.parse(normalizeArtworkUrl(track.coverUrl)))
                    }
                }
                .build()
            MediaItem.Builder()
                .setMediaId("$prefix$idx")
                .setMediaMetadata(meta)
                .build()
        }
    }

    private fun playCollectionFromExternalController(
        sourceList: List<NativeCatalogTrack>,
        targetIndex: Int,
    ) {
        if (sourceList.isEmpty()) return
        val safeIdx = targetIndex.coerceIn(0, sourceList.lastIndex)
        val snapshot = sourceList.toList()
        nativeQueueCatalog.clear()
        nativeQueueCatalog.addAll(snapshot)
        nativeQueueCursor = safeIdx
        queuedTracks.clear()
        mediaSession?.notifyChildrenChanged(LIBRARY_QUEUE_ID, snapshot.size, null)
        mediaSession?.notifyChildrenChanged(VIVO_CURRENT_LIST_ID, snapshot.size, null)
        launchNativePlayCatalogTrack(snapshot[safeIdx], safeIdx, resumePosMs = 0L, isRecovery = false)
    }

    private fun buildBrowsableFolderItem(id: String, title: String): MediaItem {
        val meta = MediaMetadata.Builder()
            .setTitle(title)
            .setDisplayTitle(title)
            .setIsBrowsable(true)
            .setIsPlayable(false)
            .setMediaType(MediaMetadata.MEDIA_TYPE_FOLDER_MIXED)
            .build()
        return MediaItem.Builder()
            .setMediaId(id)
            .setMediaMetadata(meta)
            .build()
    }

    private fun buildLibraryQueueItems(): List<MediaItem> {
        if (nativeQueueCatalog.isNotEmpty()) {
            return nativeQueueCatalog.mapIndexed { idx, track ->
                val titleLabel = track.title.ifBlank { "未知歌曲" }
                val artistLabel = track.artist.ifBlank { "未知歌手" }
                val meta = MediaMetadata.Builder()
                    .setTitle(titleLabel)
                    .setDisplayTitle(titleLabel)
                    .setSubtitle(artistLabel)
                    .setArtist(artistLabel)
                    .setAlbumTitle(track.album)
                    .setDescription(track.album.ifBlank { artistLabel })
                    .setIsBrowsable(false)
                    .setIsPlayable(true)
                    .setMediaType(MediaMetadata.MEDIA_TYPE_MUSIC)
                    .apply {
                        if (track.durationMs > 0L) setDurationMs(track.durationMs)
                        if (!track.coverUrl.isNullOrBlank()) {
                            setArtworkUri(Uri.parse(normalizeArtworkUrl(track.coverUrl)))
                        }
                    }
                    .build()
                MediaItem.Builder()
                    .setMediaId("$LIBRARY_QUEUE_ITEM_PREFIX$idx")
                    .setMediaMetadata(meta)
                    .build()
            }
        }
        return queuedTracks.mapIndexed { idx, entry ->
            val titleLabel = entry.metadata.title.ifBlank { "未知歌曲" }
            val artistLabel = entry.metadata.artist.ifBlank { "未知歌手" }
            val meta = MediaMetadata.Builder()
                .setTitle(titleLabel)
                .setDisplayTitle(titleLabel)
                .setSubtitle(artistLabel)
                .setArtist(artistLabel)
                .setAlbumTitle(entry.metadata.album)
                .setDescription(entry.metadata.album.ifBlank { artistLabel })
                .setIsBrowsable(false)
                .setIsPlayable(true)
                .setMediaType(MediaMetadata.MEDIA_TYPE_MUSIC)
                .apply {
                    if (entry.metadata.durationMs > 0L) setDurationMs(entry.metadata.durationMs)
                    if (!entry.metadata.coverUrl.isNullOrBlank()) {
                        setArtworkUri(Uri.parse(normalizeArtworkUrl(entry.metadata.coverUrl)))
                    }
                }
                .build()
            MediaItem.Builder()
                .setMediaId("$LIBRARY_QUEUE_ITEM_PREFIX${entry.queueIndex.takeIf { it >= 0 } ?: idx}")
                .setMediaMetadata(meta)
                .build()
        }
    }

    private fun buildLibraryHistoryItems(): List<MediaItem> {
        return previousTracksHistory.toList().reversed().mapIndexed { idx, entry ->
            val titleLabel = entry.metadata.title.ifBlank { "未知歌曲" }
            val artistLabel = entry.metadata.artist.ifBlank { "未知歌手" }
            val meta = MediaMetadata.Builder()
                .setTitle(titleLabel)
                .setDisplayTitle(titleLabel)
                .setSubtitle(artistLabel)
                .setArtist(artistLabel)
                .setAlbumTitle(entry.metadata.album)
                .setDescription(entry.metadata.album.ifBlank { artistLabel })
                .setIsBrowsable(false)
                .setIsPlayable(true)
                .setMediaType(MediaMetadata.MEDIA_TYPE_MUSIC)
                .apply {
                    if (entry.metadata.durationMs > 0L) setDurationMs(entry.metadata.durationMs)
                    if (!entry.metadata.coverUrl.isNullOrBlank()) {
                        setArtworkUri(Uri.parse(normalizeArtworkUrl(entry.metadata.coverUrl)))
                    }
                }
                .build()
            MediaItem.Builder()
                .setMediaId("$LIBRARY_HISTORY_ITEM_PREFIX$idx")
                .setMediaMetadata(meta)
                .build()
        }
    }

    private fun playCatalogIndexFromExternalController(targetIndex: Int) {
        if (targetIndex < 0) return
        if (castModeActive) {
            bridgeListener?.onMediaCommand("playIndex:$targetIndex", null)
            return
        }
        val existingQueued = queuedTracks.firstOrNull { it.queueIndex == targetIndex && it.url.isNotBlank() }
        if (existingQueued != null && !isQueuedEntryStale(existingQueued.resolvedAtMs, System.currentTimeMillis())) {
            commitNativeDirectEntry(existingQueued, queuedTracks.filter { it !== existingQueued })
            return
        }
        val catalogTrack = nativeQueueCatalog.getOrNull(targetIndex)
        if (catalogTrack != null) {
            nativeQueueCursor = targetIndex
            launchNativePlayCatalogTrack(catalogTrack, targetIndex, resumePosMs = 0L, isRecovery = false)
            return
        }
        bridgeListener?.onMediaCommand("playIndex:$targetIndex", null)
    }

    override fun onCreate() {
        super.onCreate()
        activeService = this
        dlnaCastController = runCatching {
            DlnaCastRuntime.get(applicationContext).also { it.addListener(dlnaCastListener) }
        }.getOrNull()
        val existingCast = dlnaCastController
        if (existingCast != null && existingCast.isCasting) {
            mainHandler.post { handleDlnaCastStateChanged(existingCast.currentState) }
        }

        ensureMediaNotificationChannel()
        setMediaNotificationProvider(
            PureToneMediaNotificationProvider(
                context = this,
                accentColorProvider = { currentAccentColor },
                titleProvider = { currentMetadata?.title ?: getString(R.string.app_name) },
                liveLyricProvider = { if (lockScreenLyricsEnabled) currentLiveLyric else "" },
            ),
        )

        val rawUpstreamFactory = OkHttpDataSource.Factory(okHttpClient)
        val perItemUpstreamFactory = DataSource.Factory {
            ChunkedRangeDataSource(
                PerItemHeaderDataSource(rawUpstreamFactory.createDataSource(), ::lookupItemHeaders),
            )
        }

        val cacheDataSourceFactory = CacheDataSource.Factory()
            .setCache(getOrCreateAudioCache(applicationContext))
            .setUpstreamDataSourceFactory(perItemUpstreamFactory)
            .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
        audioCacheDataSourceFactory = cacheDataSourceFactory

        audioCacheDisabled = getAudioCacheMaxMb(applicationContext) < 0
        val localDataSourceFactory = DefaultDataSource.Factory(applicationContext)
        val routingDataSourceFactory = DataSource.Factory {
            SchemeRoutingDataSource(
                localFactory = { localDataSourceFactory.createDataSource() },
                lanFactory = { LanStreamDataSource() },
                directRemoteFactory = { perItemUpstreamFactory.createDataSource() },
                remoteFactory = { cacheDataSourceFactory.createDataSource() },
                bypassCacheCheck = { audioCacheDisabled },
            )
        }

        val defaultExtractors = DefaultExtractorsFactory()
            .setConstantBitrateSeekingEnabled(true)
            .setConstantBitrateSeekingAlwaysEnabled(true)
            .setMp3ExtractorFlags(
                Mp3Extractor.FLAG_ENABLE_CONSTANT_BITRATE_SEEKING or
                    Mp3Extractor.FLAG_ENABLE_CONSTANT_BITRATE_SEEKING_ALWAYS,
            )
        val extractorsFactory = ExtractorsFactory {
            val base = defaultExtractors.createExtractors()
            Array(base.size + 1) { idx -> if (idx == 0) DsdExtractor() else base[idx - 1] }
        }

        val audioAttributes = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
            .build()

        // Isolate LoadControl & MediaSourceFactory per deck so Deck A and Deck B never trip
        // Media3's single-playback-Looper assertion during dual-deck pre-buffer or crossfade.
        decks = arrayOf(
            buildPlaybackDeck(0, "deckA", routingDataSourceFactory, extractorsFactory, audioAttributes),
            buildPlaybackDeck(1, "deckB", routingDataSourceFactory, extractorsFactory, audioAttributes),
        )
        activeDeckIndex = 0
        fadingOutDeckIndex = -1

        val sessionActivityIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra("openNowPlaying", true)
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val session = MediaLibrarySession.Builder(this, activeDeck.sessionForwardingPlayer, sessionCallback)
            .setId("puretone_media_session")
            .setSessionActivity(sessionActivityIntent)
            .build()
        mediaSession = session
        addSession(session)
        val detectedRom = DeviceRomDetector.detectDeviceRom(Build.MANUFACTURER, Build.BRAND, Build.DISPLAY)
        colorOsLyricsPublisher = runCatching {
            ColorOsLyricsPublisher(
                session = session,
                enabled = true,
                deviceRom = detectedRom,
                initialSubtitleSyncEnabled = lockScreenLyricsEnabled,
                initialPreferTitleForLiveLyric = lockScreenLyricsPreferTitle,
            )
        }.getOrNull()
        externalLyricsBridge = runCatching { ExternalLyricsBridge(applicationContext) }.getOrNull()
        runCatching { refreshCustomNotificationButtons() }

        isScreenOn = isScreenInteractive()
        setListener(object : Listener {
            override fun onForegroundServiceStartNotAllowedException() {
                PlaybackFlightRecorder.record(
                    applicationContext,
                    "FGS_DENIED",
                    "OS blocked background startForegroundService (seq=$currentTrackSeq)",
                )
            }
        })

        ContextCompat.registerReceiver(
            this,
            noisyReceiver,
            IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY),
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        ContextCompat.registerReceiver(
            this,
            screenStateReceiver,
            IntentFilter().apply {
                addAction(Intent.ACTION_SCREEN_OFF)
                addAction(Intent.ACTION_SCREEN_ON)
            },
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        try {
            ContextCompat.registerReceiver(
                this,
                carMediaCommandReceiver,
                IntentFilter().apply {
                    addAction("com.android.music.musicservicecommand")
                    addAction("com.android.music.musicservicecommand.next")
                    addAction("com.android.music.musicservicecommand.previous")
                    addAction("com.android.music.musicservicecommand.togglepause")
                    addAction("com.android.music.musicservicecommand.play")
                    addAction("com.android.music.musicservicecommand.pause")
                    addAction("com.android.music.musicservicecommand.stop")
                },
                ContextCompat.RECEIVER_EXPORTED,
            )
        } catch (_: Exception) {
        }
        runCatching { registerExternalAudioRouteMonitor() }

        runCatching { DesktopLyricsOverlayManager.attach(applicationContext) }
        runCatching { PlaybackFlightRecorder.record(applicationContext, "SERVICE_CREATE", "screenOn=$isScreenOn") }
        runCatching { bridgeListener?.onServiceReady(this) }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_SLEEP_TIMER_EXPIRED) {
            mainHandler.post { checkNativeSleepTimerDue(forceCheck = true) }
        }
        super.onStartCommand(intent, flags, startId)
        return START_STICKY
    }

    private fun buildPlaybackDeck(
        deckIdx: Int,
        slotName: String,
        routingDataSourceFactory: DataSource.Factory,
        extractorsFactory: ExtractorsFactory,
        audioAttributes: AudioAttributes,
    ): PlaybackDeck {
        val dsp = PureToneDspAudioProcessor().apply {
            setPreset(eqPresetName)
            setVolumeLeveling(volumeLevelingEnabled)
            setTargetLufs(volumeTargetLufs)
            setOutputGainDb(outputGainDb)
        }
        val deckMediaSourceFactory = DefaultMediaSourceFactory(routingDataSourceFactory, extractorsFactory)
            .setLoadErrorHandlingPolicy(ResilientAudioLoadErrorPolicy())
        val deckLoadControl = createDeckLoadControl()
        val renderersFactory = object : DefaultRenderersFactory(this) {
            override fun buildAudioSink(
                context: Context,
                enableFloatOutput: Boolean,
                enableAudioTrackPlaybackParams: Boolean,
            ): AudioSink {
                // Keep float-output disabled on the Sink so Media3 1.5.1 never bypasses
                // audioProcessorChain (PureToneDspAudioProcessor still runs 64-bit Double internally).
                return DefaultAudioSink.Builder(context)
                    .setEnableFloatOutput(false)
                    .setEnableAudioTrackPlaybackParams(enableAudioTrackPlaybackParams)
                    .setAudioProcessors(arrayOf(dsp))
                    .build()
            }
        }
        // Service manages AudioFocus centrally so Deck B never steals focus from Deck A during crossfades
        val player = ExoPlayer.Builder(this, renderersFactory)
            .setMediaSourceFactory(deckMediaSourceFactory)
            .setLoadControl(deckLoadControl)
            .setAudioAttributes(audioAttributes, false)
            .setHandleAudioBecomingNoisy(false)
            .setWakeMode(C.WAKE_MODE_NETWORK)
            .build()

        player.addListener(object : Player.Listener {
            override fun onTracksChanged(tracks: Tracks) {
                if (deckIdx == activeDeckIndex) {
                    if (isTrackVariantActiveForCurrentTrack() &&
                        (desiredVariantAudioTrackIndex >= 0 || activeVariantId == "accompany" || activeVariantId == "vocal")
                    ) {
                        applyDesiredAudioTrackSelection(player, desiredVariantAudioTrackIndex, activeVariantId)
                    }
                    emitActiveAudioSpecFromPlayer(player)
                    return
                }
                val deckEntry = decks[deckIdx].currentEntry
                if (deckEntry != null &&
                    deckEntry.variantId.isNotBlank() &&
                    (deckEntry.audioTrackIndex >= 0 || deckEntry.variantId == "accompany" || deckEntry.variantId == "vocal")
                ) {
                    applyDesiredAudioTrackSelection(player, deckEntry.audioTrackIndex, deckEntry.variantId)
                }
            }

            override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
                if (deckIdx != activeDeckIndex || isExplicitLoading || mediaItem == null) return
                if (reason == Player.MEDIA_ITEM_TRANSITION_REASON_AUTO && sleepTimerMode == "track") {
                    sleepTimerMode = "off"
                    sleepDeadlineElapsedMs = 0L
                    cancelSleepTimerCallbacksAndAlarm()
                    player.pause()
                    abandonServiceAudioFocus()
                    releaseContinuousPlaybackLocks()
                    stopTimeTicker()
                    PlaybackFlightRecorder.record(applicationContext, "SLEEP_TRACK_END_PAUSE", "seq=$currentTrackSeq")
                    bridgeListener?.onStateChange(false, false, false, currentTrackSeq)
                    bridgeListener?.onSleepTimerEnded("track")
                    forceRefreshNotification()
                    syncWidgetState()
                    return
                }
                val idx = player.currentMediaItemIndex
                val matched = queuedTracks.firstOrNull { it.mediaId == mediaItem.mediaId }
                    ?: queuedTracks.getOrNull(idx)
                    ?: return

                    // Guard against truncated stream / truncated cache / sneaky 60s trial hitting EOF early
                val prevEntryForCheck = queuedTracks.firstOrNull()
                val effectiveAutoTransitionPosMs = computeEffectiveEndPositionMs(
                    lastPlayingPositionMs,
                    player.currentPosition,
                )
                if (reason == Player.MEDIA_ITEM_TRANSITION_REASON_AUTO &&
                    !isLocalAudioUri(prevEntryForCheck?.url) &&
                    shouldTriggerPrematureEndRecovery(
                        lastPositionMs = effectiveAutoTransitionPosMs,
                        knownStreamDurationMs = lastKnownStreamDurationMs,
                        catalogDurationMs = originalCatalogDurationMs,
                        alreadyRecovered = recoveredPrematureEofForSeq == currentTrackSeq,
                    )
                ) {
                    val prevEntry = queuedTracks.firstOrNull()
                    val resumePos = effectiveAutoTransitionPosMs.coerceAtLeast(0L)
                    val expectedSeq = currentTrackSeq
                    recoveredPrematureEofForSeq = expectedSeq
                    removeAudioCacheKey(applicationContext, prevEntry?.cacheKey)
                    cancelFade()
                    cancelRetry()
                    cancelRecoveryFallback()
                    player.pause()
                    acquireBriefTransitionWakeLock()
                    bridgeListener?.onPlaybackRecoveryNeeded(
                        reason = "premature_eof",
                        positionMs = resumePos,
                        errorCode = "PREMATURE_EOF",
                        message = "音频流提前中断，正在原地续播",
                        trackSeq = expectedSeq,
                    )
                    // Deep-sleep safety net: try 1 native reload on Track A, then advance if recovery fails while screen-off
                    val fallback = Runnable {
                        if (expectedSeq != currentTrackSeq || !isPlayerReady() || deckIdx != activeDeckIndex) return@Runnable
                        if (!retriedCurrentError && player.mediaItemCount > 0) {
                            retriedCurrentError = true
                            isExplicitLoading = true
                            try {
                                player.seekTo(0, resumePos)
                                player.prepare()
                                player.play()
                            } catch (_: Exception) {
                            } finally {
                                isExplicitLoading = false
                            }
                            return@Runnable
                        }
                        if (exoPlayer.repeatMode != Player.REPEAT_MODE_ONE && advanceToQueuedNextNative(preferCrossfade = false)) {
                            return@Runnable
                        }
                        player.pause()
                        bridgeListener?.onError("PREMATURE_EOF", "音频流提前中断，已暂停在当前进度", expectedSeq)
                        syncWidgetState()
                    }
                    recoveryFallbackRunnable = fallback
                    mainHandler.postDelayed(fallback, RECOVERY_FALLBACK_TIMEOUT_MS)
                    return
                }

                commitNativeTransition(matched, idx)
            }

            override fun onIsPlayingChanged(isPlaying: Boolean) {
                if (deckIdx != activeDeckIndex) return
                val buffering = player.playbackState == Player.STATE_BUFFERING
                val effPlaying = effectiveIsPlaying()
                bridgeListener?.onStateChange(effPlaying, buffering, false, currentTrackSeq)
                externalLyricsBridge?.onPlaybackStateChanged(effPlaying)
                colorOsLyricsPublisher?.setSubtitleLiveLyricState(
                    enabled = lockScreenLyricsEnabled,
                    isPlaying = effPlaying,
                    preferTitle = lockScreenLyricsPreferTitle,
                )
                if (bluetoothCarLyricsEnabled && isBluetoothAudioSinkConnected()) {
                    currentMetadata?.let { applyMetadataToActiveItem(it, currentArtworkBytes) }
                }
                syncWidgetState()
            }

            override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
                if (deckIdx != activeDeckIndex) return
                val state = player.playbackState
                val buffering = state == Player.STATE_BUFFERING
                val effectivePlaying = computeEffectiveIsPlaying(
                    isPlaying = player.isPlaying,
                    playWhenReady = playWhenReady,
                    playbackState = state,
                    playbackSuppressionReason = player.playbackSuppressionReason,
                )
                bridgeListener?.onStateChange(effectivePlaying, buffering, false, currentTrackSeq)
                syncWidgetState()
            }

            override fun onPlaybackStateChanged(playbackState: Int) {
                if (deckIdx != activeDeckIndex) {
                    if (playbackState == Player.STATE_READY && deckIdx != fadingOutDeckIndex) {
                        val deckObj = decks[deckIdx]
                        val sEntry = deckObj.currentEntry
                        if (sEntry != null && deckObj.profile == null) {
                            scheduleAcousticProbe(sEntry, deckObj)
                        }
                    }
                    return
                }
                val buffering = playbackState == Player.STATE_BUFFERING
                val ended = playbackState == Player.STATE_ENDED
                if (ended) {
                    val curEndIdx = player.currentMediaItemIndex.coerceAtLeast(0)
                    val activeEndEntry = queuedTracks.getOrNull(curEndIdx) ?: queuedTracks.firstOrNull()
                    val effectiveEndPosMs = computeEffectiveEndPositionMs(
                        lastPlayingPositionMs,
                        player.currentPosition,
                    )
                    if (!isLocalAudioUri(activeEndEntry?.url) &&
                        shouldTriggerPrematureEndRecovery(
                            lastPositionMs = effectiveEndPosMs,
                            knownStreamDurationMs = lastKnownStreamDurationMs,
                            catalogDurationMs = originalCatalogDurationMs,
                            alreadyRecovered = recoveredPrematureEofForSeq == currentTrackSeq,
                        )
                    ) {
                        val activeEntry = activeEndEntry
                        val resumePos = effectiveEndPosMs.coerceAtLeast(0L)
                        val expectedSeq = currentTrackSeq
                        recoveredPrematureEofForSeq = expectedSeq
                        removeAudioCacheKey(applicationContext, activeEntry?.cacheKey)
                        cancelRecoveryFallback()
                        MainActivity.ensureWebViewAwakeForPlayback()
                        acquireBriefTransitionWakeLock()
                        scheduleDelayedLockRelease(BACKGROUND_LOCK_GRACE_MS)
                        bridgeListener?.onPlaybackRecoveryNeeded(
                            reason = "premature_eof",
                            positionMs = resumePos,
                            errorCode = "PREMATURE_EOF",
                            message = "音频流提前中断，正在原地续播",
                            trackSeq = expectedSeq,
                        )
                        val fallback = Runnable {
                            if (expectedSeq != currentTrackSeq || !isPlayerReady() || deckIdx != activeDeckIndex) return@Runnable
                            launchNativeAutonomousRecoveryOrAdvance(
                                expectedSeq = expectedSeq,
                                resumePosMs = resumePos,
                                isStartOfTrack = false,
                                preferSkipOnFailure = false,
                                errorCode = "PREMATURE_EOF",
                                errMsg = "音频流提前中断，已暂停在当前进度",
                            )
                        }
                        recoveryFallbackRunnable = fallback
                        mainHandler.postDelayed(fallback, RECOVERY_FALLBACK_TIMEOUT_MS)
                        return
                    }
                    MainActivity.ensureWebViewAwakeForPlayback()
                    if (sleepTimerMode == "track") {
                        sleepTimerMode = "off"
                        sleepDeadlineElapsedMs = 0L
                        cancelSleepTimerCallbacksAndAlarm()
                        cancelEofAutonomousFallback()
                        abandonServiceAudioFocus()
                        releaseContinuousPlaybackLocks()
                        stopTimeTicker()
                        PlaybackFlightRecorder.record(applicationContext, "SLEEP_TRACK_EOF_PAUSE", "seq=$currentTrackSeq")
                        bridgeListener?.onStateChange(false, false, false, currentTrackSeq)
                        bridgeListener?.onSleepTimerEnded("track")
                        forceRefreshNotification()
                        syncWidgetState()
                        return
                    }
                    acquireBriefTransitionWakeLock()
                    // Bug 4 Fix: Keep WakeLock + WifiLock alive for 45s grace during EOF track transition
                    // so ColorOS/OriginOS Doze cannot freeze sockets before the next song resolves!
                    scheduleDelayedLockRelease(BACKGROUND_LOCK_GRACE_MS)
                    // Background Doze safety: if dual-deck mode or EOF hits with queued tracks still buffered natively,
                    // advance immediately instead of waiting on a suspended WebView JS timer!
                    if (exoPlayer.repeatMode != Player.REPEAT_MODE_ONE && advanceToQueuedNextNative(preferCrossfade = false)) {
                        PlaybackFlightRecorder.record(applicationContext, "EOF_ADVANCE_QUEUED", "seq=$currentTrackSeq")
                        return
                    }
                    val endedSeq = currentTrackSeq
                    PlaybackFlightRecorder.record(
                        applicationContext,
                        "STATE_ENDED",
                        "seq=$endedSeq, queued=${queuedTracks.size}, catalog=${nativeQueueCatalog.size}, screenOn=$isScreenOn",
                    )
                    bridgeListener?.onStateChange(false, false, true, endedSeq)
                    syncWidgetState()
                    // Autonomous pure-Kotlin fallback: if WebView JS is frozen by aggressive OEM ROM
                    // and doesn't advance within 2.5s, resolve & play the next catalog/FM track natively!
                    if (exoPlayer.repeatMode != Player.REPEAT_MODE_ONE) {
                        scheduleEofAutonomousFallback(endedSeq)
                        forceRefreshNotification()
                    }
                } else {
                    bridgeListener?.onStateChange(effectiveIsPlaying(), buffering, false, currentTrackSeq)
                    if (playbackState == Player.STATE_READY) {
                        retriedCurrentError = false
                        consecutiveNativeSkips = 0
                        val dur = player.duration.takeIf { it != C.TIME_UNSET && it > 0L } ?: 0L
                        val pos = player.currentPosition.coerceAtLeast(0L)
                        lastPlayingPositionMs = pos
                        if (dur > 0L) {
                            lastKnownStreamDurationMs = dur
                            colorOsLyricsPublisher?.updateTrackDuration(dur)
                            val curMeta = currentMetadata
                            if (curMeta != null && curMeta.durationMs <= 0L) {
                                val enriched = curMeta.copy(durationMs = dur)
                                currentMetadata = enriched
                                applyMetadataToActiveItem(enriched, currentArtworkBytes)
                            }
                        }
                        emitActiveAudioSpecFromPlayer(player)

                        // Kick off background probe for cached/local active track if not stored yet
                        val deckObj = decks[deckIdx]
                        if (deckObj.profile == null) {
                            val activeEntry = deckObj.currentEntry ?: queuedTracks.firstOrNull()
                            if (activeEntry != null) {
                                scheduleAcousticProbe(activeEntry, deckObj)
                            }
                        }

                        // Detect 30s/60s VIP trial snippets IMMEDIATELY at header load
                        val expectedSeq = currentTrackSeq
                        val curReadyIdx = player.currentMediaItemIndex.coerceAtLeast(0)
                        val activeReadyEntry = queuedTracks.getOrNull(curReadyIdx) ?: queuedTracks.firstOrNull()
                        if (!isLocalAudioUri(activeReadyEntry?.url) &&
                            isUnexpectedShortStream(
                                actualStreamDurationMs = dur,
                                catalogDurationMs = originalCatalogDurationMs,
                                alreadyCheckedOrRecovery = isCurrentLoadRecovery || checkedShortTrialForSeq == expectedSeq,
                            )
                        ) {
                            checkedShortTrialForSeq = expectedSeq
                            val activeEntry = activeReadyEntry
                            removeAudioCacheKey(applicationContext, activeEntry?.cacheKey)
                            cancelFade()
                            cancelRecoveryFallback()
                            player.pause()
                            acquireBriefTransitionWakeLock()
                            scheduleDelayedLockRelease(BACKGROUND_LOCK_GRACE_MS)
                            PlaybackFlightRecorder.record(
                                applicationContext,
                                "TRIAL_DETECTED",
                                "seq=$expectedSeq, durMs=$dur, catalogMs=$originalCatalogDurationMs",
                            )
                            bridgeListener?.onPlaybackRecoveryNeeded(
                                reason = "short_trial_stream",
                                positionMs = pos,
                                errorCode = "TRIAL_SNIPPET",
                                message = "检测到试听片段，自动切换完整音源",
                                trackSeq = expectedSeq,
                            )
                            // Screen-off safety net: if WebView JS is frozen and doesn't unblock within 3.5s,
                            // auto-skip to the next playable song instead of pausing dead forever!
                            val trialFallback = Runnable {
                                recoveryFallbackRunnable = null
                                if (expectedSeq != currentTrackSeq || !isPlayerReady() || deckIdx != activeDeckIndex) return@Runnable
                                if (player.isPlaying) return@Runnable
                                PlaybackFlightRecorder.record(applicationContext, "TRIAL_AUTO_SKIP", "seq=$expectedSeq -> advancing")
                                if (exoPlayer.repeatMode != Player.REPEAT_MODE_ONE && advanceToQueuedNextNative(preferCrossfade = false)) {
                                    consecutiveNativeSkips += 1
                                    return@Runnable
                                }
                                launchNativeAutonomousNextFromCatalog(
                                    expectedSeq = expectedSeq,
                                    fallbackErrorCode = "TRIAL_SNIPPET",
                                    fallbackErrMsg = "当前为试听片段且后台无法解灰，已尝试切下一首",
                                )
                            }
                            recoveryFallbackRunnable = trialFallback
                            mainHandler.postDelayed(trialFallback, TRIAL_RECOVERY_FALLBACK_TIMEOUT_MS)
                            forceRefreshNotification()
                            return
                        }

                        val meta = currentMetadata
                        if (dur > 0L && meta != null && abs(dur - meta.durationMs) > 2000L) {
                            currentMetadata = meta.copy(durationMs = dur)
                            applyMetadataToActiveItem(currentMetadata!!, currentArtworkBytes)
                        }
                        bridgeListener?.onTimeUpdate(pos, dur, effectiveIsPlaying(), currentTrackSeq)
                    }
                    syncWidgetState()
                }
            }

            override fun onPlayerError(error: PlaybackException) {
                if (deckIdx != activeDeckIndex) {
                    // Isolated standby/fading deck error NEVER touches the active playing track,
                    // AND evicts the dead upcoming track so standbyDeck immediately prepares the next valid song!
                    val failedEntry = decks[deckIdx].currentEntry
                    try {
                        player.stop()
                        player.clearMediaItems()
                    } catch (_: Exception) {
                    }
                    if (deckIdx == fadingOutDeckIndex) {
                        fadingOutDeckIndex = -1
                    } else {
                        decks[deckIdx].currentEntry = null
                        decks[deckIdx].profile = null
                        if (failedEntry != null) {
                            removeAudioCacheKey(applicationContext, failedEntry.cacheKey)
                            val dropIdx = queuedTracks.indexOfFirst { idxEntry ->
                                idxEntry.mediaId == failedEntry.mediaId && idxEntry !== queuedTracks.firstOrNull()
                            }
                            if (dropIdx > 0) {
                                queuedTracks.removeAt(dropIdx)
                                rebuildItemHeaderRegistry()
                                applyUpcomingQueuePlan()
                            }
                            bridgeListener?.onPlaybackRecoveryNeeded(
                                reason = "upcoming_dropped",
                                positionMs = lastPlayingPositionMs.coerceAtLeast(0L),
                                errorCode = error.errorCodeName,
                                message = error.message ?: "预加载曲目不可用，已自动顺延",
                                trackSeq = currentTrackSeq,
                            )
                        }
                    }
                    return
                }
                val curIdx = player.currentMediaItemIndex.coerceAtLeast(0)
                val activeEntry = queuedTracks.getOrNull(curIdx) ?: queuedTracks.firstOrNull()
                val savedPosMs = player.currentPosition.takeIf { it > 0L } ?: lastPlayingPositionMs.coerceAtLeast(0L)
                val hasUpcoming = player.mediaItemCount > curIdx + 1
                val failingSpec = extractFailingDataSpec(error)
                val expectedSeq = currentTrackSeq

                // STAGE 1: Isolate pre-buffering errors from upcoming tracks so a bad Track B
                // NEVER aborts or skips Track A at ~4/5 progress!
                if (isUpcomingPreloadError(
                        failingUri = failingSpec?.uri?.toString(),
                        failingKey = failingSpec?.key,
                        activeUri = activeEntry?.url,
                        activeKey = activeEntry?.cacheKey,
                        hasUpcomingItems = hasUpcoming,
                        alreadyIsolated = isolatedUpcomingForSeq == expectedSeq,
                        savedPositionMs = savedPosMs,
                        knownStreamDurationMs = lastKnownStreamDurationMs,
                    )
                ) {
                    isolatedUpcomingForSeq = expectedSeq
                    cancelRetry()
                    cancelRecoveryFallback()
                    isExplicitLoading = true
                    try {
                        if (player.mediaItemCount > curIdx + 1) {
                            player.removeMediaItems(curIdx + 1, player.mediaItemCount)
                        }
                        if (curIdx + 1 < player.mediaItemCount) {
                            player.removeMediaItem(curIdx + 1)
                        }
                        if (curIdx + 1 < queuedTracks.size) {
                            queuedTracks.removeAt(curIdx + 1)
                        }
                        rebuildItemHeaderRegistry()
                        player.seekTo(curIdx, savedPosMs)
                        player.prepare()
                        player.play()
                    } catch (_: Exception) {
                    } finally {
                        isExplicitLoading = false
                    }
                    bridgeListener?.onPlaybackRecoveryNeeded(
                        reason = "upcoming_dropped",
                        positionMs = savedPosMs,
                        errorCode = error.errorCodeName,
                        message = error.message ?: "下一首预加载异常，已隔离保护当前曲目",
                        trackSeq = expectedSeq,
                    )
                    return
                }

                // STAGE 2: Current track itself hit a stream/CDN/cache failure.
                MainActivity.ensureWebViewAwakeForPlayback()
                removeAudioCacheKey(applicationContext, activeEntry?.cacheKey)
                cancelRetry()
                cancelRecoveryFallback()
                cancelEofAutonomousFallback()
                acquireBriefTransitionWakeLock()
                scheduleDelayedLockRelease(BACKGROUND_LOCK_GRACE_MS)
                val isAuthExpired = isHttpAuthOrExpiredError(error)
                try {
                    okHttpClient.connectionPool.evictAll()
                } catch (_: Exception) {
                }
                val isLanNas = activeEntry?.url?.let { LanStreamDataSource.isLanNasStreamUri(Uri.parse(it)) } == true
                val invalidCodeEx = generateSequence<Throwable>(error) { it.cause }
                    .filterIsInstance<HttpDataSource.InvalidResponseCodeException>()
                    .firstOrNull()
                val errMsg = if (isLanNas && invalidCodeEx != null) {
                    "PC NAS HTTP ${invalidCodeEx.responseCode}: ${invalidCodeEx.responseMessage ?: "连接异常"}"
                } else {
                    error.message ?: "音频流加载中断"
                }
                PlaybackFlightRecorder.record(
                    applicationContext,
                    "PLAYER_ERROR",
                    "seq=$expectedSeq, code=${error.errorCodeName}, posMs=$savedPosMs, auth=$isAuthExpired, lanNas=$isLanNas",
                )
                bridgeListener?.onPlaybackRecoveryNeeded(
                    reason = "stream_error",
                    positionMs = savedPosMs,
                    errorCode = if (isLanNas && invalidCodeEx != null) "LAN_NAS_HTTP_${invalidCodeEx.responseCode}" else error.errorCodeName,
                    message = errMsg,
                    trackSeq = expectedSeq,
                )

                // For LAN PC NAS streams, do not blindly fall back to KuGou native resolver; let JS handle token refresh / clean stop.
                if (isLanNas) {
                    scheduleDelayedLockRelease(BACKGROUND_LOCK_GRACE_MS)
                    syncWidgetState()
                    return
                }

                val isStartOfTrack = isStartOfTrackFailure(savedPosMs)
                val fallback = Runnable {
                    if (expectedSeq != currentTrackSeq || !isPlayerReady() || deckIdx != activeDeckIndex) return@Runnable
                    // Never blindly replay a dead 401/403/410 CDN URL; only retry same URL once on transient mid-song I/O drops.
                    if (!isAuthExpired && !isStartOfTrack && !retriedCurrentError && savedPosMs >= START_OF_TRACK_FAILURE_MS) {
                        retriedCurrentError = true
                        isExplicitLoading = true
                        try {
                            player.seekTo(curIdx, savedPosMs)
                            player.prepare()
                            player.play()
                        } catch (_: Exception) {
                        } finally {
                            isExplicitLoading = false
                        }
                        return@Runnable
                    }
                    launchNativeAutonomousRecoveryOrAdvance(
                        expectedSeq = expectedSeq,
                        resumePosMs = savedPosMs,
                        isStartOfTrack = isStartOfTrack,
                        preferSkipOnFailure = isStartOfTrack,
                        errorCode = error.errorCodeName,
                        errMsg = errMsg,
                    )
                }
                recoveryFallbackRunnable = fallback
                mainHandler.postDelayed(fallback, RECOVERY_FALLBACK_TIMEOUT_MS)
            }
        })

        val forwardingPlayer = CastSessionPlayer(player)

        return PlaybackDeck(
            deckIndex = deckIdx,
            slotName = slotName,
            dsp = dsp,
            player = player,
            sessionForwardingPlayer = forwardingPlayer,
        )
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaLibrarySession? {
        return mediaSession
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        val keepAlive = isPlayerReady() && (
            effectiveIsPlaying() || isBackgroundTransitionActive() ||
                castModeActive || dlnaCastController?.isCasting == true
            )
        PlaybackFlightRecorder.record(applicationContext, "TASK_REMOVED", "keepAlive=$keepAlive")
        if (!keepAlive) {
            stopSelf()
        }
    }

    override fun onDestroy() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE && pinnedBitPerfectUsbDevice != null) {
            audioManager?.let { Android14BitPerfectHelper.clear(it, pinnedBitPerfectUsbDevice) }
            pinnedBitPerfectUsbDevice = null
        }
        PlaybackFlightRecorder.record(applicationContext, "SERVICE_DESTROY", "seq=$currentTrackSeq")
        resetTrackVariantStateForNewTrack()
        cancelFade()
        cancelRetry()
        cancelRecoveryFallback()
        cancelEofAutonomousFallback()
        briefFocusRecoverRunnable?.let { mainHandler.removeCallbacks(it) }
        briefFocusRecoverRunnable = null
        cancelDelayedLockRelease()
        cancelSleepTimerCallbacksAndAlarm()
        sleepTimerMode = "off"
        sleepDeadlineElapsedMs = 0L
        upcomingPrecacheJob?.cancel()
        nativeAutonomousJob?.cancel()
        proactiveLookaheadJob?.cancel()
        clearSeekFallbackState(deleteFile = true)
        abandonServiceAudioFocus()
        releaseContinuousPlaybackLocks()
        releaseTransitionWakeLock()
        stopTimeTicker()
        try {
            unregisterReceiver(noisyReceiver)
        } catch (_: Exception) {
        }
        try {
            unregisterReceiver(screenStateReceiver)
        } catch (_: Exception) {
        }
        try {
            unregisterReceiver(carMediaCommandReceiver)
        } catch (_: Exception) {
        }
        unregisterExternalAudioRouteMonitor()
        unregisterCastNetworkMonitor()
        dlnaCastController?.removeListener(dlnaCastListener)
        serviceScope.cancel()
        artworkMemoryCache.evictAll()
        artworkInFlight.clear()
        DesktopLyricsOverlayManager.detach()
        colorOsLyricsPublisher?.release()
        colorOsLyricsPublisher = null
        externalLyricsBridge?.release()
        externalLyricsBridge = null
        if (activeService === this) activeService = null
        mediaSession?.release()
        mediaSession = null
        if (::decks.isInitialized) {
            for (deck in decks) {
                try {
                    deck.player.release()
                } catch (_: Exception) {
                }
            }
        }
        itemHeadersByKey.clear()
        super.onDestroy()
    }

    private fun isBackgroundTransitionActive(): Boolean {
        return delayedLockReleaseRunnable != null ||
            recoveryFallbackRunnable != null ||
            eofAutonomousRunnable != null ||
            nativeAutonomousJob?.isActive == true ||
            proactiveLookaheadJob?.isActive == true
    }

    private fun cancelDelayedLockRelease() {
        delayedLockReleaseRunnable?.let { mainHandler.removeCallbacks(it) }
        delayedLockReleaseRunnable = null
    }

    private fun scheduleDelayedLockRelease(delayMs: Long = BACKGROUND_LOCK_GRACE_MS) {
        cancelDelayedLockRelease()
        val r = Runnable {
            delayedLockReleaseRunnable = null
            if (!isCurrentlyActive()) {
                releaseContinuousPlaybackLocks()
                stopTimeTicker()
                forceRefreshNotification()
            }
        }
        delayedLockReleaseRunnable = r
        mainHandler.postDelayed(r, delayMs.coerceAtLeast(1_000L))
    }

    private fun cancelEofAutonomousFallback() {
        eofAutonomousRunnable?.let { mainHandler.removeCallbacks(it) }
        eofAutonomousRunnable = null
    }

    private fun acquireContinuousPlaybackLocks() {
        cancelDelayedLockRelease()
        try {
            if (playbackWakeLock == null) {
                val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                playbackWakeLock = pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "PureTone:BackgroundAudio")?.apply {
                    setReferenceCounted(false)
                }
            }
            // Bounded 15-minute safety lease refreshed on every play/transition/lookahead AND every 5 min in timeTicker;
            // avoids multi-hour OEM high-drain WakeLock alerts while keeping long background sessions rock-solid.
            playbackWakeLock?.acquire(15 * 60 * 1000L)
            lastWakeLockRenewElapsedMs = SystemClock.elapsedRealtime()
        } catch (_: Exception) {
        }
        try {
            if (playbackWifiLock == null) {
                val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                @Suppress("DEPRECATION")
                val mode = WifiManager.WIFI_MODE_FULL_HIGH_PERF
                playbackWifiLock = wm?.createWifiLock(mode, "PureTone:AudioStreamWifi")?.apply {
                    setReferenceCounted(false)
                }
            }
            if (playbackWifiLock?.isHeld == false) {
                playbackWifiLock?.acquire()
            }
        } catch (_: Exception) {
        }
    }

    private fun releaseContinuousPlaybackLocks() {
        try {
            if (playbackWakeLock?.isHeld == true) {
                playbackWakeLock?.release()
            }
        } catch (_: Exception) {
        }
        try {
            if (playbackWifiLock?.isHeld == true) {
                playbackWifiLock?.release()
            }
        } catch (_: Exception) {
        }
    }

    private fun acquireBriefTransitionWakeLock() {
        try {
            if (transitionWakeLock == null) {
                val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return
                transitionWakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "PureTone:TrackTransition").apply {
                    setReferenceCounted(false)
                }
            }
            transitionWakeLock?.acquire(10_000L)
        } catch (_: Exception) {
        }
    }

    private fun releaseTransitionWakeLock() {
        try {
            if (transitionWakeLock?.isHeld == true) {
                transitionWakeLock?.release()
            }
        } catch (_: Exception) {
        }
        transitionWakeLock = null
    }

    private fun isScreenInteractive(): Boolean {
        return try {
            val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
            pm?.isInteractive ?: true
        } catch (_: Exception) {
            true
        }
    }

    private fun forceRefreshNotification() {
        val session = mediaSession ?: return
        try {
            onUpdateNotification(session, true)
        } catch (_: Exception) {
        }
    }

    fun onDesktopLyricsLockStateChanged() {
        mainHandler.post { refreshCustomNotificationButtons() }
    }

    private fun refreshCustomNotificationButtons() {
        val session = mediaSession ?: return
        val desktopLyricsLocked = runCatching {
            DesktopLyricsOverlayManager.isLockedAndEnabled(applicationContext)
        }.getOrDefault(false)
        val modeIcon = resolvePlayModeCommandIcon(currentPlayMode)
        val modeLabel = resolvePlayModeLabel(currentPlayMode)
        val heartIcon = if (isCurrentFavorite) {
            CommandButton.ICON_HEART_FILLED
        } else {
            CommandButton.ICON_HEART_UNFILLED
        }
        // Full 5-slot Android 13-17 system lock-screen media card:
        // [PlayMode or UnlockLyrics (SLOT_BACK_SECONDARY)] [Previous] [Play/Pause] [Next] [Heart (SLOT_FORWARD_SECONDARY)]
        val favButton = CommandButton.Builder(heartIcon)
            .setDisplayName(if (isCurrentFavorite) "取消红心" else "收藏红心")
            .setSessionCommand(CMD_TOGGLE_FAVORITE)
            .setSlots(CommandButton.SLOT_FORWARD_SECONDARY)
            .build()

        val buttons = if (desktopLyricsLocked) {
            val unlockButton = CommandButton.Builder(CommandButton.ICON_CLOSED_CAPTIONS_OFF)
                .setDisplayName("解锁歌词")
                .setSessionCommand(CMD_UNLOCK_DESKTOP_LYRICS)
                .setSlots(CommandButton.SLOT_BACK_SECONDARY)
                .build()
            val overflowModeButton = CommandButton.Builder(modeIcon)
                .setDisplayName(modeLabel)
                .setSessionCommand(CMD_CYCLE_PLAY_MODE)
                .setSlots(CommandButton.SLOT_OVERFLOW)
                .build()
            ImmutableList.of(unlockButton, favButton, overflowModeButton)
        } else {
            val modeButton = CommandButton.Builder(modeIcon)
                .setDisplayName(modeLabel)
                .setSessionCommand(CMD_CYCLE_PLAY_MODE)
                .setSlots(CommandButton.SLOT_BACK_SECONDARY)
                .build()
            ImmutableList.of(modeButton, favButton)
        }
        session.setMediaButtonPreferences(buttons)
        session.setCustomLayout(buttons)
        forceRefreshNotification()
    }

    private fun ensureMediaNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            for (legacyId in LEGACY_NOTIFICATION_CHANNELS) {
                try {
                    nm.deleteNotificationChannel(legacyId)
                } catch (_: Exception) {
                }
            }
            val channel = NotificationChannel(
                MEDIA_CHANNEL_ID,
                "弥音 · MELUNE 音乐播控",
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                description = "用于在锁屏界面与通知中心展示播放曲目与快捷播控"
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                setShowBadge(false)
                setSound(null, null)
                enableVibration(false)
            }
            nm.createNotificationChannel(channel)
        }
    }

    private fun cancelFade() {
        fadeRunnable?.let { mainHandler.removeCallbacks(it) }
        fadeRunnable = null
        // Always stop & silence any orphaned fading-out deck whenever a fade is interrupted
        // (eliminates dual-track overlap when pause/seek/track-switch preempts crossfade!).
        if (fadingOutDeckIndex >= 0) {
            cleanupFadingOutDeck()
        }
    }

    private fun cancelRetry() {
        retryRunnable?.let { mainHandler.removeCallbacks(it) }
        retryRunnable = null
    }

    private fun cancelRecoveryFallback() {
        recoveryFallbackRunnable?.let { mainHandler.removeCallbacks(it) }
        recoveryFallbackRunnable = null
    }

    private fun registerItemHeaders(entry: QueuedTrackEntry) {
        val snapshot = HashMap<String, String>(entry.headers)
        if (!entry.cacheKey.isNullOrBlank()) {
            itemHeadersByKey["ck:${entry.cacheKey}"] = snapshot
        }
        if (entry.url.isNotBlank()) {
            itemHeadersByKey["uri:${entry.url}"] = snapshot
        }
    }

    private fun rebuildItemHeaderRegistry() {
        itemHeadersByKey.clear()
        for (entry in queuedTracks) {
            registerItemHeaders(entry)
        }
    }

    private fun lookupItemHeaders(cacheKey: String?, uri: String?): Map<String, String> {
        if (!cacheKey.isNullOrBlank()) {
            itemHeadersByKey["ck:$cacheKey"]?.let { return it }
        }
        if (!uri.isNullOrBlank()) {
            itemHeadersByKey["uri:$uri"]?.let { return it }
        }
        return emptyMap()
    }

    private fun extractFailingDataSpec(error: PlaybackException): DataSpec? {
        var cur: Throwable? = error.cause
        var guard = 0
        while (cur != null && guard < 10) {
            if (cur is HttpDataSource.HttpDataSourceException) {
                return cur.dataSpec
            }
            cur = cur.cause
            guard += 1
        }
        return null
    }

    private fun isHttpAuthOrExpiredError(error: PlaybackException): Boolean {
        var cur: Throwable? = error.cause
        var guard = 0
        while (cur != null && guard < 10) {
            if (cur is HttpDataSource.InvalidResponseCodeException) {
                val code = cur.responseCode
                if (code == 401 || code == 403 || code == 404 || code == 410) return true
            }
            cur = cur.cause
            guard += 1
        }
        return false
    }

    private fun findCatalogTrackForEntry(entry: QueuedTrackEntry?): Pair<Int, NativeCatalogTrack>? {
        if (entry == null || nativeQueueCatalog.isEmpty()) return null
        if (entry.queueIndex in nativeQueueCatalog.indices) {
            val candidate = nativeQueueCatalog[entry.queueIndex]
            if (entry.songId.isBlank() || candidate.id == entry.songId || candidate.hash.equals(entry.hash, ignoreCase = true)) {
                return entry.queueIndex to candidate
            }
        }
        if (entry.songId.isNotBlank()) {
            val idx = nativeQueueCatalog.indexOfFirst { it.id == entry.songId }
            if (idx >= 0) return idx to nativeQueueCatalog[idx]
        }
        if (entry.hash.isNotBlank()) {
            val idx = nativeQueueCatalog.indexOfFirst { it.hash.equals(entry.hash, ignoreCase = true) }
            if (idx >= 0) return idx to nativeQueueCatalog[idx]
        }
        return null
    }

    private fun pickNextCatalogIndex(fromIndex: Int): Int {
        val total = nativeQueueCatalog.size
        if (total <= 0) return -1
        return when (currentPlayMode) {
            "repeat-one" -> fromIndex.coerceIn(0, total - 1)
            "shuffle" -> {
                if (total == 1) 0
                else {
                    val candidate = ((fromIndex + 1 + (System.nanoTime().toInt() and 0x7FFFFFFF) % (total - 1)) % total)
                    if (candidate == fromIndex) (fromIndex + 1) % total else candidate
                }
            }
            "fm" -> {
                val next = fromIndex + 1
                if (next < total) next else -1
            }
            else -> {
                if (fromIndex < 0) 0 else (fromIndex + 1) % total
            }
        }
    }

    private fun scheduleEofAutonomousFallback(expectedSeq: Int) {
        cancelEofAutonomousFallback()
        val r = Runnable {
            eofAutonomousRunnable = null
            if (expectedSeq != currentTrackSeq || !isPlayerReady()) return@Runnable
            // Fix RC-1: ExoPlayer keeps playWhenReady == true on STATE_ENDED!
            if (!shouldRunEofAutonomousFallback(
                    isPlaying = exoPlayer.isPlaying,
                    playWhenReady = exoPlayer.playWhenReady,
                    playbackState = exoPlayer.playbackState,
                )
            ) {
                return@Runnable
            }
            PlaybackFlightRecorder.record(
                applicationContext,
                "EOF_FALLBACK_RUN",
                "seq=$expectedSeq, state=${exoPlayer.playbackState}, catalog=${nativeQueueCatalog.size}",
            )
            launchNativeAutonomousNextFromCatalog(expectedSeq)
        }
        eofAutonomousRunnable = r
        mainHandler.postDelayed(r, 2_500L)
    }

    /**
     * Proactive 35s Native Lookahead: resolves the next catalog/FM track BEFORE Track N reaches
     * STATE_ENDED and appends it straight into `exoPlayer`, preventing Media3 from ever leaving
     * foreground or pausing between tracks during screen-off playback.
     */
    private fun launchProactiveNativeLookahead(expectedSeq: Int, replaceStaleSecond: Boolean) {
        if (proactiveLookaheadJob?.isActive == true) return
        val sessionSnap = nativeSession
        val playModeSnap = currentPlayMode
        val curEntry = queuedTracks.firstOrNull()
        val curIdx = curEntry?.queueIndex?.takeIf { it in nativeQueueCatalog.indices } ?: nativeQueueCursor
        val catalogSnapshot = nativeQueueCatalog.toList()

        acquireBriefTransitionWakeLock()
        acquireContinuousPlaybackLocks()

        proactiveLookaheadJob = serviceScope.launch {
            var workingCatalog = catalogSnapshot
            if (playModeSnap == "fm" &&
                (workingCatalog.isEmpty() || curIdx + 3 >= workingCatalog.size) &&
                sessionSnap.hasValidDeviceIdentity()
            ) {
                val lastTrack = workingCatalog.lastOrNull()
                val fetched = NativeTrackResolver.fetchNextFmBatch(okHttpClient, sessionSnap, lastTrack)
                if (fetched.isNotEmpty()) {
                    val existingIds = workingCatalog.map { it.id }.toHashSet()
                    val deduped = fetched.filter { it.id.isNotBlank() && existingIds.add(it.id) }
                    if (deduped.isNotEmpty()) {
                        workingCatalog = workingCatalog + deduped
                        mainHandler.post {
                            nativeQueueCatalog.addAll(deduped)
                            nativeAppendedFmTracks.addAll(deduped)
                        }
                    }
                }
            }
            if (workingCatalog.isEmpty()) return@launch

            var tries = 0
            var probeIdx = curIdx
            while (tries < MAX_CONSECUTIVE_NATIVE_SKIPS && tries < workingCatalog.size) {
                val nextIdx = when (playModeSnap) {
                    "shuffle" -> {
                        if (workingCatalog.size == 1) 0
                        else ((probeIdx + 1 + tries + (System.nanoTime().toInt() and 0x7FFFFFFF) % (workingCatalog.size - 1)) % workingCatalog.size)
                    }
                    "fm" -> {
                        val candidate = probeIdx + 1
                        if (candidate < workingCatalog.size) candidate else -1
                    }
                    else -> if (probeIdx < 0) 0 else (probeIdx + 1) % workingCatalog.size
                }
                if (nextIdx !in workingCatalog.indices) break
                probeIdx = nextIdx
                tries += 1

                val candidateTrack = workingCatalog[nextIdx]
                val resolved = NativeTrackResolver.resolveFreshTrackUrl(
                    client = okHttpClient,
                    track = candidateTrack,
                    session = sessionSnap,
                    appContext = applicationContext,
                    allowTrial = false,
                )
                if (resolved != null && resolved.url.isNotBlank()) {
                    val freshEntry = QueuedTrackEntry(
                        mediaId = makeUniqueMediaId(expectedSeq + 1, nextIdx, candidateTrack.toMetadataPayload()),
                        queueIndex = nextIdx,
                        url = resolved.url,
                        headers = emptyMap(),
                        metadata = candidateTrack.toMetadataPayload().copy(
                            durationMs = if (resolved.durationMs > 0L) resolved.durationMs else candidateTrack.durationMs,
                        ),
                        cacheKey = resolved.cacheKey,
                        resolvedAtMs = System.currentTimeMillis(),
                        songId = candidateTrack.id,
                        hash = candidateTrack.hash,
                        albumId = candidateTrack.albumId,
                        mixSongId = candidateTrack.mixSongId,
                    )
                    mainHandler.post {
                        if (expectedSeq != currentTrackSeq || !isPlayerReady()) return@post
                        if (replaceStaleSecond && queuedTracks.size >= 2) {
                            queuedTracks[1] = freshEntry
                        } else if (queuedTracks.size < 2) {
                            queuedTracks.add(freshEntry)
                        } else {
                            return@post
                        }
                        rebuildItemHeaderRegistry()
                        applyUpcomingQueuePlan()
                        PlaybackFlightRecorder.record(
                            applicationContext,
                            "LOOKAHEAD_OK",
                            "seq=$expectedSeq -> qIdx=$nextIdx (${candidateTrack.title}), q=${resolved.quality}",
                        )
                    }
                    return@launch
                }
            }
            PlaybackFlightRecorder.record(
                applicationContext,
                "LOOKAHEAD_MISS",
                "seq=$expectedSeq, tries=$tries, hasSession=${sessionSnap.hasValidDeviceIdentity()}",
            )
        }
    }

    private fun launchNativeAutonomousRecoveryOrAdvance(
        expectedSeq: Int,
        resumePosMs: Long,
        isStartOfTrack: Boolean,
        preferSkipOnFailure: Boolean,
        errorCode: String,
        errMsg: String,
    ) {
        nativeAutonomousJob?.cancel()
        val activeEntry = queuedTracks.firstOrNull()
        val catalogMatch = findCatalogTrackForEntry(activeEntry)
        val fallbackTrack = catalogMatch?.second ?: activeEntry?.takeIf { it.hash.isNotBlank() }?.let { e ->
            NativeCatalogTrack(
                id = e.songId.ifBlank { e.mediaId },
                hash = e.hash,
                title = e.metadata.title,
                artist = e.metadata.artist,
                album = e.metadata.album,
                coverUrl = e.metadata.coverUrl,
                durationMs = e.metadata.durationMs,
                albumId = e.albumId,
                mixSongId = e.mixSongId,
            )
        }
        val curCatalogIdx = catalogMatch?.first
            ?: activeEntry?.queueIndex?.takeIf { it in nativeQueueCatalog.indices }
            ?: nativeQueueCursor
        val sessionSnap = nativeSession

        nativeAutonomousJob = serviceScope.launch {
            // Step 1: Attempt pure-Kotlin in-place fresh URL resolution for current track (incl. SimpleCache!)
            if (fallbackTrack != null) {
                val fresh = NativeTrackResolver.resolveFreshTrackUrl(
                    client = okHttpClient,
                    track = fallbackTrack,
                    session = sessionSnap,
                    appContext = applicationContext,
                    allowTrial = false,
                )
                if (fresh != null && fresh.url.isNotBlank()) {
                    mainHandler.post {
                        if (expectedSeq != currentTrackSeq || !isPlayerReady()) return@post
                        val nextSeq = currentTrackSeq + 1
                        loadTrack(
                            url = fresh.url,
                            headers = emptyMap(),
                            metadata = fallbackTrack.toMetadataPayload().copy(
                                durationMs = if (fresh.durationMs > 0L) fresh.durationMs else fallbackTrack.durationMs,
                            ),
                            autoPlay = true,
                            trackSeq = nextSeq,
                            cacheKey = fresh.cacheKey,
                            queueIndex = curCatalogIdx,
                            startPositionMs = if (isStartOfTrack) 0L else resumePosMs,
                            isRecovery = true,
                            resolvedAtMs = System.currentTimeMillis(),
                            songId = fallbackTrack.id,
                            hash = fallbackTrack.hash,
                            albumId = fallbackTrack.albumId,
                            mixSongId = fallbackTrack.mixSongId,
                        )
                        bridgeListener?.onNativeTrackAdvanced(curCatalogIdx, nextSeq)
                    }
                    return@launch
                }
            }

            // Step 2: Mid-song (>= 5s) NEVER skips unexpectedly — pause in-place and preserve progress.
            if (!isStartOfTrack && !preferSkipOnFailure) {
                mainHandler.post {
                    if (expectedSeq != currentTrackSeq || !isPlayerReady()) return@post
                    scheduleDelayedLockRelease(BACKGROUND_LOCK_GRACE_MS)
                    bridgeListener?.onError(errorCode, errMsg, expectedSeq)
                    syncWidgetState()
                }
                return@launch
            }

            // Step 3: Start-of-track (< 5s) failure — try queued valid track first, then autonomous catalog/FM advance
            mainHandler.post {
                if (expectedSeq != currentTrackSeq || !isPlayerReady()) return@post
                if (consecutiveNativeSkips < MAX_CONSECUTIVE_NATIVE_SKIPS &&
                    exoPlayer.repeatMode != Player.REPEAT_MODE_ONE &&
                    advanceToQueuedNextNative(preferCrossfade = false)
                ) {
                    consecutiveNativeSkips += 1
                    return@post
                }
                launchNativeAutonomousNextFromCatalog(expectedSeq, errorCode, errMsg)
            }
        }
    }

    private fun launchNativeAutonomousNextFromCatalog(
        expectedSeq: Int,
        fallbackErrorCode: String = "NATIVE_QUEUE_EXHAUSTED",
        fallbackErrMsg: String = "后台自动切歌失败，请检查网络连接",
    ) {
        if (consecutiveNativeSkips >= MAX_CONSECUTIVE_NATIVE_SKIPS) {
            scheduleDelayedLockRelease(BACKGROUND_LOCK_GRACE_MS)
            bridgeListener?.onError(fallbackErrorCode, "连续多首曲目暂不可播，已自动暂停", expectedSeq)
            syncWidgetState()
            return
        }
        val sessionSnap = nativeSession
        val playModeSnap = currentPlayMode
        val curEntry = queuedTracks.firstOrNull()
        val curIdx = curEntry?.queueIndex?.takeIf { it in nativeQueueCatalog.indices } ?: nativeQueueCursor
        val catalogSnapshot = nativeQueueCatalog.toList()
        acquireBriefTransitionWakeLock()
        acquireContinuousPlaybackLocks()

        nativeAutonomousJob?.cancel()
        nativeAutonomousJob = serviceScope.launch {
            var workingCatalog = catalogSnapshot
            var baseIdx = curIdx

            // Autonomous Personal FM batch replenishment when WebView is frozen in background!
            if (playModeSnap == "fm" &&
                (workingCatalog.isEmpty() || baseIdx + 2 >= workingCatalog.size) &&
                sessionSnap.hasValidDeviceIdentity()
            ) {
                val lastTrack = workingCatalog.lastOrNull()
                var fetched = NativeTrackResolver.fetchNextFmBatch(okHttpClient, sessionSnap, lastTrack)
                if (fetched.isEmpty()) {
                    // Single transient Doze/network hiccup retry before giving up on continuous marathon playback
                    try {
                        kotlinx.coroutines.delay(900L)
                    } catch (_: Exception) {
                    }
                    fetched = NativeTrackResolver.fetchNextFmBatch(okHttpClient, sessionSnap, lastTrack)
                }
                if (fetched.isNotEmpty()) {
                    val existingIds = workingCatalog.map { it.id }.toHashSet()
                    val deduped = fetched.filter { it.id.isNotBlank() && existingIds.add(it.id) }
                    if (deduped.isNotEmpty()) {
                        val combined = workingCatalog + deduped
                        workingCatalog = combined
                        mainHandler.post {
                            nativeQueueCatalog.addAll(deduped)
                            nativeAppendedFmTracks.addAll(deduped)
                        }
                    }
                }
            }

            if (workingCatalog.isEmpty()) {
                mainHandler.post {
                    if (expectedSeq != currentTrackSeq) return@post
                    scheduleDelayedLockRelease(BACKGROUND_LOCK_GRACE_MS)
                    bridgeListener?.onError(fallbackErrorCode, fallbackErrMsg, expectedSeq)
                    syncWidgetState()
                }
                return@launch
            }

            var tries = 0
            var probeIdx = baseIdx
            while (tries < MAX_CONSECUTIVE_NATIVE_SKIPS && tries < workingCatalog.size) {
                val nextIdx = when (playModeSnap) {
                    "shuffle" -> {
                        if (workingCatalog.size == 1) 0
                        else ((probeIdx + 1 + tries + (System.nanoTime().toInt() and 0x7FFFFFFF) % (workingCatalog.size - 1)) % workingCatalog.size)
                    }
                    "fm" -> {
                        val candidate = probeIdx + 1
                        if (candidate < workingCatalog.size) candidate else -1
                    }
                    else -> if (probeIdx < 0) 0 else (probeIdx + 1) % workingCatalog.size
                }
                if (nextIdx !in workingCatalog.indices) break
                probeIdx = nextIdx
                tries += 1

                val candidateTrack = workingCatalog[nextIdx]
                val resolved = NativeTrackResolver.resolveFreshTrackUrl(
                    client = okHttpClient,
                    track = candidateTrack,
                    session = sessionSnap,
                    appContext = applicationContext,
                    allowTrial = false,
                )
                if (resolved != null && resolved.url.isNotBlank()) {
                    val entry = QueuedTrackEntry(
                        mediaId = makeUniqueMediaId(expectedSeq + 1, nextIdx, candidateTrack.toMetadataPayload()),
                        queueIndex = nextIdx,
                        url = resolved.url,
                        headers = emptyMap(),
                        metadata = candidateTrack.toMetadataPayload().copy(
                            durationMs = if (resolved.durationMs > 0L) resolved.durationMs else candidateTrack.durationMs,
                        ),
                        cacheKey = resolved.cacheKey,
                        resolvedAtMs = System.currentTimeMillis(),
                        songId = candidateTrack.id,
                        hash = candidateTrack.hash,
                        albumId = candidateTrack.albumId,
                        mixSongId = candidateTrack.mixSongId,
                    )
                    mainHandler.post {
                        if (expectedSeq != currentTrackSeq || !isPlayerReady()) return@post
                        nativeQueueCursor = nextIdx
                        consecutiveNativeSkips = (tries - 1).coerceAtLeast(0)
                        PlaybackFlightRecorder.record(
                            applicationContext,
                            "AUTO_NEXT_OK",
                            "seq=$expectedSeq -> qIdx=$nextIdx (${candidateTrack.title}), skips=$consecutiveNativeSkips",
                        )
                        commitNativeDirectEntry(entry, emptyList())
                    }
                    return@launch
                }
            }

            mainHandler.post {
                if (expectedSeq != currentTrackSeq) return@post
                PlaybackFlightRecorder.record(
                    applicationContext,
                    "AUTO_NEXT_FAIL",
                    "seq=$expectedSeq, tries=$tries, code=$fallbackErrorCode",
                )
                scheduleDelayedLockRelease(BACKGROUND_LOCK_GRACE_MS)
                bridgeListener?.onError(fallbackErrorCode, fallbackErrMsg, expectedSeq)
                syncWidgetState()
            }
        }
    }

    private fun launchNativePlayCatalogTrack(
        track: NativeCatalogTrack,
        queueIndex: Int,
        resumePosMs: Long,
        isRecovery: Boolean,
    ) {
        val expectedSeq = currentTrackSeq
        val sessionSnap = nativeSession
        nativeAutonomousJob?.cancel()
        nativeAutonomousJob = serviceScope.launch {
            val resolved = NativeTrackResolver.resolveFreshTrackUrl(
                client = okHttpClient,
                track = track,
                session = sessionSnap,
                appContext = applicationContext,
                allowTrial = true,
            )
            if (resolved == null || resolved.url.isBlank()) {
                mainHandler.post {
                    bridgeListener?.onMediaCommand("playIndex:$queueIndex", null)
                }
                return@launch
            }
            mainHandler.post {
                if (expectedSeq != currentTrackSeq || !isPlayerReady()) return@post
                val nextSeq = currentTrackSeq + 1
                nativeQueueCursor = queueIndex
                loadTrack(
                    url = resolved.url,
                    headers = emptyMap(),
                    metadata = track.toMetadataPayload().copy(
                        durationMs = if (resolved.durationMs > 0L) resolved.durationMs else track.durationMs,
                    ),
                    autoPlay = true,
                    trackSeq = nextSeq,
                    cacheKey = resolved.cacheKey,
                    queueIndex = queueIndex,
                    startPositionMs = resumePosMs,
                    isRecovery = isRecovery,
                    resolvedAtMs = System.currentTimeMillis(),
                    songId = track.id,
                    hash = track.hash,
                    albumId = track.albumId,
                    mixSongId = track.mixSongId,
                )
                bridgeListener?.onNativeTrackAdvanced(queueIndex, nextSeq)
            }
        }
    }

    private fun refreshStaleStandbyEntryNatively(staleEntry: QueuedTrackEntry, expectedSeq: Int) {
        val catalogMatch = findCatalogTrackForEntry(staleEntry)?.second
        val sessionSnap = nativeSession
        if (catalogMatch == null || !sessionSnap.hasValidDeviceIdentity()) {
            // Never silently abort leaving standbyDeck unprepared! Fall back to existing entry cleanly.
            prepareStandbyDeckNow(staleEntry)
            return
        }
        serviceScope.launch {
            val resolved = NativeTrackResolver.resolveFreshTrackUrl(
                client = okHttpClient,
                track = catalogMatch,
                session = sessionSnap,
                appContext = applicationContext,
                allowTrial = false,
            )
            mainHandler.post {
                if (expectedSeq != currentTrackSeq || !isPlayerReady()) return@post
                val refreshed = if (resolved != null && resolved.url.isNotBlank()) {
                    staleEntry.copy(
                        url = resolved.url,
                        cacheKey = resolved.cacheKey ?: staleEntry.cacheKey,
                        resolvedAtMs = System.currentTimeMillis(),
                    )
                } else {
                    staleEntry
                }
                val idx = queuedTracks.indexOfFirst { it.mediaId == staleEntry.mediaId }
                if (idx > 0) {
                    queuedTracks[idx] = refreshed
                    rebuildItemHeaderRegistry()
                }
                pendingStandbyEntry = refreshed
                prepareStandbyDeckNow(refreshed)
            }
        }
    }

    private fun prepareStandbyDeckNow(nextEntry: QueuedTrackEntry) {
        if (!isPlayerReady() || fadingOutDeckIndex == standbyDeck.deckIndex) return
        val sameUrlAndIndex = standbyDeck.currentEntry?.url == nextEntry.url &&
            standbyDeck.currentEntry?.queueIndex == nextEntry.queueIndex
        val alreadyLoaded = sameUrlAndIndex &&
            standbyDeck.currentEntry?.variantId == nextEntry.variantId &&
            standbyDeck.currentEntry?.audioTrackIndex == nextEntry.audioTrackIndex &&
            standbyPreparedMediaId == nextEntry.mediaId
        if (sameUrlAndIndex && !alreadyLoaded) {
            standbyDeck.currentEntry = nextEntry
            standbyPreparedMediaId = nextEntry.mediaId
            if (nextEntry.variantId.isNotBlank()) {
                applyDesiredAudioTrackSelection(standbyDeck.player, nextEntry.audioTrackIndex, nextEntry.variantId)
            } else {
                clearAudioTrackOverrides(standbyDeck.player)
            }
            return
        }
        if (alreadyLoaded) return

        standbyDeck.currentEntry = nextEntry
        standbyDeck.profile = null
        standbyPreparedMediaId = nextEntry.mediaId
        val nextKey = TrackLoudnessStore.buildTrackKey(
            nextEntry.cacheKey, nextEntry.mediaId, nextEntry.url,
            nextEntry.metadata.title, nextEntry.metadata.artist,
        )
        standbyDeck.trackKey = nextKey
        val cachedNext = loudnessStore.get(nextKey)
        standbyDeck.profile = cachedNext
        applyDspSettingsToDeck(standbyDeck)
        standbyDeck.dsp.seedKnownTrackLoudness(cachedNext?.measuredLufs)
        val nextItem = buildMediaItem(nextEntry.mediaId, nextEntry.url, nextEntry.metadata, null, nextEntry.cacheKey)
        standbyDeck.player.playWhenReady = false
        standbyDeck.player.repeatMode = Player.REPEAT_MODE_OFF
        standbyDeck.player.playbackParameters = PlaybackParameters(currentBaseSpeed)
        standbyDeck.player.volume = 0f
        if (nextEntry.variantId.isNotBlank()) {
            applyDesiredAudioTrackSelection(standbyDeck.player, nextEntry.audioTrackIndex, nextEntry.variantId)
        } else {
            clearAudioTrackOverrides(standbyDeck.player)
        }
        standbyDeck.player.setMediaItem(nextItem)
        standbyDeck.player.prepare()
    }

    private fun launchUpcomingSimpleCachePrecache(entries: List<QueuedTrackEntry>) {
        upcomingPrecacheJob?.cancel()
        val factory = audioCacheDataSourceFactory ?: return
        val targets = entries
            .filter { e ->
                e.url.startsWith("http", ignoreCase = true) &&
                    !e.cacheKey.isNullOrBlank() &&
                    !isTrackCached(applicationContext, e.cacheKey)
            }
            .take(3)
        if (targets.isEmpty()) return

        upcomingPrecacheJob = serviceScope.launch {
            val buffer = ByteArray(16 * 1024)
            for (entry in targets) {
                val cKey = entry.cacheKey ?: continue
                if (isTrackCached(applicationContext, cKey)) continue
                try {
                    val dataSpec = DataSpec.Builder()
                        .setUri(Uri.parse(entry.url))
                        .setKey(cKey)
                        .setPosition(0L)
                        .setLength(MAX_PRECACHE_TRACK_BYTES)
                        .build()
                    val ds = factory.createDataSource()
                    val writer = CacheWriter(ds, dataSpec, buffer, null)
                    writer.cache()
                } catch (_: Exception) {
                    // Best-effort precache; never disrupts active playback
                }
            }
        }
    }

    fun syncNativePlaybackContext(session: NativeKugouSession) {
        nativeSession = session
    }

    fun syncFullQueueCatalog(tracks: List<NativeCatalogTrack>, currentIndex: Int) {
        mainHandler.post {
            nativeQueueCatalog.clear()
            nativeQueueCatalog.addAll(tracks)
            nativeQueueCursor = currentIndex.coerceIn(-1, tracks.lastIndex)
            mediaSession?.notifyChildrenChanged(LIBRARY_QUEUE_ID, tracks.size, null)
            mediaSession?.notifyChildrenChanged(VIVO_CURRENT_LIST_ID, tracks.size, null)
        }
    }

    fun syncCarBrowseCollections(
        favorites: List<NativeCatalogTrack>,
        localTracks: List<NativeCatalogTrack>,
    ) {
        mainHandler.post {
            nativeFavoritesCatalog.clear()
            nativeFavoritesCatalog.addAll(favorites.take(300))
            nativeLocalCatalog.clear()
            nativeLocalCatalog.addAll(localTracks.take(300))
            mediaSession?.notifyChildrenChanged(LIBRARY_FAVORITES_ID, nativeFavoritesCatalog.size, null)
            mediaSession?.notifyChildrenChanged(VIVO_FAVORITE_LIST_ID, nativeFavoritesCatalog.size, null)
            mediaSession?.notifyChildrenChanged(LIBRARY_LOCAL_ID, nativeLocalCatalog.size, null)
            mediaSession?.notifyChildrenChanged(VIVO_LOCAL_LIST_ID, nativeLocalCatalog.size, null)
        }
    }

    fun syncBrowseCatalogs(
        queue: List<NativeCatalogTrack>? = null,
        currentIndex: Int? = null,
        favorites: List<NativeCatalogTrack>? = null,
        localTracks: List<NativeCatalogTrack>? = null,
    ) {
        mainHandler.post {
            if (queue != null) {
                nativeQueueCatalog.clear()
                nativeQueueCatalog.addAll(queue)
                if (currentIndex != null) {
                    nativeQueueCursor = currentIndex.coerceIn(-1, queue.lastIndex)
                } else if (nativeQueueCursor !in queue.indices) {
                    nativeQueueCursor = queue.indices.firstOrNull() ?: -1
                }
                mediaSession?.notifyChildrenChanged(LIBRARY_QUEUE_ID, queue.size, null)
                mediaSession?.notifyChildrenChanged(VIVO_CURRENT_LIST_ID, queue.size, null)
            }
            if (favorites != null) {
                nativeFavoritesCatalog.clear()
                nativeFavoritesCatalog.addAll(favorites.take(300))
                mediaSession?.notifyChildrenChanged(LIBRARY_FAVORITES_ID, nativeFavoritesCatalog.size, null)
                mediaSession?.notifyChildrenChanged(VIVO_FAVORITE_LIST_ID, nativeFavoritesCatalog.size, null)
            }
            if (localTracks != null) {
                nativeLocalCatalog.clear()
                nativeLocalCatalog.addAll(localTracks.take(300))
                mediaSession?.notifyChildrenChanged(LIBRARY_LOCAL_ID, nativeLocalCatalog.size, null)
                mediaSession?.notifyChildrenChanged(VIVO_LOCAL_LIST_ID, nativeLocalCatalog.size, null)
            }
        }
    }

    fun drainNativeAppendedFmTracks(): List<NativeCatalogTrack> {
        val out = ArrayList<NativeCatalogTrack>(nativeAppendedFmTracks.size)
        out.addAll(nativeAppendedFmTracks)
        nativeAppendedFmTracks.clear()
        return out
    }

    private fun isDualDeckOverlapMode(): Boolean {
        return shouldUseDualDeckOverlap(transitionMode, isAppInForeground, isScreenOn)
    }

    private fun emitLoudnessTelemetry(dsp: PureToneDspAudioProcessor = activeDeck.dsp) {
        val snap = dsp.getLoudnessSnapshot()
        bridgeListener?.onLoudnessStats(
            measuredLufs = snap.measuredLufs,
            targetLufs = snap.targetLufs,
            appliedGainDb = snap.appliedGainDb,
            integratedLufs = snap.integratedLufs,
            levelingEnabled = snap.levelingEnabled,
        )
    }

    private fun cleanupFadingOutDeck() {
        val fIdx = fadingOutDeckIndex
        fadingOutDeckIndex = -1
        fadingDeckRawVol = 0f
        if (!isPlayerReady() || fIdx !in decks.indices || fIdx == activeDeckIndex) return
        val fDeck = decks[fIdx]
        try {
            fDeck.player.playbackParameters = PlaybackParameters(currentBaseSpeed)
            fDeck.player.pause()
            fDeck.player.stop()
            fDeck.player.clearMediaItems()
            fDeck.player.volume = 0f
        } catch (_: Exception) {
        }
        fDeck.currentEntry = null
        fDeck.trackKey = ""
        fDeck.profile = null
    }

    private fun scheduleAcousticProbe(entry: QueuedTrackEntry, targetDeck: PlaybackDeck) {
        val key = TrackLoudnessStore.buildTrackKey(
            cacheKey = entry.cacheKey,
            mediaId = entry.mediaId,
            uri = entry.url,
            title = entry.metadata.title,
            artist = entry.metadata.artist,
        )
        targetDeck.trackKey = key
        if (key.isEmpty()) return

        val stored = loudnessStore.get(key)
        if (stored != null) {
            targetDeck.profile = stored
            if (targetDeck !== activeDeck || !targetDeck.player.isPlaying) {
                targetDeck.dsp.seedKnownTrackLoudness(stored.measuredLufs)
            }
            if (stored.climaxEndMs > stored.climaxStartMs || !climaxBackfillAttemptedKeys.add(key)) {
                return
            }
        } else {
            climaxBackfillAttemptedKeys.add(key)
        }

        val cache = if (!isLocalAudioUri(entry.url) && !entry.cacheKey.isNullOrBlank()) {
            try {
                getOrCreateAudioCache(applicationContext)
            } catch (_: Exception) {
                null
            }
        } else {
            null
        }
        if (!isLocalAudioUri(entry.url) && cache == null) return

        serviceScope.launch {
            val probed = TrackAcousticProbe.probeTrack(
                context = applicationContext,
                trackKey = key,
                url = entry.url,
                cacheKey = entry.cacheKey,
                cache = cache,
            ) ?: return@launch
            loudnessStore.put(probed)
            mainHandler.post {
                if (!isPlayerReady()) return@post
                if (targetDeck.trackKey == key) {
                    targetDeck.profile = probed
                    if (targetDeck !== activeDeck) {
                        targetDeck.dsp.seedKnownTrackLoudness(probed.measuredLufs)
                    }
                }
            }
        }
    }

    private fun persistActiveIntegratedLoudnessIfReady() {
        if (!isPlayerReady()) return
        val deck = activeDeck
        if (deck.trackKey.isEmpty()) return
        val snap = deck.dsp.getLoudnessSnapshot()
        if (lastPlayingPositionMs >= 5_000L && snap.integratedLufs > -60.0) {
            loudnessStore.updateMeasuredLufs(deck.trackKey, snap.integratedLufs)
        }
    }

    private fun runDualDeckCrossfade(
        outgoingDeckIdx: Int,
        outgoingStartVol: Float,
        durationMs: Long,
        outgoingTargetSpeed: Float,
        onDone: (() -> Unit)? = null,
    ) {
        cancelFade()
        if (!isPlayerReady()) {
            fadingOutDeckIndex = -1
            onDone?.invoke()
            return
        }
        fadingOutDeckIndex = outgoingDeckIdx
        val safeDur = durationMs.coerceIn(120L, 12_000L)
        val startAt = System.currentTimeMillis()
        val outgoingDeck = decks[outgoingDeckIdx]
        val incomingTargetVol = targetVolume.coerceIn(0f, 1f)
        setFadingDeckRawVolume(outgoingDeckIdx, outgoingStartVol)
        setActiveDeckRawVolume(0f)

        val step = object : Runnable {
            override fun run() {
                if (!isPlayerReady()) {
                    fadeRunnable = null
                    return
                }
                val elapsed = (System.currentTimeMillis() - startAt).toFloat()
                val progress = (elapsed / safeDur).coerceIn(0f, 1f)
                val (outCurve, inCurve) = computeEqualPowerGains(progress)
                setFadingDeckRawVolume(outgoingDeckIdx, outgoingStartVol * outCurve)
                setActiveDeckRawVolume(incomingTargetVol * inCurve)

                if (abs(outgoingTargetSpeed - currentBaseSpeed) > 0.005f) {
                    val blendedSpeed = currentBaseSpeed + (outgoingTargetSpeed - currentBaseSpeed) * progress
                    try {
                        outgoingDeck.player.playbackParameters = PlaybackParameters(blendedSpeed.coerceIn(0.5f, 2.0f))
                    } catch (_: Exception) {
                    }
                }

                if (progress < 1f) {
                    mainHandler.postDelayed(this, 16L)
                } else {
                    fadeRunnable = null
                    cleanupFadingOutDeck()
                    setActiveDeckRawVolume(incomingTargetVol)
                    onDone?.invoke()
                }
            }
        }
        fadeRunnable = step
        mainHandler.post(step)
    }

    private fun triggerAutoDualDeckCrossfade(
        incomingEntry: QueuedTrackEntry,
        plan: AutoTransitionPlan,
    ) {
        if (!isPlayerReady() || queuedTracks.size < 2) return
        val outgoingIdx = activeDeckIndex
        val incomingIdx = 1 - outgoingIdx
        val outgoingDeck = decks[outgoingIdx]
        val incomingDeck = decks[incomingIdx]

        cancelRetry()
        cancelRecoveryFallback()
        cleanupFadingOutDeck()
        resetTrackVariantStateForNewTrack(clearDeckOverrides = false)
        persistActiveIntegratedLoudnessIfReady()

        queuedTracks.firstOrNull()?.let { prevEntry ->
            pushPreviousTrackHistory(previousTracksHistory, prevEntry)
        }
        if (queuedTracks.isNotEmpty()) {
            queuedTracks.removeAt(0)
        }
        rebuildItemHeaderRegistry()

        retriedCurrentError = false
        isolatedUpcomingForSeq = -1
        recoveredPrematureEofForSeq = -1
        checkedShortTrialForSeq = -1
        proactiveLookaheadForSeq = -1
        proactiveLookaheadJob?.cancel()
        clearSeekFallbackState(deleteFile = true)
        isCurrentLoadRecovery = false
        lastPlayingPositionMs = plan.incomingStartPosMs
        lastKnownStreamDurationMs = 0L
        originalCatalogDurationMs = incomingEntry.metadata.durationMs.coerceAtLeast(0L)
        currentTrackSeq += 1
        val newSeq = currentTrackSeq
        lastTrackChangedAt = System.currentTimeMillis()
        currentMetadata = incomingEntry.metadata
        currentLiveLyric = ""
        desktopLyricCurrent = ""
        desktopLyricNext = ""
        desktopLyricTranslation = ""
        desktopLyricTimeline = emptyList()
        lastLiveLyricUpdatedAt = 0L
        colorOsLyricsPublisher?.onTrackChanged(
            title = incomingEntry.metadata.title,
            artist = incomingEntry.metadata.artist,
            album = incomingEntry.metadata.album,
            songId = newSeq.toString(),
            durationMs = incomingEntry.metadata.durationMs,
            coverUrl = incomingEntry.metadata.coverUrl,
            isFavorite = isCurrentFavorite,
        )
        externalLyricsBridge?.onTrackChanged()
        val cachedBytes = seedArtworkFromMemoryCache(incomingEntry.metadata.coverUrl)

        val outVol = activeDeckRawVol.coerceIn(0f, 1f)
        activeDeckIndex = incomingIdx
        applyTrackVariantStateFromEntry(incomingEntry, newSeq, incomingDeck.player)
        applyDspSettingsToDeck(incomingDeck)
        incomingDeck.profile?.measuredLufs?.let { lufs ->
            incomingDeck.dsp.seedKnownTrackLoudness(lufs)
        }

        incomingDeck.player.repeatMode = if (currentPlayMode == "repeat-one") Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
        incomingDeck.player.playbackParameters = PlaybackParameters(currentBaseSpeed)
        if (plan.incomingStartPosMs > 0L) {
            incomingDeck.player.seekTo(plan.incomingStartPosMs)
        }
        if (cachedBytes != null) {
            val activeItem = incomingDeck.player.currentMediaItem
            if (activeItem != null) {
                isExplicitLoading = true
                try {
                    incomingDeck.player.replaceMediaItem(
                        incomingDeck.player.currentMediaItemIndex.coerceAtLeast(0),
                        activeItem.buildUpon().setMediaMetadata(buildMediaMetadata(incomingEntry.metadata, cachedBytes)).build(),
                    )
                } finally {
                    isExplicitLoading = false
                }
            }
        }
        incomingDeck.player.volume = 0f
        requestServiceAudioFocus()
        acquireContinuousPlaybackLocks()
        incomingDeck.player.play()
        ensureTimeTickerRunning()
        mediaSession?.setPlayer(incomingDeck.sessionForwardingPlayer)

        runDualDeckCrossfade(
            outgoingDeckIdx = outgoingIdx,
            outgoingStartVol = outVol,
            durationMs = plan.fadeDurationMs,
            outgoingTargetSpeed = plan.outgoingTargetSpeed,
        ) {
            if (isPlayerReady()) {
                applyUpcomingQueuePlan()
            }
        }

        acquireBriefTransitionWakeLock()
        forceRefreshNotification()
        syncWidgetState()
        emitLoudnessTelemetry(incomingDeck.dsp)
        if (cachedBytes == null && !incomingEntry.metadata.coverUrl.isNullOrBlank()) {
            fetchAndApplyArtwork(incomingEntry.metadata.coverUrl, newSeq, incomingEntry.metadata)
        }
        bridgeListener?.onNativeTrackAdvanced(incomingEntry.queueIndex, newSeq)
    }

    private fun commitNativeTransition(matched: QueuedTrackEntry, idx: Int) {
        resetTrackVariantStateForNewTrack(clearDeckOverrides = false)
        persistActiveIntegratedLoudnessIfReady()
        if (idx > 0 && queuedTracks.isNotEmpty()) {
            pushPreviousTrackHistory(previousTracksHistory, queuedTracks[0])
        }
        retriedCurrentError = false
        cancelRetry()
        cancelRecoveryFallback()
        isolatedUpcomingForSeq = -1
        recoveredPrematureEofForSeq = -1
        checkedShortTrialForSeq = -1
        proactiveLookaheadForSeq = -1
        proactiveLookaheadJob?.cancel()
        clearSeekFallbackState(deleteFile = true)
        isCurrentLoadRecovery = false
        lastPlayingPositionMs = 0L
        lastKnownStreamDurationMs = 0L
        originalCatalogDurationMs = matched.metadata.durationMs.coerceAtLeast(0L)
        currentTrackSeq += 1
        val newSeq = currentTrackSeq
        lastTrackChangedAt = System.currentTimeMillis()
        currentMetadata = matched.metadata
        currentLiveLyric = ""
        desktopLyricCurrent = ""
        desktopLyricNext = ""
        desktopLyricTranslation = ""
        desktopLyricTimeline = emptyList()
        lastLiveLyricUpdatedAt = 0L
        colorOsLyricsPublisher?.onTrackChanged(
            title = matched.metadata.title,
            artist = matched.metadata.artist,
            album = matched.metadata.album,
            songId = newSeq.toString(),
            durationMs = matched.metadata.durationMs,
            coverUrl = matched.metadata.coverUrl,
            isFavorite = isCurrentFavorite,
        )
        externalLyricsBridge?.onTrackChanged()
        val cachedBytes = seedArtworkFromMemoryCache(matched.metadata.coverUrl)

        if (idx > 0 && idx < queuedTracks.size) {
            val trimmed = queuedTracks.subList(idx, queuedTracks.size).toList()
            queuedTracks.clear()
            queuedTracks.addAll(trimmed)
            if (exoPlayer.currentMediaItemIndex > 0) {
                try {
                    exoPlayer.removeMediaItems(0, exoPlayer.currentMediaItemIndex)
                } catch (_: Exception) {
                }
            }
        }
        activeDeck.currentEntry = matched
        activeDeck.profile = null
        applyTrackVariantStateFromEntry(matched, newSeq, exoPlayer)
        scheduleAcousticProbe(matched, activeDeck)
        rebuildItemHeaderRegistry()
        if (cachedBytes != null) {
            val curItem = exoPlayer.currentMediaItem
            if (curItem != null) {
                isExplicitLoading = true
                try {
                    exoPlayer.replaceMediaItem(
                        exoPlayer.currentMediaItemIndex.coerceAtLeast(0),
                        curItem.buildUpon().setMediaMetadata(buildMediaMetadata(matched.metadata, cachedBytes)).build(),
                    )
                } finally {
                    isExplicitLoading = false
                }
            }
        }

        cancelFade()
        setActiveDeckRawVolume(targetVolume)

        acquireBriefTransitionWakeLock()
        acquireContinuousPlaybackLocks()
        ensureTimeTickerRunning()
        forceRefreshNotification()
        syncWidgetState()
        PlaybackFlightRecorder.record(
            applicationContext,
            "GAPLESS_TRANSITION",
            "seq=$newSeq, qIdx=${matched.queueIndex} (${matched.metadata.title}), remQueued=${queuedTracks.size}",
        )
        emitLoudnessTelemetry(activeDeck.dsp)
        if (cachedBytes == null && !matched.metadata.coverUrl.isNullOrBlank()) {
            fetchAndApplyArtwork(matched.metadata.coverUrl, newSeq, matched.metadata)
        }
        bridgeListener?.onNativeTrackAdvanced(matched.queueIndex, newSeq)
    }

    private fun animateVolume(from: Float, to: Float, durationMs: Long, onDone: (() -> Unit)? = null) {
        cancelFade()
        if (!isPlayerReady()) {
            onDone?.invoke()
            return
        }
        val safeDur = durationMs.coerceAtLeast(16L)
        val startAt = System.currentTimeMillis()
        setActiveDeckRawVolume(from)

        val step = object : Runnable {
            override fun run() {
                if (!isPlayerReady()) return
                val elapsed = (System.currentTimeMillis() - startAt).toFloat()
                val progress = (elapsed / safeDur).coerceIn(0f, 1f)
                // Quadratic ease-in matches human logarithmic dB hearing during fade-in (-12 dB midpoint),
                // while ease-out gives a snappy zero-hang tail on pause fade-out.
                val eased = if (to > from) {
                    progress * progress
                } else {
                    progress * (2f - progress)
                }
                setActiveDeckRawVolume(from + (to - from) * eased)
                if (progress < 1f) {
                    mainHandler.postDelayed(this, 16L)
                } else {
                    fadeRunnable = null
                    onDone?.invoke()
                }
            }
        }
        fadeRunnable = step
        mainHandler.post(step)
    }

    private data class PreservedLyricsSnapshot(
        val timeline: List<NativeLyricLine>,
        val offsetMs: Long,
        val showTranslation: Boolean,
    )

    private fun resolvePreservedLyricsForTrack(
        targetTrackSeq: Int,
        isRecovery: Boolean,
    ): PreservedLyricsSnapshot? {
        if (isRecovery && desktopLyricTimeline.isNotEmpty()) {
            return PreservedLyricsSnapshot(
                timeline = desktopLyricTimeline,
                offsetMs = desktopLyricOffsetMs,
                showTranslation = desktopLyricShowTranslation,
            )
        }
        val cached = lastSyncedLyricsTimeline
        if (cached.isEmpty()) return null
        if (targetTrackSeq > 0 && lastSyncedLyricsTrackSeq == targetTrackSeq) {
            return PreservedLyricsSnapshot(
                timeline = cached,
                offsetMs = lastSyncedLyricsOffsetMs,
                showTranslation = lastSyncedLyricsShowTranslation,
            )
        }
        // Handle unstamped (trackSeq == -1) lyrics that arrived immediately before loadTrack executed
        // on mainHandler (e.g. concurrent lyrics fetch finishing right before stream load).
        val ageMs = SystemClock.elapsedRealtime() - lastSyncedLyricsAtElapsedMs
        if (lastSyncedLyricsTrackSeq <= 0 && ageMs in 0L..1200L) {
            return PreservedLyricsSnapshot(
                timeline = cached,
                offsetMs = lastSyncedLyricsOffsetMs,
                showTranslation = lastSyncedLyricsShowTranslation,
            )
        }
        return null
    }

    private fun publishActiveLyricsTimelineToConsumers(
        meta: TrackMetadataPayload,
        posMs: Long,
        forceNotify: Boolean = true,
    ) {
        val timeline = desktopLyricTimeline
        if (timeline.isEmpty()) return
        syncDesktopLyricFromTimeline(posMs, forceNotify = forceNotify)
        if (isCurrentlyActive()) {
            ensureTimeTickerRunning(immediate = true)
        }
        val effectiveDur = if (isPlayerReady() && exoPlayer.duration > 0L) exoPlayer.duration else meta.durationMs
        val activeSongId = queuedTracks.firstOrNull()?.songId?.takeIf { it.isNotBlank() } ?: currentTrackSeq.toString()
        applyMetadataToActiveItem(meta, currentArtworkBytes)
        colorOsLyricsPublisher?.updateLyrics(
            title = meta.title,
            artist = meta.artist,
            album = meta.album,
            lines = timeline,
            durationMs = effectiveDur,
            songId = currentTrackSeq.toString(),
        )
        // Guard against Media3 async replaceMediaItem -> platform MediaSession metadata overwrite race
        // on ColorOS 17 / OriginOS / HyperOS lockscreen expanded cards (Issue #45 / #139).
        mainHandler.postDelayed({ colorOsLyricsPublisher?.republishIfNeeded() }, 120L)
        externalLyricsBridge?.onLyricsTimelineUpdated(
            songId = activeSongId,
            title = meta.title,
            artist = meta.artist,
            album = meta.album,
            durationMs = effectiveDur,
            lines = timeline,
            offsetMs = desktopLyricOffsetMs,
        )
    }

    fun loadTrack(
        url: String,
        headers: Map<String, String>,
        metadata: TrackMetadataPayload,
        autoPlay: Boolean,
        trackSeq: Int,
        cacheKey: String? = null,
        queueIndex: Int = -1,
        startPositionMs: Long = 0L,
        isRecovery: Boolean = false,
        variantId: String = "",
        audioTrackIndex: Int = -1,
        resolvedAtMs: Long = System.currentTimeMillis(),
        songId: String = "",
        hash: String = "",
        albumId: String = "",
        mixSongId: Long = 0L,
    ) {
        if (trackSeq > 0) pendingLoadTrackSeq = trackSeq
        mainHandler.post {
            loadTrackOnMainThread(
                url = url,
                headers = headers,
                metadata = metadata,
                autoPlay = autoPlay,
                trackSeq = trackSeq,
                cacheKey = cacheKey,
                queueIndex = queueIndex,
                startPositionMs = startPositionMs,
                isRecovery = isRecovery,
                variantId = variantId,
                audioTrackIndex = audioTrackIndex,
                resolvedAtMs = resolvedAtMs,
                songId = songId,
                hash = hash,
                albumId = albumId,
                mixSongId = mixSongId,
            )
        }
    }

    private fun loadTrackOnMainThread(
        url: String,
        headers: Map<String, String>,
        metadata: TrackMetadataPayload,
        autoPlay: Boolean,
        trackSeq: Int,
        cacheKey: String? = null,
        queueIndex: Int = -1,
        startPositionMs: Long = 0L,
        isRecovery: Boolean = false,
        variantId: String = "",
        audioTrackIndex: Int = -1,
        resolvedAtMs: Long = System.currentTimeMillis(),
        songId: String = "",
        hash: String = "",
        albumId: String = "",
        mixSongId: Long = 0L,
    ) {
        if (pendingLoadTrackSeq == trackSeq) pendingLoadTrackSeq = -1
        if (castModeActive) return
        if (!isPlayerReady()) return
        val cleanVariantId = variantId.trim()
        val preservedLyrics = resolvePreservedLyricsForTrack(trackSeq, isRecovery)
        resetTrackVariantStateForNewTrack(clearDeckOverrides = false)
        cancelFade()
        cancelRetry()
        cancelRecoveryFallback()
        cancelEofAutonomousFallback()
        cleanupFadingOutDeck()
        persistActiveIntegratedLoudnessIfReady()

        retriedCurrentError = false
        isolatedUpcomingForSeq = -1
        recoveredPrematureEofForSeq = -1
        checkedShortTrialForSeq = -1
        upcomingRefreshRequestedForSeq = -1
        proactiveLookaheadForSeq = -1
        proactiveLookaheadJob?.cancel()
        clearSeekFallbackState(deleteFile = true)
        pendingStandbyEntry = null
        standbyPreparedMediaId = ""
        isCurrentLoadRecovery = isRecovery
        val safeStartMs = startPositionMs.coerceAtLeast(0L)
        lastPlayingPositionMs = safeStartMs
        lastKnownStreamDurationMs = 0L
        originalCatalogDurationMs = metadata.durationMs.coerceAtLeast(0L)
        if (queueIndex >= 0) nativeQueueCursor = queueIndex
        isExplicitLoading = true
        try {
            if (!isRecovery) {
                val prevActive = queuedTracks.firstOrNull()
                if (prevActive != null && (prevActive.queueIndex != queueIndex || prevActive.url != url)) {
                    pushPreviousTrackHistory(previousTracksHistory, prevActive)
                }
            }
            currentTrackSeq = trackSeq
            lastTrackChangedAt = System.currentTimeMillis()
            currentMetadata = metadata
            currentLiveLyric = ""
            desktopLyricCurrent = ""
            desktopLyricNext = ""
            desktopLyricTranslation = ""
            desktopLyricTimeline = emptyList()
            lastLiveLyricUpdatedAt = 0L
            colorOsLyricsPublisher?.onTrackChanged(
                title = metadata.title,
                artist = metadata.artist,
                album = metadata.album,
                songId = trackSeq.toString(),
                durationMs = metadata.durationMs,
                coverUrl = metadata.coverUrl,
                isFavorite = isCurrentFavorite,
            )
            externalLyricsBridge?.onTrackChanged()
            if (preservedLyrics != null) {
                desktopLyricTimeline = preservedLyrics.timeline
                desktopLyricOffsetMs = preservedLyrics.offsetMs
                desktopLyricShowTranslation = preservedLyrics.showTranslation
                if (trackSeq > 0) lastSyncedLyricsTrackSeq = trackSeq
            }
            val cachedBytes = seedArtworkFromMemoryCache(metadata.coverUrl)

            val mediaId = makeUniqueMediaId(trackSeq, queueIndex, metadata)
            val entry = QueuedTrackEntry(
                mediaId = mediaId,
                queueIndex = queueIndex,
                url = url,
                headers = headers,
                metadata = metadata,
                cacheKey = cacheKey,
                variantId = cleanVariantId,
                audioTrackIndex = audioTrackIndex,
                resolvedAtMs = resolvedAtMs,
                songId = songId,
                hash = hash,
                albumId = albumId,
                mixSongId = mixSongId,
            )
            queuedTracks.clear()
            queuedTracks.add(entry)
            rebuildItemHeaderRegistry()

            standbyDeck.currentEntry = null
            standbyDeck.profile = null
            try {
                standbyDeck.player.stop()
                standbyDeck.player.clearMediaItems()
            } catch (_: Exception) {
            }

            activeDeck.currentEntry = entry
            activeDeck.profile = null
            val trackKey = TrackLoudnessStore.buildTrackKey(
                cacheKey, mediaId, url, metadata.title, metadata.artist,
            )
            activeDeck.trackKey = trackKey
            val cachedProfile = loudnessStore.get(trackKey)
            activeDeck.profile = cachedProfile
            applyTrackVariantStateFromEntry(entry, trackSeq, exoPlayer)
            applyDspSettingsToDeck(activeDeck)
            activeDeck.dsp.seedKnownTrackLoudness(cachedProfile?.measuredLufs)

            val item = buildMediaItem(mediaId, url, metadata, cachedBytes, cacheKey)
            setActiveDeckRawVolume(if (autoPlay) 0f else targetVolume)
            exoPlayer.playbackParameters = PlaybackParameters(currentBaseSpeed)
            exoPlayer.repeatMode = if (currentPlayMode == "repeat-one") Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
            if (safeStartMs > 0L) {
                exoPlayer.setMediaItem(item, safeStartMs)
            } else {
                exoPlayer.setMediaItem(item)
            }
            if (autoPlay) {
                requestServiceAudioFocus()
                acquireContinuousPlaybackLocks()
            }
            exoPlayer.prepare()
            exoPlayer.playWhenReady = autoPlay
            if (autoPlay) {
                ensureTimeTickerRunning()
                val fadeInDur = if (safeStartMs > 0L) {
                    180L
                } else if (playbackFadeInEnabled) {
                    (if (playbackFadeInMs > 0L) playbackFadeInMs else 1600L).coerceIn(450L, 3000L)
                } else {
                    35L
                }
                animateVolume(0f, targetVolume, fadeInDur)
            }
        } finally {
            isExplicitLoading = false
        }

        if (preservedLyrics != null && desktopLyricTimeline.isNotEmpty()) {
            publishActiveLyricsTimelineToConsumers(metadata, safeStartMs, forceNotify = true)
        } else {
            forceRefreshNotification()
        }
        syncWidgetState()
        emitLoudnessTelemetry(activeDeck.dsp)

        if (currentArtworkBytes == null && !metadata.coverUrl.isNullOrBlank()) {
            fetchAndApplyArtwork(metadata.coverUrl, trackSeq, metadata)
        }
    }

    /**
     * Manual track switch that overlaps the currently playing deck smoothly (~650ms equal-power
     * cos/sin crossfade) instead of cutting abruptly to silence. Falls back cleanly to single-deck
     * [loadTrack] when paused/stopped, recovering mid-track, or when transition mode is "off".
     */
    fun crossfadeToTrack(
        url: String,
        headers: Map<String, String>,
        metadata: TrackMetadataPayload,
        autoPlay: Boolean,
        trackSeq: Int,
        cacheKey: String? = null,
        queueIndex: Int = -1,
        fadeDurationMs: Long = DEFAULT_MANUAL_CROSSFADE_MS,
        variantId: String = "",
        audioTrackIndex: Int = -1,
        resolvedAtMs: Long = System.currentTimeMillis(),
        songId: String = "",
        hash: String = "",
        albumId: String = "",
        mixSongId: Long = 0L,
    ) {
        if (trackSeq > 0) pendingLoadTrackSeq = trackSeq
        mainHandler.post {
            if (castModeActive) {
                if (pendingLoadTrackSeq == trackSeq) pendingLoadTrackSeq = -1
                return@post
            }
            val cleanVariantId = variantId.trim()
            if (!isPlayerReady() || !autoPlay || transitionMode == "off" ||
                !activeDeck.player.isPlaying || activeDeck.player.currentMediaItem == null
            ) {
                // Execute directly on main thread (avoid posting a second runnable behind
                // already-queued setDesktopLyricsTimeline calls!).
                loadTrackOnMainThread(
                    url = url,
                    headers = headers,
                    metadata = metadata,
                    autoPlay = autoPlay,
                    trackSeq = trackSeq,
                    cacheKey = cacheKey,
                    queueIndex = queueIndex,
                    startPositionMs = 0L,
                    isRecovery = false,
                    variantId = cleanVariantId,
                    audioTrackIndex = audioTrackIndex,
                    resolvedAtMs = resolvedAtMs,
                    songId = songId,
                    hash = hash,
                    albumId = albumId,
                    mixSongId = mixSongId,
                )
                return@post
            }

            if (pendingLoadTrackSeq == trackSeq) pendingLoadTrackSeq = -1
            val preservedLyrics = resolvePreservedLyricsForTrack(trackSeq, isRecovery = false)
            resetTrackVariantStateForNewTrack(clearDeckOverrides = false)
            cancelFade()
            cancelRetry()
            cancelRecoveryFallback()
            cancelEofAutonomousFallback()
            cleanupFadingOutDeck()
            persistActiveIntegratedLoudnessIfReady()

            val outgoingIdx = activeDeckIndex
            val incomingIdx = 1 - outgoingIdx
            val outgoingDeck = decks[outgoingIdx]
            val incomingDeck = decks[incomingIdx]
            val outStartVol = activeDeckRawVol.coerceIn(0f, 1f)

            retriedCurrentError = false
            isolatedUpcomingForSeq = -1
            recoveredPrematureEofForSeq = -1
            checkedShortTrialForSeq = -1
            upcomingRefreshRequestedForSeq = -1
            proactiveLookaheadForSeq = -1
            proactiveLookaheadJob?.cancel()
            clearSeekFallbackState(deleteFile = true)
            pendingStandbyEntry = null
            standbyPreparedMediaId = ""
            isCurrentLoadRecovery = false
            lastPlayingPositionMs = 0L
            lastKnownStreamDurationMs = 0L
            originalCatalogDurationMs = metadata.durationMs.coerceAtLeast(0L)
            if (queueIndex >= 0) nativeQueueCursor = queueIndex

            isExplicitLoading = true
            try {
                queuedTracks.firstOrNull()?.let { prevActive ->
                    if (prevActive.queueIndex != queueIndex || prevActive.url != url) {
                        pushPreviousTrackHistory(previousTracksHistory, prevActive)
                    }
                }
                currentTrackSeq = trackSeq
                lastTrackChangedAt = System.currentTimeMillis()
                currentMetadata = metadata
                currentLiveLyric = ""
                desktopLyricCurrent = ""
                desktopLyricNext = ""
                desktopLyricTranslation = ""
                desktopLyricTimeline = emptyList()
                lastLiveLyricUpdatedAt = 0L
                colorOsLyricsPublisher?.onTrackChanged(
                    title = metadata.title,
                    artist = metadata.artist,
                    album = metadata.album,
                    songId = trackSeq.toString(),
                    durationMs = metadata.durationMs,
                    coverUrl = metadata.coverUrl,
                    isFavorite = isCurrentFavorite,
                )
                externalLyricsBridge?.onTrackChanged()
                if (preservedLyrics != null) {
                    desktopLyricTimeline = preservedLyrics.timeline
                    desktopLyricOffsetMs = preservedLyrics.offsetMs
                    desktopLyricShowTranslation = preservedLyrics.showTranslation
                    if (trackSeq > 0) lastSyncedLyricsTrackSeq = trackSeq
                }
                val cachedBytes = seedArtworkFromMemoryCache(metadata.coverUrl)

                val mediaId = makeUniqueMediaId(trackSeq, queueIndex, metadata)
                val entry = QueuedTrackEntry(
                    mediaId = mediaId,
                    queueIndex = queueIndex,
                    url = url,
                    headers = headers,
                    metadata = metadata,
                    cacheKey = cacheKey,
                    variantId = cleanVariantId,
                    audioTrackIndex = audioTrackIndex,
                    resolvedAtMs = resolvedAtMs,
                    songId = songId,
                    hash = hash,
                    albumId = albumId,
                    mixSongId = mixSongId,
                )
                queuedTracks.clear()
                queuedTracks.add(entry)
                rebuildItemHeaderRegistry()

                activeDeckIndex = incomingIdx
                incomingDeck.currentEntry = entry
                val trackKey = TrackLoudnessStore.buildTrackKey(
                    cacheKey, mediaId, url, metadata.title, metadata.artist,
                )
                incomingDeck.trackKey = trackKey
                val cachedProfile = loudnessStore.get(trackKey)
                incomingDeck.profile = cachedProfile
                applyTrackVariantStateFromEntry(entry, trackSeq, incomingDeck.player)
                applyDspSettingsToDeck(incomingDeck)
                incomingDeck.dsp.seedKnownTrackLoudness(cachedProfile?.measuredLufs)

                val item = buildMediaItem(mediaId, url, metadata, cachedBytes, cacheKey)
                incomingDeck.player.repeatMode = if (currentPlayMode == "repeat-one") Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
                incomingDeck.player.playbackParameters = PlaybackParameters(currentBaseSpeed)
                incomingDeck.player.volume = 0f
                incomingDeck.player.setMediaItem(item)
                requestServiceAudioFocus()
                acquireContinuousPlaybackLocks()
                incomingDeck.player.prepare()
                incomingDeck.player.playWhenReady = true
                ensureTimeTickerRunning()
                mediaSession?.setPlayer(incomingDeck.sessionForwardingPlayer)

                val requestedDur = if (fadeDurationMs != DEFAULT_MANUAL_CROSSFADE_MS) {
                    fadeDurationMs
                } else {
                    resolveManualCrossfadeDurationMs(transitionMode)
                }
                val effectiveFadeDur = when (transitionMode) {
                    "gapless" -> 260L
                    else -> requestedDur.coerceIn(260L, 2600L)
                }
                runDualDeckCrossfade(
                    outgoingDeckIdx = outgoingIdx,
                    outgoingStartVol = outStartVol,
                    durationMs = effectiveFadeDur,
                    outgoingTargetSpeed = currentBaseSpeed,
                )
            } finally {
                isExplicitLoading = false
            }

            if (preservedLyrics != null && desktopLyricTimeline.isNotEmpty()) {
                publishActiveLyricsTimelineToConsumers(metadata, 0L, forceNotify = true)
            } else {
                forceRefreshNotification()
            }
            syncWidgetState()
            emitLoudnessTelemetry(incomingDeck.dsp)
            if (currentArtworkBytes == null && !metadata.coverUrl.isNullOrBlank()) {
                fetchAndApplyArtwork(metadata.coverUrl, trackSeq, metadata)
            }
        }
    }

    private fun applyUpcomingQueuePlan() {
        if (castModeActive || !isPlayerReady() || queuedTracks.isEmpty()) return
        val upcoming = queuedTracks.drop(1)
        val curIdx = exoPlayer.currentMediaItemIndex.coerceAtLeast(0)
        val useDualDeck = isDualDeckOverlapMode() &&
            exoPlayer.repeatMode != Player.REPEAT_MODE_ONE &&
            upcoming.isNotEmpty()

        if (useDualDeck) {
            if (exoPlayer.mediaItemCount > curIdx + 1) {
                exoPlayer.removeMediaItems(curIdx + 1, exoPlayer.mediaItemCount)
            }
            val nextEntry = upcoming.first()
            pendingStandbyEntry = nextEntry
            if (fadingOutDeckIndex != standbyDeck.deckIndex) {
                val isCachedOrLocal = isLocalAudioUri(nextEntry.url) ||
                    (!nextEntry.cacheKey.isNullOrBlank() && isTrackCached(applicationContext, nextEntry.cacheKey))
                val curDur = exoPlayer.duration.takeIf { it != C.TIME_UNSET && it > 0L }
                    ?: (currentMetadata?.durationMs ?: 0L)
                val curPos = exoPlayer.currentPosition.coerceAtLeast(0L)
                // Bug 2 Fix (Just-In-Time Prepare): only prepare standbyDeck immediately when the
                // track is already cached/local OR we're within 28s of Track A's end; otherwise defer
                // TCP open to timeTicker so no idle CDN connection sits open for 3-5 minutes!
                if (isCachedOrLocal || shouldPrepareStandbyNow(curDur, curPos)) {
                    prepareStandbyDeckNow(nextEntry)
                } else if (standbyDeck.currentEntry?.mediaId != nextEntry.mediaId) {
                    standbyDeck.currentEntry = null
                    standbyDeck.profile = null
                    standbyPreparedMediaId = ""
                    try {
                        standbyDeck.player.stop()
                        standbyDeck.player.clearMediaItems()
                    } catch (_: Exception) {
                    }
                }
            }
        } else {
            pendingStandbyEntry = null
            standbyPreparedMediaId = ""
            if (fadingOutDeckIndex != standbyDeck.deckIndex) {
                standbyDeck.currentEntry = null
                standbyDeck.profile = null
                try {
                    standbyDeck.player.stop()
                    standbyDeck.player.clearMediaItems()
                } catch (_: Exception) {
                }
            }
            if (exoPlayer.mediaItemCount > curIdx + 1) {
                exoPlayer.removeMediaItems(curIdx + 1, exoPlayer.mediaItemCount)
            }
            if (upcoming.isNotEmpty()) {
                val items = upcoming.map { e ->
                    buildMediaItem(e.mediaId, e.url, e.metadata, null, e.cacheKey)
                }
                exoPlayer.addMediaItems(items)
            }
        }
    }

    fun syncUpcomingTracks(entries: List<QueuedTrackEntry>) {
        mainHandler.post {
            if (castModeActive) return@post
            if (!isPlayerReady() || exoPlayer.mediaItemCount == 0) return@post
            val head = queuedTracks.firstOrNull()
            queuedTracks.clear()
            if (head != null) queuedTracks.add(head)
            queuedTracks.addAll(entries)
            rebuildItemHeaderRegistry()
            prewarmUpcomingArtworks(entries)
            applyUpcomingQueuePlan()
            launchUpcomingSimpleCachePrecache(entries)
        }
    }

    fun prepareNextTrack(
        url: String,
        headers: Map<String, String>,
        metadata: TrackMetadataPayload,
        cacheKey: String? = null,
        queueIndex: Int = -1,
    ) {
        val entry = QueuedTrackEntry(
            mediaId = makeUniqueMediaId(currentTrackSeq + 1, queueIndex, metadata),
            queueIndex = queueIndex,
            url = url,
            headers = headers,
            metadata = metadata,
            cacheKey = cacheKey,
        )
        syncUpcomingTracks(listOf(entry))
    }

    fun clearNextTrack() {
        syncUpcomingTracks(emptyList())
    }

    private val carMediaCommandReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val action = intent?.action ?: return
            val cmd = when (action) {
                "com.android.music.musicservicecommand" ->
                    intent.getStringExtra("command")?.trim()?.lowercase().orEmpty()
                "com.android.music.musicservicecommand.next" -> "next"
                "com.android.music.musicservicecommand.previous" -> "previous"
                "com.android.music.musicservicecommand.togglepause" -> "togglepause"
                "com.android.music.musicservicecommand.play" -> "play"
                "com.android.music.musicservicecommand.pause" -> "pause"
                "com.android.music.musicservicecommand.stop" -> "stop"
                else -> ""
            }
            when (cmd) {
                "next" -> mainHandler.post { handleSkipNextNative() }
                "previous", "prev" -> mainHandler.post { handleSkipPreviousNative() }
                "play" -> play()
                "pause", "stop" -> pause()
                "togglepause" -> mainHandler.post {
                    if (castModeActive) {
                        if (isCastPlaying()) pause() else play()
                    } else if (isPlayerReady() && effectiveIsPlaying()) {
                        pause()
                    } else {
                        play()
                    }
                }
            }
        }
    }

    fun handleHardwareMediaKey(keyCode: Int) = mainHandler.post {
        when (keyCode) {
            android.view.KeyEvent.KEYCODE_MEDIA_NEXT,
            android.view.KeyEvent.KEYCODE_MEDIA_SKIP_FORWARD,
            -> handleSkipNextNative()
            android.view.KeyEvent.KEYCODE_MEDIA_PREVIOUS,
            android.view.KeyEvent.KEYCODE_MEDIA_SKIP_BACKWARD,
            -> handleSkipPreviousNative()
            android.view.KeyEvent.KEYCODE_MEDIA_PLAY -> play()
            android.view.KeyEvent.KEYCODE_MEDIA_PAUSE -> pause()
            android.view.KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
            android.view.KeyEvent.KEYCODE_HEADSETHOOK,
            -> {
                if (castModeActive) {
                    if (isCastPlaying()) pause() else play()
                } else if (isPlayerReady() && effectiveIsPlaying()) {
                    pause()
                } else {
                    play()
                }
            }
        }
    }

    fun play() = mainHandler.post {
        if (routeToCast { it.play() }) return@post
        if (!isPlayerReady()) return@post
        requestServiceAudioFocus()
        acquireContinuousPlaybackLocks()
        exoPlayer.play()
        ensureTimeTickerRunning(immediate = true)
        val fadeInDur = if (playbackFadeInEnabled) {
            min(playbackFadeInMs, 650L).coerceAtLeast(240L)
        } else {
            35L
        }
        animateVolume(0f, targetVolume, fadeInDur)
        forceRefreshNotification()
        syncWidgetState()
    }

    fun pause() = mainHandler.post {
        if (routeToCast { it.pause() }) return@post
        if (!isPlayerReady()) return@post
        pausedByTransientFocusLoss = false
        cancelEofAutonomousFallback()
        briefFocusRecoverRunnable?.let { mainHandler.removeCallbacks(it) }
        briefFocusRecoverRunnable = null
        cancelDelayedLockRelease()
        nativeAutonomousJob?.cancel()
        proactiveLookaheadJob?.cancel()
        cleanupFadingOutDeck()
        releaseContinuousPlaybackLocks()
        stopTimeTicker()
        PlaybackFlightRecorder.record(applicationContext, "USER_PAUSE", "seq=$currentTrackSeq")
        if (!exoPlayer.isPlaying) {
            exoPlayer.pause()
            setActiveDeckRawVolume(targetVolume)
            abandonServiceAudioFocus()
            forceRefreshNotification()
            syncWidgetState()
            return@post
        }
        val startVol = activeDeckRawVol.coerceIn(0f, 1f)
        // Brief 65ms pop-free ramp keeps notification Pause->Play response crisp without audio clicks
        animateVolume(startVol, 0f, 65L) {
            exoPlayer.pause()
            setActiveDeckRawVolume(targetVolume)
            abandonServiceAudioFocus()
            forceRefreshNotification()
            syncWidgetState()
        }
    }

    private fun sleepTimerPendingIntent(): PendingIntent {
        val intent = Intent(this, EchoPlaybackService::class.java).apply {
            action = ACTION_SLEEP_TIMER_EXPIRED
        }
        return PendingIntent.getService(
            this,
            9204,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun cancelSleepTimerCallbacksAndAlarm() {
        sleepTimerRunnable?.let { mainHandler.removeCallbacks(it) }
        sleepTimerRunnable = null
        try {
            val am = getSystemService(Context.ALARM_SERVICE) as? AlarmManager
            am?.cancel(sleepTimerPendingIntent())
        } catch (_: Exception) {
        }
    }

    fun setSleepTimer(durationMs: Long, mode: String) = mainHandler.post {
        cancelSleepTimerCallbacksAndAlarm()
        val normalized = mode.trim().lowercase()
        if (normalized == "off" || (normalized != "track" && durationMs <= 0L)) {
            sleepTimerMode = "off"
            sleepDeadlineElapsedMs = 0L
            return@post
        }
        if (normalized == "track") {
            sleepTimerMode = "track"
            sleepDeadlineElapsedMs = 0L
            PlaybackFlightRecorder.record(applicationContext, "SLEEP_TIMER_SET", "mode=track")
            return@post
        }
        val safeDuration = durationMs.coerceIn(5_000L, 12L * 3_600_000L)
        val deadline = SystemClock.elapsedRealtime() + safeDuration
        sleepTimerMode = "countdown"
        sleepDeadlineElapsedMs = deadline
        PlaybackFlightRecorder.record(applicationContext, "SLEEP_TIMER_SET", "mode=countdown,ms=$safeDuration")

        val checkRunnable = object : Runnable {
            override fun run() {
                if (sleepTimerMode != "countdown") return
                if (checkNativeSleepTimerDue(forceCheck = true)) return
                val rem = computeSleepRemainingMs(sleepDeadlineElapsedMs, SystemClock.elapsedRealtime())
                mainHandler.postDelayed(this, rem.coerceIn(1_000L, 15_000L))
            }
        }
        sleepTimerRunnable = checkRunnable
        mainHandler.postDelayed(checkRunnable, safeDuration.coerceIn(1_000L, 15_000L))

        try {
            val am = getSystemService(Context.ALARM_SERVICE) as? AlarmManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                am?.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, deadline, sleepTimerPendingIntent())
            } else {
                am?.set(AlarmManager.ELAPSED_REALTIME_WAKEUP, deadline, sleepTimerPendingIntent())
            }
        } catch (_: Exception) {
        }
    }

    fun clearSleepTimer() = mainHandler.post {
        cancelSleepTimerCallbacksAndAlarm()
        sleepTimerMode = "off"
        sleepDeadlineElapsedMs = 0L
    }

    fun getSleepTimerRemainingMs(): Long {
        if (sleepTimerMode != "countdown" || sleepDeadlineElapsedMs <= 0L) return 0L
        return computeSleepRemainingMs(sleepDeadlineElapsedMs, SystemClock.elapsedRealtime())
    }

    fun getSleepTimerMode(): String = sleepTimerMode

    private fun checkNativeSleepTimerDue(forceCheck: Boolean = false): Boolean {
        if (sleepTimerMode != "countdown" || sleepDeadlineElapsedMs <= 0L) return false
        val rem = computeSleepRemainingMs(sleepDeadlineElapsedMs, SystemClock.elapsedRealtime())
        if (rem > 0L) return false
        cancelSleepTimerCallbacksAndAlarm()
        sleepTimerMode = "off"
        sleepDeadlineElapsedMs = 0L
        PlaybackFlightRecorder.record(applicationContext, "SLEEP_TIMER_DUE", "force=$forceCheck,seq=$currentTrackSeq")
        if (castModeActive) {
            pause()
        } else if (isPlayerReady() && (exoPlayer.isPlaying || exoPlayer.playWhenReady)) {
            fadeOutAndPause(3000L)
        }
        bridgeListener?.onSleepTimerEnded("countdown")
        return true
    }

    fun fadeOutAndPause(durationMs: Long) = mainHandler.post {
        if (castModeActive) {
            pause()
            return@post
        }
        if (!isPlayerReady()) return@post
        cancelEofAutonomousFallback()
        briefFocusRecoverRunnable?.let { mainHandler.removeCallbacks(it) }
        briefFocusRecoverRunnable = null
        cancelDelayedLockRelease()
        nativeAutonomousJob?.cancel()
        proactiveLookaheadJob?.cancel()
        cleanupFadingOutDeck()
        releaseContinuousPlaybackLocks()
        stopTimeTicker()
        PlaybackFlightRecorder.record(applicationContext, "SLEEP_FADE_PAUSE", "seq=$currentTrackSeq")
        val startVol = activeDeckRawVol.coerceIn(0f, 1f)
        animateVolume(startVol, 0f, durationMs.coerceIn(200L, 10_000L)) {
            exoPlayer.pause()
            setActiveDeckRawVolume(targetVolume)
            abandonServiceAudioFocus()
            bridgeListener?.onStateChange(false, false, false, currentTrackSeq)
            forceRefreshNotification()
            syncWidgetState()
        }
    }

    fun stopPlayback() = mainHandler.post {
        if (castModeActive || dlnaCastController?.isCasting == true) {
            castSavedWasPlaying = false
            castSavedPositionMs = 0L
            routeToCast { it.disconnect(resumeLocal = false) }
        }
        cancelFade()
        cancelRetry()
        cancelRecoveryFallback()
        cancelEofAutonomousFallback()
        briefFocusRecoverRunnable?.let { mainHandler.removeCallbacks(it) }
        briefFocusRecoverRunnable = null
        cancelDelayedLockRelease()
        cancelSleepTimerCallbacksAndAlarm()
        sleepTimerMode = "off"
        sleepDeadlineElapsedMs = 0L
        upcomingPrecacheJob?.cancel()
        nativeAutonomousJob?.cancel()
        proactiveLookaheadJob?.cancel()
        clearSeekFallbackState(deleteFile = true)
        cleanupFadingOutDeck()
        abandonServiceAudioFocus()
        releaseContinuousPlaybackLocks()
        stopTimeTicker()
        PlaybackFlightRecorder.record(applicationContext, "STOP_PLAYBACK", "seq=$currentTrackSeq")
        pendingStandbyEntry = null
        standbyPreparedMediaId = ""
        isCurrentLoadRecovery = false
        lastPlayingPositionMs = 0L
        lastKnownStreamDurationMs = 0L
        originalCatalogDurationMs = 0L
        queuedTracks.clear()
        itemHeadersByKey.clear()
        if (isPlayerReady()) {
            for (deck in decks) {
                deck.currentEntry = null
                deck.profile = null
                deck.player.stop()
                deck.player.clearMediaItems()
                deck.player.volume = targetVolume
            }
            activeDeckRawVol = targetVolume
        }
        syncWidgetState()
    }

    private fun clearSeekFallbackState(deleteFile: Boolean = true) {
        seekFallbackJob?.cancel()
        seekFallbackJob = null
        pendingFallbackSeekMs = -1L
        pendingNativeSeekTargetMs = -1L
        pendingNativeSeekUntilMs = 0L
        if (deleteFile) {
            val fileToDelete = seekFallbackFile
            seekFallbackFile = null
            if (fileToDelete != null) {
                try {
                    if (fileToDelete.exists()) fileToDelete.delete()
                } catch (_: Exception) {
                }
            }
        }
    }

    private fun ensureSeekableThenSeek(targetMs: Long) {
        val activeEntry = queuedTracks.firstOrNull() ?: return
        val remoteUrl = activeEntry.url.trim()
        if (!remoteUrl.startsWith("http://", ignoreCase = true) && !remoteUrl.startsWith("https://", ignoreCase = true)) {
            exoPlayer.seekTo(targetMs)
            return
        }
        val expectedSeq = currentTrackSeq
        pendingFallbackSeekMs = targetMs
        pendingNativeSeekTargetMs = targetMs
        pendingNativeSeekUntilMs = System.currentTimeMillis() + 6000L
        if (seekFallbackJob?.isActive == true) {
            return
        }
        val headers = activeEntry.headers
        val meta = currentMetadata ?: activeEntry.metadata
        val mediaId = activeEntry.mediaId
        seekFallbackJob = serviceScope.launch {
            val tmpFile = File(cacheDir, "seek_fallback_${expectedSeq}.audio")
            val maxBytes = 80L * 1024L * 1024L
            var downloadedOk = false
            try {
                val reqBuilder = Request.Builder().url(remoteUrl)
                headers.forEach { (k, v) ->
                    if (k.isNotBlank() && v.isNotBlank()) reqBuilder.header(k, v)
                }
                okHttpClient.newCall(reqBuilder.build()).execute().use { res ->
                    val body = res.body
                    if (res.isSuccessful && body != null) {
                        val contentLen = body.contentLength()
                        if (contentLen <= 0L || contentLen <= maxBytes) {
                            body.byteStream().use { input ->
                                tmpFile.outputStream().use { output ->
                                    val buf = ByteArray(16 * 1024)
                                    var total = 0L
                                    while (true) {
                                        val read = input.read(buf)
                                        if (read <= 0) break
                                        total += read
                                        if (total > maxBytes) {
                                            throw IllegalStateException("seek fallback exceeded 80MB cap")
                                        }
                                        output.write(buf, 0, read)
                                    }
                                    downloadedOk = total > 4096L
                                }
                            }
                        }
                    }
                }
            } catch (_: Exception) {
                downloadedOk = false
            }

            if (!downloadedOk) {
                try {
                    if (tmpFile.exists()) tmpFile.delete()
                } catch (_: Exception) {
                }
                mainHandler.post {
                    if (expectedSeq == currentTrackSeq && isPlayerReady()) {
                        val finalTarget = pendingFallbackSeekMs.coerceAtLeast(0L)
                        exoPlayer.seekTo(finalTarget)
                    }
                }
                return@launch
            }

            mainHandler.post {
                if (expectedSeq != currentTrackSeq || !isPlayerReady()) {
                    try {
                        if (tmpFile.exists()) tmpFile.delete()
                    } catch (_: Exception) {
                    }
                    return@post
                }
                val oldFile = seekFallbackFile
                if (oldFile != null && oldFile.absolutePath != tmpFile.absolutePath) {
                    try {
                        if (oldFile.exists()) oldFile.delete()
                    } catch (_: Exception) {
                    }
                }
                seekFallbackFile = tmpFile
                val seekTarget = pendingFallbackSeekMs.coerceAtLeast(0L)
                val wasPlaying = effectiveIsPlaying()
                val localUri = Uri.fromFile(tmpFile).toString()
                val localItem = buildMediaItem(
                    mediaId = "${mediaId}#seekable",
                    url = localUri,
                    meta = meta,
                    artworkBytes = currentArtworkBytes,
                    cacheKey = null,
                )
                isExplicitLoading = true
                try {
                    pendingNativeSeekTargetMs = seekTarget
                    pendingNativeSeekUntilMs = System.currentTimeMillis() + 2000L
                    lastPlayingPositionMs = seekTarget
                    exoPlayer.setMediaItem(localItem, seekTarget)
                    exoPlayer.prepare()
                    if (wasPlaying) {
                        exoPlayer.play()
                    }
                } finally {
                    isExplicitLoading = false
                }
                syncDesktopLyricFromTimeline(seekTarget, forceNotify = true)
                val dur = exoPlayer.duration.takeIf { it != C.TIME_UNSET && it > 0L }
                    ?: (currentMetadata?.durationMs ?: 0L)
                bridgeListener?.onTimeUpdate(seekTarget, dur, wasPlaying, currentTrackSeq)
            }
        }
    }

    fun seekTo(positionMs: Long) = mainHandler.post {
        if (routeToCast { it.seek(positionMs) }) return@post
        if (!isPlayerReady()) return@post
        val safePos = positionMs.coerceAtLeast(0L)
        lastPlayingPositionMs = safePos
        pendingNativeSeekTargetMs = safePos
        pendingNativeSeekUntilMs = System.currentTimeMillis() + 2000L
        val activeUrl = queuedTracks.firstOrNull()?.url?.trim().orEmpty()
        val isRemoteHttp = activeUrl.startsWith("http://", ignoreCase = true) ||
            activeUrl.startsWith("https://", ignoreCase = true)
        val nonSeekableRemote = isRemoteHttp &&
            !exoPlayer.isCurrentMediaItemSeekable &&
            (exoPlayer.playbackState == Player.STATE_READY || exoPlayer.playbackState == Player.STATE_BUFFERING)
        if (nonSeekableRemote) {
            ensureSeekableThenSeek(safePos)
        } else {
            exoPlayer.seekTo(safePos)
        }
        syncDesktopLyricFromTimeline(safePos, forceNotify = true)
        val dur = exoPlayer.duration.takeIf { it != C.TIME_UNSET && it > 0L }
            ?: (currentMetadata?.durationMs ?: 0L)
        bridgeListener?.onTimeUpdate(safePos, dur, effectiveIsPlaying(), currentTrackSeq)
    }

    fun setVolume(volume: Float) = mainHandler.post {
        targetVolume = volume.coerceIn(0f, 1f)
        cancelFade()
        setActiveDeckRawVolume(targetVolume)
    }

    fun setSpeed(speed: Float) = mainHandler.post {
        currentBaseSpeed = speed.coerceIn(0.5f, 2.0f)
        if (isPlayerReady()) {
            exoPlayer.playbackParameters = PlaybackParameters(currentBaseSpeed)
        }
    }

    fun setRepeatOne(enabled: Boolean) = mainHandler.post {
        if (isPlayerReady()) {
            exoPlayer.repeatMode = if (enabled) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
            applyUpcomingQueuePlan()
        }
    }

    fun setFavoriteState(favorite: Boolean) = mainHandler.post {
        if (isCurrentFavorite != favorite) {
            isCurrentFavorite = favorite
            colorOsLyricsPublisher?.updateFavoriteState(favorite)
            refreshCustomNotificationButtons()
            currentMetadata?.let { applyMetadataToActiveItem(it, currentArtworkBytes) }
            syncWidgetState()
        }
    }

    private fun applyRatingFromController(rating: Rating) {
        val desired = resolveHeartRatingFavorite(rating, isCurrentFavorite)
        if (desired != isCurrentFavorite) {
            isCurrentFavorite = desired
            colorOsLyricsPublisher?.updateFavoriteState(desired)
            refreshCustomNotificationButtons()
            currentMetadata?.let { applyMetadataToActiveItem(it, currentArtworkBytes) }
            syncWidgetState()
            bridgeListener?.onMediaCommand("toggleFavorite", null)
        }
    }

    fun setPlayModeState(mode: String) = mainHandler.post {
        if (currentPlayMode != mode) {
            currentPlayMode = mode
            if (isPlayerReady()) {
                exoPlayer.repeatMode = if (mode == "repeat-one") Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
                applyUpcomingQueuePlan()
            }
            refreshCustomNotificationButtons()
        }
    }

    @Suppress("UNUSED_PARAMETER")

    fun setTransitionConfig(
        mode: String,
        durationMs: Int,
        beatSync: Boolean,
        fadeInEnabled: Boolean,
        fadeInMs: Int,
    ) = mainHandler.post {
        transitionMode = sanitizeTransitionMode(mode)
        transitionDurationMs = durationMs.toLong().coerceIn(0L, 10_000L)
        transitionFadeMs = transitionDurationMs
        transitionBeatSync = beatSync
        playbackFadeInEnabled = fadeInEnabled
        playbackFadeInMs = fadeInMs.toLong().coerceIn(200L, 3000L)
        if (isPlayerReady() && queuedTracks.size > 1) {
            applyUpcomingQueuePlan()
        }
    }

    fun setTransitionFadeMs(fadeMs: Int) = mainHandler.post {
        transitionFadeMs = fadeMs.toLong().coerceIn(0L, 10_000L)
        transitionDurationMs = transitionFadeMs
        if (transitionFadeMs == 0L) {
            transitionMode = "off"
        } else if (transitionMode == "off") {
            transitionMode = "fade"
        }
        if (isPlayerReady() && queuedTracks.size > 1) {
            applyUpcomingQueuePlan()
        }
    }

    fun setLoudnessConfig(enabled: Boolean, targetLufs: Double) = mainHandler.post {
        volumeLevelingEnabled = enabled
        volumeTargetLufs = PureToneDspAudioProcessor.sanitizeTargetLufs(targetLufs)
        if (isPlayerReady()) {
            for (deck in decks) {
                deck.dsp.setVolumeLeveling(volumeLevelingEnabled)
                deck.dsp.setTargetLufs(volumeTargetLufs)
            }
            emitLoudnessTelemetry(activeDeck.dsp)
        }
    }

    fun setVolumeLeveling(enabled: Boolean) = mainHandler.post {
        setLoudnessConfig(enabled, volumeTargetLufs)
    }

    fun getLoudnessSnapshot(): PureToneDspAudioProcessor.LoudnessSnapshot {
        return if (isPlayerReady()) {
            activeDeck.dsp.getLoudnessSnapshot()
        } else {
            PureToneDspAudioProcessor.LoudnessSnapshot(
                measuredLufs = volumeTargetLufs,
                targetLufs = volumeTargetLufs,
                appliedGainDb = 0.0,
                levelingEnabled = volumeLevelingEnabled,
                integratedLufs = -70.0,
            )
        }
    }

    private fun isTrackVariantActiveForCurrentTrack(): Boolean {
        return activeVariantId.isNotBlank() && activeVariantTrackSeq == currentTrackSeq
    }

    private fun countAudioTracks(player: ExoPlayer): Int {
        var count = 0
        for (group in player.currentTracks.groups) {
            if (group.type == C.TRACK_TYPE_AUDIO) {
                count += group.length
            }
        }
        return count
    }

    private fun clearAudioTrackOverrides(player: ExoPlayer) {
        val params = player.trackSelectionParameters
        if (params.overrides.values.any { it.type == C.TRACK_TYPE_AUDIO }) {
            player.trackSelectionParameters = params.buildUpon()
                .clearOverridesOfType(C.TRACK_TYPE_AUDIO)
                .build()
        }
    }

    private fun applyDesiredAudioTrackSelection(
        player: ExoPlayer,
        trackIndex: Int,
        variantIdOverride: String = activeVariantId,
    ): Int {
        val audioEntries = mutableListOf<Triple<Tracks.Group, Int, String?>>()
        for (group in player.currentTracks.groups) {
            if (group.type == C.TRACK_TYPE_AUDIO) {
                for (i in 0 until group.length) {
                    val label = try {
                        group.getTrackFormat(i).label
                    } catch (_: Exception) {
                        null
                    }
                    audioEntries.add(Triple(group, i, label))
                }
            }
        }
        val builder = player.trackSelectionParameters.buildUpon()
            .clearOverridesOfType(C.TRACK_TYPE_AUDIO)
            .setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, false)
        val resolvedIdx = resolvePreferredAudioTrackIndex(
            labels = audioEntries.map { it.third },
            variantId = variantIdOverride,
            fallbackIndex = trackIndex,
        )
        if (resolvedIdx >= 0 && audioEntries.isNotEmpty()) {
            val (targetGroup, inGroupIdx, _) = audioEntries[resolvedIdx]
            builder.addOverride(TrackSelectionOverride(targetGroup.mediaTrackGroup, listOf(inGroupIdx)))
        }
        player.trackSelectionParameters = builder.build()
        return audioEntries.size
    }

    private fun applyTrackVariantStateFromEntry(
        entry: QueuedTrackEntry,
        seq: Int,
        targetPlayer: ExoPlayer,
    ) {
        val cleanVariant = entry.variantId.trim()
        if (cleanVariant.isNotEmpty()) {
            activeVariantId = cleanVariant
            activeVariantTrackSeq = seq
            activeVariantUrl = entry.url
            desiredVariantAudioTrackIndex = entry.audioTrackIndex
            variantOriginalEntry = null
            applyDesiredAudioTrackSelection(targetPlayer, entry.audioTrackIndex, cleanVariant)
        } else {
            activeVariantId = ""
            activeVariantTrackSeq = -1
            activeVariantUrl = ""
            desiredVariantAudioTrackIndex = -1
            variantOriginalEntry = null
            clearAudioTrackOverrides(targetPlayer)
        }
    }

    private fun resetTrackVariantStateForNewTrack(clearDeckOverrides: Boolean = true) {
        activeVariantId = ""
        activeVariantTrackSeq = -1
        activeVariantUrl = ""
        desiredVariantAudioTrackIndex = -1
        variantOriginalEntry = null
        if (clearDeckOverrides && isPlayerReady()) {
            for (deck in decks) {
                clearAudioTrackOverrides(deck.player)
            }
        }
    }

    private fun applyDspSettingsToDeck(deck: PlaybackDeck) {
        val playingVariant = isTrackVariantActiveForCurrentTrack() && deck === activeDeck
        val customBands = customEqBands
        if (eqPresetName == "custom" && customBands != null) {
            deck.dsp.setCustomEqBands(customBands)
        } else {
            deck.dsp.setPreset(eqPresetName)
        }
        if (spatialEffectId.isNotEmpty() && spatialEffectBytes != null) {
            deck.dsp.setSpatialImpulse(spatialEffectId, spatialEffectBytes, spatialWetMix)
        } else {
            deck.dsp.clearSpatialEffect()
        }
        deck.dsp.setVolumeLeveling(volumeLevelingEnabled)
        deck.dsp.setTargetLufs(volumeTargetLufs)
        deck.dsp.setOutputGainDb(outputGainDb)
    }

    fun setOutputGainDb(gainDb: Double) = mainHandler.post {
        outputGainDb = PureToneDspAudioProcessor.sanitizeOutputGainDb(gainDb)
        if (isPlayerReady()) {
            for (deck in decks) {
                deck.dsp.setOutputGainDb(outputGainDb)
            }
        }
    }

    /**
     * Switches EQ preset smoothly inside [PureToneDspAudioProcessor] using a 35ms dual-bank
     * cosine crossfade in 64-bit Double precision — mathematically zero pops or volume drops.
     */
    fun setEqPreset(preset: String) = mainHandler.post {
        eqPresetName = preset
        customEqBands = if (preset == "custom") customEqBands else null
        if (isPlayerReady()) {
            for (deck in decks) {
                deck.dsp.setPreset(preset)
            }
        }
    }

    fun setEqBands(gainsDb: DoubleArray) = mainHandler.post {
        val copy = gainsDb.copyOf()
        customEqBands = copy
        eqPresetName = if (copy.all { kotlin.math.abs(it) < 0.05 }) "flat" else "custom"
        if (isPlayerReady()) {
            for (deck in decks) {
                deck.dsp.setCustomEqBands(copy)
            }
        }
    }

    fun applySpatialEffectBytes(effectId: String, wavBytes: ByteArray?, wetMix: Double): Boolean {
        spatialEffectId = effectId
        spatialEffectBytes = wavBytes
        spatialWetMix = if (wetMix.isFinite()) wetMix.coerceIn(0.0, 1.0) else 0.85
        var loaded = true
        mainHandler.post {
            if (isPlayerReady()) {
                for (deck in decks) {
                    val ok = deck.dsp.setSpatialImpulse(spatialEffectId, spatialEffectBytes, spatialWetMix)
                    if (!ok) loaded = false
                }
            }
        }
        return loaded
    }

    fun setSpatialWetMix(wetMix: Double) = mainHandler.post {
        spatialWetMix = if (wetMix.isFinite()) wetMix.coerceIn(0.0, 1.0) else 0.85
        if (isPlayerReady()) {
            for (deck in decks) {
                deck.dsp.setSpatialWetMix(spatialWetMix)
            }
        }
    }

    fun clearSpatialEffect() = mainHandler.post {
        spatialEffectId = ""
        spatialEffectBytes = null
        if (isPlayerReady()) {
            for (deck in decks) {
                deck.dsp.clearSpatialEffect()
            }
        }
    }

    /** Legacy no-op shim retained for cached melune-karaoke <3.2.0 plugin safety (local vocal removal removed). */
    fun setVocalRemovalConfig(
        @Suppress("UNUSED_PARAMETER") enabled: Boolean,
        @Suppress("UNUSED_PARAMETER") strength: Double,
        @Suppress("UNUSED_PARAMETER") lowCutHz: Double,
        @Suppress("UNUSED_PARAMETER") highCutHz: Double,
        @Suppress("UNUSED_PARAMETER") bassBoostDb: Double,
    ) {
        // Local time-domain vocal removal has been retired in favor of cloud multi-track stems.
    }

    private fun resolveCurrentTrackKeyInternal(): String {
        val existingKey = if (isPlayerReady()) activeDeck.trackKey else ""
        if (existingKey.isNotBlank()) return existingKey
        val entry = variantOriginalEntry ?: if (isPlayerReady()) activeDeck.currentEntry else null
        return if (entry != null) {
            TrackLoudnessStore.buildTrackKey(
                entry.cacheKey,
                entry.mediaId,
                entry.url,
                entry.metadata.title,
                entry.metadata.artist,
            )
        } else {
            ""
        }
    }

    fun getTrackAcousticProfile(trackKeyOverride: String? = null): TrackAcousticProfile? {
        val cleanOverride = trackKeyOverride?.trim().orEmpty()
        val key = if (cleanOverride.isNotEmpty()) cleanOverride else resolveCurrentTrackKeyInternal()
        if (key.isBlank()) return null
        return loudnessStore.get(key) ?: if (isPlayerReady() && activeDeck.trackKey == key) activeDeck.profile else null
    }

    data class TrackVariantStatusSnapshot(
        val activeVariantId: String,
        val isVariantActive: Boolean,
        val audioTrackIndex: Int,
        val availableAudioTracks: Int,
    )

    fun getTrackVariantStatusSnapshot(): TrackVariantStatusSnapshot {
        val active = isTrackVariantActiveForCurrentTrack()
        val count = if (isPlayerReady()) countAudioTracks(exoPlayer) else 0
        return TrackVariantStatusSnapshot(
            activeVariantId = if (active) activeVariantId else "",
            isVariantActive = active,
            audioTrackIndex = if (active) desiredVariantAudioTrackIndex else -1,
            availableAudioTracks = count,
        )
    }

    fun swapTrackVariantStream(
        url: String,
        headers: Map<String, String>,
        variantId: String,
        audioTrackIndex: Int = -1,
        onComplete: (ok: Boolean, error: String?) -> Unit,
    ) = mainHandler.post {
        if (!isPlayerReady()) {
            onComplete(false, "播放器尚未就绪")
            return@post
        }
        val cleanUrl = url.trim()
        val cleanVariantId = variantId.trim().ifBlank { "accompany" }
        if (cleanUrl.isEmpty()) {
            onComplete(false, "音轨地址无效")
            return@post
        }
        val baseEntry = variantOriginalEntry ?: activeDeck.currentEntry ?: queuedTracks.firstOrNull()
        if (baseEntry == null) {
            onComplete(false, "当前没有正在播放的曲目")
            return@post
        }

        // Fast 0ms track switch when already playing the same multi-track container (e.g. MKV accompany <-> vocal)
        if (isTrackVariantActiveForCurrentTrack() && activeVariantUrl == cleanUrl && audioTrackIndex >= 0) {
            activeVariantId = cleanVariantId
            desiredVariantAudioTrackIndex = audioTrackIndex
            applyDesiredAudioTrackSelection(exoPlayer, audioTrackIndex)
            onComplete(true, null)
            return@post
        }

        variantOriginalEntry = baseEntry
        activeVariantId = cleanVariantId
        activeVariantTrackSeq = currentTrackSeq
        activeVariantUrl = cleanUrl
        desiredVariantAudioTrackIndex = audioTrackIndex

        if (headers.isNotEmpty()) {
            itemHeadersByKey["uri:$cleanUrl"] = HashMap(headers)
        }

        // Cloud accompaniment / magic track already contains separated stems — bypass local vocal DSP
        applyDspSettingsToDeck(activeDeck)

        val posMs = exoPlayer.currentPosition.coerceAtLeast(0L)
        val wasPlaying = exoPlayer.playWhenReady
        val variantItem = buildMediaItem(
            mediaId = "${baseEntry.mediaId}_var_${cleanVariantId}",
            url = cleanUrl,
            meta = baseEntry.metadata,
            artworkBytes = currentArtworkBytes,
            cacheKey = null,
        )

        isExplicitLoading = true
        try {
            cancelFade()
            if (wasPlaying) setActiveDeckRawVolume(0f)
            exoPlayer.setMediaItem(variantItem, posMs)
            applyDesiredAudioTrackSelection(exoPlayer, audioTrackIndex)
            exoPlayer.prepare()
            exoPlayer.playWhenReady = wasPlaying
            if (wasPlaying) {
                animateVolume(0f, targetVolume, 120L)
            } else {
                setActiveDeckRawVolume(targetVolume)
            }
        } finally {
            isExplicitLoading = false
        }
        emitLoudnessTelemetry(activeDeck.dsp)
        onComplete(true, null)
    }

    fun selectVariantAudioTrack(
        audioTrackIndex: Int,
        variantId: String? = null,
        onComplete: (Boolean) -> Unit,
    ) = mainHandler.post {
        if (!isPlayerReady() || !isTrackVariantActiveForCurrentTrack()) {
            onComplete(false)
            return@post
        }
        if (!variantId.isNullOrBlank()) {
            activeVariantId = variantId.trim()
        }
        desiredVariantAudioTrackIndex = audioTrackIndex
        val totalTracks = applyDesiredAudioTrackSelection(exoPlayer, audioTrackIndex)
        onComplete(totalTracks > 0)
    }

    fun restoreOriginalTrackStream(onComplete: (Boolean) -> Unit) = mainHandler.post {
        onComplete(restoreOriginalTrackStreamInternal())
    }

    private fun restoreOriginalTrackStreamInternal(): Boolean {
        val baseEntry = variantOriginalEntry ?: run {
            resetTrackVariantStateForNewTrack()
            return false
        }
        activeVariantId = ""
        activeVariantTrackSeq = -1
        activeVariantUrl = ""
        desiredVariantAudioTrackIndex = -1
        variantOriginalEntry = null
        if (!isPlayerReady()) return false

        val posMs = exoPlayer.currentPosition.coerceAtLeast(0L)
        val wasPlaying = exoPlayer.playWhenReady

        applyDspSettingsToDeck(activeDeck)
        applyDesiredAudioTrackSelection(exoPlayer, -1)

        val origItem = buildMediaItem(
            mediaId = baseEntry.mediaId,
            url = baseEntry.url,
            meta = baseEntry.metadata,
            artworkBytes = currentArtworkBytes,
            cacheKey = baseEntry.cacheKey,
        )
        isExplicitLoading = true
        try {
            cancelFade()
            if (wasPlaying) setActiveDeckRawVolume(0f)
            exoPlayer.setMediaItem(origItem, posMs)
            exoPlayer.prepare()
            exoPlayer.playWhenReady = wasPlaying
            if (wasPlaying) {
                animateVolume(0f, targetVolume, 120L)
            } else {
                setActiveDeckRawVolume(targetVolume)
            }
        } finally {
            isExplicitLoading = false
        }
        emitLoudnessTelemetry(activeDeck.dsp)
        return true
    }

    fun getDspProcessedFrames(): Long {
        return if (isPlayerReady()) activeDeck.dsp.getProcessedFrames() else 0L
    }

    private fun isBluetoothMusicOutputDeviceType(deviceType: Int): Boolean {
        return deviceType == 8 || // AudioDeviceInfo.TYPE_BLUETOOTH_A2DP
            deviceType == 26 ||   // AudioDeviceInfo.TYPE_BLE_HEADSET
            deviceType == 27 ||   // AudioDeviceInfo.TYPE_BLE_SPEAKER
            deviceType == 30      // AudioDeviceInfo.TYPE_BLE_BROADCAST
    }

    @Suppress("DEPRECATION")
    private fun isBluetoothAudioSinkConnected(): Boolean {
        val am = audioManager ?: (getSystemService(Context.AUDIO_SERVICE) as? AudioManager)?.also { audioManager = it }
            ?: return false
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                am.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any { it.isSink && isBluetoothMusicOutputDeviceType(it.type) }
            } else {
                am.isBluetoothA2dpOn
            }
        } catch (_: Exception) {
            false
        }
    }

    fun setNativeLiveLyricSyncEnabled(
        enabled: Boolean,
        preferTitle: Boolean = lockScreenLyricsPreferTitle,
    ) = mainHandler.post {
        lockScreenLyricsEnabled = enabled
        lockScreenLyricsPreferTitle = preferTitle
        val btActive = bluetoothCarLyricsEnabled && isBluetoothAudioSinkConnected()
        val effPlaying = effectiveIsPlaying()
        if (!enabled && !btActive && currentLiveLyric.isNotEmpty()) {
            currentLiveLyric = ""
            colorOsLyricsPublisher?.updateLiveLyric("", isPlaying = effPlaying)
            colorOsLyricsPublisher?.setSubtitleLiveLyricState(
                enabled = false,
                isPlaying = effPlaying,
                preferTitle = preferTitle,
            )
            forceRefreshNotification()
        } else {
            colorOsLyricsPublisher?.setSubtitleLiveLyricState(
                enabled = enabled,
                isPlaying = effPlaying,
                preferTitle = preferTitle,
            )
            if (enabled && isPlayerReady() && desktopLyricTimeline.isNotEmpty()) {
                val pos = exoPlayer.currentPosition.coerceAtLeast(0L)
                syncDesktopLyricFromTimeline(pos, forceNotify = true)
            }
        }
    }

    fun setBluetoothCarLyrics(enabled: Boolean) = mainHandler.post {
        bluetoothCarLyricsEnabled = enabled
        val btActive = enabled && isBluetoothAudioSinkConnected()
        if (!btActive) {
            if (!lockScreenLyricsEnabled && currentLiveLyric.isNotEmpty()) {
                currentLiveLyric = ""
            }
            currentMetadata?.let { applyMetadataToActiveItem(it, currentArtworkBytes) }
        } else if (isPlayerReady() && desktopLyricTimeline.isNotEmpty()) {
            val pos = exoPlayer.currentPosition.coerceAtLeast(0L)
            syncDesktopLyricFromTimeline(pos, forceNotify = true)
        }
    }

    fun setLiveLyric(lyricLine: String) = mainHandler.post {
        val clean = lyricLine.trim()
        val effPlaying = effectiveIsPlaying()
        val btActive = bluetoothCarLyricsEnabled && isBluetoothAudioSinkConnected()
        if (clean == currentLiveLyric) {
            colorOsLyricsPublisher?.updateLiveLyric(clean, isPlaying = effPlaying)
            return@post
        }
        val now = System.currentTimeMillis()
        if (clean.isNotEmpty()) {
            // Allow live lyric metadata updates even when screen-off for Bluetooth AVRCP car/headset displays
            if (now - lastTrackChangedAt < 900L) return@post
            if (now - lastLiveLyricUpdatedAt < 700L) return@post
            lastLiveLyricUpdatedAt = now
        }
        currentLiveLyric = clean
        colorOsLyricsPublisher?.updateLiveLyric(clean, isPlaying = effPlaying)
        if (clean.isEmpty() || btActive || lockScreenLyricsEnabled) {
            currentMetadata?.let { applyMetadataToActiveItem(it, currentArtworkBytes) }
        }
    }

    fun setDesktopLyricsLines(current: String, next: String, translation: String = "") = mainHandler.post {
        val c = current.trim()
        val n = next.trim()
        val tr = translation.trim()
        if (c == desktopLyricCurrent && n == desktopLyricNext && tr == desktopLyricTranslation) return@post
        desktopLyricCurrent = c
        desktopLyricNext = n
        desktopLyricTranslation = tr
        notifyDesktopLyricsListeners()
    }

    fun setDesktopLyricsTimeline(
        lines: List<NativeLyricLine>,
        offsetMs: Long = 0L,
        showTranslation: Boolean = true,
        trackSeq: Int = -1,
    ) = mainHandler.post {
        val sortedLines = lines.sortedBy { it.startMs }
        val nowElapsed = SystemClock.elapsedRealtime()
        val pendingSeq = pendingLoadTrackSeq

        // Ignore stale lyrics from an earlier skipped track so they never clobber a newer track.
        if (trackSeq > 0 && currentTrackSeq > 0 && trackSeq < currentTrackSeq && trackSeq != pendingSeq) {
            return@post
        }

        val effectiveCacheSeq = when {
            trackSeq > 0 -> trackSeq
            pendingSeq > 0 && pendingSeq != currentTrackSeq -> pendingSeq
            else -> -1
        }
        lastSyncedLyricsTrackSeq = effectiveCacheSeq
        lastSyncedLyricsTimeline = sortedLines
        lastSyncedLyricsOffsetMs = offsetMs
        lastSyncedLyricsShowTranslation = showTranslation
        lastSyncedLyricsAtElapsedMs = nowElapsed

        // If lyrics explicitly arrived early for an upcoming track whose loadTrack hasn't run yet,
        // keep them cached so loadTrack/crossfadeToTrack re-applies them immediately on prepare.
        if (trackSeq > 0 && trackSeq != currentTrackSeq) {
            return@post
        }

        desktopLyricTimeline = sortedLines
        desktopLyricOffsetMs = offsetMs
        desktopLyricShowTranslation = showTranslation
        val pos = if (isPlayerReady()) exoPlayer.currentPosition.coerceAtLeast(0L) else lastPlayingPositionMs
        val meta = currentMetadata
        if (desktopLyricTimeline.isEmpty()) {
            desktopLyricCurrent = ""
            desktopLyricNext = ""
            desktopLyricTranslation = ""
            notifyDesktopLyricsListeners()
            return@post
        }
        if (meta != null) {
            publishActiveLyricsTimelineToConsumers(meta, pos, forceNotify = true)
        } else {
            syncDesktopLyricFromTimeline(pos, forceNotify = true)
            if (isCurrentlyActive()) {
                ensureTimeTickerRunning(immediate = true)
            }
        }
    }

    private fun syncDesktopLyricFromTimeline(posMs: Long, forceNotify: Boolean = false) {
        val timeline = desktopLyricTimeline
        if (timeline.isEmpty()) return
        val (c, n, tr) = resolveDesktopLyricsFromTimeline(
            lines = timeline,
            positionMs = posMs,
            offsetMs = desktopLyricOffsetMs,
            showTranslation = desktopLyricShowTranslation,
        )
        if (!forceNotify &&
            c == desktopLyricCurrent &&
            n == desktopLyricNext &&
            tr == desktopLyricTranslation
        ) {
            return
        }
        desktopLyricCurrent = c
        desktopLyricNext = n
        desktopLyricTranslation = tr
        if (isScreenOn) {
            notifyDesktopLyricsListeners()
        }
        val activeLineDurationMs = ExternalLyricsBridge.resolveActiveLineDurationMs(
            lines = timeline,
            positionMs = posMs,
            offsetMs = desktopLyricOffsetMs,
        )
        externalLyricsBridge?.onActiveLyricLineChanged(
            lineText = c,
            lineDurationMs = activeLineDurationMs,
            isPlaying = effectiveIsPlaying(),
        )
        val btLyricsActive = bluetoothCarLyricsEnabled && isBluetoothAudioSinkConnected()
        if ((lockScreenLyricsEnabled || btLyricsActive) && c.isNotBlank() && c != currentLiveLyric) {
            val now = System.currentTimeMillis()
            if (forceNotify || (now - lastTrackChangedAt >= 900L && now - lastLiveLyricUpdatedAt >= 700L)) {
                lastLiveLyricUpdatedAt = now
                currentLiveLyric = c
                colorOsLyricsPublisher?.updateLiveLyric(c, isPlaying = effectiveIsPlaying())
                if (btLyricsActive) {
                    currentMetadata?.let { applyMetadataToActiveItem(it, currentArtworkBytes) }
                } else {
                    // Non-intrusive refresh: updates Android 16 shortCriticalText & Flyme/HyperOS tickerText
                    // without replacing MediaItem or resetting OEM progress bar interpolation.
                    forceRefreshNotification()
                }
            }
        }
    }

    fun updateMetadata(metadata: TrackMetadataPayload) {
        mainHandler.post {
            currentMetadata = metadata
            applyMetadataToActiveItem(metadata, currentArtworkBytes)
            syncWidgetState()
            if (!metadata.coverUrl.isNullOrBlank() && currentArtworkBytes == null) {
                fetchAndApplyArtwork(metadata.coverUrl, currentTrackSeq, metadata)
            }
        }
    }

    private fun applyMetadataToActiveItem(meta: TrackMetadataPayload, artworkBytes: ByteArray?) {
        if (!isPlayerReady()) return
        val idx = exoPlayer.currentMediaItemIndex
        val currentItem = exoPlayer.currentMediaItem ?: return
        val updated = currentItem.buildUpon()
            .setMediaMetadata(buildMediaMetadata(meta, artworkBytes))
            .build()
        isExplicitLoading = true
        try {
            exoPlayer.replaceMediaItem(idx, updated)
        } finally {
            isExplicitLoading = false
        }
        val effectiveDur = exoPlayer.duration.takeIf { it != C.TIME_UNSET && it > 0L } ?: meta.durationMs
        if (effectiveDur > 0L) {
            colorOsLyricsPublisher?.updateTrackDuration(effectiveDur)
        }
        forceRefreshNotification()
    }

    fun handleWidgetTogglePlay() {
        mainHandler.post {
            if (castModeActive) {
                if (isCastPlaying()) pause() else play()
                return@post
            }
            if (!isPlayerReady() || exoPlayer.currentMediaItem == null) {
                bridgeListener?.onMediaCommand("play", null)
                return@post
            }
            if (exoPlayer.isPlaying) {
                pause()
                bridgeListener?.onMediaCommand("pause", null)
            } else {
                play()
                bridgeListener?.onMediaCommand("play", null)
            }
        }
    }

    fun handleWidgetNext() {
        mainHandler.post { handleSkipNextNative() }
    }

    fun handleWidgetPrev() {
        mainHandler.post { handleSkipPreviousNative() }
    }

    fun cyclePlayModeFromController() {
        mainHandler.post {
            val nextMode = when (currentPlayMode) {
                "sequence", "fm" -> "shuffle"
                "shuffle" -> "repeat-one"
                else -> "sequence"
            }
            currentPlayMode = nextMode
            if (isPlayerReady()) {
                exoPlayer.repeatMode = if (nextMode == "repeat-one") Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
                applyUpcomingQueuePlan()
            }
            refreshCustomNotificationButtons()
            bridgeListener?.onMediaCommand("cyclePlayMode", null)
        }
    }

    private fun resolveActiveCatalogIndex(): Int {
        if (nativeQueueCatalog.isEmpty()) return -1
        if (nativeQueueCursor in nativeQueueCatalog.indices) return nativeQueueCursor
        val cur = queuedTracks.firstOrNull()
        if (cur != null) {
            if (cur.queueIndex in nativeQueueCatalog.indices) return cur.queueIndex
            val byHash = nativeQueueCatalog.indexOfFirst {
                (cur.hash.isNotBlank() && it.hash.equals(cur.hash, ignoreCase = true)) ||
                    (cur.songId.isNotBlank() && it.id == cur.songId)
            }
            if (byHash >= 0) return byHash
        }
        return 0
    }

    private fun handleSkipNextNative() {
        acquireBriefTransitionWakeLock()
        if (castModeActive) {
            bridgeListener?.onMediaCommand("next", null)
            return
        }
        if (!isPlayerReady()) {
            bridgeListener?.onMediaCommand("next", null)
            return
        }
        if (exoPlayer.repeatMode != Player.REPEAT_MODE_ONE && exoPlayer.hasNextMediaItem()) {
            exoPlayer.seekToNextMediaItem()
            requestServiceAudioFocus()
            acquireContinuousPlaybackLocks()
            exoPlayer.play()
            return
        }
        if (exoPlayer.repeatMode != Player.REPEAT_MODE_ONE && advanceToQueuedNextNative(preferCrossfade = true)) {
            return
        }
        // Autonomous native catalog skip for locked-screen / HyperOS 4 / Bluetooth controls when WebView is frozen
        if (nativeQueueCatalog.size > 1) {
            val curIdx = resolveActiveCatalogIndex()
            val targetIdx = resolveNativeCatalogSkipIndex(curIdx, nativeQueueCatalog.size, delta = 1, playMode = currentPlayMode)
            val targetTrack = nativeQueueCatalog.getOrNull(targetIdx)
            if (targetTrack != null) {
                queuedTracks.firstOrNull()?.let { pushPreviousTrackHistory(previousTracksHistory, it) }
                nativeQueueCursor = targetIdx
                launchNativePlayCatalogTrack(targetTrack, targetIdx, resumePosMs = 0L, isRecovery = false)
                return
            }
        }
        bridgeListener?.onMediaCommand("next", null)
    }

    /**
     * Advances to `queuedTracks[1]` natively even if standbyDeck wasn't ready, crossfade was still in
     * progress, or dual-deck hit EOF cleanly in Doze while WebView JS was frozen.
     */
    private fun advanceToQueuedNextNative(preferCrossfade: Boolean): Boolean {
        if (!isPlayerReady() || queuedTracks.size < 2) return false
        val nextValidIdx = pickNextValidQueuedIndex(queuedTracks)
        if (nextValidIdx < 1 || nextValidIdx >= queuedTracks.size) return false
        val nextEntry = queuedTracks[nextValidIdx]

        val standbyEntry = standbyDeck.currentEntry
        if (preferCrossfade &&
            nextValidIdx == 1 &&
            isDualDeckOverlapMode() &&
            fadeRunnable == null &&
            fadingOutDeckIndex < 0 &&
            standbyEntry != null &&
            standbyEntry.mediaId == nextEntry.mediaId &&
            standbyDeck.player.currentMediaItem != null &&
            standbyDeck.player.playbackState == Player.STATE_READY
        ) {
            val manualDur = resolveManualCrossfadeDurationMs(transitionMode)
            val quickPlan = AutoTransitionPlan(
                shouldOverlap = true,
                cueLeadMs = manualDur,
                fadeDurationMs = manualDur,
                incomingStartPosMs = 0L,
                outgoingTargetSpeed = currentBaseSpeed,
            )
            triggerAutoDualDeckCrossfade(standbyEntry, quickPlan)
            return true
        }

        val poppedCurrent = queuedTracks.first()
        pushPreviousTrackHistory(previousTracksHistory, poppedCurrent)
        val trailingEntries = if (nextValidIdx + 1 < queuedTracks.size) {
            queuedTracks.subList(nextValidIdx + 1, queuedTracks.size).toList()
        } else {
            emptyList()
        }
        commitNativeDirectEntry(targetEntry = nextEntry, trailingEntries = trailingEntries)
        return true
    }

    private fun handleSkipPreviousNative() {
        acquireBriefTransitionWakeLock()
        if (castModeActive) {
            bridgeListener?.onMediaCommand("previous", null)
            return
        }
        val prevEntry = popPreviousTrackHistory(previousTracksHistory)
        if (prevEntry != null && isPlayerReady() && prevEntry.url.isNotBlank()) {
            commitNativePreviousTrack(prevEntry)
            return
        }
        // Autonomous native catalog previous-track skip for HyperOS 4 / Bluetooth controls while locked
        if (nativeQueueCatalog.size > 1) {
            val curIdx = resolveActiveCatalogIndex()
            val targetIdx = resolveNativeCatalogSkipIndex(curIdx, nativeQueueCatalog.size, delta = -1, playMode = currentPlayMode)
            val targetTrack = nativeQueueCatalog.getOrNull(targetIdx)
            if (targetTrack != null) {
                nativeQueueCursor = targetIdx
                launchNativePlayCatalogTrack(targetTrack, targetIdx, resumePosMs = 0L, isRecovery = false)
                return
            }
        }
        bridgeListener?.onMediaCommand("previous", null)
    }

    private fun commitNativePreviousTrack(prev: QueuedTrackEntry) {
        val currentTail = queuedTracks.filter { it.queueIndex != prev.queueIndex || it.url != prev.url }
        commitNativeDirectEntry(targetEntry = prev, trailingEntries = currentTail)
    }

    private fun commitNativeDirectEntry(
        targetEntry: QueuedTrackEntry,
        trailingEntries: List<QueuedTrackEntry>,
    ) {
        cancelFade()
        cancelRetry()
        cancelRecoveryFallback()
        cleanupFadingOutDeck()
        resetTrackVariantStateForNewTrack(clearDeckOverrides = false)
        persistActiveIntegratedLoudnessIfReady()

        retriedCurrentError = false
        isolatedUpcomingForSeq = -1
        recoveredPrematureEofForSeq = -1
        checkedShortTrialForSeq = -1
        proactiveLookaheadForSeq = -1
        proactiveLookaheadJob?.cancel()
        clearSeekFallbackState(deleteFile = true)
        isCurrentLoadRecovery = false
        lastPlayingPositionMs = 0L
        lastKnownStreamDurationMs = 0L
        originalCatalogDurationMs = targetEntry.metadata.durationMs.coerceAtLeast(0L)
        currentTrackSeq += 1
        val newSeq = currentTrackSeq
        lastTrackChangedAt = System.currentTimeMillis()
        currentMetadata = targetEntry.metadata
        currentLiveLyric = ""
        desktopLyricCurrent = ""
        desktopLyricNext = ""
        desktopLyricTranslation = ""
        desktopLyricTimeline = emptyList()
        lastLiveLyricUpdatedAt = 0L
        colorOsLyricsPublisher?.onTrackChanged(
            title = targetEntry.metadata.title,
            artist = targetEntry.metadata.artist,
            album = targetEntry.metadata.album,
            songId = newSeq.toString(),
            durationMs = targetEntry.metadata.durationMs,
            coverUrl = targetEntry.metadata.coverUrl,
            isFavorite = isCurrentFavorite,
        )
        externalLyricsBridge?.onTrackChanged()
        val cachedBytes = seedArtworkFromMemoryCache(targetEntry.metadata.coverUrl)

        val freshMediaId = makeUniqueMediaId(newSeq, targetEntry.queueIndex, targetEntry.metadata)
        val restoredEntry = targetEntry.copy(mediaId = freshMediaId)
        queuedTracks.clear()
        queuedTracks.add(restoredEntry)
        queuedTracks.addAll(trailingEntries)
        rebuildItemHeaderRegistry()

        activeDeck.currentEntry = restoredEntry
        val prevKey = TrackLoudnessStore.buildTrackKey(
            restoredEntry.cacheKey, freshMediaId, restoredEntry.url,
            restoredEntry.metadata.title, restoredEntry.metadata.artist,
        )
        activeDeck.trackKey = prevKey
        val cachedPrev = loudnessStore.get(prevKey)
        activeDeck.profile = cachedPrev
        applyTrackVariantStateFromEntry(restoredEntry, newSeq, exoPlayer)
        activeDeck.dsp.seedKnownTrackLoudness(cachedPrev?.measuredLufs)

        isExplicitLoading = true
        try {
            val item = buildMediaItem(restoredEntry.mediaId, restoredEntry.url, restoredEntry.metadata, cachedBytes, restoredEntry.cacheKey)
            setActiveDeckRawVolume(0f)
            exoPlayer.playbackParameters = PlaybackParameters(currentBaseSpeed)
            exoPlayer.repeatMode = if (currentPlayMode == "repeat-one") Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
            exoPlayer.setMediaItem(item, 0L)
            requestServiceAudioFocus()
            acquireContinuousPlaybackLocks()
            exoPlayer.prepare()
            exoPlayer.playWhenReady = true
            ensureTimeTickerRunning()
            animateVolume(0f, targetVolume, 220L)
        } finally {
            isExplicitLoading = false
        }

        applyUpcomingQueuePlan()
        forceRefreshNotification()
        syncWidgetState()
        emitLoudnessTelemetry(activeDeck.dsp)
        if (cachedBytes == null && !targetEntry.metadata.coverUrl.isNullOrBlank()) {
            fetchAndApplyArtwork(targetEntry.metadata.coverUrl, newSeq, targetEntry.metadata)
        }
        bridgeListener?.onNativeTrackAdvanced(targetEntry.queueIndex, newSeq)
    }

    fun handleWidgetToggleFav() {
        mainHandler.post {
            isCurrentFavorite = !isCurrentFavorite
            refreshCustomNotificationButtons()
            currentMetadata?.let { applyMetadataToActiveItem(it, currentArtworkBytes) }
            syncWidgetState()
            bridgeListener?.onMediaCommand("toggleFavorite", null)
        }
    }

    private fun syncWidgetState() {
        val meta = currentMetadata
        val playing = effectiveIsPlaying()
        PureToneWidgetProvider.updateAll(
            context = this,
            title = meta?.title ?: getString(R.string.app_name),
            artist = meta?.artist ?: getString(R.string.widget_idle_subtitle),
            isPlaying = playing,
            artwork = currentArtworkBitmap,
            accentColor = currentAccentColor,
            isFavorite = isCurrentFavorite,
        )
        notifyDesktopLyricsListeners()
    }

    fun buildDesktopLyricsSnapshot(): DesktopLyricsSnapshot {
        val meta = currentMetadata
        return DesktopLyricsSnapshot(
            title = meta?.title ?: getString(R.string.app_name),
            artist = meta?.artist ?: "",
            isPlaying = effectiveIsPlaying(),
            accentColor = currentAccentColor,
            lyricCurrent = desktopLyricCurrent,
            lyricNext = desktopLyricNext,
            lyricTranslation = desktopLyricTranslation,
        )
    }

    private fun notifyDesktopLyricsListeners() {
        if (desktopLyricsListeners.isEmpty()) return
        val snap = buildDesktopLyricsSnapshot()
        for (listener in desktopLyricsListeners) {
            listener.onDesktopLyricsStateChanged(snap)
        }
    }

    fun snapshotState(): Map<String, Any> {
        val castState = if (castModeActive) dlnaCastController?.currentState?.takeIf { it.casting } else null
        val isPlaying = if (castState != null) castState.phase == DlnaPhase.PLAYING else effectiveIsPlaying()
        val isBuffering = if (castState != null) {
            castState.phase == DlnaPhase.CONNECTING || castState.phase == DlnaPhase.BUFFERING
        } else if (isPlayerReady()) {
            exoPlayer.playbackState == Player.STATE_BUFFERING
        } else {
            false
        }
        val pos = if (castState != null) {
            castState.positionMs.coerceAtLeast(0L)
        } else if (isPlayerReady()) {
            exoPlayer.currentPosition.coerceAtLeast(0L)
        } else {
            0L
        }
        val dur = if (castState != null) {
            castState.durationMs.takeIf { it > 0L } ?: (currentMetadata?.durationMs ?: 0L)
        } else if (isPlayerReady()) {
            exoPlayer.duration.takeIf { it != C.TIME_UNSET && it > 0L } ?: (currentMetadata?.durationMs ?: 0L)
        } else {
            0L
        }
        val activeEntry = queuedTracks.firstOrNull().takeIf { castState == null }
        val curQueueIdx = activeEntry?.queueIndex?.takeIf { it >= 0 } ?: nativeQueueCursor
        val curSongId = (castState?.songId ?: activeEntry?.songId).orEmpty().ifBlank {
            nativeQueueCatalog.getOrNull(curQueueIdx)?.id.orEmpty()
        }
        return mapOf(
            "isPlaying" to isPlaying,
            "isBuffering" to isBuffering,
            "currentTimeMs" to pos,
            "durationMs" to dur,
            "volume" to targetVolume.toDouble(),
            "speed" to (if (isPlayerReady()) exoPlayer.playbackParameters.speed.toDouble() else 1.0),
            "repeatOne" to (if (isPlayerReady()) exoPlayer.repeatMode == Player.REPEAT_MODE_ONE else false),
            "trackSeq" to currentTrackSeq,
            "currentQueueIndex" to curQueueIdx,
            "currentSongId" to curSongId,
            "hasNativeAppendedFmTracks" to nativeAppendedFmTracks.isNotEmpty(),
        )
    }

    fun getLivePlaybackSnapshot(): Map<String, Any> {
        val castState = if (castModeActive) dlnaCastController?.currentState?.takeIf { it.casting } else null
        val isPlaying = if (castState != null) castState.phase == DlnaPhase.PLAYING else effectiveIsPlaying()
        val isBuffering = if (castState != null) {
            castState.phase == DlnaPhase.CONNECTING || castState.phase == DlnaPhase.BUFFERING
        } else if (isPlayerReady()) {
            exoPlayer.playbackState == Player.STATE_BUFFERING
        } else {
            false
        }
        val pos = if (castState != null) {
            castState.positionMs.coerceAtLeast(0L)
        } else if (isPlayerReady()) {
            exoPlayer.currentPosition.coerceAtLeast(0L)
        } else {
            lastPlayingPositionMs.coerceAtLeast(0L)
        }
        val dur = if (castState != null) {
            castState.durationMs.takeIf { it > 0L } ?: (currentMetadata?.durationMs ?: 0L)
        } else if (isPlayerReady()) {
            exoPlayer.duration.takeIf { it != C.TIME_UNSET && it > 0L } ?: (currentMetadata?.durationMs ?: 0L)
        } else {
            currentMetadata?.durationMs ?: 0L
        }
        val activeEntry = queuedTracks.firstOrNull().takeIf { castState == null }
        val curQueueIdx = activeEntry?.queueIndex?.takeIf { it >= 0 } ?: nativeQueueCursor
        val catalogTrack = nativeQueueCatalog.getOrNull(curQueueIdx)
        val meta = currentMetadata ?: activeEntry?.metadata ?: catalogTrack?.toMetadataPayload()
        val title = castState?.title?.ifBlank { null } ?: meta?.title.orEmpty()
        val artist = castState?.artist?.ifBlank { null } ?: meta?.artist.orEmpty()
        val album = castState?.album?.ifBlank { null } ?: meta?.album.orEmpty()
        val coverUrl = castState?.coverUrl?.ifBlank { null } ?: meta?.coverUrl.orEmpty()
        val songId = (castState?.songId?.ifBlank { null }
            ?: activeEntry?.songId?.ifBlank { null }
            ?: catalogTrack?.id).orEmpty()
        val hash = (activeEntry?.hash?.ifBlank { null } ?: catalogTrack?.hash).orEmpty()
        val hasActiveMedia = isPlaying ||
            castState != null ||
            currentMetadata != null ||
            (isPlayerReady() && exoPlayer.currentMediaItem != null)
        return mapOf(
            "active" to hasActiveMedia,
            "isPlaying" to isPlaying,
            "isBuffering" to isBuffering,
            "isCasting" to (castState != null),
            "positionMs" to pos,
            "durationMs" to dur,
            "title" to title,
            "artist" to artist,
            "album" to album,
            "coverUrl" to coverUrl,
            "songId" to songId,
            "hash" to hash,
            "queueIndex" to curQueueIdx,
            "trackSeq" to currentTrackSeq,
        )
    }

    fun getLiveDiagnosticsMetadata(): Map<String, Any> {
        return mapOf(
            "isScreenOn" to isScreenOn,
            "isAppInForeground" to isAppInForeground,
            "dualDeckActive" to isDualDeckOverlapMode(),
            "catalogSize" to nativeQueueCatalog.size,
            "queuedCount" to queuedTracks.size,
            "hasNativeSession" to nativeSession.hasValidDeviceIdentity(),
            "playMode" to currentPlayMode,
            "transitionMode" to transitionMode,
            "isPlaying" to effectiveIsPlaying(),
        )
    }

    private fun makeUniqueMediaId(seq: Int, queueIndex: Int, meta: TrackMetadataPayload): String {
        return "pt_${seq}_${queueIndex}_${meta.title.hashCode()}_${meta.artist.hashCode()}"
    }

    private fun buildMediaMetadata(meta: TrackMetadataPayload, artworkBytes: ByteArray?): MediaMetadata {
        val btAvrcpTitleLyric = bluetoothCarLyricsEnabled &&
            isBluetoothAudioSinkConnected() &&
            currentLiveLyric.isNotBlank() &&
            effectiveIsPlaying()
        val resolvedTitle = if (btAvrcpTitleLyric) currentLiveLyric else meta.title
        val artistSubtitle = when {
            btAvrcpTitleLyric -> if (meta.artist.isNotBlank()) "${meta.title} - ${meta.artist}" else meta.title
            else -> meta.artist
        }
        val resolvedDurationMs = meta.durationMs.takeIf { it > 0L }
            ?: lastKnownStreamDurationMs.takeIf { it > 0L }
            ?: 0L
        val normalizedArtUri = ColorOsLyricsPublisher.normalizeArtworkUriForMediaSession(meta.coverUrl)
        val lrcWhole = formatTimelineToLrc(desktopLyricTimeline, desktopLyricOffsetMs)
        return MediaMetadata.Builder()
            .setTitle(resolvedTitle)
            .setDisplayTitle(resolvedTitle)
            .setArtist(artistSubtitle)
            .setSubtitle(artistSubtitle.ifBlank { meta.album })
            .setAlbumTitle(meta.album)
            .setDescription(meta.album.ifBlank { artistSubtitle })
            .setMediaType(MediaMetadata.MEDIA_TYPE_MUSIC)
            .setUserRating(HeartRating(isCurrentFavorite))
            .setOverallRating(HeartRating(isCurrentFavorite))
            .apply {
                if (resolvedDurationMs > 0L) {
                    setDurationMs(resolvedDurationMs)
                }
                if (!normalizedArtUri.isNullOrEmpty()) {
                    setArtworkUri(Uri.parse(normalizedArtUri))
                }
                if (artworkBytes != null && artworkBytes.isNotEmpty()) {
                    setArtworkData(artworkBytes, MediaMetadata.PICTURE_TYPE_FRONT_COVER)
                }
                val extras = Bundle().apply {
                    putLong(
                        ColorOsLyricsPublisher.VIVO_SUPPORT_EVENT_KEY,
                        ColorOsLyricsPublisher.VIVO_SUPPORT_EVENT_ALL,
                    )
                    if (currentLiveLyric.isNotBlank() && btAvrcpTitleLyric) {
                        putString("com.android.bluetooth.avrcp.LYRIC", currentLiveLyric)
                    }
                    if (lrcWhole.isNotBlank()) {
                        putString("android.media.metadata.LYRIC", lrcWhole)
                        putString("ucar.media.metadata.LYRICS_WHOLE", lrcWhole)
                        putLong("ucar.media.metadata.LYRICS_STATUS", 0L)
                        putString("ucar.media.metadata.UCAR_TITLE", meta.title)
                        putString("ucar.media.metadata.UCAR_ARTIST", meta.artist)
                        val lyricJson = org.json.JSONObject()
                            .put("songName", meta.title)
                            .put("artist", meta.artist)
                            .put("songId", currentTrackSeq.toString())
                            .put("lyricType", 0)
                            .put("lyric", lrcWhole)
                            .put("noLyric", false)
                            .toString()
                        putString(ColorOsLyricsPublisher.LYRIC_INFO_KEY, lyricJson)
                    }
                }
                setExtras(extras)
            }
            .build()
    }

    private fun buildMediaItem(
        mediaId: String,
        url: String,
        meta: TrackMetadataPayload,
        artworkBytes: ByteArray?,
        cacheKey: String?,
    ): MediaItem {
        return MediaItem.Builder()
            .setMediaId(mediaId)
            .setUri(Uri.parse(url))
            .setMediaMetadata(buildMediaMetadata(meta, artworkBytes))
            .apply {
                if (!cacheKey.isNullOrBlank()) {
                    setCustomCacheKey(cacheKey)
                }
            }
            .build()
    }

    private fun normalizeArtworkUrl(coverUrl: String?): String {
        val raw = coverUrl?.trim().orEmpty()
        if (raw.isEmpty()) return ""
        return raw.replace("/240/", "/640/").replace("/400/", "/640/")
    }

    private fun seedArtworkFromMemoryCache(coverUrl: String?): ByteArray? {
        val hdUrl = normalizeArtworkUrl(coverUrl)
        val cached = if (hdUrl.isNotEmpty()) artworkMemoryCache.get(hdUrl) else null
        return if (cached != null) {
            currentArtworkBytes = cached.bytes
            currentArtworkBitmap = cached.bitmap
            currentAccentColor = cached.accentColor
            cached.bytes
        } else {
            currentArtworkBytes = null
            currentArtworkBitmap = null
            currentAccentColor = DEFAULT_NOTIFICATION_ACCENT
            null
        }
    }

    private fun loadAndCacheArtworkSync(hdUrl: String): CachedArtwork? {
        if (hdUrl.isEmpty()) return null
        artworkMemoryCache.get(hdUrl)?.let { return it }
        return try {
            val localFile = resolveLocalArtworkFile(hdUrl)
            val bytes = if (localFile != null && localFile.isFile) {
                localFile.readBytes().takeIf { it.isNotEmpty() && it.size <= 4 * 1024 * 1024 }
            } else {
                val req = Request.Builder().url(hdUrl).build()
                okHttpClient.newCall(req).execute().use { res ->
                    if (!res.isSuccessful) null
                    else res.body?.bytes()?.takeIf { it.isNotEmpty() && it.size <= 4 * 1024 * 1024 }
                }
            } ?: return null

            val bmp = try {
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
            } catch (_: Exception) {
                null
            }
            val safeBytes = bmp?.let { compressArtworkForMediaSession(it) } ?: bytes
            val accent = bmp?.let { extractAccentColorFromBitmap(it) } ?: DEFAULT_NOTIFICATION_ACCENT
            CachedArtwork(safeBytes, bmp, accent).also { artworkMemoryCache.put(hdUrl, it) }
        } catch (_: Exception) {
            null
        }
    }

    private fun resolveLocalArtworkFile(url: String): File? {
        if (url.startsWith("/")) return File(url)
        if (url.startsWith("file://", ignoreCase = true)) {
            return File(Uri.parse(url).path ?: return null)
        }
        val capMarker = "/_capacitor_file_"
        val capIdx = url.indexOf(capMarker)
        if (capIdx >= 0) {
            val path = Uri.decode(url.substring(capIdx + capMarker.length))
            if (path.startsWith("/")) return File(path)
        }
        return null
    }

    private fun prewarmUpcomingArtworks(entries: List<QueuedTrackEntry>) {
        if (entries.isEmpty()) return
        val urls = entries.take(5).map { normalizeArtworkUrl(it.metadata.coverUrl) }.filter { it.isNotEmpty() }.distinct()
        for (hdUrl in urls) {
            if (artworkMemoryCache.get(hdUrl) != null) continue
            if (!artworkInFlight.add(hdUrl)) continue
            serviceScope.launch {
                try {
                    loadAndCacheArtworkSync(hdUrl)
                } finally {
                    artworkInFlight.remove(hdUrl)
                }
            }
        }
    }

    private fun fetchAndApplyArtwork(coverUrl: String, trackSeq: Int, meta: TrackMetadataPayload) {
        val hdUrl = normalizeArtworkUrl(coverUrl)
        if (hdUrl.isEmpty()) return
        artworkMemoryCache.get(hdUrl)?.let { cached ->
            mainHandler.post {
                if (trackSeq != currentTrackSeq || !isPlayerReady()) return@post
                currentArtworkBytes = cached.bytes
                currentArtworkBitmap = cached.bitmap
                currentAccentColor = cached.accentColor
                val activeMeta = currentMetadata ?: meta
                applyMetadataToActiveItem(activeMeta, cached.bytes)
                syncWidgetState()
            }
            return
        }
        serviceScope.launch {
            try {
                val cached = loadAndCacheArtworkSync(hdUrl) ?: return@launch
                mainHandler.post {
                    if (trackSeq != currentTrackSeq || !isPlayerReady()) return@post
                    currentArtworkBytes = cached.bytes
                    currentArtworkBitmap = cached.bitmap
                    currentAccentColor = cached.accentColor
                    val activeMeta = currentMetadata ?: meta
                    applyMetadataToActiveItem(activeMeta, cached.bytes)
                    syncWidgetState()
                }
            } catch (_: Exception) {
                // Non-fatal
            }
        }
    }

    data class AutoTransitionPlan(
        val shouldOverlap: Boolean,
        val cueLeadMs: Long,
        val fadeDurationMs: Long,
        val incomingStartPosMs: Long,
        val outgoingTargetSpeed: Float,
    )

    companion object {
        const val MEDIA_CHANNEL_ID = "puretone_media_playback_v2"
        val LEGACY_NOTIFICATION_CHANNELS = listOf(
            "puretone_media_playback",
            "melune_live_island_v1",
            "melune_live_island_v2",
            "puretone_daily_vip_reminder",
        )
        const val DEFAULT_MANUAL_CROSSFADE_MS = 650L
        const val MEDIA_SESSION_ARTWORK_MAX_EDGE_PX = 640
        const val MEDIA_SESSION_ARTWORK_MAX_BYTES = 180 * 1024

        fun resolveHeartRatingFavorite(rating: Rating, currentFavorite: Boolean): Boolean {
            return if (rating is HeartRating) {
                if (rating.isRated) rating.isHeart else !currentFavorite
            } else {
                !currentFavorite
            }
        }

        fun computeMediaSessionArtworkTargetSize(
            width: Int,
            height: Int,
            maxEdgePx: Int = MEDIA_SESSION_ARTWORK_MAX_EDGE_PX,
        ): Pair<Int, Int> {
            val safeMax = maxEdgePx.coerceIn(128, 1024)
            val squareEdge = min(width, height).coerceAtLeast(1)
            val target = min(squareEdge, safeMax)
            return target to target
        }

        /**
         * Center-crops artwork to a clean 1:1 square (`<= 640x640`) and JPEG-compresses it under
         * `180 KB` so Android Binder IPC never drops album art or ambient glow data on OEM SystemUI
         * media cards (OriginOS / ColorOS / HyperOS / OneUI / Pixel).
         */
        fun compressArtworkForMediaSession(
            bitmap: Bitmap,
            maxEdgePx: Int = MEDIA_SESSION_ARTWORK_MAX_EDGE_PX,
        ): ByteArray? {
            return try {
                val srcW = bitmap.width
                val srcH = bitmap.height
                if (srcW <= 0 || srcH <= 0) return null
                val squareEdge = min(srcW, srcH)
                val x = (srcW - squareEdge) / 2
                val y = (srcH - squareEdge) / 2
                val cropped = if (srcW != srcH) {
                    Bitmap.createBitmap(bitmap, x, y, squareEdge, squareEdge)
                } else {
                    bitmap
                }
                val (targetW, targetH) = computeMediaSessionArtworkTargetSize(srcW, srcH, maxEdgePx)
                val scaled = if (cropped.width > targetW || cropped.height > targetH) {
                    Bitmap.createScaledBitmap(cropped, targetW, targetH, true)
                } else {
                    cropped
                }
                try {
                    val out = ByteArrayOutputStream()
                    scaled.compress(Bitmap.CompressFormat.JPEG, 86, out)
                    if (out.size() > MEDIA_SESSION_ARTWORK_MAX_BYTES) {
                        out.reset()
                        scaled.compress(Bitmap.CompressFormat.JPEG, 72, out)
                    }
                    out.toByteArray().takeIf { it.isNotEmpty() }
                } finally {
                    if (scaled !== cropped && scaled !== bitmap) scaled.recycle()
                    if (cropped !== bitmap) cropped.recycle()
                }
            } catch (_: Exception) {
                null
            }
        }

        fun createDeckLoadControl(): DefaultLoadControl {
            return DefaultLoadControl.Builder()
                .setBufferDurationsMs(
                    20_000, // minBufferMs: rock-solid mobile buffering
                    30_000, // maxBufferMs: keeps next-track pre-buffering fresher than 50s default
                    1_500,  // bufferForPlaybackMs
                    3_000,  // bufferForPlaybackAfterRebufferMs
                )
                .setBackBuffer(5_000, true)
                .build()
        }

        fun resolveManualCrossfadeDurationMs(mode: String): Long {
            return when (mode.trim().lowercase()) {
                "gapless" -> 260L
                "fade" -> 1300L
                "rhythm", "natural" -> 1700L
                else -> DEFAULT_MANUAL_CROSSFADE_MS
            }
        }
        val DEFAULT_USER_AGENT = "MELUNE-Android/${BuildConfig.VERSION_NAME} (Linux; Android 16)"
        const val RECOVERY_FALLBACK_TIMEOUT_MS = 6_000L
        const val TRIAL_RECOVERY_FALLBACK_TIMEOUT_MS = 3_500L
        const val BACKGROUND_LOCK_GRACE_MS = 45_000L
        const val URL_STALE_TTL_MS = 4 * 60_000L
        const val STANDBY_PREPARE_LEAD_MS = 28_000L
        const val PROACTIVE_LOOKAHEAD_LEAD_MS = 35_000L
        const val START_OF_TRACK_FAILURE_MS = 5_000L
        const val MAX_CONSECUTIVE_NATIVE_SKIPS = 8

        fun shouldRunEofAutonomousFallback(
            isPlaying: Boolean,
            playWhenReady: Boolean,
            playbackState: Int,
        ): Boolean {
            if (isPlaying) return false
            if (playbackState == Player.STATE_ENDED || playbackState == Player.STATE_IDLE) return true
            return !playWhenReady
        }

        fun shouldUseDualDeckOverlap(
            transitionMode: String,
            isAppInForeground: Boolean,
            isScreenOn: Boolean,
        ): Boolean {
            if (!isAppInForeground || !isScreenOn) return false
            return transitionMode == "rhythm" || transitionMode == "natural" || transitionMode == "fade"
        }

        fun computeTickerIntervalMs(
            isActive: Boolean,
            isAppInForeground: Boolean,
            isScreenOn: Boolean,
            hasDesktopLyrics: Boolean,
        ): Long {
            if (!isActive) return 0L
            if (isAppInForeground && isScreenOn) return 160L
            if (isScreenOn && hasDesktopLyrics) return 320L
            return 1_500L
        }

        fun shouldTriggerProactiveNativeLookahead(
            durationMs: Long,
            positionMs: Long,
            queuedCount: Int,
            nextEntryStale: Boolean,
            alreadyTriggeredForSeq: Boolean,
            leadMs: Long = PROACTIVE_LOOKAHEAD_LEAD_MS,
        ): Boolean {
            if (alreadyTriggeredForSeq || durationMs <= 0L) return false
            if (queuedCount >= 2 && !nextEntryStale) return false
            val pos = positionMs.coerceAtLeast(0L)
            val remaining = (durationMs - pos).coerceAtLeast(0L)
            return remaining <= leadMs.coerceAtLeast(10_000L) || (durationMs <= 45_000L && pos >= 3_000L)
        }

        fun setAppInForeground(inForeground: Boolean) {
            activeService?.onAppForegroundChanged(inForeground)
        }

        /**
         * Explicit user-confirmed app exit (e.g. TV Back -> "退出弥音", Issue #104):
         * Immediately stops playback on both decks, clears notifications/locks, and tears down
         * the foreground playback service so audio never lingers in background after explicit exit.
         * (Pressing Home still keeps background playback running normally!)
         */
        fun shutdownForAppExit(context: Context) {
            val svc = activeService
            if (svc != null) {
                svc.mainHandler.post {
                    try {
                        svc.cancelFade()
                        svc.cancelRetry()
                        svc.cancelRecoveryFallback()
                        svc.cancelEofAutonomousFallback()
                        svc.cleanupFadingOutDeck()
                        if (svc.isPlayerReady()) {
                            for (deck in svc.decks) {
                                try {
                                    deck.player.volume = 0f
                                    deck.player.playWhenReady = false
                                    deck.player.pause()
                                    deck.player.stop()
                                    deck.player.clearMediaItems()
                                } catch (_: Exception) {
                                }
                            }
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                            svc.stopForeground(STOP_FOREGROUND_REMOVE)
                        } else {
                            @Suppress("DEPRECATION")
                            svc.stopForeground(true)
                        }
                        svc.stopSelf()
                    } catch (_: Exception) {
                    }
                }
            }
            try {
                context.applicationContext.stopService(
                    Intent(context.applicationContext, EchoPlaybackService::class.java),
                )
            } catch (_: Exception) {
            }
        }
        const val MAX_PRECACHE_TRACK_BYTES = 64L * 1024L * 1024L
        const val LIBRARY_ROOT_ID = "melune_root"
        const val LIBRARY_QUEUE_ID = "melune_queue"
        const val LIBRARY_FAVORITES_ID = "melune_favorites"
        const val LIBRARY_LOCAL_ID = "melune_local"
        const val LIBRARY_FM_ID = "melune_fm"
        const val LIBRARY_DAILY_ID = "melune_daily"
        const val LIBRARY_CLOUD_ID = "melune_cloud"
        const val LIBRARY_HISTORY_ID = "melune_history"
        const val LIBRARY_QUEUE_ITEM_PREFIX = "melune_q_"
        const val LIBRARY_FAV_ITEM_PREFIX = "melune_fav_"
        const val LIBRARY_LOCAL_ITEM_PREFIX = "melune_loc_"
        const val LIBRARY_HISTORY_ITEM_PREFIX = "melune_h_"
        // Fixed browse tree IDs queried by vivo OriginOS Atomic Walkman (com.vivo.musicwidgetmix)
        const val VIVO_CURRENT_LIST_ID = "vivomusicmix_current_list"
        const val VIVO_FAVORITE_LIST_ID = "vivomusicmix_favorite_list"
        const val VIVO_LOCAL_LIST_ID = "vivomusicmix_local_list"

        fun isQueuedEntryStale(
            resolvedAtMs: Long,
            nowMs: Long,
            ttlMs: Long = URL_STALE_TTL_MS,
        ): Boolean {
            if (resolvedAtMs <= 0L) return false
            return (nowMs - resolvedAtMs) >= ttlMs.coerceAtLeast(15_000L)
        }

        fun shouldPrepareStandbyNow(
            durationMs: Long,
            positionMs: Long,
            leadMs: Long = STANDBY_PREPARE_LEAD_MS,
        ): Boolean {
            if (durationMs <= 0L) return false
            val remaining = (durationMs - positionMs.coerceAtLeast(0L)).coerceAtLeast(0L)
            return remaining <= leadMs.coerceAtLeast(5_000L)
        }

        fun isStartOfTrackFailure(
            positionMs: Long,
            thresholdMs: Long = START_OF_TRACK_FAILURE_MS,
        ): Boolean {
            return positionMs.coerceAtLeast(0L) < thresholdMs.coerceAtLeast(1_000L)
        }
        const val DEFAULT_AUDIO_CACHE_MAX_MB = 2048
        const val MAX_AUDIO_CACHE_BYTES = DEFAULT_AUDIO_CACHE_MAX_MB.toLong() * 1024L * 1024L
        private const val CACHE_PREFS_NAME = "melune_cache_prefs"
        private const val KEY_AUDIO_CACHE_MAX_MB = "audio_cache_max_mb"
        const val MAX_PREVIOUS_TRACK_HISTORY = 15
        const val ACTION_TOGGLE_FAVORITE = "com.xhd2005.puretone.ACTION_TOGGLE_FAVORITE"
        const val ACTION_CYCLE_PLAY_MODE = "com.xhd2005.puretone.ACTION_CYCLE_PLAY_MODE"
        const val ACTION_UNLOCK_DESKTOP_LYRICS = "com.xhd2005.puretone.ACTION_UNLOCK_DESKTOP_LYRICS"
        private const val DEFAULT_NOTIFICATION_ACCENT = 0xFF1A2D70.toInt()

        private val desktopLyricsListeners = CopyOnWriteArraySet<DesktopLyricsStateListener>()

        fun addDesktopLyricsListener(listener: DesktopLyricsStateListener) {
            desktopLyricsListeners.add(listener)
        }

        fun removeDesktopLyricsListener(listener: DesktopLyricsStateListener) {
            desktopLyricsListeners.remove(listener)
        }

        fun formatTimelineToLrc(
            lines: List<NativeLyricLine>,
            offsetMs: Long = 0L,
        ): String {
            if (lines.isEmpty()) return ""
            val sb = StringBuilder(lines.size * 32)
            for (line in lines) {
                val text = line.text.trim()
                if (text.isEmpty()) continue
                val t = (line.startMs - offsetMs).coerceAtLeast(0L)
                val min = t / 60_000L
                val sec = (t % 60_000L) / 1000L
                val cs = (t % 1000L) / 10L
                sb.append(String.format(java.util.Locale.US, "[%02d:%02d.%02d]%s\n", min, sec, cs, text))
            }
            return sb.toString().trimEnd()
        }

        fun resolveDesktopLyricsFromTimeline(
            lines: List<NativeLyricLine>,
            positionMs: Long,
            offsetMs: Long = 0L,
            showTranslation: Boolean = true,
        ): Triple<String, String, String> {
            if (lines.isEmpty()) return Triple("", "", "")
            val effectiveMs = (positionMs + offsetMs).coerceAtLeast(0L) + 120L
            var lo = 0
            var hi = lines.size - 1
            var ans = -1
            while (lo <= hi) {
                val mid = (lo + hi) ushr 1
                if (lines[mid].startMs <= effectiveMs) {
                    ans = mid
                    lo = mid + 1
                } else {
                    hi = mid - 1
                }
            }
            val active = if (ans >= 0) lines[ans] else lines[0]
            val next = if (ans >= 0) lines.getOrNull(ans + 1) else lines.getOrNull(1)
            return Triple(
                active.text.trim(),
                next?.text?.trim().orEmpty(),
                if (showTranslation) active.translation.trim() else "",
            )
        }

        fun pushPreviousTrackHistory(
            stack: ArrayDeque<QueuedTrackEntry>,
            entry: QueuedTrackEntry,
            maxSize: Int = MAX_PREVIOUS_TRACK_HISTORY,
        ) {
            if (entry.url.isBlank()) return
            val last = stack.lastOrNull()
            if (last != null && last.queueIndex == entry.queueIndex && last.url == entry.url) {
                return
            }
            stack.addLast(entry)
            while (stack.size > maxSize.coerceAtLeast(1)) {
                stack.removeFirst()
            }
        }

        fun popPreviousTrackHistory(stack: ArrayDeque<QueuedTrackEntry>): QueuedTrackEntry? {
            return if (stack.isEmpty()) null else stack.removeLast()
        }

        fun resolvePlayModeCommandIcon(mode: String): Int {
            return when (mode) {
                "shuffle" -> CommandButton.ICON_SHUFFLE_ON
                "repeat-one" -> CommandButton.ICON_REPEAT_ONE
                else -> CommandButton.ICON_REPEAT_ALL
            }
        }

        fun resolvePlayModeLabel(mode: String): String {
            return when (mode) {
                "shuffle" -> "随机播放"
                "repeat-one" -> "单曲循环"
                "fm" -> "私人电台"
                else -> "列表循环"
            }
        }

        fun isLocalAudioUri(uri: String?): Boolean {
            val clean = uri?.trim().orEmpty()
            return clean.startsWith("content://", ignoreCase = true) ||
                clean.startsWith("file://", ignoreCase = true)
        }

        /**
         * Preserves stable UI playing state during transient seek/rebuffer windows (`STATE_BUFFERING`
         * while `playWhenReady == true` and no audio-focus suppression) so album artwork & transport
         * controls never flash paused or twitch when scrubbing the progress bar.
         */
        fun computeEffectiveIsPlaying(
            isPlaying: Boolean,
            playWhenReady: Boolean,
            playbackState: Int,
            playbackSuppressionReason: Int = Player.PLAYBACK_SUPPRESSION_REASON_NONE,
        ): Boolean {
            if (isPlaying) return true
            return playWhenReady &&
                playbackState == Player.STATE_BUFFERING &&
                playbackSuppressionReason == Player.PLAYBACK_SUPPRESSION_REASON_NONE
        }

        fun resolveRequestHeaders(
            existingHeaders: Map<String, String>,
            itemHeaders: Map<String, String>,
            defaultUserAgent: String = DEFAULT_USER_AGENT,
        ): Map<String, String> {
            val merged = LinkedHashMap<String, String>(existingHeaders)
            for ((k, v) in itemHeaders) {
                if (k.isNotBlank() && v.isNotBlank()) {
                    merged[k] = v
                }
            }
            val hasUa = merged.keys.any { it.equals("User-Agent", ignoreCase = true) }
            if (!hasUa && defaultUserAgent.isNotBlank()) {
                merged["User-Agent"] = defaultUserAgent
            }
            return merged
        }

        /**
         * Determines whether a PlaybackException originated from pre-buffering an upcoming queued
         * track (which typically triggers ~30-50s before track end, right around 4/5 progress)
         * rather than the actively playing track itself.
         */
        fun isUpcomingPreloadError(
            failingUri: String?,
            failingKey: String?,
            activeUri: String?,
            activeKey: String?,
            hasUpcomingItems: Boolean,
            alreadyIsolated: Boolean,
            savedPositionMs: Long,
            knownStreamDurationMs: Long,
        ): Boolean {
            if (!hasUpcomingItems) return false
            val cleanFailKey = failingKey?.trim().orEmpty()
            val cleanActiveKey = activeKey?.trim().orEmpty()
            if (cleanFailKey.isNotEmpty() && cleanActiveKey.isNotEmpty() && cleanFailKey != cleanActiveKey) {
                return true
            }
            val cleanFailUri = failingUri?.trim().orEmpty()
            val cleanActiveUri = activeUri?.trim().orEmpty()
            if (cleanFailUri.isNotEmpty() && cleanActiveUri.isNotEmpty() && cleanFailUri != cleanActiveUri) {
                return true
            }
            // If we have an explicit DataSpec match proving it IS the active track, do NOT misclassify as upcoming
            if ((cleanFailKey.isNotEmpty() && cleanFailKey == cleanActiveKey) ||
                (cleanFailUri.isNotEmpty() && cleanFailUri == cleanActiveUri)
            ) {
                return false
            }
            // No HTTP DataSpec (e.g. ParserException while pre-preparing upcoming MediaItem):
            // isolate upcoming items once if active track was already playing well before its tail.
            if (!alreadyIsolated && savedPositionMs >= 3_000L) {
                if (knownStreamDurationMs <= 0L || savedPositionMs < knownStreamDurationMs - 5_000L) {
                    return true
                }
            }
            return false
        }

        /**
         * Detects 30s/60s VIP trial snippets immediately at STATE_READY when actual stream container
         * duration is drastically shorter than catalog song duration (stopping chorus cut-offs!).
         */
        fun isUnexpectedShortStream(
            actualStreamDurationMs: Long,
            catalogDurationMs: Long,
            alreadyCheckedOrRecovery: Boolean,
        ): Boolean {
            if (alreadyCheckedOrRecovery) return false
            if (catalogDurationMs < 90_000L) return false
            if (actualStreamDurationMs <= 0L) return false
            val diffMs = catalogDurationMs - actualStreamDurationMs
            val ratio = actualStreamDurationMs.toDouble() / catalogDurationMs.toDouble()
            return actualStreamDurationMs <= 75_000L && diffMs >= 30_000L && ratio < 0.70
        }

        fun computeEffectiveEndPositionMs(
            lastPlayingPosMs: Long,
            playerCurrentPosMs: Long,
        ): Long {
            val safeLast = lastPlayingPosMs.coerceAtLeast(0L)
            val safeCur = playerCurrentPosMs.coerceAtLeast(0L)
            return maxOf(safeLast, safeCur)
        }

        fun pickNextValidQueuedIndex(entries: List<QueuedTrackEntry>): Int {
            for (idx in 1 until entries.size) {
                if (entries[idx].url.isNotBlank()) {
                    return idx
                }
            }
            return -1
        }

        /**
         * Detects silently truncated audio streams, corrupt cache spans, or sneaky trial clips
         * that hit EOF suspiciously early (e.g. at chorus ~60s or ~4/5 progress) without error.
         */
        fun shouldTriggerPrematureEndRecovery(
            lastPositionMs: Long,
            knownStreamDurationMs: Long,
            catalogDurationMs: Long = 0L,
            alreadyRecovered: Boolean,
        ): Boolean {
            if (alreadyRecovered) return false
            if (lastPositionMs < 10_000L) return false
            // Case 1: Stream container itself says it's much longer than where EOF occurred (e.g. 4/5 cut-off)
            if (knownStreamDurationMs >= 60_000L) {
                val remainingMs = knownStreamDurationMs - lastPositionMs
                val ratio = lastPositionMs.toDouble() / knownStreamDurationMs.toDouble()
                if (remainingMs >= 12_000L && ratio < 0.92) {
                    return true
                }
            }
            // Case 2: Stream ended around ~30-75s (chorus) while catalog song is clearly a full song (>= 100s)
            if (catalogDurationMs >= 100_000L &&
                lastPositionMs <= 75_000L &&
                catalogDurationMs - lastPositionMs >= 35_000L
            ) {
                return true
            }
            return false
        }

        val CMD_TOGGLE_FAVORITE by lazy { SessionCommand(ACTION_TOGGLE_FAVORITE, Bundle.EMPTY) }
        val CMD_CYCLE_PLAY_MODE by lazy { SessionCommand(ACTION_CYCLE_PLAY_MODE, Bundle.EMPTY) }
        val CMD_UNLOCK_DESKTOP_LYRICS by lazy { SessionCommand(ACTION_UNLOCK_DESKTOP_LYRICS, Bundle.EMPTY) }

        @Volatile
        var activeService: EchoPlaybackService? = null

        @Volatile
        var bridgeListener: PlayerBridgeListener? = null

        @Volatile
        private var sharedAudioCache: SimpleCache? = null

        @Volatile
        private var sharedCacheEvictor: DynamicLruCacheEvictor? = null

        @Volatile
        var audioCacheDisabled: Boolean = false

        fun sanitizeAudioCacheMaxMb(rawMb: Int): Int {
            return when (rawMb) {
                -1, 0, 500, 1024, 2048, 4096 -> rawMb
                else -> DEFAULT_AUDIO_CACHE_MAX_MB
            }
        }

        fun audioCacheMbToBytes(maxMb: Int): Long {
            val clean = sanitizeAudioCacheMaxMb(maxMb)
            return if (clean <= 0) 0L else clean.toLong() * 1024L * 1024L
        }

        fun getAudioCacheMaxMb(appContext: Context): Int {
            val prefs = appContext.getSharedPreferences(CACHE_PREFS_NAME, Context.MODE_PRIVATE)
            return sanitizeAudioCacheMaxMb(prefs.getInt(KEY_AUDIO_CACHE_MAX_MB, DEFAULT_AUDIO_CACHE_MAX_MB))
        }

        fun setAudioCacheMaxMb(appContext: Context, maxMb: Int): Long {
            val cleanMb = sanitizeAudioCacheMaxMb(maxMb)
            audioCacheDisabled = cleanMb < 0
            val maxBytes = audioCacheMbToBytes(cleanMb)
            appContext.getSharedPreferences(CACHE_PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putInt(KEY_AUDIO_CACHE_MAX_MB, cleanMb)
                .apply()
            if (cleanMb < 0) {
                // No-cache mode: bypass CacheDataSource on all upcoming remote streams
                sharedCacheEvictor?.setMaxBytes(0L, sharedAudioCache)
            } else {
                sharedCacheEvictor?.setMaxBytes(maxBytes, sharedAudioCache)
            }
            return maxBytes
        }

        const val FLAG_ALWAYS_SHOW_TICKER = 0x01000000
        const val FLAG_ONLY_UPDATE_TICKER = 0x02000000

        fun shouldUsePromotedLiveUpdate(sdkInt: Int, canPostPromoted: Boolean): Boolean {
            return sdkInt >= 36 && canPostPromoted
        }

        fun formatShortCriticalTitle(rawTitle: String): String {
            val clean = rawTitle.trim()
            if (clean.length <= 18) return clean
            return clean.take(17) + "…"
        }

        fun resolveIslandCriticalText(
            liveLyric: String,
            fallbackTitle: String,
            liveLyricEnabled: Boolean,
        ): String {
            val cleanLyric = liveLyric.trim()
            if (liveLyricEnabled && cleanLyric.isNotEmpty()) {
                return formatShortCriticalTitle(cleanLyric)
            }
            return formatShortCriticalTitle(fallbackTitle)
        }

        fun isActivelyPlaying(): Boolean {
            return activeService?.isCurrentlyActive() == true
        }

        fun isWarmResumeEligible(): Boolean {
            val svc = activeService ?: return false
            return svc.isCurrentlyActive() || svc.currentMetadata != null
        }

        /**
         * Pure JVM-testable native catalog skip index resolver for lockscreen/HyperOS/Bluetooth skip buttons.
         */
        fun resolveNativeCatalogSkipIndex(
            currentIdx: Int,
            catalogSize: Int,
            delta: Int,
            playMode: String,
        ): Int {
            if (catalogSize <= 0) return -1
            if (catalogSize == 1) return 0
            val safeCur = if (currentIdx in 0 until catalogSize) currentIdx else 0
            if (playMode.equals("shuffle", ignoreCase = true) && delta > 0) {
                var candidate = (safeCur + 1 + ((System.nanoTime() and 0x7FFF).toInt() % (catalogSize - 1))) % catalogSize
                if (candidate == safeCur) candidate = (safeCur + 1) % catalogSize
                return candidate
            }
            return ((safeCur + delta) % catalogSize + catalogSize) % catalogSize
        }

        fun sanitizeTransitionMode(raw: String?): String {
            return when (raw?.trim()?.lowercase()) {
                "rhythm", "natural", "fade", "gapless", "off" -> raw.trim().lowercase()
                else -> "rhythm"
            }
        }

        /**
         * Constant-power cosine/sine crossfade law: `out^2 + in^2 == 1.0`, eliminating the -3 dB
         * mid-transition loudness dip present in linear fades.
         */
        fun computeEqualPowerGains(progress: Float): Pair<Float, Float> {
            val p = progress.coerceIn(0f, 1f)
            val angle = p.toDouble() * (Math.PI * 0.5)
            return cos(angle).toFloat().coerceIn(0f, 1f) to sin(angle).toFloat().coerceIn(0f, 1f)
        }

        /**
         * Computes pitch-safe tempo alignment multiplier in `0.94..1.06` when Beat Sync is enabled
         * and outgoing/incoming BPMs sit within 12% (accounting for half/double-time equivalents).
         */
        fun computeBeatSyncSpeedRatio(outgoingBpm: Double, incomingBpm: Double): Float {
            if (!outgoingBpm.isFinite() || !incomingBpm.isFinite() || outgoingBpm <= 40.0 || incomingBpm <= 40.0) {
                return 1.0f
            }
            val candidates = doubleArrayOf(
                incomingBpm / outgoingBpm,
                (incomingBpm * 0.5) / outgoingBpm,
                (incomingBpm * 2.0) / outgoingBpm,
            )
            var best = 1.0
            var bestDist = Double.MAX_VALUE
            for (c in candidates) {
                val dist = abs(c - 1.0)
                if (dist < bestDist) {
                    bestDist = dist
                    best = c
                }
            }
            if (bestDist > 0.12) return 1.0f
            return best.toFloat().coerceIn(0.94f, 1.06f)
        }

        fun computeAutoTransitionPlan(
            mode: String,
            configuredDurationMs: Long,
            beatSync: Boolean,
            baseSpeed: Float,
            outgoingDurationMs: Long,
            outgoingOutroSoftAtMs: Long,
            incomingIntroSoftEndMs: Long,
            outgoingBpm: Double,
            incomingBpm: Double,
        ): AutoTransitionPlan {
            val cleanMode = sanitizeTransitionMode(mode)
            if (cleanMode == "off" || cleanMode == "gapless") {
                return AutoTransitionPlan(false, 0L, 0L, 0L, baseSpeed)
            }
            val safeDur = outgoingDurationMs.coerceAtLeast(0L)
            if (safeDur < 12_000L) {
                return AutoTransitionPlan(false, 0L, 0L, 0L, baseSpeed)
            }

            val capFade = configuredDurationMs.takeIf { it > 0L }?.coerceIn(1500L, 10_000L) ?: 4500L
            val softTailRemaining = if (outgoingOutroSoftAtMs in 1L until safeDur) {
                (safeDur - outgoingOutroSoftAtMs).coerceIn(1400L, 10_000L)
            } else {
                0L
            }
            val introCue = if (cleanMode == "natural" || cleanMode == "rhythm") {
                incomingIntroSoftEndMs.coerceIn(0L, 3500L)
            } else {
                0L
            }

            val fadeDur = when (cleanMode) {
                "natural" -> if (softTailRemaining > 0L) min(softTailRemaining, max(capFade, 3500L)) else min(capFade, 4200L)
                "rhythm" -> if (softTailRemaining in 1800L..6500L) softTailRemaining else capFade.coerceIn(2800L, 6000L)
                else -> capFade
            }.coerceAtMost(safeDur / 3L)

            val ratio = if (cleanMode == "rhythm" && beatSync) {
                computeBeatSyncSpeedRatio(outgoingBpm, incomingBpm)
            } else {
                1.0f
            }
            return AutoTransitionPlan(
                shouldOverlap = true,
                cueLeadMs = fadeDur,
                fadeDurationMs = fadeDur,
                incomingStartPosMs = introCue,
                outgoingTargetSpeed = (baseSpeed * ratio).coerceIn(0.5f, 2.0f),
            )
        }

        /**
         * Cosine-eased fade-out multiplier for smooth single-engine track transition.
         * Returns 1.0 outside the fade window and smoothly tapers toward 0.08 as remainingMs -> 0.
         */
        fun computeTrackFadeFactor(remainingMs: Long, fadeDurationMs: Long): Float {
            if (fadeDurationMs <= 0L || remainingMs >= fadeDurationMs) return 1.0f
            if (remainingMs <= 0L) return 0.08f
            val ratio = (remainingMs.toFloat() / fadeDurationMs.toFloat()).coerceIn(0f, 1f)
            val eased = (0.5f - 0.5f * cos(ratio * Math.PI).toFloat()).coerceIn(0f, 1f)
            return (0.08f + 0.92f * eased).coerceIn(0.08f, 1.0f)
        }

        /**
         * Pro-audio SUBTRACTIVE EQ gain curves (millibels, 100 mB = 1 dB).
         * Every band stays strictly <= 0 mB so mastered 0 dBFS music tracks NEVER clip or crackle
         * on Android DSP Equalizers while preserving crisp tonal character.
         */
        fun computeEqBandGains(preset: String, centerFreqsHz: IntArray): IntArray {
            return IntArray(centerFreqsHz.size) { idx ->
                val hz = centerFreqsHz[idx]
                when (preset) {
                    "vocal" -> when {
                        hz <= 150 -> -420
                        hz <= 500 -> -160
                        hz <= 2500 -> 0
                        hz <= 6000 -> -80
                        else -> -260
                    }
                    "bass" -> when {
                        hz <= 120 -> 0
                        hz <= 350 -> -60
                        hz <= 1200 -> -320
                        hz <= 4500 -> -260
                        else -> -180
                    }
                    "night" -> when {
                        hz <= 150 -> -80
                        hz <= 500 -> -120
                        hz <= 2500 -> -240
                        hz <= 6000 -> -420
                        else -> -540
                    }
                    "live" -> when {
                        hz <= 140 -> -40
                        hz <= 500 -> -280
                        hz <= 2000 -> -160
                        hz <= 6000 -> -40
                        else -> 0
                    }
                    else -> 0
                }
            }
        }

        const val ACTION_SLEEP_TIMER_EXPIRED = "com.xhd2005.puretone.action.SLEEP_TIMER_EXPIRED"

        fun computeSleepRemainingMs(deadlineElapsedMs: Long, nowElapsedMs: Long): Long {
            if (deadlineElapsedMs <= 0L) return 0L
            return (deadlineElapsedMs - nowElapsedMs).coerceAtLeast(0L)
        }

        fun selectNotificationAccentRgb(samples: List<Triple<Int, Int, Int>>): Triple<Int, Int, Int> {
            var bestScore = -1.0
            var bestR = 138
            var bestG = 28
            var bestB = 50
            for ((r, g, b) in samples) {
                val maxC = max(r, max(g, b))
                val minC = min(r, min(g, b))
                val delta = maxC - minC
                val sat = if (maxC == 0) 0.0 else delta.toDouble() / maxC.toDouble()
                val luma = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0
                if (luma < 0.12 || luma > 0.90) continue
                val score = sat * 1.4 + (1.0 - abs(luma - 0.45)) * 0.6
                if (sat >= 0.22 && score > bestScore) {
                    bestScore = score
                    bestR = r
                    bestG = g
                    bestB = b
                }
            }
            val rawLuma = 0.299 * bestR + 0.587 * bestG + 0.114 * bestB
            val factor = when {
                rawLuma > 155 -> 0.48
                rawLuma > 118 -> 0.58
                else -> 0.80
            }
            var outR = (bestR * factor).roundToInt().coerceIn(18, 148)
            var outG = (bestG * factor).roundToInt().coerceIn(18, 148)
            var outB = (bestB * factor).roundToInt().coerceIn(18, 148)
            // Enforce strict contrast ceiling so white media action icons remain crisp on OriginOS / HyperOS / Pixel
            val outLuma = 0.299 * outR + 0.587 * outG + 0.114 * outB
            if (outLuma > 116.0) {
                val shrink = 116.0 / outLuma
                outR = (outR * shrink).roundToInt().coerceIn(18, 148)
                outG = (outG * shrink).roundToInt().coerceIn(18, 148)
                outB = (outB * shrink).roundToInt().coerceIn(18, 148)
            }
            return Triple(outR, outG, outB)
        }

        private fun extractAccentColorFromBitmap(bmp: Bitmap): Int {
            return try {
                val scaled = Bitmap.createScaledBitmap(bmp, 16, 16, true)
                val samples = ArrayList<Triple<Int, Int, Int>>(64)
                for (y in 0 until scaled.height step 2) {
                    for (x in 0 until scaled.width step 2) {
                        val px = scaled.getPixel(x, y)
                        samples.add(Triple(Color.red(px), Color.green(px), Color.blue(px)))
                    }
                }
                if (scaled !== bmp) scaled.recycle()
                val (r, g, b) = selectNotificationAccentRgb(samples)
                Color.rgb(r, g, b)
            } catch (_: Exception) {
                DEFAULT_NOTIFICATION_ACCENT
            }
        }

        @Synchronized
        fun getOrCreateAudioCache(appContext: Context): SimpleCache {
            sharedAudioCache?.let { return it }
            val cacheDir = File(appContext.cacheDir, "puretone_audio_cache")
            if (!cacheDir.exists()) cacheDir.mkdirs()
            val maxBytes = audioCacheMbToBytes(getAudioCacheMaxMb(appContext))
            val evictor = DynamicLruCacheEvictor(maxBytes)
            sharedCacheEvictor = evictor
            val dbProvider = StandaloneDatabaseProvider(appContext)
            return SimpleCache(cacheDir, evictor, dbProvider).also {
                sharedAudioCache = it
            }
        }

        fun isTrackCached(appContext: Context, cacheKey: String): Boolean {
            val cleanKey = cacheKey.trim()
            if (cleanKey.isEmpty()) return false
            return try {
                val cache = getOrCreateAudioCache(appContext)
                val contentLen = ContentMetadata.getContentLength(cache.getContentMetadata(cleanKey))
                contentLen > 0L && cache.isCached(cleanKey, 0L, contentLen)
            } catch (_: Exception) {
                false
            }
        }

        fun removeAudioCacheKey(appContext: Context, cacheKey: String?): Boolean {
            val cleanKey = cacheKey?.trim().orEmpty()
            if (cleanKey.isEmpty()) return false
            return try {
                val cache = sharedAudioCache ?: getOrCreateAudioCache(appContext)
                cache.removeResource(cleanKey)
                true
            } catch (_: Exception) {
                false
            }
        }

        fun getAudioCacheSizeBytes(appContext: Context): Long {
            val cache = sharedAudioCache
            if (cache != null) {
                return try {
                    cache.cacheSpace.coerceAtLeast(0L)
                } catch (_: Exception) {
                    0L
                }
            }
            val dir = File(appContext.cacheDir, "puretone_audio_cache")
            return computeDirSize(dir)
        }

        fun clearAudioCache(appContext: Context): Boolean {
            return try {
                val cache = sharedAudioCache
                if (cache != null) {
                    val keys = cache.keys.toList()
                    for (k in keys) {
                        try {
                            cache.removeResource(k)
                        } catch (_: Exception) {
                        }
                    }
                } else {
                    val dir = File(appContext.cacheDir, "puretone_audio_cache")
                    if (dir.exists()) dir.deleteRecursively()
                }
                true
            } catch (_: Exception) {
                false
            }
        }

        /**
         * Resolves the desired audio track inside a multi-track Matroska container
         * (KuGou `magic_acappella` sets Track 0 = "伴奏", Track 1 = "人声").
         * Prefers ExoPlayer `Format.label` matching before falling back to explicit track indices.
         */
        fun resolvePreferredAudioTrackIndex(
            labels: List<String?>,
            variantId: String,
            fallbackIndex: Int,
        ): Int {
            if (labels.isEmpty()) return -1
            val cleanVariant = variantId.trim().lowercase()
            if (cleanVariant == "accompany") {
                val matched = labels.indexOfFirst { raw ->
                    val label = raw?.lowercase().orEmpty()
                    label.contains("伴奏") ||
                        label.contains("accompany") ||
                        label.contains("accompaniment") ||
                        label.contains("instrumental") ||
                        label.contains("inst") ||
                        label.contains("karaoke") ||
                        label.contains("backing") ||
                        label.contains("music")
                }
                if (matched >= 0) return matched
                return if (fallbackIndex in labels.indices) fallbackIndex else 0
            }
            if (cleanVariant == "vocal") {
                val matched = labels.indexOfFirst { raw ->
                    val label = raw?.lowercase().orEmpty()
                    label.contains("人声") ||
                        label.contains("vocal") ||
                        label.contains("voice") ||
                        label.contains("vox") ||
                        label.contains("stem")
                }
                if (matched >= 0) return matched
                return if (fallbackIndex in labels.indices) fallbackIndex else minOf(1, labels.lastIndex)
            }
            if (fallbackIndex >= 0) {
                return fallbackIndex.coerceIn(0, labels.lastIndex)
            }
            return -1
        }

        /**
         * Returns true for external music output sink types that should trigger Bluetooth/headphone
         * route & volume recovery when connected mid-playback (A2DP, BLE Audio, Wired, USB DAC,
         * Hearing Aid). Strictly excludes built-in speaker/earpiece and telephony SCO (HFP).
         */
        fun isExternalMusicOutputDeviceType(deviceType: Int): Boolean {
            return deviceType == 8 ||  // AudioDeviceInfo.TYPE_BLUETOOTH_A2DP
                deviceType == 26 ||    // AudioDeviceInfo.TYPE_BLE_HEADSET
                deviceType == 27 ||    // AudioDeviceInfo.TYPE_BLE_SPEAKER
                deviceType == 30 ||    // AudioDeviceInfo.TYPE_BLE_BROADCAST
                deviceType == 3 ||     // AudioDeviceInfo.TYPE_WIRED_HEADSET
                deviceType == 4 ||     // AudioDeviceInfo.TYPE_WIRED_HEADPHONES
                deviceType == 22 ||    // AudioDeviceInfo.TYPE_USB_HEADSET
                deviceType == 11 ||    // AudioDeviceInfo.TYPE_USB_DEVICE
                deviceType == 23       // AudioDeviceInfo.TYPE_HEARING_AID
        }

        /**
         * Returns true ONLY when AudioManager is stuck in VoIP/HFP communication mode
         * (`MODE_IN_COMMUNICATION == 3`), never hijacking an active cellular call (`MODE_IN_CALL == 2`)
         * or incoming ringtone (`MODE_RINGTONE == 1`).
         */
        fun shouldResetStuckAudioMode(audioMode: Int): Boolean {
            return audioMode == 3 // AudioManager.MODE_IN_COMMUNICATION
        }

        private fun computeDirSize(file: File): Long {
            if (!file.exists()) return 0L
            if (file.isFile) return file.length()
            var total = 0L
            file.listFiles()?.forEach { child ->
                total += computeDirSize(child)
            }
            return total
        }
    }
}
