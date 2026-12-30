package com.xhd2005.puretone.v3.player

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.net.URI
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.time.TimeSource

/**
 * Pure-Kotlin DLNA cast state machine (no Android dependencies) so it can be
 * verified with an in-process fake transport / fake renderer.
 */
enum class DlnaPhase(val wire: String) {
    IDLE("idle"),
    CONNECTING("connecting"),
    PLAYING("playing"),
    PAUSED("paused"),
    BUFFERING("buffering"),
    STOPPED("stopped"),
    ERROR("error"),
}

enum class DlnaTransportState {
    PLAYING,
    PAUSED,
    STOPPED,
    BUFFERING,
    IDLE,
}

data class DlnaDevice(
    val id: String,
    val name: String,
    val address: String,
    val isTv: Boolean,
)

data class DlnaCastRequest(
    val device: DlnaDevice,
    val url: String,
    val title: String,
    val artist: String = "",
    val album: String = "",
    val coverUrl: String = "",
    val durationMs: Long = 0L,
    val mimeTypeHint: String = "",
    val headers: Map<String, String> = emptyMap(),
    val isTrial: Boolean = false,
    val songId: String = "",
    val trackSeq: Int = 0,
)

data class StreamProbeResult(
    val reachable: Boolean,
    val statusCode: Int = 0,
    val contentType: String = "",
    val totalBytes: Long = -1L,
    val acceptsRanges: Boolean = false,
    val error: String = "",
)

data class DlnaProgress(
    val positionMs: Long,
    val durationMs: Long,
    val state: DlnaTransportState,
    val trackSeq: Int = 0,
)

data class DlnaCastState(
    val casting: Boolean = false,
    val device: DlnaDevice? = null,
    val phase: DlnaPhase = DlnaPhase.IDLE,
    val title: String = "",
    val artist: String = "",
    val album: String = "",
    val coverUrl: String = "",
    val positionMs: Long = 0L,
    val durationMs: Long = 0L,
    val volume: Int = -1,
    val songId: String = "",
    val reloadLocal: Boolean = false,
    val resumeLocal: Boolean? = null,
    val mimeType: String = "",
    val isTrial: Boolean = false,
    val errorCode: String = "",
    val errorMessage: String = "",
    val trackSeq: Int = 0,
)

data class DlnaSearchResult(
    val devices: List<DlnaDevice> = emptyList(),
    val errorCode: String = "",
    val errorMessage: String = "",
)

data class DlnaCastResult(
    val ok: Boolean,
    val state: DlnaCastState,
    val errorCode: String = "",
    val errorMessage: String = "",
)

interface DlnaTransport {
    suspend fun search(timeoutMs: Long, unicastTargets: List<String>): List<DlnaDevice>
    suspend fun connectAndPlay(device: DlnaDevice, url: String, title: String, mimeType: String): Boolean
    suspend fun play(): Boolean
    suspend fun pause(): Boolean
    suspend fun stop(): Boolean
    suspend fun seek(positionMs: Long): Boolean
    suspend fun setVolume(volume: Int): Boolean
    suspend fun fetchProgress(): DlnaProgress?
    suspend fun fetchVolume(): Int?
    fun release()
}

fun interface StreamProber {
    suspend fun probe(url: String): StreamProbeResult
}

object DlnaMimeSupport {
    private val allowedByExt = mapOf(
        "mp3" to "audio/mpeg",
        "flac" to "audio/flac",
        "m4a" to "audio/mp4",
        "aac" to "audio/aac",
    )
    private val unsupportedExts = setOf(
        "wav", "ogg", "oga", "ape", "dsf", "dff", "wma", "opus", "mka", "aif", "aiff", "alac", "m4b", "ts", "m3u8", "mp4",
    )
    private val allowedMimes = setOf(
        "audio/mpeg",
        "audio/mp3",
        "audio/flac",
        "audio/x-flac",
        "audio/mp4",
        "audio/x-m4a",
        "audio/aac",
        "audio/x-aac",
    )

    fun canonical(mime: String): String = when (mime.trim().lowercase()) {
        "audio/mp3" -> "audio/mpeg"
        "audio/x-flac" -> "audio/flac"
        "audio/x-m4a" -> "audio/mp4"
        "audio/x-aac" -> "audio/aac"
        else -> mime.trim().lowercase()
    }

    /**
     * Resolves the audio MIME for direct-link casting. The URL extension wins
     * because KuGou may return MP3 when FLAC was requested; the hint is only
     * used for extension-less URLs.
     */
    fun resolve(url: String, hint: String = ""): String? {
        val path = url.substringBefore('#').substringBefore('?')
        val segment = path.substringAfterLast('/')
        val ext = if (segment.contains('.')) segment.substringAfterLast('.').lowercase() else ""
        if (allowedByExt.containsKey(ext)) return allowedByExt[ext]
        if (unsupportedExts.contains(ext)) return null

        val cleanHint = hint.trim().lowercase()
        if (allowedByExt.containsKey(cleanHint)) return allowedByExt[cleanHint]
        if (allowedMimes.contains(cleanHint)) return canonical(cleanHint)
        return null
    }
}

class DlnaCastController(
    private val transport: DlnaTransport,
    private val prober: StreamProber,
    private val supported: Boolean = true,
    private val pollIntervalMs: Long = 1000L,
    private val coroutineScope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Default),
    private val timeSource: TimeSource = TimeSource.Monotonic,
    private val canReuseLocalTrack: (DlnaCastRequest) -> Boolean = { it.trackSeq > 0 },
) {
    interface Listener {
        fun onStateChanged(state: DlnaCastState) {}
        fun onProgress(progress: DlnaProgress) {}
        /** Fired once per track when playback reaches the end zone or ends on the renderer. */
        fun onNearEnd(state: DlnaCastState) {}
    }

    private val mutex = Mutex()
    private val listeners = CopyOnWriteArrayList<Listener>()

    @Volatile
    private var state: DlnaCastState = DlnaCastState()

    private var pollJob: Job? = null
    private var pollFailures = 0
    private var nearEndNotified = false
    private var firstPollAfterSwitch = false

    val currentState: DlnaCastState
        get() = state

    val isCasting: Boolean
        get() = state.casting

    fun isSupported(): Boolean = supported

    fun addListener(listener: Listener) {
        listeners.addIfAbsent(listener)
    }

    fun removeListener(listener: Listener) {
        listeners.remove(listener)
    }

    suspend fun search(timeoutMs: Long = 4000L, unicastTargets: List<String> = emptyList()): DlnaSearchResult = mutex.withLock {
        if (!supported) return@withLock unsupportedSearch()
        if (state.casting) {
            return@withLock DlnaSearchResult(
                errorCode = "CASTING_ACTIVE",
                errorMessage = "正在投放中，请先断开当前投放",
            )
        }
        val timeout = timeoutMs.coerceIn(1000L, 10_000L)
        val targets = unicastTargets
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .distinct()
        try {
            val found = transport.search(timeout, targets)
                .filter { it.id.isNotBlank() && it.name.isNotBlank() }
                .distinctBy { it.id }
            DlnaSearchResult(devices = found)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            DlnaSearchResult(
                errorCode = "SEARCH_FAILED",
                errorMessage = "搜索设备失败，请检查 Wi-Fi 与局域网隔离设置",
            )
        }
    }

    suspend fun cast(request: DlnaCastRequest): DlnaCastResult = mutex.withLock {
        if (!supported) return@withLock unsupportedCast()
        if (state.casting) {
            return@withLock DlnaCastResult(
                ok = false,
                state = state,
                errorCode = "ALREADY_CASTING",
                errorMessage = "正在投放中，请先断开当前设备",
            )
        }

        val mimeType = prepareSource(request) { return@withLock failWith(it) }
        // The UI may have selected a song while the local deck is still resolving it.
        val connecting = request.toState(mimeType).copy(reloadLocal = !canReuseLocalTrack(request))
        publish(connecting)

        if (!connect(request, mimeType)) {
            return@withLock failWith(CastFailure("CAST_FAILED", "投放失败，请确认设备已开机并与手机处于同一 Wi-Fi"))
        }

        resetProgressTracking()
        val playing = connecting.copy(
            phase = DlnaPhase.PLAYING,
            volume = tryTransport { transport.fetchVolume() }?.coerceIn(0, 100) ?: -1,
        )
        publish(playing)
        startPolling()
        DlnaCastResult(ok = true, state = playing)
    }

    /**
     * Switches the renderer to another queue track while keeping the same device/session.
     * Source validation failures leave the current cast untouched so callers can skip a
     * non-castable track; only a failed renderer connection ends the session.
     */
    suspend fun switchTrack(request: DlnaCastRequest): DlnaCastResult = mutex.withLock {
        if (!supported) return@withLock unsupportedCast()
        val previous = state
        val device = previous.device
        if (!previous.casting || device == null) {
            return@withLock rejectedSwitch(CastFailure("NOT_CASTING", "当前未在投放中，无法切换曲目"))
        }
        if (device.id != request.device.id || (previous.trackSeq > 0 && request.trackSeq <= previous.trackSeq)) {
            return@withLock rejectedSwitch(CastFailure("STALE_TRACK", "投放设备或曲目已变化，请重试"))
        }
        val mimeType = prepareSource(request) { return@withLock rejectedSwitch(it) }
        // Keep the committed metadata and sequence until the renderer accepts the
        // next item. On failure the local deck must still identify the last song.
        publish(previous.copy(phase = DlnaPhase.CONNECTING))

        // When the old item already ended or is right at its end, some renderers
        // keep the previous EOF playback task and immediately stop the new track
        // at its end too. Reset the transport before handing over the new URI.
        val nearEnded = previous.durationMs > 0L &&
            previous.durationMs - previous.positionMs <= SWITCH_RESET_NEAR_END_MS
        if (previous.phase != DlnaPhase.PLAYING || nearEnded) {
            tryTransport { transport.stop() }
            delay(SWITCH_RESET_SETTLE_MS)
        }

        val verified = connectAndVerifySwitch(request, mimeType)
        if (verified == null) {
            val failed = endSessionLocked(previous, "CAST_FAILED", "切换投放曲目失败，请确认设备仍在线")
            return@withLock DlnaCastResult(false, failed, failed.errorCode, failed.errorMessage)
        }
        resetProgressTracking()
        firstPollAfterSwitch = true
        val next = request.toState(mimeType).copy(
            device = device,
            phase = mapPhase(verified.state),
            positionMs = verified.positionMs,
            durationMs = verified.durationMs.takeIf { it > 0L } ?: request.durationMs.coerceAtLeast(0L),
            volume = previous.volume,
            reloadLocal = true,
        )
        publish(next)
        DlnaCastResult(ok = true, state = next)
    }

    private fun DlnaCastRequest.toState(mime: String) = DlnaCastState(
        casting = true,
        device = device,
        phase = DlnaPhase.CONNECTING,
        title = title,
        artist = artist,
        album = album,
        coverUrl = coverUrl,
        durationMs = durationMs.coerceAtLeast(0L),
        mimeType = mime,
        isTrial = isTrial,
        songId = songId,
        trackSeq = trackSeq,
    )

    private suspend fun connect(request: DlnaCastRequest, mime: String) = tryTransport {
        transport.connectAndPlay(request.device, request.url.trim(), request.title, mime)
    } == true

    /** Ignore stale samples. Only a new item stuck paused/stopped warrants one extra Play. */
    private suspend fun connectAndVerifySwitch(request: DlnaCastRequest, mime: String): DlnaProgress? {
        val started = timeSource.markNow()
        if (!connect(request, mime)) return null
        var retriedPlay = false
        var missedSample = false
        repeat(SWITCH_PLAY_VERIFY_ATTEMPTS) { index ->
            if (index > 0) delay(SWITCH_PLAY_VERIFY_DELAY_MS)
            val progress = readProgress()
            if (progress == null) {
                if (missedSample) return null
                missedSample = true
                return@repeat
            }
            // A renderer can already be playing while the Play reply or first poll is in flight.
            val latestPosition = started.elapsedNow().inWholeMilliseconds + SWITCH_POSITION_TOLERANCE_MS
            if (progress.positionMs !in 0L..latestPosition) return@repeat
            if (!request.isTrial && !matchesExpectedDuration(progress.durationMs, request.durationMs)) return@repeat
            when (progress.state) {
                DlnaTransportState.PLAYING -> return progress
                DlnaTransportState.BUFFERING -> if (index == SWITCH_PLAY_VERIFY_ATTEMPTS - 1) return progress
                DlnaTransportState.PAUSED, DlnaTransportState.STOPPED -> {
                    if (!retriedPlay && index < SWITCH_PLAY_VERIFY_ATTEMPTS - 1) {
                        retriedPlay = true
                        tryTransport { transport.play() }
                    }
                }
                DlnaTransportState.IDLE -> Unit
            }
        }
        return null
    }

    private fun matchesExpectedDuration(actualMs: Long, expectedMs: Long): Boolean {
        if (actualMs <= 0L || expectedMs <= 0L) return true
        val tolerance = maxOf(SWITCH_DURATION_TOLERANCE_MS, expectedMs / 10L)
        return kotlin.math.abs(actualMs - expectedMs) <= tolerance
    }

    /** Ends an active cast after the phone loses its LAN network (Wi-Fi/ethernet). */
    suspend fun abortForNetworkLoss(): Boolean = mutex.withLock {
        if (!state.casting) return@withLock false
        endSessionLocked(state, "NETWORK_LOST", "局域网连接已断开，已退出投放")
        true
    }

    suspend fun play(): Boolean = changePlayback(DlnaPhase.PLAYING) { transport.play() }

    suspend fun pause(): Boolean = changePlayback(DlnaPhase.PAUSED) { transport.pause() }

    private suspend fun changePlayback(phase: DlnaPhase, action: suspend () -> Boolean): Boolean = mutex.withLock {
        if (!state.casting || tryTransport(action) != true) return@withLock false
        firstPollAfterSwitch = false
        publish(state.copy(phase = phase))
        true
    }

    suspend fun seek(positionMs: Long): Boolean = mutex.withLock {
        if (!state.casting) return@withLock false
        val target = positionMs.coerceIn(0L, state.durationMs.takeIf { it > 0L } ?: Long.MAX_VALUE)
        if (tryTransport { transport.seek(target) } != true) return@withLock false
        // Publish the acknowledged target immediately. The regular poll confirms
        // it, avoiding two extra SOAP round trips while the renderer is seeking.
        resetProgressTracking()
        state = state.copy(positionMs = target)
        notifyProgress(state)
        true
    }

    suspend fun setVolume(volume: Int): Boolean = mutex.withLock {
        val clamped = volume.coerceIn(0, 100)
        if (!state.casting || tryTransport { transport.setVolume(clamped) } != true) return@withLock false
        publish(state.copy(volume = clamped))
        true
    }

    suspend fun disconnect(resumeLocal: Boolean? = null): Boolean = mutex.withLock {
        if (!supported) return@withLock false
        if (state.casting) endSessionLocked(state, resumeLocal = resumeLocal)
        else if (state.phase != DlnaPhase.IDLE) publish(DlnaCastState())
        true
    }

    private fun resetProgressTracking() {
        pollFailures = 0
        nearEndNotified = false
        firstPollAfterSwitch = false
    }

    private suspend fun <T> tryTransport(action: suspend () -> T): T? = try {
        action()
    } catch (e: CancellationException) {
        throw e
    } catch (_: Exception) {
        null
    }

    private suspend fun endSessionLocked(
        previous: DlnaCastState,
        errorCode: String = "",
        errorMessage: String = "",
        resumeLocal: Boolean? = null,
    ): DlnaCastState {
        val job = pollJob
        pollJob = null
        resetProgressTracking()
        tryTransport { transport.stop() }
        val ended = DlnaCastState(
            phase = if (errorCode.isEmpty()) DlnaPhase.IDLE else DlnaPhase.ERROR,
            errorCode = errorCode,
            errorMessage = errorMessage,
            trackSeq = previous.trackSeq,
            songId = previous.songId,
            positionMs = previous.positionMs,
            reloadLocal = previous.reloadLocal,
            resumeLocal = resumeLocal ?: (previous.phase == DlnaPhase.PLAYING || previous.phase == DlnaPhase.BUFFERING),
        )
        publish(ended)
        job?.cancel()
        return ended
    }

    /** Commands never wait for a poll. Every committed change replaces the immutable
     * state object, so a result (including a failure) belongs only to that snapshot. */
    internal suspend fun refreshNow(): DlnaCastState {
        val snapshot = state
        if (!snapshot.casting || snapshot.phase == DlnaPhase.CONNECTING) return snapshot
        val progress = readProgress()
        return mutex.withLock {
            if (state !== snapshot) return@withLock state
            if (progress == null) {
                if (++pollFailures >= MAX_POLL_FAILURES) {
                    endSessionLocked(snapshot, "DEVICE_LOST", "投放设备已离线或连接中断，已退出投放")
                }
                return@withLock state
            }
            pollFailures = 0
            if (firstPollAfterSwitch) {
                firstPollAfterSwitch = false
                // A renderer can finish the old playback task after accepting the
                // new URI. Only repair an impossible jump on the first sample,
                // never a real seek, a short clip, or a subsequent natural EOF.
                if ((progress.state == DlnaTransportState.STOPPED || progress.state == DlnaTransportState.PAUSED) &&
                    progress.durationMs > 10_000L && progress.durationMs - progress.positionMs <= NEAR_END_PAUSED_MS &&
                    tryTransport { transport.seek(0L) && transport.play() } == true
                ) {
                    publish(snapshot.copy(phase = DlnaPhase.PLAYING, positionMs = 0L))
                    notifyProgress(state)
                    return@withLock state
                }
            }
            applyProgress(snapshot, progress)
        }
    }

    private suspend fun readProgress() = tryTransport { transport.fetchProgress() }

    private fun applyProgress(old: DlnaCastState, progress: DlnaProgress): DlnaCastState {
        val duration = if (progress.durationMs > 0L) progress.durationMs else old.durationMs
        val position = if (duration > 0L) {
            progress.positionMs.coerceIn(0L, duration)
        } else {
            progress.positionMs.coerceAtLeast(0L)
        }
        val phase = mapPhase(progress.state)
        val resetAtEnd = position == 0L && old.phase == DlnaPhase.PLAYING && old.positionMs > 0L &&
            old.durationMs > 0L && old.durationMs - old.positionMs <= NEAR_END_PAUSED_MS
        // Position and transport state come from separate requests. At EOF the
        // clock can clear before STOPPED arrives. An explicit seek already updated old.
        if (resetAtEnd && (phase == DlnaPhase.PLAYING || phase == DlnaPhase.BUFFERING)) return old

        val updated = old.copy(positionMs = position, durationMs = duration, phase = phase)
        if (updated.phase != old.phase || updated.durationMs != old.durationMs) publish(updated)
        else state = updated
        notifyProgress(updated)
        val remaining = duration - position
        val reachedEnd = duration > 0L && when (phase) {
            DlnaPhase.PLAYING -> remaining <= NEAR_END_PLAYING_MS
            DlnaPhase.PAUSED, DlnaPhase.STOPPED ->
                resetAtEnd || (old.phase == DlnaPhase.PLAYING && remaining <= NEAR_END_PAUSED_MS)
            else -> false
        }
        if (!nearEndNotified && reachedEnd) {
            nearEndNotified = true
            for (listener in listeners) listener.onNearEnd(updated)
        }
        return updated
    }

    private fun notifyProgress(snapshot: DlnaCastState) {
        val event = DlnaProgress(snapshot.positionMs, snapshot.durationMs, mapTransportState(snapshot.phase), snapshot.trackSeq)
        for (listener in listeners) listener.onProgress(event)
    }

    private fun rejectedSwitch(failure: CastFailure): DlnaCastResult =
        DlnaCastResult(
            ok = false,
            state = state,
            errorCode = failure.code,
            errorMessage = failure.message,
        )

    fun shutdown() {
        pollJob?.cancel()
        pollJob = null
        coroutineScope.cancel()
        try {
            transport.release()
        } catch (_: Exception) {
        }
    }

    private fun startPolling() {
        pollJob?.cancel()
        pollJob = coroutineScope.launch {
            while (isActive) {
                delay(pollIntervalMs)
                refreshNow()
            }
        }
    }

    private suspend inline fun prepareSource(request: DlnaCastRequest, reject: (CastFailure) -> Nothing): String {
        validateRequest(request)?.let(reject)
        val url = request.url.trim()
        val mime = DlnaMimeSupport.resolve(url, request.mimeTypeHint)
            ?: reject(CastFailure("UNSUPPORTED_FORMAT", "当前设备格式暂不支持投放（首期支持 MP3 / AAC / M4A / FLAC）"))
        val probe = try {
            prober.probe(url)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            StreamProbeResult(reachable = false)
        }
        if (!probe.reachable || probe.totalBytes == 0L) {
            val suffix = if (probe.statusCode > 0) "（HTTP ${probe.statusCode}）" else ""
            reject(CastFailure("SOURCE_UNREACHABLE", "音频直链暂时无法访问$suffix，请稍后重试"))
        }
        val type = probe.contentType.substringBefore(';').trim().lowercase()
        if (type.startsWith("text/") || type == "application/json" || type == "application/xml" ||
            type.endsWith("+json") || type.endsWith("+xml") || type.startsWith("image/")
        ) {
            reject(CastFailure("SOURCE_UNREACHABLE", "音频直链返回了非音频内容，请重新解析音源"))
        }
        return mime
    }

    private fun validateRequest(request: DlnaCastRequest): CastFailure? {
        val url = request.url.trim()
        if (url.isEmpty()) return CastFailure("INVALID_URL", "无效的音频地址")
        if (url.startsWith("content://", ignoreCase = true) ||
            url.startsWith("file://", ignoreCase = true) ||
            url.startsWith("blob:", ignoreCase = true) ||
            url.contains("melune.local.cache", ignoreCase = true)
        ) {
            return CastFailure("UNSUPPORTED_SOURCE", "本地音乐与离线缓存暂不支持投放，请选择在线歌曲")
        }
        val uri = try {
            URI(url)
        } catch (e: Exception) {
            null
        }
        val scheme = uri?.scheme?.lowercase().orEmpty()
        val host = uri?.host?.lowercase().orEmpty()
        if (uri == null || (scheme != "http" && scheme != "https") || host.isEmpty()) {
            return CastFailure("INVALID_URL", "无效的音频地址")
        }
        val literal = host.removeSurrounding("[", "]").trimEnd('.')
        if (uri.rawUserInfo != null || literal == "localhost" || literal.endsWith(".localhost") ||
            literal.startsWith("127.") || literal == "0.0.0.0" || literal == "::1" || literal == "::" ||
            literal == "0:0:0:0:0:0:0:1"
        ) {
            return CastFailure("UNSUPPORTED_SOURCE", "当前音频地址无法被投放设备访问")
        }
        if (request.headers.any { (key, value) -> key.isNotBlank() && value.isNotBlank() }) {
            return CastFailure("UNSUPPORTED_HEADERS", "该音源需要特殊请求头，首期暂不支持直接投放")
        }
        if (request.title.isBlank()) {
            return CastFailure("INVALID_METADATA", "缺少歌曲信息，无法投放")
        }
        return null
    }

    private fun failWith(failure: CastFailure): DlnaCastResult {
        val failed = DlnaCastState(
            casting = false,
            device = null,
            phase = DlnaPhase.ERROR,
            errorCode = failure.code,
            errorMessage = failure.message,
        )
        publish(failed)
        return DlnaCastResult(ok = false, state = failed, errorCode = failure.code, errorMessage = failure.message)
    }

    private fun unsupportedSearch(): DlnaSearchResult = DlnaSearchResult(
        errorCode = "UNSUPPORTED_ANDROID",
        errorMessage = "当前系统版本低于 Android 7.0，暂不支持投放",
    )

    private fun unsupportedCast(): DlnaCastResult {
        val failed = DlnaCastState(
            phase = DlnaPhase.ERROR,
            errorCode = "UNSUPPORTED_ANDROID",
            errorMessage = "当前系统版本低于 Android 7.0，暂不支持投放",
        )
        return DlnaCastResult(false, failed, failed.errorCode, failed.errorMessage)
    }

    private fun publish(newState: DlnaCastState) {
        state = newState
        for (listener in listeners) listener.onStateChanged(newState)
    }

    private fun mapPhase(transportState: DlnaTransportState): DlnaPhase = when (transportState) {
        DlnaTransportState.PLAYING -> DlnaPhase.PLAYING
        DlnaTransportState.PAUSED -> DlnaPhase.PAUSED
        DlnaTransportState.STOPPED -> DlnaPhase.STOPPED
        DlnaTransportState.BUFFERING -> DlnaPhase.BUFFERING
        DlnaTransportState.IDLE -> DlnaPhase.STOPPED
    }

    private fun mapTransportState(phase: DlnaPhase): DlnaTransportState = when (phase) {
        DlnaPhase.PLAYING -> DlnaTransportState.PLAYING
        DlnaPhase.PAUSED -> DlnaTransportState.PAUSED
        DlnaPhase.STOPPED -> DlnaTransportState.STOPPED
        DlnaPhase.BUFFERING -> DlnaTransportState.BUFFERING
        DlnaPhase.CONNECTING, DlnaPhase.IDLE, DlnaPhase.ERROR -> DlnaTransportState.IDLE
    }

    private data class CastFailure(val code: String, val message: String)

    companion object {
        private const val MAX_POLL_FAILURES = 3
        private const val NEAR_END_PLAYING_MS = 700L
        private const val NEAR_END_PAUSED_MS = 1500L
        private const val SWITCH_PLAY_VERIFY_ATTEMPTS = 5
        private const val SWITCH_PLAY_VERIFY_DELAY_MS = 300L
        private const val SWITCH_POSITION_TOLERANCE_MS = 3_000L
        private const val SWITCH_DURATION_TOLERANCE_MS = 2_000L
        private const val SWITCH_RESET_NEAR_END_MS = 2_000L
        private const val SWITCH_RESET_SETTLE_MS = 300L
    }
}
