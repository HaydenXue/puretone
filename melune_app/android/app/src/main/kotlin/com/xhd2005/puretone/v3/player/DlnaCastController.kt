package com.xhd2005.puretone.v3.player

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
import java.util.concurrent.atomic.AtomicLong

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
) {
    interface Listener {
        fun onStateChanged(state: DlnaCastState) {}
        fun onProgress(progress: DlnaProgress) {}
        /** Fired once per track when playback reaches the end zone or ends on the renderer. */
        fun onNearEnd(state: DlnaCastState) {}
    }

    private val mutex = Mutex()
    private val stateLock = Any()
    private val pollLock = Any()
    private val listeners = CopyOnWriteArrayList<Listener>()
    private val sessionSequence = AtomicLong(0L)

    @Volatile
    private var state: DlnaCastState = DlnaCastState()

    private var stateRevision: Long = 0L

    @Volatile
    private var currentSessionId: Long = 0L

    @Volatile
    private var pollJob: Job? = null

    private var pollFailures = 0
    private var nearEndNotified = false

    val currentState: DlnaCastState
        get() = state

    val isCasting: Boolean
        get() = state.casting

    fun isSupported(): Boolean = supported

    fun addListener(listener: Listener) {
        if (!listeners.contains(listener)) listeners.add(listener)
    }

    fun removeListener(listener: Listener) {
        listeners.remove(listener)
    }

    suspend fun search(timeoutMs: Long = 4000L, unicastTargets: List<String> = emptyList()): DlnaSearchResult {
        if (!supported) return unsupportedSearch()
        if (state.casting) {
            return DlnaSearchResult(
                errorCode = "CASTING_ACTIVE",
                errorMessage = "正在投放中，请先断开当前投放",
            )
        }
        val timeout = timeoutMs.coerceIn(1000L, 10_000L)
        val targets = unicastTargets
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .distinct()
        return try {
            val found = transport.search(timeout, targets)
                .filter { it.id.isNotBlank() && it.name.isNotBlank() }
                .distinctBy { it.id }
            DlnaSearchResult(devices = found)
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

        val validationError = validateRequest(request)
        if (validationError != null) {
            return@withLock failWith(validationError)
        }
        val mimeType = DlnaMimeSupport.resolve(request.url, request.mimeTypeHint)
        if (mimeType == null) {
            return@withLock failWith(
                CastFailure(
                    "UNSUPPORTED_FORMAT",
                    "当前设备格式暂不支持投放（首期支持 MP3 / AAC / M4A / FLAC）",
                ),
            )
        }
        val cleanUrl = request.url.trim()
        val probe = try {
            prober.probe(cleanUrl)
        } catch (e: Exception) {
            StreamProbeResult(reachable = false, error = e.message.orEmpty())
        }
        if (!probe.reachable) {
            val suffix = if (probe.statusCode > 0) "（HTTP ${probe.statusCode}）" else ""
            return@withLock failWith(
                CastFailure("SOURCE_UNREACHABLE", "音频直链暂时无法访问$suffix，请稍后重试"),
            )
        }
        val contentType = probe.contentType.substringBefore(';').trim().lowercase()
        if (contentType.startsWith("text/") || contentType == "application/json" || contentType == "application/xml") {
            return@withLock failWith(
                CastFailure("SOURCE_UNREACHABLE", "音频直链返回了非音频内容，请重新解析音源"),
            )
        }

        val connecting = DlnaCastState(
            casting = true,
            device = request.device,
            phase = DlnaPhase.CONNECTING,
            title = request.title,
            artist = request.artist,
            album = request.album,
            coverUrl = request.coverUrl,
            durationMs = request.durationMs.coerceAtLeast(0L),
            mimeType = mimeType,
            isTrial = request.isTrial,
            trackSeq = request.trackSeq,
        )
        publish(connecting)

        val connected = try {
            transport.connectAndPlay(request.device, cleanUrl, request.title, mimeType)
        } catch (e: Exception) {
            false
        }
        if (!connected) {
            val failed = DlnaCastState(
                phase = DlnaPhase.ERROR,
                device = null,
                errorCode = "CAST_FAILED",
                errorMessage = "投放失败，请确认设备已开机并与手机处于同一 Wi-Fi",
            )
            publish(failed)
            return@withLock DlnaCastResult(false, failed, failed.errorCode, failed.errorMessage)
        }

        val sessionId = sessionSequence.incrementAndGet()
        currentSessionId = sessionId
        synchronized(pollLock) { pollFailures = 0 }
        synchronized(stateLock) { nearEndNotified = false }
        val volume = try {
            transport.fetchVolume()
        } catch (e: Exception) {
            null
        }
        val playing = connecting.copy(
            casting = true,
            phase = DlnaPhase.PLAYING,
            positionMs = 0L,
            volume = volume ?: -1,
        )
        publish(playing)
        startPolling(sessionId)
        DlnaCastResult(ok = true, state = playing)
    }

    /**
     * Switches the renderer to another queue track while keeping the same device/session.
     * Source validation failures leave the current cast untouched so callers can skip a
     * non-castable track; only a failed renderer connection ends the session.
     */
    suspend fun switchTrack(request: DlnaCastRequest): DlnaCastResult = mutex.withLock {
        if (!supported) return@withLock unsupportedCast()
        if (!state.casting) {
            return@withLock DlnaCastResult(
                ok = false,
                state = state,
                errorCode = "NOT_CASTING",
                errorMessage = "当前未在投放中，无法切换曲目",
            )
        }
        val device = state.device
            ?: return@withLock DlnaCastResult(false, state, "NOT_CASTING", "当前未在投放中，无法切换曲目")
        val validationError = validateRequest(request)
        if (validationError != null) {
            return@withLock rejectedSwitch(validationError)
        }
        val mimeType = DlnaMimeSupport.resolve(request.url, request.mimeTypeHint)
        if (mimeType == null) {
            return@withLock rejectedSwitch(
                CastFailure(
                    "UNSUPPORTED_FORMAT",
                    "当前设备格式暂不支持投放（首期支持 MP3 / AAC / M4A / FLAC）",
                ),
            )
        }
        val cleanUrl = request.url.trim()
        val probe = try {
            prober.probe(cleanUrl)
        } catch (e: Exception) {
            StreamProbeResult(reachable = false, error = e.message.orEmpty())
        }
        if (!probe.reachable) {
            val suffix = if (probe.statusCode > 0) "（HTTP ${probe.statusCode}）" else ""
            return@withLock rejectedSwitch(
                CastFailure("SOURCE_UNREACHABLE", "音频直链暂时无法访问$suffix，请稍后重试"),
            )
        }
        val contentType = probe.contentType.substringBefore(';').trim().lowercase()
        if (contentType.startsWith("text/") || contentType == "application/json" || contentType == "application/xml") {
            return@withLock rejectedSwitch(
                CastFailure("SOURCE_UNREACHABLE", "音频直链返回了非音频内容，请重新解析音源"),
            )
        }

        val previous = state
        val connecting = DlnaCastState(
            casting = true,
            device = device,
            phase = DlnaPhase.CONNECTING,
            title = request.title,
            artist = request.artist,
            album = request.album,
            coverUrl = request.coverUrl,
            positionMs = 0L,
            durationMs = request.durationMs.coerceAtLeast(0L),
            volume = previous.volume,
            mimeType = mimeType,
            isTrial = request.isTrial,
            trackSeq = request.trackSeq,
        )
        publish(connecting)

        // When the old item already ended or is right at its end, some renderers
        // keep the previous EOF playback task and immediately stop the new track
        // at its end too. Reset the transport before handing over the new URI.
        val nearEnded = previous.durationMs > 0L &&
            previous.durationMs - previous.positionMs <= SWITCH_RESET_NEAR_END_MS
        if (previous.phase != DlnaPhase.PLAYING || nearEnded) {
            try {
                transport.stop()
            } catch (_: Exception) {
            }
            delay(SWITCH_RESET_SETTLE_MS)
        }

        val connected = try {
            transport.connectAndPlay(device, cleanUrl, request.title, mimeType)
        } catch (e: Exception) {
            false
        }
        if (!connected) {
            currentSessionId = 0L
            synchronized(pollLock) { pollFailures = 0 }
            val job = pollJob
            pollJob = null
            try {
                transport.stop()
            } catch (_: Exception) {
            }
            val failed = DlnaCastState(
                phase = DlnaPhase.ERROR,
                errorCode = "CAST_FAILED",
                errorMessage = "切换投放曲目失败，请确认设备仍在线",
            )
            publish(failed)
            job?.cancel()
            return@withLock DlnaCastResult(false, failed, failed.errorCode, failed.errorMessage)
        }

        var sessionId = currentSessionId
        if (sessionId == 0L) {
            sessionId = sessionSequence.incrementAndGet()
            currentSessionId = sessionId
        }
        ensureSwitchPlaying(request.durationMs)
        synchronized(pollLock) { pollFailures = 0 }
        synchronized(stateLock) { nearEndNotified = false }
        val playing = connecting.copy(
            casting = true,
            phase = DlnaPhase.PLAYING,
            positionMs = 0L,
            volume = previous.volume,
        )
        publish(playing)
        if (pollJob?.isActive != true) startPolling(sessionId)
        DlnaCastResult(ok = true, state = playing)
    }

    /**
     * Some renderers accept Play right after SetAVTransportURI but settle into
     * PAUSED/STOPPED when the previous item finishes around the same time.
     * Wait for the new item to settle and re-issue Play until the transport is
     * actually PLAYING near the start with the expected duration. Never send
     * extra Play while the old item is still reported as PLAYING, otherwise a
     * renderer may restart the old track instead of honoring the new URI.
     */
    private suspend fun ensureSwitchPlaying(expectedDurationMs: Long) {
        repeat(SWITCH_PLAY_VERIFY_ATTEMPTS) { attempt ->
            if (attempt > 0) delay(SWITCH_PLAY_VERIFY_DELAY_MS)
            val progress = try {
                transport.fetchProgress()
            } catch (_: Exception) {
                null
            }
            val state = progress?.state
            val freshDuration = matchesExpectedDuration(progress?.durationMs ?: 0L, expectedDurationMs)
            when {
                state == DlnaTransportState.PLAYING &&
                    progress != null &&
                    progress.positionMs <= SWITCH_PLAY_FRESH_POSITION_MS &&
                    freshDuration -> return
                state == DlnaTransportState.PLAYING ||
                    state == DlnaTransportState.BUFFERING ||
                    !freshDuration -> Unit
                else -> {
                    try {
                        transport.play()
                    } catch (_: Exception) {
                    }
                }
            }
        }
    }

    private fun matchesExpectedDuration(actualMs: Long, expectedMs: Long): Boolean {
        if (actualMs <= 0L || expectedMs <= 0L) return true
        val tolerance = maxOf(SWITCH_DURATION_TOLERANCE_MS, expectedMs / 10L)
        return kotlin.math.abs(actualMs - expectedMs) <= tolerance
    }

    /** Ends an active cast after the phone loses its LAN network (Wi-Fi/ethernet). */
    suspend fun abortForNetworkLoss(): Boolean = mutex.withLock {
        if (!state.casting) return@withLock false
        currentSessionId = 0L
        synchronized(pollLock) { pollFailures = 0 }
        val job = pollJob
        pollJob = null
        try {
            transport.stop()
        } catch (_: Exception) {
        }
        publish(
            DlnaCastState(
                phase = DlnaPhase.ERROR,
                errorCode = "NETWORK_LOST",
                errorMessage = "局域网连接已断开，已退出投放并恢复本机播放",
            ),
        )
        job?.cancel()
        true
    }

    suspend fun play(): Boolean {
        val ok = mutex.withLock {
            if (!supported || !state.casting || state.phase == DlnaPhase.CONNECTING) return@withLock false
            val success = try {
                transport.play()
            } catch (e: Exception) {
                false
            }
            if (success) {
                updateStateIfChanged { current ->
                    if (current.casting) current.copy(phase = DlnaPhase.PLAYING) else current
                }
            }
            success
        }
        if (!ok) refreshNow()
        return ok
    }

    suspend fun pause(): Boolean {
        val ok = mutex.withLock {
            if (!supported || !state.casting || state.phase == DlnaPhase.CONNECTING) return@withLock false
            val success = try {
                transport.pause()
            } catch (e: Exception) {
                false
            }
            if (success) {
                updateStateIfChanged { current ->
                    if (current.casting) current.copy(phase = DlnaPhase.PAUSED) else current
                }
            }
            success
        }
        if (!ok) refreshNow()
        return ok
    }

    suspend fun seek(positionMs: Long): Boolean {
        val ok = mutex.withLock {
            if (!supported || !state.casting || state.phase == DlnaPhase.CONNECTING) return@withLock false
            val duration = state.durationMs
            val target = if (duration > 0L) positionMs.coerceIn(0L, duration) else positionMs.coerceAtLeast(0L)
            val success = try {
                transport.seek(target)
            } catch (e: Exception) {
                false
            }
            if (success) {
                synchronized(stateLock) { nearEndNotified = false }
                updateStateIfChanged(notify = false) { current ->
                    if (current.casting) current.copy(positionMs = target) else current
                }
            }
            success
        }
        if (ok) refreshNow()
        return ok
    }

    suspend fun setVolume(volume: Int): Boolean {
        val clamped = volume.coerceIn(0, 100)
        return mutex.withLock {
            if (!supported || !state.casting || state.phase == DlnaPhase.CONNECTING) return@withLock false
            val ok = try {
                transport.setVolume(clamped)
            } catch (e: Exception) {
                false
            }
            if (ok) {
                updateStateIfChanged { current ->
                    if (current.casting) current.copy(volume = clamped) else current
                }
            }
            ok
        }
    }

    suspend fun disconnect(): Boolean = mutex.withLock {
        val hadState = state != DlnaCastState()
        currentSessionId = 0L
        synchronized(pollLock) { pollFailures = 0 }
        synchronized(stateLock) { nearEndNotified = false }
        val job = pollJob
        pollJob = null
        if (state.casting) {
            try {
                transport.stop()
            } catch (e: Exception) {
                // Best-effort: the renderer may already be unreachable.
            }
        }
        job?.cancel()
        if (hadState) publish(DlnaCastState())
        hadState
    }

    /**
     * Polls the renderer without blocking cast/control commands. A fetched
     * snapshot is applied only if the session and state revision are still the
     * ones observed before the request, so a lagging poll can never overwrite a
     * newer switch/seek/pause state or publish out-of-order notifications.
     */
    internal suspend fun refreshNow(): DlnaCastState {
        val sessionId = currentSessionId
        val snapshot = state
        if (sessionId == 0L || !snapshot.casting || snapshot.phase == DlnaPhase.CONNECTING) return snapshot
        val revision = synchronized(stateLock) { stateRevision }
        val progress = try {
            transport.fetchProgress()
        } catch (e: Exception) {
            null
        }
        if (progress == null) {
            val failures = synchronized(pollLock) {
                pollFailures += 1
                pollFailures
            }
            if (failures >= MAX_POLL_FAILURES) {
                mutex.withLock { endSessionLostLocked(sessionId, revision) }
            }
            return state
        }
        synchronized(pollLock) { pollFailures = 0 }
        return applyProgress(sessionId, revision, progress)
    }

    private fun applyProgress(
        sessionId: Long,
        expectedRevision: Long,
        progress: DlnaProgress,
    ): DlnaCastState = synchronized(stateLock) {
        if (currentSessionId != sessionId) return state
        val old = state
        if (!old.casting || old.phase == DlnaPhase.CONNECTING) return old
        if (stateRevision != expectedRevision) return old
        val duration = if (progress.durationMs > 0L) progress.durationMs else old.durationMs
        val position = if (duration > 0L) {
            progress.positionMs.coerceIn(0L, duration)
        } else {
            progress.positionMs.coerceAtLeast(0L)
        }
        val updated = old.copy(
            positionMs = position,
            durationMs = duration,
            phase = mapPhase(progress.state),
        )
        state = updated
        stateRevision += 1
        var triggerNearEnd = false
        if (!nearEndNotified && isNearEnd(previousPhase = old.phase, durationMs = duration, positionMs = position, transportState = progress.state)) {
            nearEndNotified = true
            triggerNearEnd = true
        }
        if (updated.phase != old.phase || updated.durationMs != old.durationMs) {
            for (listener in listeners) listener.onStateChanged(updated)
        }
        val progressEvent = DlnaProgress(
            positionMs = updated.positionMs,
            durationMs = updated.durationMs,
            state = mapTransportState(updated.phase),
            trackSeq = updated.trackSeq,
        )
        for (listener in listeners) listener.onProgress(progressEvent)
        if (triggerNearEnd) {
            for (listener in listeners) listener.onNearEnd(updated)
        }
        updated
    }

    private fun isNearEnd(
        previousPhase: DlnaPhase,
        durationMs: Long,
        positionMs: Long,
        transportState: DlnaTransportState,
    ): Boolean {
        if (durationMs <= 0L) return false
        val remaining = durationMs - positionMs
        return when (transportState) {
            DlnaTransportState.PLAYING -> remaining <= NEAR_END_PLAYING_MS
            DlnaTransportState.PAUSED, DlnaTransportState.STOPPED ->
                previousPhase == DlnaPhase.PLAYING && remaining <= NEAR_END_PAUSED_MS
            else -> false
        }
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
        currentSessionId = 0L
        coroutineScope.cancel()
        try {
            transport.release()
        } catch (_: Exception) {
        }
    }

    private fun startPolling(sessionId: Long) {
        pollJob?.cancel()
        pollJob = coroutineScope.launch {
            while (isActive && currentSessionId == sessionId) {
                delay(pollIntervalMs)
                if (currentSessionId != sessionId) break
                refreshNow()
            }
        }
    }

    private suspend fun endSessionLostLocked(sessionId: Long, expectedRevision: Long) {
        val stillCurrent = synchronized(stateLock) {
            currentSessionId == sessionId && state.casting && stateRevision == expectedRevision
        }
        if (!stillCurrent) return
        currentSessionId = 0L
        synchronized(pollLock) { pollFailures = 0 }
        synchronized(stateLock) { nearEndNotified = false }
        val job = pollJob
        pollJob = null
        try {
            transport.stop()
        } catch (_: Exception) {
        }
        publish(
            DlnaCastState(
                phase = DlnaPhase.ERROR,
                errorCode = "DEVICE_LOST",
                errorMessage = "投放设备已离线或连接中断，已退出投放",
            ),
        )
        job?.cancel()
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
        if (host == "melune.local.cache" || host == "localhost" || host == "127.0.0.1" || host == "::1") {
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

    private fun updateStateIfChanged(notify: Boolean = true, transform: (DlnaCastState) -> DlnaCastState) {
        synchronized(stateLock) {
            val before = state
            val after = transform(before)
            if (after == before) return
            state = after
            stateRevision += 1
            if (notify) {
                for (listener in listeners) listener.onStateChanged(after)
            }
        }
    }

    private fun publish(newState: DlnaCastState) {
        synchronized(stateLock) {
            state = newState
            stateRevision += 1
            for (listener in listeners) listener.onStateChanged(newState)
        }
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
        private const val SWITCH_PLAY_FRESH_POSITION_MS = 3_000L
        private const val SWITCH_DURATION_TOLERANCE_MS = 2_000L
        private const val SWITCH_RESET_NEAR_END_MS = 2_000L
        private const val SWITCH_RESET_SETTLE_MS = 300L
    }
}
