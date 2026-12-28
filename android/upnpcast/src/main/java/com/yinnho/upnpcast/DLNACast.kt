package com.yinnho.upnpcast

import android.content.Context
import android.net.wifi.WifiManager
import com.yinnho.upnpcast.internal.discovery.RemoteDevice
import com.yinnho.upnpcast.internal.discovery.SsdpDeviceDiscovery
import com.yinnho.upnpcast.internal.media.DlnaMediaController
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope

/** Direct audio casting. The app serializes mutations and owns the polling lifecycle. */
class DLNACast(context: Context) {
    private val wifi = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
    private val discovery = SsdpDeviceDiscovery()
    private var devices: Map<String, RemoteDevice> = emptyMap()
    @Volatile private var current: DlnaMediaController? = null

    data class Device(val id: String, val name: String, val address: String, val isTV: Boolean)
    enum class PlaybackState { PLAYING, PAUSED, STOPPED, BUFFERING, IDLE }
    data class Progress(val positionMs: Long, val durationMs: Long, val state: PlaybackState)

    suspend fun search(timeoutMs: Long, unicastTargets: List<String>): List<Device> {
        // Discovery may replace a device's service paths even at the same address.
        release()
        val lock = if (unicastTargets.isEmpty()) wifi?.createMulticastLock("UPnPCast") else null
        lock?.acquire()
        try {
            devices = discovery.search(timeoutMs, unicastTargets).associateBy { it.id }
            return devices.values.map { device ->
                val isTV = listOf(device.model, device.displayName).any {
                    it.contains("TV", ignoreCase = true) || it.contains("电视")
                }
                Device(device.id, device.displayName, device.address, isTV)
            }.sortedBy { it.name }
        } finally {
            if (lock?.isHeld == true) lock.release()
        }
    }

    suspend fun castToDevice(id: String, url: String, title: String, mimeType: String): Boolean {
        val device = devices[id] ?: return false
        val controller = DlnaMediaController(device)
        if (!controller.playMediaDirect(url, title, mimeType)) return false
        current = controller
        return true
    }

    suspend fun play() = current?.play() == true
    suspend fun pause() = current?.pause() == true
    suspend fun stop() = current?.stop() == true
    suspend fun seek(positionMs: Long) = current?.seek(positionMs) == true
    suspend fun setVolume(volume: Int) = current?.setVolume(volume) == true
    suspend fun getVolumeLevel() = current?.getVolume()

    /** Keep position and state from the same poll, including a renderer that clears time at EOF. */
    suspend fun getRendererProgress(): Progress? = coroutineScope {
        val controller = current ?: return@coroutineScope null
        val position = async { controller.getPositionInfo() }
        val state = when (controller.getTransportInfo()) {
            "PLAYING" -> PlaybackState.PLAYING
            "PAUSED_PLAYBACK" -> PlaybackState.PAUSED
            "TRANSITIONING" -> PlaybackState.BUFFERING
            "STOPPED" -> PlaybackState.STOPPED
            "NO_MEDIA_PRESENT" -> PlaybackState.IDLE
            else -> return@coroutineScope null
        }
        val times = position.await() ?: when (state) {
            PlaybackState.STOPPED, PlaybackState.IDLE, PlaybackState.BUFFERING -> 0L to 0L
            else -> return@coroutineScope null
        }
        Progress(times.first, times.second, state)
    }

    fun release() {
        current = null
        devices = emptyMap()
    }
}
