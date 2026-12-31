package com.xhd2005.puretone.v3

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.OpenableColumns
import androidx.annotation.OptIn
import androidx.core.content.ContextCompat
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import com.google.common.util.concurrent.ListenableFuture
import com.xhd2005.puretone.v3.player.DlnaCastController
import com.xhd2005.puretone.v3.player.DlnaCastRequest
import com.xhd2005.puretone.v3.player.DlnaCastRuntime
import com.xhd2005.puretone.v3.player.DlnaCastState
import com.xhd2005.puretone.v3.player.DlnaDevice
import com.xhd2005.puretone.v3.player.DlnaProgress
import com.xhd2005.puretone.v3.player.EchoPlaybackService
import com.xhd2005.puretone.v3.player.NativeCatalogTrack
import com.xhd2005.puretone.v3.player.NativeLyricLine
import com.xhd2005.puretone.v3.player.NativeLyricWord
import com.xhd2005.puretone.v3.player.PlayerBridgeListener
import com.xhd2005.puretone.v3.player.QueuedTrackEntry
import com.xhd2005.puretone.v3.player.SpatialEffectRepository
import com.xhd2005.puretone.v3.player.TrackMetadataPayload
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

/**
 * Pure Flutter Platform Channel bridge directly wired to MELUNE's Kotlin Media3/ExoPlayer +
 * 10-band EQ + Convolver Spatial Audio + DLNA Cast + External Lyrics + DSD + LRU Cache service.
 */
@OptIn(UnstableApi::class)
class MelunePlayerBridge(
    private val appContext: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler, PlayerBridgeListener {

    private data class PendingSpatialEffect(
        val id: String,
        val bytes: ByteArray,
        val wetMix: Double,
    )

    private data class PendingExternalLyricsConfig(
        val lockScreen: Boolean?,
        val liveLyricPreferTitle: Boolean?,
        val bluetoothCarLyrics: Boolean?,
    )

    private data class PendingTransitionConfig(
        val mode: String,
        val durationMs: Int,
        val beatSync: Boolean,
        val fadeInEnabled: Boolean,
        val fadeInMs: Int,
    )

    private data class PendingLyricsTimeline(
        val lines: List<NativeLyricLine>,
        val offsetMs: Long,
        val showTranslation: Boolean,
        val trackSeq: Int = -1,
    )

    private data class PendingBrowseCatalogs(
        val queue: List<NativeCatalogTrack>? = null,
        val currentIndex: Int? = null,
        val favorites: List<NativeCatalogTrack>? = null,
        val localTracks: List<NativeCatalogTrack>? = null,
    )

    private val methodChannel = MethodChannel(messenger, METHOD_CHANNEL)
    private val eventChannel = EventChannel(messenger, EVENT_CHANNEL)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioExecutor = Executors.newCachedThreadPool()
    private val bridgeScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private val spatialRepo by lazy { SpatialEffectRepository(appContext) }
    private val dlnaController by lazy { DlnaCastRuntime.get(appContext) }
    private val discoveredDlnaDevices = ConcurrentHashMap<String, DlnaDevice>()
    private var dlnaDiscoveryJob: Job? = null
    private var dlnaListenerAttached = false

    private val dlnaListener = object : DlnaCastController.Listener {
        override fun onStateChanged(state: DlnaCastState) {
            emitEvent("dlnaState", dlnaStateToMap(state))
        }

        override fun onProgress(progress: DlnaProgress) {
            val state = dlnaController.currentState
            val payload = dlnaStateToMap(state).toMutableMap()
            payload["positionMs"] = progress.positionMs
            payload["durationMs"] = progress.durationMs
            payload["positionSec"] = progress.positionMs / 1000.0
            payload["durationSec"] = progress.durationMs / 1000.0
            emitEvent("dlnaState", payload)
        }

        override fun onNearEnd(state: DlnaCastState) {
            val payload = dlnaStateToMap(state).toMutableMap()
            payload["nearEnd"] = true
            emitEvent("dlnaState", payload)
        }
    }

    @Volatile
    private var eventSink: EventChannel.EventSink? = null
    private var controllerFuture: ListenableFuture<MediaController>? = null

    private var pendingEqPreset: String? = null
    private var pendingEqBands: DoubleArray? = null
    private var pendingLoudness: Pair<Boolean, Double>? = null
    private var pendingExclusiveAudio: Boolean? = null
    private var pendingTransition: PendingTransitionConfig? = null
    private var pendingOutputGainDb: Double? = null
    private var pendingIgnoreBriefFocusLoss: Boolean? = null
    private var pendingSpatialEffect: PendingSpatialEffect? = null
    private var pendingSpatialWetMix: Double? = null
    private var pendingSpatialClear: Boolean = false
    private var pendingExternalLyrics: PendingExternalLyricsConfig? = null
    private var pendingLyricsTimeline: PendingLyricsTimeline? = null
    private var pendingBrowseCatalogs: PendingBrowseCatalogs? = null
    private val pendingLoadCount = AtomicInteger(0)

    init {
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
        EchoPlaybackService.bridgeListener = this
        // Bind lazily on first playback/control call so cold start never blocks or wakes FGS prematurely.
    }

    private fun ensureDlnaListenerAttached() {
        if (!dlnaListenerAttached) {
            dlnaListenerAttached = true
            dlnaController.addListener(dlnaListener)
        }
    }

    private fun applyPendingAudioSettings(svc: EchoPlaybackService) {
        pendingEqPreset?.let { preset ->
            pendingEqPreset = null
            runCatching { svc.setEqPreset(preset) }
        }
        pendingEqBands?.let { bands ->
            pendingEqBands = null
            runCatching { svc.setEqBands(bands) }
        }
        pendingLoudness?.let { (enabled, lufs) ->
            pendingLoudness = null
            runCatching { svc.setLoudnessConfig(enabled, lufs) }
        }
        pendingExclusiveAudio?.let { enabled ->
            pendingExclusiveAudio = null
            runCatching { svc.setExclusiveAudioMode(enabled) }
        }
        pendingTransition?.let { cfg ->
            pendingTransition = null
            runCatching {
                svc.setTransitionConfig(
                    cfg.mode,
                    cfg.durationMs,
                    cfg.beatSync,
                    cfg.fadeInEnabled,
                    cfg.fadeInMs,
                )
            }
        }
        pendingOutputGainDb?.let { db ->
            pendingOutputGainDb = null
            runCatching { svc.setOutputGainDb(db) }
        }
        pendingIgnoreBriefFocusLoss?.let { enabled ->
            pendingIgnoreBriefFocusLoss = null
            runCatching { svc.setIgnoreBriefAudioFocusLoss(enabled) }
        }
        if (pendingSpatialClear) {
            pendingSpatialClear = false
            pendingSpatialEffect = null
            pendingSpatialWetMix = null
            runCatching { svc.clearSpatialEffect() }
        }
        pendingSpatialEffect?.let { fx ->
            pendingSpatialEffect = null
            runCatching { svc.applySpatialEffectBytes(fx.id, fx.bytes, fx.wetMix) }
        }
        pendingSpatialWetMix?.let { mix ->
            pendingSpatialWetMix = null
            runCatching { svc.setSpatialWetMix(mix) }
        }
        pendingExternalLyrics?.let { cfg ->
            pendingExternalLyrics = null
            applyExternalLyricsToService(svc, cfg)
        }
        pendingBrowseCatalogs?.let { catalogs ->
            pendingBrowseCatalogs = null
            runCatching {
                svc.syncBrowseCatalogs(
                    queue = catalogs.queue,
                    currentIndex = catalogs.currentIndex,
                    favorites = catalogs.favorites,
                    localTracks = catalogs.localTracks,
                )
            }
        }
    }

    private fun flushPendingLyricsTimeline(svc: EchoPlaybackService) {
        val pending = pendingLyricsTimeline ?: return
        pendingLyricsTimeline = null
        runCatching {
            svc.setDesktopLyricsTimeline(
                pending.lines,
                pending.offsetMs,
                pending.showTranslation,
                pending.trackSeq,
            )
        }
    }

    override fun onServiceReady(service: EchoPlaybackService) {
        mainHandler.post {
            applyPendingAudioSettings(service)
            if (pendingLoadCount.get() == 0) {
                flushPendingLyricsTimeline(service)
            }
        }
    }

    private fun applyExternalLyricsToService(svc: EchoPlaybackService, cfg: PendingExternalLyricsConfig) {
        if (cfg.lockScreen != null || cfg.liveLyricPreferTitle != null) {
            val enabled = cfg.lockScreen ?: false
            val preferTitle = cfg.liveLyricPreferTitle ?: true
            runCatching { svc.setNativeLiveLyricSyncEnabled(enabled, preferTitle) }
        }
        if (cfg.bluetoothCarLyrics != null) {
            runCatching { svc.setBluetoothCarLyrics(cfg.bluetoothCarLyrics) }
        }
    }

    fun dispose() {
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        eventSink = null
        dlnaDiscoveryJob?.cancel()
        dlnaDiscoveryJob = null
        if (dlnaListenerAttached) {
            runCatching { dlnaController.removeListener(dlnaListener) }
            dlnaListenerAttached = false
        }
        bridgeScope.cancel()
        ioExecutor.shutdownNow()
        if (EchoPlaybackService.bridgeListener === this) {
            EchoPlaybackService.bridgeListener = null
        }
        controllerFuture?.let { MediaController.releaseFuture(it) }
        controllerFuture = null
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    private fun emitEvent(type: String, payload: Map<String, Any?>) {
        if (eventSink == null) return
        val full = HashMap<String, Any?>(payload.size + 1)
        full["type"] = type
        full.putAll(payload)
        mainHandler.post {
            try {
                eventSink?.success(full)
            } catch (_: Exception) {
            }
        }
    }

    private fun startPlaybackServiceIfNeeded(autoPlay: Boolean) {
        if (!autoPlay) return
        try {
            appContext.startService(Intent(appContext, EchoPlaybackService::class.java))
        } catch (_: Exception) {
        }
    }

    private fun ensureServiceBound(
        onTimeout: (() -> Unit)? = null,
        onReady: (EchoPlaybackService) -> Unit,
    ) {
        EchoPlaybackService.activeService?.let {
            applyPendingAudioSettings(it)
            onReady(it)
            return
        }
        mainHandler.post {
            EchoPlaybackService.activeService?.let {
                applyPendingAudioSettings(it)
                onReady(it)
                return@post
            }
            if (controllerFuture == null) {
                runCatching {
                    val token = SessionToken(appContext, ComponentName(appContext, EchoPlaybackService::class.java))
                    controllerFuture = MediaController.Builder(appContext, token).buildAsync()
                }
            }
            val settled = AtomicBoolean(false)
            fun deliver(svc: EchoPlaybackService) {
                if (settled.compareAndSet(false, true)) {
                    applyPendingAudioSettings(svc)
                    onReady(svc)
                }
            }
            fun failTimeout() {
                if (settled.compareAndSet(false, true)) onTimeout?.invoke()
            }
            val deadlineMs = SystemClock.uptimeMillis() + 3000L
            fun pollUntilReady() {
                if (settled.get()) return
                val svc = EchoPlaybackService.activeService
                if (svc != null) {
                    deliver(svc)
                    return
                }
                if (SystemClock.uptimeMillis() >= deadlineMs) {
                    failTimeout()
                    return
                }
                mainHandler.postDelayed({ pollUntilReady() }, 100L)
            }
            controllerFuture?.addListener(
                {
                    val svc = EchoPlaybackService.activeService
                    if (svc != null) deliver(svc) else pollUntilReady()
                },
                ContextCompat.getMainExecutor(appContext),
            )
            mainHandler.postDelayed({ pollUntilReady() }, 150L)
        }
    }

    private fun parseStringMap(raw: Any?): Map<String, String> {
        if (raw !is Map<*, *>) return emptyMap()
        val out = LinkedHashMap<String, String>()
        for ((k, v) in raw.entries) {
            val key = k?.toString()?.trim().orEmpty()
            val value = v?.toString()?.trim().orEmpty()
            if (key.isNotEmpty() && value.isNotEmpty()) {
                out[key] = value
            }
        }
        return out
    }

    private fun dlnaDeviceToMap(device: DlnaDevice): Map<String, Any?> {
        val cleanAddr = device.address.trim()
        val hostPart = cleanAddr.substringBefore(':').trim()
        val portPart = cleanAddr.substringAfter(':', "").toIntOrNull() ?: 0
        return mapOf(
            "udn" to device.id,
            "id" to device.id,
            "name" to device.name,
            "address" to cleanAddr,
            "host" to hostPart,
            "port" to portPart,
            "isTv" to device.isTv,
        )
    }

    private fun dlnaStateToMap(state: DlnaCastState): Map<String, Any?> = buildMap {
        put("casting", state.casting)
        put("phase", state.phase.wire)
        put("title", state.title)
        put("artist", state.artist)
        put("album", state.album)
        put("coverUrl", state.coverUrl)
        put("positionMs", state.positionMs)
        put("durationMs", state.durationMs)
        put("positionSec", state.positionMs / 1000.0)
        put("durationSec", state.durationMs / 1000.0)
        put("volume", state.volume)
        put("songId", state.songId)
        put("reloadLocal", state.reloadLocal)
        state.resumeLocal?.let { put("resumeLocal", it) }
        put("mimeType", state.mimeType)
        put("isTrial", state.isTrial)
        put("errorCode", state.errorCode)
        put("errorMessage", state.errorMessage)
        put("trackSeq", state.trackSeq)
        put("deviceName", state.device?.name ?: "")
        put("device", state.device?.let { dlnaDeviceToMap(it) })
    }

    private fun emitDlnaDevicesEvent() {
        val list = discoveredDlnaDevices.values.map { dlnaDeviceToMap(it) }
        emitEvent("dlnaDevices", mapOf("devices" to list))
    }

    private fun resolveDlnaDeviceFromCall(call: MethodCall): DlnaDevice? {
        val udn = (call.argument<String>("udn") ?: call.argument<String>("deviceId") ?: "").trim()
        if (udn.isNotEmpty()) {
            discoveredDlnaDevices[udn]?.let { return it }
            val activeDev = dlnaController.currentState.device
            if (activeDev != null && activeDev.id == udn) return activeDev
        }
        val rawDev = call.argument<Map<*, *>>("device")
        if (rawDev != null) {
            val id = (rawDev["udn"] ?: rawDev["id"])?.toString()?.trim().orEmpty()
            val name = rawDev["name"]?.toString()?.trim().orEmpty()
            val address = rawDev["address"]?.toString()?.trim().orEmpty()
            val isTv = rawDev["isTv"] == true
            if (id.isNotEmpty() && name.isNotEmpty()) {
                return DlnaDevice(id = id, name = name, address = address, isTv = isTv).also {
                    discoveredDlnaDevices[it.id] = it
                }
            }
        }
        return dlnaController.currentState.device
    }

    @Suppress("UNCHECKED_CAST")
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "loadAndPlay" -> {
                val url = (call.argument<String>("url") ?: "").trim()
                if (url.isEmpty()) {
                    result.error("INVALID_ARG", "Missing url", null)
                    return
                }
                val headers = parseStringMap(call.argument<Any?>("headers"))
                val metaRaw = call.argument<Map<String, Any?>>("metadata") ?: emptyMap()
                val metadata = TrackMetadataPayload(
                    title = metaRaw["title"]?.toString()?.takeIf { it.isNotBlank() } ?: "未知歌曲",
                    artist = metaRaw["artist"]?.toString()?.takeIf { it.isNotBlank() } ?: "未知歌手",
                    album = metaRaw["album"]?.toString() ?: "",
                    coverUrl = metaRaw["coverUrl"]?.toString()?.takeIf { it.isNotBlank() },
                    durationMs = (metaRaw["durationMs"] as? Number)?.toLong() ?: 0L,
                )
                val autoPlay = call.argument<Boolean>("autoPlay") ?: true
                val trackSeq = (call.argument<Number>("trackSeq"))?.toInt() ?: 0
                val cacheKey = call.argument<String>("cacheKey")?.takeIf { it.isNotBlank() }
                val queueIndex = (call.argument<Number>("queueIndex"))?.toInt() ?: -1
                val startPositionMs = ((call.argument<Number>("startPositionMs"))?.toLong() ?: 0L).coerceAtLeast(0L)
                val songId = call.argument<String>("songId") ?: ""
                val hash = call.argument<String>("hash") ?: ""
                val albumId = call.argument<String>("albumId") ?: ""
                val mixSongId = (call.argument<Number>("mixSongId"))?.toLong() ?: 0L

                pendingLoadCount.incrementAndGet()
                startPlaybackServiceIfNeeded(autoPlay)
                ensureServiceBound(onTimeout = {
                    pendingLoadCount.decrementAndGet()
                    result.error("SERVICE_UNAVAILABLE", "Playback service unavailable", null)
                }) { svc ->
                    try {
                        svc.loadTrack(
                            url = url,
                            headers = headers,
                            metadata = metadata,
                            autoPlay = autoPlay,
                            trackSeq = trackSeq,
                            cacheKey = cacheKey,
                            queueIndex = queueIndex,
                            startPositionMs = startPositionMs,
                            isRecovery = false,
                            variantId = "",
                            audioTrackIndex = -1,
                            resolvedAtMs = System.currentTimeMillis(),
                            songId = songId,
                            hash = hash,
                            albumId = albumId,
                            mixSongId = mixSongId,
                        )
                    } finally {
                        if (pendingLoadCount.decrementAndGet() == 0) {
                            flushPendingLyricsTimeline(svc)
                        }
                    }
                    result.success(true)
                }
            }

            "loadTrackWithCrossfade" -> {
                val url = (call.argument<String>("url") ?: "").trim()
                if (url.isEmpty()) {
                    result.error("INVALID_ARG", "Missing url", null)
                    return
                }
                val headers = parseStringMap(call.argument<Any?>("headers"))
                val metaRaw = call.argument<Map<String, Any?>>("metadata") ?: emptyMap()
                val metadata = TrackMetadataPayload(
                    title = metaRaw["title"]?.toString()?.takeIf { it.isNotBlank() } ?: "未知歌曲",
                    artist = metaRaw["artist"]?.toString()?.takeIf { it.isNotBlank() } ?: "未知歌手",
                    album = metaRaw["album"]?.toString() ?: "",
                    coverUrl = metaRaw["coverUrl"]?.toString()?.takeIf { it.isNotBlank() },
                    durationMs = (metaRaw["durationMs"] as? Number)?.toLong() ?: 0L,
                )
                val autoPlay = call.argument<Boolean>("autoPlay") ?: true
                val trackSeq = (call.argument<Number>("trackSeq"))?.toInt() ?: 0
                val cacheKey = call.argument<String>("cacheKey")?.takeIf { it.isNotBlank() }
                val queueIndex = (call.argument<Number>("queueIndex"))?.toInt() ?: -1
                val fadeDurationMs = ((call.argument<Number>("fadeDurationMs"))?.toLong() ?: 900L).coerceIn(350L, 5000L)
                val songId = call.argument<String>("songId") ?: ""
                val hash = call.argument<String>("hash") ?: ""
                val albumId = call.argument<String>("albumId") ?: ""
                val mixSongId = (call.argument<Number>("mixSongId"))?.toLong() ?: 0L

                pendingLoadCount.incrementAndGet()
                startPlaybackServiceIfNeeded(autoPlay)
                ensureServiceBound(onTimeout = {
                    pendingLoadCount.decrementAndGet()
                    result.error("SERVICE_UNAVAILABLE", "Playback service unavailable", null)
                }) { svc ->
                    try {
                        svc.crossfadeToTrack(
                            url = url,
                            headers = headers,
                            metadata = metadata,
                            autoPlay = autoPlay,
                            trackSeq = trackSeq,
                            cacheKey = cacheKey,
                            queueIndex = queueIndex,
                            fadeDurationMs = fadeDurationMs,
                            variantId = "",
                            audioTrackIndex = -1,
                            resolvedAtMs = System.currentTimeMillis(),
                            songId = songId,
                            hash = hash,
                            albumId = albumId,
                            mixSongId = mixSongId,
                        )
                    } finally {
                        if (pendingLoadCount.decrementAndGet() == 0) {
                            flushPendingLyricsTimeline(svc)
                        }
                    }
                    result.success(true)
                }
            }

            "play" -> {
                startPlaybackServiceIfNeeded(true)
                ensureServiceBound(onTimeout = { result.success(false) }) { svc ->
                    svc.play()
                    result.success(true)
                }
            }

            "pause" -> {
                EchoPlaybackService.activeService?.pause()
                result.success(true)
            }

            "stop" -> {
                EchoPlaybackService.activeService?.stopPlayback()
                result.success(true)
            }

            "seekTo" -> {
                val posMs = (call.argument<Number>("positionMs"))?.toLong() ?: 0L
                EchoPlaybackService.activeService?.seekTo(posMs)
                result.success(true)
            }

            "setVolume" -> {
                val vol = (call.argument<Number>("volume"))?.toFloat() ?: 1.0f
                EchoPlaybackService.activeService?.setVolume(vol)
                result.success(true)
            }

            "setSpeed" -> {
                val speed = (call.argument<Number>("speed"))?.toFloat() ?: 1.0f
                EchoPlaybackService.activeService?.setSpeed(speed)
                result.success(true)
            }

            "setRepeatOne" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                EchoPlaybackService.activeService?.setRepeatOne(enabled)
                result.success(true)
            }

            "setFavoriteState" -> {
                val favorite = call.argument<Boolean>("favorite") ?: false
                EchoPlaybackService.activeService?.setFavoriteState(favorite)
                result.success(true)
            }

            "setPlayModeState" -> {
                val mode = call.argument<String>("mode") ?: "sequence"
                EchoPlaybackService.activeService?.setPlayModeState(mode)
                result.success(true)
            }

            "setEqPreset" -> {
                val preset = call.argument<String>("preset") ?: "flat"
                val svc = EchoPlaybackService.activeService
                if (svc != null) {
                    svc.setEqPreset(preset)
                } else {
                    pendingEqPreset = preset
                }
                result.success(true)
            }

            "setEqBands" -> {
                val raw = call.argument<List<Number>>("bands") ?: emptyList()
                val gains = DoubleArray(10) { idx -> if (idx < raw.size) raw[idx].toDouble() else 0.0 }
                val svc = EchoPlaybackService.activeService
                if (svc != null) {
                    svc.setEqBands(gains)
                } else {
                    pendingEqBands = gains
                }
                result.success(true)
            }

            "setLoudnessLeveling" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                val targetLufs = (call.argument<Number>("targetLufs"))?.toDouble() ?: -14.0
                val svc = EchoPlaybackService.activeService
                if (svc != null) {
                    svc.setLoudnessConfig(enabled, targetLufs)
                } else {
                    pendingLoudness = Pair(enabled, targetLufs)
                }
                result.success(true)
            }

            "setExclusiveAudioMode" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                val svc = EchoPlaybackService.activeService
                if (svc != null) {
                    val statusJson = svc.setExclusiveAudioMode(enabled)
                    result.success(jsonObjectToMap(statusJson))
                } else {
                    pendingExclusiveAudio = enabled
                    result.success(
                        mapOf(
                            "requested" to enabled,
                            "active" to false,
                            "mode" to "shared",
                            "deviceName" to "",
                            "sampleRate" to 0,
                            "bitDepth" to 0,
                            "isUsbDevice" to false,
                            "dspBypassed" to false,
                            "fallbackReason" to if (enabled) "等待插入 USB DAC 或开始播放以协商直通" else "",
                        ),
                    )
                }
            }

            "getExclusiveAudioStatus" -> {
                val svc = EchoPlaybackService.activeService
                if (svc != null) {
                    result.success(jsonObjectToMap(svc.getExclusiveAudioStatusJson()))
                } else {
                    result.success(
                        mapOf(
                            "requested" to (pendingExclusiveAudio == true),
                            "active" to false,
                            "mode" to "shared",
                            "deviceName" to "",
                            "sampleRate" to 0,
                            "bitDepth" to 0,
                            "isUsbDevice" to false,
                            "dspBypassed" to false,
                            "fallbackReason" to "",
                        ),
                    )
                }
            }

            "setTransitionConfig" -> {
                val mode = call.argument<String>("mode") ?: "natural"
                val durationMs = (call.argument<Number>("durationMs"))?.toInt()
                    ?: when (mode) {
                        "fade" -> 3500
                        "rhythm", "natural" -> 2500
                        "gapless" -> 1200
                        else -> 0
                    }
                val beatSync = call.argument<Boolean>("beatSync") ?: (mode == "rhythm" || mode == "natural")
                val fadeInEnabled = call.argument<Boolean>("fadeInEnabled") ?: (mode != "off")
                val fadeInMs = ((call.argument<Number>("fadeInMs"))?.toInt() ?: 500).coerceIn(200, 3000)
                val svc = EchoPlaybackService.activeService
                if (svc != null) {
                    svc.setTransitionConfig(mode, durationMs, beatSync, fadeInEnabled, fadeInMs)
                } else {
                    pendingTransition = PendingTransitionConfig(
                        mode = mode,
                        durationMs = durationMs,
                        beatSync = beatSync,
                        fadeInEnabled = fadeInEnabled,
                        fadeInMs = fadeInMs,
                    )
                }
                result.success(true)
            }

            "setOutputGainDb" -> {
                val gainDb = (call.argument<Number>("gainDb"))?.toDouble() ?: 2.5
                val svc = EchoPlaybackService.activeService
                if (svc != null) {
                    svc.setOutputGainDb(gainDb)
                } else {
                    pendingOutputGainDb = gainDb
                }
                result.success(true)
            }

            "setIgnoreBriefAudioFocusLoss" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                val svc = EchoPlaybackService.activeService
                if (svc != null) {
                    svc.setIgnoreBriefAudioFocusLoss(enabled)
                } else {
                    pendingIgnoreBriefFocusLoss = enabled
                }
                result.success(true)
            }

            // ---- Convolver Spatial Audio ----

            "applySpatialEffect" -> {
                val id = (call.argument<String>("id") ?: "").trim()
                val name = (call.argument<String>("name") ?: "").trim().ifEmpty { id }
                val source = (call.argument<String>("source") ?: "preset").trim().ifEmpty { "preset" }
                val irsUrl = (call.argument<String>("irsUrl") ?: call.argument<String>("url"))?.trim()
                val fallbackUrls = (call.argument<List<*>>("urls") ?: emptyList<Any?>())
                    .mapNotNull { it?.toString()?.trim()?.takeIf { s -> s.isNotEmpty() } }
                val wetMix = ((call.argument<Number>("wetMix"))?.toDouble() ?: 0.85).coerceIn(0.0, 1.0)
                val gainDb = (call.argument<Number>("gainDb"))?.toDouble()

                if (id.isEmpty()) {
                    pendingSpatialEffect = null
                    pendingSpatialWetMix = null
                    val svc = EchoPlaybackService.activeService
                    if (svc != null) {
                        svc.clearSpatialEffect()
                    } else {
                        pendingSpatialClear = true
                    }
                    result.success(mapOf("ok" to true, "id" to ""))
                    return
                }

                ioExecutor.execute {
                    try {
                        val bytes = spatialRepo.getOrDownloadBytes(
                            id = id,
                            name = name,
                            source = source,
                            url = irsUrl,
                            fallbackUrls = fallbackUrls,
                        )
                        if (bytes == null || bytes.isEmpty()) {
                            mainHandler.post {
                                result.success(mapOf("ok" to false, "error" to "未找到有效的脉冲音效文件"))
                            }
                            return@execute
                        }
                        val sanitizedId = SpatialEffectRepository.sanitizeId(id)
                        mainHandler.post {
                            pendingSpatialClear = false
                            val svc = EchoPlaybackService.activeService
                            if (svc != null) {
                                svc.applySpatialEffectBytes(sanitizedId, bytes, wetMix)
                                if (gainDb != null && gainDb.isFinite()) {
                                    svc.setOutputGainDb(gainDb)
                                }
                            } else {
                                pendingSpatialEffect = PendingSpatialEffect(sanitizedId, bytes, wetMix)
                                if (gainDb != null && gainDb.isFinite()) {
                                    pendingOutputGainDb = gainDb
                                }
                            }
                            result.success(
                                mapOf(
                                    "ok" to true,
                                    "id" to sanitizedId,
                                    "name" to name,
                                    "wetMix" to wetMix,
                                ),
                            )
                        }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.success(mapOf("ok" to false, "error" to (e.message ?: "空间音效加载失败")))
                        }
                    }
                }
            }

            "clearSpatialEffect" -> {
                pendingSpatialEffect = null
                pendingSpatialWetMix = null
                val svc = EchoPlaybackService.activeService
                if (svc != null) {
                    svc.clearSpatialEffect()
                } else {
                    pendingSpatialClear = true
                }
                result.success(true)
            }

            "setSpatialWetMix" -> {
                val wetMix = ((call.argument<Number>("wetMix"))?.toDouble() ?: 0.85).coerceIn(0.0, 1.0)
                val svc = EchoPlaybackService.activeService
                if (svc != null) {
                    svc.setSpatialWetMix(wetMix)
                } else {
                    pendingSpatialWetMix = wetMix
                    pendingSpatialEffect = pendingSpatialEffect?.copy(wetMix = wetMix)
                }
                result.success(true)
            }

            "importCustomIrs" -> {
                val rawUri = (call.argument<String>("uri") ?: "").trim()
                val customName = call.argument<String>("name")?.trim()?.takeIf { it.isNotEmpty() }
                if (rawUri.isEmpty()) {
                    result.success(mapOf("ok" to false, "error" to "缺少脉冲文件 URI"))
                    return
                }
                ioExecutor.execute {
                    try {
                        val parsedUri = if (rawUri.startsWith("content://") || rawUri.startsWith("file://")) {
                            Uri.parse(rawUri)
                        } else {
                            Uri.fromFile(File(rawUri))
                        }
                        var displayName = customName
                        if (displayName == null && rawUri.startsWith("content://")) {
                            appContext.contentResolver.query(
                                parsedUri,
                                arrayOf(OpenableColumns.DISPLAY_NAME),
                                null,
                                null,
                                null,
                            )?.use { c ->
                                if (c.moveToFirst()) displayName = c.getString(0)
                            }
                        }
                        val saved = spatialRepo.importFromUri(appContext.contentResolver, parsedUri, displayName)
                        mainHandler.post {
                            result.success(
                                mapOf(
                                    "ok" to true,
                                    "id" to saved.id,
                                    "name" to saved.name,
                                    "source" to saved.source,
                                    "fileName" to saved.fileName,
                                    "sizeBytes" to saved.sizeBytes,
                                    "addedAt" to saved.addedAt,
                                ),
                            )
                        }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.success(mapOf("ok" to false, "error" to (e.message ?: "导入脉冲文件失败")))
                        }
                    }
                }
            }

            "listLocalSpatialEffects" -> {
                ioExecutor.execute {
                    val items = spatialRepo.listCached().map { item ->
                        mapOf(
                            "id" to item.id,
                            "name" to item.name,
                            "source" to item.source,
                            "fileName" to item.fileName,
                            "sizeBytes" to item.sizeBytes,
                            "addedAt" to item.addedAt,
                        )
                    }
                    mainHandler.post { result.success(items) }
                }
            }

            "deleteLocalSpatialEffect" -> {
                val id = (call.argument<String>("id") ?: "").trim()
                ioExecutor.execute {
                    val ok = spatialRepo.deleteCached(id)
                    mainHandler.post { result.success(ok) }
                }
            }

            // ---- DLNA Cast ----

            "dlnaIsSupported" -> {
                ensureDlnaListenerAttached()
                result.success(dlnaController.isSupported())
            }

            "dlnaStartDiscovery" -> {
                ensureDlnaListenerAttached()
                if (!dlnaController.isSupported()) {
                    result.success(
                        mapOf(
                            "ok" to false,
                            "devices" to emptyList<Any>(),
                            "errorCode" to "UNSUPPORTED_ANDROID",
                            "errorMessage" to "当前系统版本低于 Android 7.0，暂不支持投放",
                        ),
                    )
                    return
                }
                val timeoutMs = ((call.argument<Number>("timeoutMs"))?.toLong() ?: 4000L).coerceIn(1000L, 10_000L)
                val targets = (call.argument<List<*>>("unicastTargets") ?: emptyList<Any?>())
                    .mapNotNull { it?.toString()?.trim()?.takeIf { s -> s.isNotEmpty() } }

                dlnaDiscoveryJob?.cancel()
                dlnaDiscoveryJob = bridgeScope.launch {
                    try {
                        val searchRes = dlnaController.search(timeoutMs, targets)
                        for (dev in searchRes.devices) {
                            discoveredDlnaDevices[dev.id] = dev
                        }
                        emitDlnaDevicesEvent()
                        result.success(
                            mapOf(
                                "ok" to searchRes.errorCode.isEmpty(),
                                "devices" to discoveredDlnaDevices.values.map { dlnaDeviceToMap(it) },
                                "errorCode" to searchRes.errorCode,
                                "errorMessage" to searchRes.errorMessage,
                            ),
                        )
                    } catch (e: Exception) {
                        result.success(
                            mapOf(
                                "ok" to false,
                                "devices" to discoveredDlnaDevices.values.map { dlnaDeviceToMap(it) },
                                "errorCode" to "SEARCH_FAILED",
                                "errorMessage" to (e.message ?: "搜索设备失败"),
                            ),
                        )
                    }
                }
            }

            "dlnaStopDiscovery" -> {
                dlnaDiscoveryJob?.cancel()
                dlnaDiscoveryJob = null
                result.success(true)
            }

            "dlnaGetDevices" -> {
                ensureDlnaListenerAttached()
                result.success(discoveredDlnaDevices.values.map { dlnaDeviceToMap(it) })
            }

            "dlnaProbeDevice" -> {
                ensureDlnaListenerAttached()
                val host = (call.argument<String>("host") ?: "").trim()
                val port = (call.argument<Number>("port"))?.toInt() ?: 0
                if (host.isEmpty()) {
                    result.success(mapOf("ok" to false, "devices" to emptyList<Any>(), "errorMessage" to "缺少设备 IP 地址"))
                    return
                }
                val targets = buildList {
                    if (port > 0) add("$host:$port")
                    add(host)
                }
                bridgeScope.launch {
                    try {
                        val searchRes = dlnaController.search(timeoutMs = 3500L, unicastTargets = targets)
                        for (dev in searchRes.devices) {
                            discoveredDlnaDevices[dev.id] = dev
                        }
                        emitDlnaDevicesEvent()
                        val matched = searchRes.devices.filter {
                            it.address.contains(host, ignoreCase = true)
                        }.ifEmpty { searchRes.devices }
                        result.success(
                            mapOf(
                                "ok" to matched.isNotEmpty(),
                                "device" to matched.firstOrNull()?.let { dlnaDeviceToMap(it) },
                                "devices" to discoveredDlnaDevices.values.map { dlnaDeviceToMap(it) },
                                "errorCode" to searchRes.errorCode,
                                "errorMessage" to if (matched.isEmpty() && searchRes.errorMessage.isEmpty()) "未在该地址发现 DLNA 渲染设备" else searchRes.errorMessage,
                            ),
                        )
                    } catch (e: Exception) {
                        result.success(
                            mapOf(
                                "ok" to false,
                                "devices" to discoveredDlnaDevices.values.map { dlnaDeviceToMap(it) },
                                "errorCode" to "PROBE_FAILED",
                                "errorMessage" to (e.message ?: "探测设备失败"),
                            ),
                        )
                    }
                }
            }

            "dlnaCastTrack" -> {
                ensureDlnaListenerAttached()
                val device = resolveDlnaDeviceFromCall(call)
                val url = (call.argument<String>("url") ?: "").trim()
                val title = (call.argument<String>("title") ?: "").trim()
                if (device == null || url.isEmpty() || title.isEmpty()) {
                    result.success(
                        mapOf(
                            "ok" to false,
                            "state" to dlnaStateToMap(dlnaController.currentState),
                            "errorCode" to "INVALID_REQUEST",
                            "errorMessage" to "投放参数不完整（缺少设备、音频地址或曲目标题）",
                        ),
                    )
                    return
                }
                val durationMsArg = (call.argument<Number>("durationMs"))?.toLong()
                val durationSecArg = (call.argument<Number>("durationSec"))?.toDouble() ?: 0.0
                val durationMs = durationMsArg ?: (durationSecArg * 1000.0).toLong().coerceAtLeast(0L)
                val rawTrackSeq = (call.argument<Number>("trackSeq"))?.toInt() ?: 0
                val isSameDeviceSwitch = dlnaController.isCasting && dlnaController.currentState.device?.id == device.id
                val resolvedTrackSeq = if (rawTrackSeq <= 0 && isSameDeviceSwitch && dlnaController.currentState.trackSeq > 0) {
                    dlnaController.currentState.trackSeq + 1
                } else {
                    rawTrackSeq
                }
                val req = DlnaCastRequest(
                    device = device,
                    url = url,
                    title = title,
                    artist = (call.argument<String>("artist") ?: "").trim(),
                    album = (call.argument<String>("album") ?: "").trim(),
                    coverUrl = (call.argument<String>("coverUrl") ?: "").trim(),
                    durationMs = durationMs,
                    mimeTypeHint = (call.argument<String>("mimeType") ?: "").trim(),
                    headers = parseStringMap(call.argument<Any?>("headers")),
                    isTrial = call.argument<Boolean>("isTrial") ?: false,
                    songId = (call.argument<String>("songId") ?: "").trim(),
                    trackSeq = resolvedTrackSeq,
                )
                bridgeScope.launch {
                    try {
                        val castRes = withContext(NonCancellable) {
                            if (dlnaController.isCasting && dlnaController.currentState.device?.id == device.id) {
                                dlnaController.switchTrack(req)
                            } else {
                                if (dlnaController.isCasting) {
                                    runCatching { dlnaController.disconnect(resumeLocal = false) }
                                }
                                dlnaController.cast(req)
                            }
                        }
                        result.success(
                            mapOf(
                                "ok" to castRes.ok,
                                "state" to dlnaStateToMap(castRes.state),
                                "errorCode" to castRes.errorCode,
                                "errorMessage" to castRes.errorMessage,
                            ),
                        )
                    } catch (e: Exception) {
                        result.success(
                            mapOf(
                                "ok" to false,
                                "state" to dlnaStateToMap(dlnaController.currentState),
                                "errorCode" to "CAST_FAILED",
                                "errorMessage" to (e.message ?: "投放失败"),
                            ),
                        )
                    }
                }
            }

            "dlnaControl" -> {
                ensureDlnaListenerAttached()
                val action = (call.argument<String>("action") ?: "").trim().lowercase()
                val posMs = (call.argument<Number>("positionMs"))?.toLong()
                    ?: ((call.argument<Number>("positionSec"))?.toDouble()?.times(1000.0)?.toLong() ?: 0L)
                val vol = (call.argument<Number>("volume"))?.toInt()
                val resumeLocal = if (call.hasArgument("resumeLocal")) call.argument<Boolean>("resumeLocal") else null
                bridgeScope.launch {
                    val ok = try {
                        when (action) {
                            "play" -> dlnaController.play()
                            "pause" -> dlnaController.pause()
                            "stop", "disconnect" -> dlnaController.disconnect(resumeLocal)
                            "seek" -> dlnaController.seek(posMs.coerceAtLeast(0L))
                            "volume" -> if (vol != null) dlnaController.setVolume(vol) else false
                            else -> false
                        }
                    } catch (_: Exception) {
                        false
                    }
                    result.success(
                        mapOf(
                            "ok" to ok,
                            "state" to dlnaStateToMap(dlnaController.currentState),
                        ),
                    )
                }
            }

            "dlnaSetVolume" -> {
                ensureDlnaListenerAttached()
                val volume = (call.argument<Number>("volume"))?.toInt()
                if (volume == null) {
                    result.success(mapOf("ok" to false, "errorMessage" to "缺少音量参数"))
                    return
                }
                bridgeScope.launch {
                    val ok = runCatching { dlnaController.setVolume(volume.coerceIn(0, 100)) }.getOrDefault(false)
                    result.success(
                        mapOf(
                            "ok" to ok,
                            "state" to dlnaStateToMap(dlnaController.currentState),
                        ),
                    )
                }
            }

            "dlnaGetState" -> {
                ensureDlnaListenerAttached()
                result.success(dlnaStateToMap(dlnaController.currentState))
            }

            // ---- External Lyrics (Lock-Screen / SuperLyric / Lyric-Getter / Bluetooth Car AVRCP) ----

            "setExternalLyricsConfig" -> {
                val lockScreen = if (call.hasArgument("lockScreen")) call.argument<Boolean>("lockScreen") else null
                val preferTitle = if (call.hasArgument("liveLyricPreferTitle")) call.argument<Boolean>("liveLyricPreferTitle") else null
                val bluetoothCar = if (call.hasArgument("bluetoothCarLyrics")) call.argument<Boolean>("bluetoothCarLyrics") else null
                val cfg = PendingExternalLyricsConfig(lockScreen, preferTitle, bluetoothCar)
                val svc = EchoPlaybackService.activeService
                if (svc != null) {
                    applyExternalLyricsToService(svc, cfg)
                } else {
                    pendingExternalLyrics = cfg
                }
                result.success(true)
            }

            "setLiveLyric" -> {
                val line = call.argument<String>("line") ?: ""
                EchoPlaybackService.activeService?.setLiveLyric(line)
                result.success(true)
            }

            // ---- Track Variant (Cloud Accompany / Multi-track Stem) ----

            "swapTrackVariantStream" -> {
                val url = (call.argument<String>("url") ?: "").trim()
                val headers = parseStringMap(call.argument<Any?>("headers"))
                val variantId = (call.argument<String>("variantId") ?: "accompany").trim()
                val audioTrackIndex = (call.argument<Number>("audioTrackIndex"))?.toInt() ?: -1
                val svc = EchoPlaybackService.activeService
                if (svc == null) {
                    result.success(mapOf("ok" to false, "error" to "播放器尚未就绪"))
                    return
                }
                svc.swapTrackVariantStream(url, headers, variantId, audioTrackIndex) { ok, err ->
                    mainHandler.post {
                        result.success(mapOf("ok" to ok, "error" to (err ?: "")))
                    }
                }
            }

            "selectVariantAudioTrack" -> {
                val audioTrackIndex = (call.argument<Number>("audioTrackIndex"))?.toInt() ?: -1
                val variantId = call.argument<String>("variantId")
                val svc = EchoPlaybackService.activeService
                if (svc == null) {
                    result.success(false)
                    return
                }
                svc.selectVariantAudioTrack(audioTrackIndex, variantId) { ok ->
                    mainHandler.post { result.success(ok) }
                }
            }

            "restoreOriginalTrackStream" -> {
                val svc = EchoPlaybackService.activeService
                if (svc == null) {
                    result.success(false)
                    return
                }
                svc.restoreOriginalTrackStream { ok ->
                    mainHandler.post { result.success(ok) }
                }
            }

            "getTrackVariantStatus" -> {
                val snap = EchoPlaybackService.activeService?.getTrackVariantStatusSnapshot()
                result.success(
                    mapOf(
                        "activeVariantId" to (snap?.activeVariantId ?: ""),
                        "isVariantActive" to (snap?.isVariantActive ?: false),
                        "audioTrackIndex" to (snap?.audioTrackIndex ?: -1),
                        "availableAudioTracks" to (snap?.availableAudioTracks ?: 0),
                    ),
                )
            }

            // ---- Audio LRU Cache ----

            "setAudioCacheMaxMb" -> {
                val mb = (call.argument<Number>("maxMb"))?.toInt() ?: 2048
                ioExecutor.execute {
                    val maxBytes = EchoPlaybackService.setAudioCacheMaxMb(appContext, mb)
                    val usedBytes = EchoPlaybackService.getAudioCacheSizeBytes(appContext)
                    mainHandler.post {
                        result.success(mapOf("usedBytes" to usedBytes, "maxBytes" to maxBytes))
                    }
                }
            }

            "getAudioCacheStats" -> {
                val usedBytes = EchoPlaybackService.getAudioCacheSizeBytes(appContext)
                val maxMb = EchoPlaybackService.getAudioCacheMaxMb(appContext)
                val maxBytes = EchoPlaybackService.audioCacheMbToBytes(maxMb)
                result.success(mapOf("usedBytes" to usedBytes, "maxBytes" to maxBytes))
            }

            "clearAudioCache" -> {
                val ok = EchoPlaybackService.clearAudioCache(appContext)
                result.success(ok)
            }

            // ---- Lyrics Timeline ----

            "setLyricsTimeline" -> {
                val rawLines = call.argument<List<Map<String, Any?>>>("lines") ?: emptyList()
                val offsetMs = (call.argument<Number>("offsetMs"))?.toLong() ?: 0L
                val showTrans = call.argument<Boolean>("showTranslation") ?: true
                val trackSeq = (call.argument<Number>("trackSeq"))?.toInt() ?: -1
                val parsed = ArrayList<NativeLyricLine>(rawLines.size)
                for (item in rawLines) {
                    val text = item["text"]?.toString()?.trim().orEmpty()
                    if (text.isEmpty()) continue
                    val startMs = ((item["startMs"] as? Number)?.toLong() ?: 0L).coerceAtLeast(0L)
                    val endMs = ((item["endMs"] as? Number)?.toLong() ?: 0L).coerceAtLeast(0L)
                    val translation = item["translation"]?.toString()?.trim().orEmpty()
                    val phonetic = item["phonetic"]?.toString()?.trim().orEmpty()
                    val rawWords = item["words"] as? List<Map<String, Any?>>
                    val words = rawWords?.mapNotNull { w ->
                        val wt = w["text"]?.toString().orEmpty()
                        if (wt.isEmpty()) null else NativeLyricWord(
                            startMs = ((w["startMs"] as? Number)?.toLong() ?: startMs).coerceAtLeast(0L),
                            endMs = ((w["endMs"] as? Number)?.toLong() ?: startMs).coerceAtLeast(startMs),
                            text = wt,
                        )
                    } ?: emptyList()
                    parsed.add(
                        NativeLyricLine(
                            startMs = startMs,
                            text = text,
                            translation = translation,
                            endMs = endMs,
                            phonetic = phonetic,
                            words = words,
                        ),
                    )
                }
                val svc = EchoPlaybackService.activeService
                if (svc != null && pendingLoadCount.get() == 0) {
                    pendingLyricsTimeline = null
                    svc.setDesktopLyricsTimeline(parsed, offsetMs, showTrans, trackSeq)
                } else {
                    pendingLyricsTimeline = PendingLyricsTimeline(parsed, offsetMs, showTrans, trackSeq)
                }
                result.success(true)
            }

            "syncBrowseCatalogs" -> {
                val queueRaw = if (call.hasArgument("queue")) call.argument<Any?>("queue") else null
                val favoritesRaw = if (call.hasArgument("favorites")) call.argument<Any?>("favorites") else null
                val localRaw = when {
                    call.hasArgument("local") -> call.argument<Any?>("local")
                    call.hasArgument("localTracks") -> call.argument<Any?>("localTracks")
                    else -> null
                }
                val queue = queueRaw?.let { parseCatalogTrackList(it) }
                val favorites = favoritesRaw?.let { parseCatalogTrackList(it) }
                val localTracks = localRaw?.let { parseCatalogTrackList(it) }
                val currentIndex = (call.argument<Number>("currentIndex") ?: call.argument<Number>("queueIndex"))?.toInt()
                val svc = EchoPlaybackService.activeService
                if (svc != null) {
                    svc.syncBrowseCatalogs(
                        queue = queue,
                        currentIndex = currentIndex,
                        favorites = favorites,
                        localTracks = localTracks,
                    )
                } else {
                    val prev = pendingBrowseCatalogs
                    pendingBrowseCatalogs = PendingBrowseCatalogs(
                        queue = queue ?: prev?.queue,
                        currentIndex = if (queue != null) currentIndex else (currentIndex ?: prev?.currentIndex),
                        favorites = favorites ?: prev?.favorites,
                        localTracks = localTracks ?: prev?.localTracks,
                    )
                }
                result.success(true)
            }

            "getLivePlaybackSnapshot" -> {
                val svc = EchoPlaybackService.activeService
                if (svc == null) {
                    result.success(
                        mapOf(
                            "active" to false,
                            "isPlaying" to false,
                            "isBuffering" to false,
                            "isCasting" to false,
                            "positionMs" to 0L,
                            "durationMs" to 0L,
                            "title" to "",
                            "artist" to "",
                            "album" to "",
                            "coverUrl" to "",
                            "songId" to "",
                            "hash" to "",
                            "queueIndex" to -1,
                            "trackSeq" to 0,
                        ),
                    )
                } else {
                    mainHandler.post {
                        result.success(svc.getLivePlaybackSnapshot())
                    }
                }
            }

            "syncUpcomingTracks" -> {
                val rawList = call.argument<List<Map<String, Any?>>>("entries") ?: emptyList()
                val svc = EchoPlaybackService.activeService
                if (svc == null) {
                    result.success(false)
                    return
                }
                val entries = ArrayList<QueuedTrackEntry>(rawList.size)
                for ((idx, item) in rawList.withIndex()) {
                    val url = (item["url"]?.toString() ?: "").trim()
                    if (url.isEmpty()) continue
                    val headers = parseStringMap(item["headers"])
                    val metaRaw = item["metadata"] as? Map<String, Any?> ?: emptyMap()
                    val metadata = TrackMetadataPayload(
                        title = metaRaw["title"]?.toString()?.takeIf { it.isNotBlank() } ?: "未知歌曲",
                        artist = metaRaw["artist"]?.toString()?.takeIf { it.isNotBlank() } ?: "未知歌手",
                        album = metaRaw["album"]?.toString() ?: "",
                        coverUrl = metaRaw["coverUrl"]?.toString()?.takeIf { it.isNotBlank() },
                        durationMs = (metaRaw["durationMs"] as? Number)?.toLong() ?: 0L,
                    )
                    val qIdx = (item["queueIndex"] as? Number)?.toInt() ?: -1
                    val cacheKey = item["cacheKey"]?.toString()?.takeIf { it.isNotBlank() }
                    val songId = item["songId"]?.toString() ?: ""
                    val hash = item["hash"]?.toString() ?: ""
                    val albumId = item["albumId"]?.toString() ?: ""
                    val mixSongId = (item["mixSongId"] as? Number)?.toLong() ?: 0L
                    val mediaId = "up_${System.currentTimeMillis()}_${idx}_${qIdx}_${hash.ifEmpty { songId }}"
                    entries.add(
                        QueuedTrackEntry(
                            mediaId = mediaId,
                            queueIndex = qIdx,
                            url = url,
                            headers = headers,
                            metadata = metadata,
                            cacheKey = cacheKey,
                            resolvedAtMs = System.currentTimeMillis(),
                            songId = songId,
                            hash = hash,
                            albumId = albumId,
                            mixSongId = mixSongId,
                        ),
                    )
                }
                svc.syncUpcomingTracks(entries)
                result.success(true)
            }

            "getState" -> {
                val svc = EchoPlaybackService.activeService
                if (svc == null) {
                    result.success(
                        mapOf(
                            "isPlaying" to false,
                            "isBuffering" to false,
                            "currentTimeMs" to 0L,
                            "durationMs" to 0L,
                            "volume" to 1.0,
                            "speed" to 1.0,
                            "repeatOne" to false,
                            "trackSeq" to 0,
                        ),
                    )
                } else {
                    mainHandler.post {
                        result.success(svc.snapshotState())
                    }
                }
            }

            else -> result.notImplemented()
        }
    }

    override fun onTimeUpdate(currentTimeMs: Long, durationMs: Long, isPlaying: Boolean, trackSeq: Int) {
        emitEvent(
            "timeUpdate",
            mapOf(
                "currentTimeMs" to currentTimeMs,
                "durationMs" to durationMs,
                "isPlaying" to isPlaying,
                "trackSeq" to trackSeq,
                "sampledAt" to System.currentTimeMillis(),
            ),
        )
    }

    override fun onStateChange(isPlaying: Boolean, isBuffering: Boolean, ended: Boolean, trackSeq: Int) {
        emitEvent(
            "stateChange",
            mapOf(
                "isPlaying" to isPlaying,
                "isBuffering" to isBuffering,
                "ended" to ended,
                "trackSeq" to trackSeq,
            ),
        )
    }

    override fun onError(code: String, message: String, trackSeq: Int) {
        emitEvent("playerError", mapOf("code" to code, "message" to message, "trackSeq" to trackSeq))
    }

    override fun onMediaCommand(command: String, positionMs: Long?, trackSeq: Int?) {
        val payload = buildMap<String, Any?> {
            put("command", command)
            put("positionMs", positionMs)
            if (trackSeq != null) put("trackSeq", trackSeq)
        }
        emitEvent("mediaCommand", payload)
    }

    private fun parseCatalogTrackList(raw: Any?): List<NativeCatalogTrack> {
        val list = raw as? List<*> ?: return emptyList()
        val out = ArrayList<NativeCatalogTrack>(list.size)
        for ((idx, item) in list.withIndex()) {
            val map = item as? Map<*, *> ?: continue
            val hash = map["hash"]?.toString()?.trim().orEmpty()
            val uri = (map["uri"] ?: map["localUri"] ?: map["resolvedUrl"] ?: map["url"])
                ?.toString()?.trim().orEmpty()
            val id = map["id"]?.toString()?.trim().orEmpty()
                .ifEmpty { hash }
                .ifEmpty { uri }
                .ifEmpty { "track_$idx" }
            val title = map["title"]?.toString()?.trim().orEmpty().ifEmpty { "未知歌曲" }
            val artist = map["artist"]?.toString()?.trim().orEmpty().ifEmpty { "未知歌手" }
            val album = map["album"]?.toString()?.trim().orEmpty()
            val coverUrl = map["coverUrl"]?.toString()?.trim()?.takeIf { it.isNotEmpty() }
            val durationMs = (map["durationMs"] as? Number)?.toLong()?.coerceAtLeast(0L)
                ?: ((map["durationSec"] as? Number)?.toDouble()?.times(1000.0)?.toLong()?.coerceAtLeast(0L) ?: 0L)
            val mixSongId = when (val m = map["mixSongId"]) {
                is Number -> m.toLong()
                is String -> m.trim().toLongOrNull() ?: 0L
                else -> 0L
            }
            val albumId = map["albumId"]?.toString()?.trim().orEmpty()
            val hash320 = map["hash320"]?.toString()?.trim().orEmpty()
            val hashFlac = map["hashFlac"]?.toString()?.trim().orEmpty()
            val hashHigh = map["hashHigh"]?.toString()?.trim().orEmpty()
            out.add(
                NativeCatalogTrack(
                    id = id,
                    hash = hash,
                    hash320 = hash320,
                    hashFlac = hashFlac,
                    hashHigh = hashHigh,
                    title = title,
                    artist = artist,
                    album = album,
                    coverUrl = coverUrl,
                    durationMs = durationMs,
                    albumId = albumId,
                    mixSongId = mixSongId,
                    resolvedUrl = uri,
                ),
            )
        }
        return out
    }

    override fun onNativeTrackAdvanced(queueIndex: Int, trackSeq: Int) {
        emitEvent("trackAutoAdvanced", mapOf("queueIndex" to queueIndex, "trackSeq" to trackSeq))
    }

    override fun onPlaybackRecoveryNeeded(
        reason: String,
        positionMs: Long,
        errorCode: String,
        message: String,
        trackSeq: Int,
    ) {
        emitEvent(
            "playbackRecovery",
            mapOf(
                "reason" to reason,
                "positionMs" to positionMs,
                "errorCode" to errorCode,
                "message" to message,
                "trackSeq" to trackSeq,
            ),
        )
    }

    override fun onLoudnessStats(
        measuredLufs: Double,
        targetLufs: Double,
        appliedGainDb: Double,
        integratedLufs: Double,
        levelingEnabled: Boolean,
    ) {
        emitEvent(
            "loudnessStats",
            mapOf(
                "measuredLufs" to measuredLufs,
                "targetLufs" to targetLufs,
                "appliedGainDb" to appliedGainDb,
                "integratedLufs" to integratedLufs,
                "levelingEnabled" to levelingEnabled,
            ),
        )
    }

    override fun onSleepTimerEnded(mode: String) {
        emitEvent("sleepTimerEnded", mapOf("mode" to mode))
    }

    override fun onAudioSpec(
        codec: String,
        sampleRate: Int,
        bitDepth: Int,
        bitrateKbps: Int,
        channels: Int,
        outputSampleRate: Int,
        trackSeq: Int,
    ) {
        emitEvent(
            "audioSpec",
            mapOf(
                "codec" to codec,
                "sampleRate" to sampleRate,
                "bitDepth" to bitDepth,
                "bitrateKbps" to bitrateKbps,
                "channels" to channels,
                "outputSampleRate" to outputSampleRate,
                "trackSeq" to trackSeq,
            ),
        )
    }

    private fun jsonObjectToMap(obj: JSONObject): Map<String, Any?> {
        val out = HashMap<String, Any?>()
        val keys = obj.keys()
        while (keys.hasNext()) {
            val k = keys.next()
            val v = obj.opt(k)
            out[k] = if (v == JSONObject.NULL) null else v
        }
        return out
    }

    override fun onExclusiveAudioStatus(status: JSONObject) {
        emitEvent("exclusiveAudioStatus", jsonObjectToMap(status))
    }

    companion object {
        const val METHOD_CHANNEL = "com.xhd2005.puretone.v3/player"
        const val EVENT_CHANNEL = "com.xhd2005.puretone.v3/player_events"
    }
}
