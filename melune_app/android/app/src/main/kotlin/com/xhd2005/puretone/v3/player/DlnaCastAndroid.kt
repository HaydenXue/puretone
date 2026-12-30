package com.xhd2005.puretone.v3.player

import android.content.Context
import android.os.Build
import com.yinnho.upnpcast.DLNACast
import com.yinnho.upnpcast.LanHttp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import java.util.concurrent.TimeUnit

internal class UpnpCastTransport(context: Context) : DlnaTransport {
    private val client = DLNACast(context)

    override suspend fun search(timeoutMs: Long, unicastTargets: List<String>) =
        client.search(timeoutMs, unicastTargets).map { DlnaDevice(it.id, it.name, it.address, it.isTV) }

    override suspend fun connectAndPlay(device: DlnaDevice, url: String, title: String, mimeType: String) =
        client.castToDevice(device.id, url, title, mimeType)

    override suspend fun play() = client.play()
    override suspend fun pause() = client.pause()
    override suspend fun stop() = client.stop()
    override suspend fun seek(positionMs: Long) = client.seek(positionMs)
    override suspend fun setVolume(volume: Int) = client.setVolume(volume)

    override suspend fun fetchProgress(): DlnaProgress? = withContext(Dispatchers.IO) {
        val progress = client.getRendererProgress() ?: return@withContext null
        val state = when (progress.state) {
            DLNACast.PlaybackState.PLAYING -> DlnaTransportState.PLAYING
            DLNACast.PlaybackState.PAUSED -> DlnaTransportState.PAUSED
            DLNACast.PlaybackState.STOPPED -> DlnaTransportState.STOPPED
            DLNACast.PlaybackState.BUFFERING -> DlnaTransportState.BUFFERING
            DLNACast.PlaybackState.IDLE -> DlnaTransportState.IDLE
        }
        DlnaProgress(positionMs = progress.positionMs, durationMs = progress.durationMs, state = state)
    }

    override suspend fun fetchVolume(): Int? = client.getVolumeLevel()
    override fun release() = client.release()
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
            val call = if (LanHttp.isLan(request.url)) LanHttp.newCall(client, request) else client.newCall(request)
            call.execute().use { response ->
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
                StreamProbeResult(
                    reachable = (code == 200 || code == 206) && body != null && body.contentLength() != 0L,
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
            canReuseLocalTrack = { EchoPlaybackService.activeService?.hasLocalTrack(it) == true },
        )
    }

    fun release() {
        synchronized(this) {
            instance?.shutdown()
            instance = null
        }
    }
}
