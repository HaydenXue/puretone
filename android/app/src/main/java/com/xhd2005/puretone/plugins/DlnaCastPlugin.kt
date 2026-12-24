package com.xhd2005.puretone.plugins

import android.os.Handler
import android.os.Looper
import com.getcapacitor.JSArray
import com.getcapacitor.JSObject
import com.getcapacitor.Plugin
import com.getcapacitor.PluginCall
import com.getcapacitor.PluginMethod
import com.getcapacitor.annotation.CapacitorPlugin
import com.xhd2005.puretone.player.DlnaCastController
import com.xhd2005.puretone.player.DlnaCastRequest
import com.xhd2005.puretone.player.DlnaCastResult
import com.xhd2005.puretone.player.DlnaCastRuntime
import com.xhd2005.puretone.player.DlnaCastState
import com.xhd2005.puretone.player.DlnaDevice
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import org.json.JSONObject

@CapacitorPlugin(name = "DlnaCast")
class DlnaCastPlugin : Plugin() {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val pluginScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var controller: DlnaCastController? = null

    private val stateListener = object : DlnaCastController.Listener {
        override fun onStateChanged(state: DlnaCastState) {
            mainHandler.post { emitState(state) }
        }
    }

    override fun load() {
        super.load()
        val ctrl = ensureController()
        ctrl.addListener(stateListener)
    }

    override fun handleOnDestroy() {
        controller?.removeListener(stateListener)
        pluginScope.cancel()
        super.handleOnDestroy()
    }

    private fun ensureController(): DlnaCastController {
        controller?.let { return it }
        return DlnaCastRuntime.get(context).also { controller = it }
    }

    private fun emitState(state: DlnaCastState) {
        try {
            notifyListeners("castState", JSObject().put("state", stateToJs(state)))
        } catch (_: Exception) {
        }
    }

    private fun deviceToJs(device: DlnaDevice): JSObject = JSObject().apply {
        put("id", device.id)
        put("name", device.name)
        put("address", device.address)
        put("isTv", device.isTv)
    }

    private fun stateToJs(state: DlnaCastState): JSObject = JSObject().apply {
        put("casting", state.casting)
        put("phase", state.phase.wire)
        put("title", state.title)
        put("artist", state.artist)
        put("album", state.album)
        put("coverUrl", state.coverUrl)
        put("positionMs", state.positionMs)
        put("durationMs", state.durationMs)
        put("volume", state.volume)
        put("mimeType", state.mimeType)
        put("isTrial", state.isTrial)
        put("errorCode", state.errorCode)
        put("errorMessage", state.errorMessage)
        put("trackSeq", state.trackSeq)
        put("device", state.device?.let { deviceToJs(it) } ?: JSONObject.NULL)
    }

    private fun parseDevice(raw: JSObject?): DlnaDevice? {
        if (raw == null) return null
        val id = raw.optString("id", "").trim()
        val name = raw.optString("name", "").trim()
        val address = raw.optString("address", "").trim()
        if (id.isEmpty() || name.isEmpty()) return null
        return DlnaDevice(
            id = id,
            name = name,
            address = address,
            isTv = raw.optBoolean("isTv", false),
        )
    }

    private fun parseHeaders(raw: JSObject?): Map<String, String> {
        if (raw == null) return emptyMap()
        val out = mutableMapOf<String, String>()
        val keys = raw.keys()
        while (keys.hasNext()) {
            val key = keys.next()
            val value = raw.optString(key, "")
            if (key.isNotBlank() && value.isNotBlank()) out[key] = value
        }
        return out
    }

    private fun parseTargets(call: PluginCall): List<String> {
        val raw = call.getArray("unicastTargets") ?: return emptyList()
        val out = mutableListOf<String>()
        for (index in 0 until raw.length()) {
            val value = raw.optString(index, "").trim()
            if (value.isNotEmpty()) out += value
        }
        return out
    }

    private fun castResultToJs(result: DlnaCastResult): JSObject = JSObject().apply {
        put("ok", result.ok)
        put("state", stateToJs(result.state))
        put("errorCode", result.errorCode)
        put("errorMessage", result.errorMessage)
    }

    private fun unsupportedResolve(call: PluginCall) {
        call.resolve(
            JSObject()
                .put("ok", false)
                .put("errorCode", "UNSUPPORTED_ANDROID")
                .put("errorMessage", "当前系统版本低于 Android 7.0，暂不支持投放"),
        )
    }

    @PluginMethod
    fun isSupported(call: PluginCall) {
        call.resolve(JSObject().put("supported", ensureController().isSupported()))
    }

    @PluginMethod
    fun getState(call: PluginCall) {
        call.resolve(JSObject().put("state", stateToJs(ensureController().currentState)))
    }

    @PluginMethod
    fun search(call: PluginCall) {
        val ctrl = ensureController()
        if (!ctrl.isSupported()) {
            call.resolve(
                JSObject()
                    .put("devices", JSArray())
                    .put("errorCode", "UNSUPPORTED_ANDROID")
                    .put("errorMessage", "当前系统版本低于 Android 7.0，暂不支持投放"),
            )
            return
        }
        val timeoutMs = call.getInt("timeoutMs")?.toLong() ?: 4000L
        val targets = parseTargets(call)
        pluginScope.launch {
            try {
                val result = ctrl.search(timeoutMs, targets)
                val devices = JSArray()
                result.devices.forEach { devices.put(deviceToJs(it)) }
                call.resolve(
                    JSObject()
                        .put("devices", devices)
                        .put("errorCode", result.errorCode)
                        .put("errorMessage", result.errorMessage),
                )
            } catch (e: Exception) {
                call.resolve(
                    JSObject()
                        .put("devices", JSArray())
                        .put("errorCode", "SEARCH_FAILED")
                        .put("errorMessage", e.message ?: "搜索设备失败"),
                )
            }
        }
    }

    @PluginMethod
    fun cast(call: PluginCall) {
        val ctrl = ensureController()
        if (!ctrl.isSupported()) {
            unsupportedResolve(call)
            return
        }
        val device = parseDevice(call.getObject("device"))
        val url = call.getString("url")?.trim().orEmpty()
        val title = call.getString("title")?.trim().orEmpty()
        if (device == null || url.isEmpty() || title.isEmpty()) {
            call.resolve(
                JSObject()
                    .put("ok", false)
                    .put("errorCode", "INVALID_REQUEST")
                    .put("errorMessage", "投放参数不完整"),
            )
            return
        }
        val request = DlnaCastRequest(
            device = device,
            url = url,
            title = title,
            artist = call.getString("artist")?.trim().orEmpty(),
            album = call.getString("album")?.trim().orEmpty(),
            coverUrl = call.getString("coverUrl")?.trim().orEmpty(),
            durationMs = call.getDouble("durationMs")?.toLong() ?: 0L,
            mimeTypeHint = call.getString("mimeType")?.trim().orEmpty(),
            headers = parseHeaders(call.getObject("headers")),
            isTrial = call.getBoolean("isTrial", false) ?: false,
            trackSeq = call.getInt("trackSeq") ?: 0,
        )
        pluginScope.launch {
            try {
                val result = ctrl.cast(request)
                call.resolve(castResultToJs(result))
            } catch (e: Exception) {
                call.resolve(
                    JSObject()
                        .put("ok", false)
                        .put("errorCode", "CAST_FAILED")
                        .put("errorMessage", e.message ?: "投放失败"),
                )
            }
        }
    }

    @PluginMethod
    fun switchTrack(call: PluginCall) {
        val ctrl = ensureController()
        if (!ctrl.isSupported()) {
            unsupportedResolve(call)
            return
        }
        val device = parseDevice(call.getObject("device"))
        val url = call.getString("url")?.trim().orEmpty()
        val title = call.getString("title")?.trim().orEmpty()
        if (device == null || url.isEmpty() || title.isEmpty()) {
            call.resolve(
                JSObject()
                    .put("ok", false)
                    .put("errorCode", "INVALID_REQUEST")
                    .put("errorMessage", "投放参数不完整"),
            )
            return
        }
        val request = DlnaCastRequest(
            device = device,
            url = url,
            title = title,
            artist = call.getString("artist")?.trim().orEmpty(),
            album = call.getString("album")?.trim().orEmpty(),
            coverUrl = call.getString("coverUrl")?.trim().orEmpty(),
            durationMs = call.getDouble("durationMs")?.toLong() ?: 0L,
            mimeTypeHint = call.getString("mimeType")?.trim().orEmpty(),
            headers = parseHeaders(call.getObject("headers")),
            isTrial = call.getBoolean("isTrial", false) ?: false,
            trackSeq = call.getInt("trackSeq") ?: 0,
        )
        pluginScope.launch {
            try {
                val result = ctrl.switchTrack(request)
                call.resolve(castResultToJs(result))
            } catch (e: Exception) {
                call.resolve(
                    JSObject()
                        .put("ok", false)
                        .put("errorCode", "CAST_FAILED")
                        .put("errorMessage", e.message ?: "切换投放曲目失败"),
                )
            }
        }
    }

    @PluginMethod
    fun control(call: PluginCall) {
        val ctrl = ensureController()
        if (!ctrl.isSupported()) {
            unsupportedResolve(call)
            return
        }
        val action = call.getString("action")?.trim()?.lowercase().orEmpty()
        pluginScope.launch {
            val ok = try {
                when (action) {
                    "play" -> ctrl.play()
                    "pause" -> ctrl.pause()
                    "seek" -> {
                        val positionMs = call.getDouble("positionMs")?.toLong()
                            ?: call.getInt("positionMs")?.toLong()
                            ?: 0L
                        ctrl.seek(positionMs)
                    }
                    "volume" -> {
                        val volume = call.getInt("volume")
                            ?: call.getDouble("volume")?.toInt()
                            ?: ctrl.currentState.volume
                        ctrl.setVolume(volume)
                    }
                    else -> false
                }
            } catch (_: Exception) {
                false
            }
            call.resolve(
                JSObject()
                    .put("ok", ok)
                    .put("state", stateToJs(ctrl.currentState))
                    .put("errorCode", if (ok) "" else "CONTROL_FAILED")
                    .put("errorMessage", if (ok) "" else "控制失败，设备可能已离线"),
            )
        }
    }

    @PluginMethod
    fun setVolume(call: PluginCall) {
        val ctrl = ensureController()
        if (!ctrl.isSupported()) {
            unsupportedResolve(call)
            return
        }
        val volume = call.getInt("volume") ?: call.getDouble("volume")?.toInt() ?: return call.resolve(
            JSObject()
                .put("ok", false)
                .put("errorCode", "INVALID_REQUEST")
                .put("errorMessage", "缺少音量参数"),
        )
        pluginScope.launch {
            val ok = try {
                ctrl.setVolume(volume)
            } catch (_: Exception) {
                false
            }
            call.resolve(
                JSObject()
                    .put("ok", ok)
                    .put("state", stateToJs(ctrl.currentState)),
            )
        }
    }

    @PluginMethod
    fun disconnect(call: PluginCall) {
        val ctrl = ensureController()
        if (!ctrl.isSupported()) {
            unsupportedResolve(call)
            return
        }
        pluginScope.launch {
            val ok = try {
                ctrl.disconnect()
            } catch (_: Exception) {
                false
            }
            call.resolve(
                JSObject()
                    .put("ok", true)
                    .put("state", stateToJs(ctrl.currentState)),
            )
        }
    }
}
