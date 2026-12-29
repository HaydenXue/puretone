package com.xhd2005.puretone.v3.player

import android.content.Context
import android.os.Build
import com.yinnho.upnpcast.CastOptions
import com.yinnho.upnpcast.DLNACast
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import java.util.concurrent.TimeUnit

internal class UpnpCastTransport(context: Context) : DlnaTransport {
    private val appContext = context.applicationContext

    @Volatile
    private var initialized = false

    private fun ensureInitialized() {
        if (!initialized) {
            DLNACast.init(appContext)
            initialized = true
        }
    }

    override suspend fun search(timeoutMs: Long, unicastTargets: List<String>): List<DlnaDevice> =
        withContext(Dispatchers.IO) {
            ensureInitialized()
            DLNACast.setUnicastSearchTargets(unicastTargets)
            DLNACast.search(timeoutMs).map { device ->
                DlnaDevice(
                    id = device.id,
                    name = device.name,
                    address = device.address,
                    isTv = device.isTV,
                )
            }
        }

    override suspend fun connectAndPlay(
        device: DlnaDevice,
        url: String,
        title: String,
        mimeType: String,
    ): Boolean = withContext(Dispatchers.IO) {
        ensureInitialized()
        val options = CastOptions(
            mimeType = mimeType,
            upnpClass = "object.item.audioItem.musicTrack",
        )
        DLNACast.castToDevice(
            device = DLNACast.Device(device.id, device.name, device.address, device.isTv),
            url = url,
            title = title,
            options = options,
        )
    }

    override suspend fun play(): Boolean = withContext(Dispatchers.IO) { DLNACast.play() }

    override suspend fun pause(): Boolean = withContext(Dispatchers.IO) { DLNACast.pause() }

    override suspend fun stop(): Boolean = withContext(Dispatchers.IO) { DLNACast.stop() }

    override suspend fun seek(positionMs: Long): Boolean = withContext(Dispatchers.IO) {
        val ok = DLNACast.seek(positionMs.coerceAtLeast(0L))
        if (ok) {
            // Drop interpolated cache and fetch fresh position so the progress bar never jumps back.
            DLNACast.clearProgressCache()
            DLNACast.getProgressRealtime()
        }
        ok
    }

    override suspend fun setVolume(volume: Int): Boolean = withContext(Dispatchers.IO) {
        DLNACast.setVolume(volume.coerceIn(0, 100))
    }

    override suspend fun fetchProgress(): DlnaProgress? = withContext(Dispatchers.IO) {
        // Always read fresh position + transport state from the renderer: the
        // interpolated cache can stay at an old position when EOF/pause/switch
        // happens between polls, which breaks progress sync and near-end detection.
        val pair = DLNACast.getProgressRealtime() ?: return@withContext null
        val state = when (DLNACast.getState().playbackState) {
            DLNACast.PlaybackState.PLAYING -> DlnaTransportState.PLAYING
            DLNACast.PlaybackState.PAUSED -> DlnaTransportState.PAUSED
            DLNACast.PlaybackState.STOPPED -> DlnaTransportState.STOPPED
            DLNACast.PlaybackState.BUFFERING -> DlnaTransportState.BUFFERING
            DLNACast.PlaybackState.IDLE, DLNACast.PlaybackState.ERROR -> DlnaTransportState.IDLE
        }
        DlnaProgress(positionMs = pair.first, durationMs = pair.second, state = state)
    }

    override suspend fun fetchVolume(): Int? = withContext(Dispatchers.IO) {
        DLNACast.getVolume()?.first
    }

    override fun release() {
        if (initialized) {
            initialized = false
            try {
                DLNACast.cleanup()
            } catch (_: Exception) {
            }
        }
    }
}

internal class OkHttpStreamProbe(
    private val client: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(4, TimeUnit.SECONDS)
        .readTimeout(4, TimeUnit.SECONDS)
        .callTimeout(8, TimeUnit.SECONDS)
        .followRedirects(true)
        .followSslRedirects(true)
        .build(),
) : StreamProber {
    override suspend fun probe(url: String): StreamProbeResult = withContext(Dispatchers.IO) {
        try {
            val request = Request.Builder()
                .url(url)
                .header("Range", "bytes=0-1023")
                .header("Accept", "*/*")
                .header("User-Agent", "MELUNE-DLNA-Probe/1.0")
                .build()
            client.newCall(request).execute().use { response ->
                val body = response.body
                val contentRange = response.header("Content-Range").orEmpty()
                val totalBytes = parseTotalBytes(contentRange)
                    ?: body?.contentLength()?.takeIf { it > 0L }
                    ?: -1L
                val contentType = response.header("Content-Type")
                    ?: body?.contentType()?.toString()
                    ?: ""
                val acceptsRanges = response.code == 206 ||
                    response.header("Accept-Ranges")?.equals("bytes", ignoreCase = true) == true
                val code = response.code
                body?.close()
                StreamProbeResult(
                    reachable = code in 200..299,
                    statusCode = code,
                    contentType = contentType,
                    totalBytes = totalBytes,
                    acceptsRanges = acceptsRanges,
                    error = if (code in 200..299) "" else "HTTP $code",
                )
            }
        } catch (e: Exception) {
            StreamProbeResult(reachable = false, error = e.message.orEmpty())
        }
    }

    private fun parseTotalBytes(contentRange: String): Long? {
        if (contentRange.isBlank()) return null
        val total = contentRange.substringAfterLast('/', "").trim()
        return total.toLongOrNull()
    }
}

private object UnsupportedDlnaTransport : DlnaTransport {
    override suspend fun search(timeoutMs: Long, unicastTargets: List<String>): List<DlnaDevice> = emptyList()
    override suspend fun connectAndPlay(device: DlnaDevice, url: String, title: String, mimeType: String): Boolean = false
    override suspend fun play(): Boolean = false
    override suspend fun pause(): Boolean = false
    override suspend fun stop(): Boolean = false
    override suspend fun seek(positionMs: Long): Boolean = false
    override suspend fun setVolume(volume: Int): Boolean = false
    override suspend fun fetchProgress(): DlnaProgress? = null
    override suspend fun fetchVolume(): Int? = null
    override fun release() = Unit
}

/**
 * Application-scoped DLNA controller holder. API 23 devices receive a disabled
 * controller with a no-op transport and never touch UPnPCast classes.
 */
object DlnaCastRuntime {
    @Volatile
    private var instance: DlnaCastController? = null

    fun get(context: Context): DlnaCastController {
        instance?.let { return it }
        return synchronized(this) {
            instance ?: create(context.applicationContext).also { instance = it }
        }
    }

    private fun create(appContext: Context): DlnaCastController {
        val supported = Build.VERSION.SDK_INT >= Build.VERSION_CODES.N
        val transport: DlnaTransport = if (supported) UpnpCastTransport(appContext) else UnsupportedDlnaTransport
        val prober = if (supported) OkHttpStreamProbe() else StreamProber { StreamProbeResult(false) }
        return DlnaCastController(
            transport = transport,
            prober = prober,
            supported = supported,
        )
    }

    fun release() {
        synchronized(this) {
            instance?.shutdown()
            instance = null
        }
    }
}
