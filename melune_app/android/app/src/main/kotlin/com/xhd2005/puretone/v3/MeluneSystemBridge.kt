package com.xhd2005.puretone.v3

import android.Manifest
import android.app.Activity
import android.content.ComponentName
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.media.MediaMetadataRetriever
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Base64
import android.util.Size
import android.view.HapticFeedbackConstants
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.xhd2005.puretone.v3.audio.AudioMatchRecorder
import com.xhd2005.puretone.v3.auth.EchoWebAuthActivity
import com.xhd2005.puretone.v3.media.AudioTagMetadata
import com.xhd2005.puretone.v3.media.AudioTagWriter
import com.xhd2005.puretone.v3.media.ExtractedAudioTags
import com.xhd2005.puretone.v3.media.LocalAudioTagParser
import com.xhd2005.puretone.v3.overlay.DesktopLyricsOverlayManager
import com.xhd2005.puretone.v3.sync.MeluneLanHostServer
import com.xhd2005.puretone.v3.ui.QrScannerActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import okhttp3.Call
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedOutputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.OutputStream
import java.nio.charset.StandardCharsets
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Native Android system helpers for MELUNE v3:
 * - Haptics, orientation lock, keep-screen-on, hardware gravity sensor stream
 * - HD cover & QR save to Pictures/MELUNE, generic image/text sharing via FileProvider
 * - One-tap WeChat QR Scanner & WeChat Share launch
 * - SAF folder picker + MediaStore & SAF local audio scanner with LocalAudioTagParser (tags, covers, lyrics)
 * - Streaming audio downloader (`Music/MELUNE` + AudioTagWriter tag/cover/lyrics embedding + `downloads` EventChannel)
 * - Standalone WebView login bridge (`EchoWebAuthActivity`)
 * - OTA APK downloader + FileProvider installer (`cacheDir/ota/` + `downloads` EventChannel)
 * - Text file picker (`.melune`/`.json`/`.js`) & exporter (`Downloads/MELUNE` or SAF)
 * - QR / pairing-code scanner bridge (`QrScannerActivity`)
 */
class MeluneSystemBridge(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {

    private data class LocalFolderStat(
        val displayName: String,
        val totalCount: Int,
        val includedCount: Int,
        val isRecordingLike: Boolean,
    )

    private data class SavedAudioResult(
        val savedPath: String,
        val contentUri: String,
        val bytesWritten: Long,
        val tagged: Boolean,
    )

    private val channel = MethodChannel(messenger, CHANNEL_NAME)
    private val sensorChannel = EventChannel(messenger, SENSOR_CHANNEL_NAME)
    private val downloadsChannel = EventChannel(messenger, DOWNLOADS_CHANNEL_NAME)
    private val tvKeyEventChannel = EventChannel(messenger, TV_KEYS_CHANNEL_NAME)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioExecutor = Executors.newCachedThreadPool()
    private val downloadExecutor = Executors.newFixedThreadPool(4)
    private val httpClient = OkHttpClient.Builder()
        .connectTimeout(12, TimeUnit.SECONDS)
        .readTimeout(25, TimeUnit.SECONDS)
        .followRedirects(true)
        .followSslRedirects(true)
        .build()

    private val activeDownloadCalls = ConcurrentHashMap<String, Call>()
    private val cancelledDownloadIds = ConcurrentHashMap.newKeySet<String>()
    private val otaDownloadInProgress = AtomicBoolean(false)

    @Volatile
    private var lanHostServer: MeluneLanHostServer? = null
    private val pendingLanEvents = java.util.concurrent.ConcurrentLinkedQueue<String>()

    private val audioMatchRecorder = AudioMatchRecorder()
    private var sensorManager: SensorManager? = null
    private var gravityListener: SensorEventListener? = null
    private var sensorSink: EventChannel.EventSink? = null
    @Volatile
    private var downloadsSink: EventChannel.EventSink? = null
    @Volatile
    private var tvKeySink: EventChannel.EventSink? = null

    private var lpGx = 0f
    private var lpGy = 0f
    private var lpGz = 9.8f
    private var lastSensorEmitNs = 0L

    @Volatile
    private var pendingPermResult: MethodChannel.Result? = null
    @Volatile
    private var pendingNotifResult: MethodChannel.Result? = null
    @Volatile
    private var pendingMicResult: MethodChannel.Result? = null
    @Volatile
    private var pendingMicMaxMs: Int = 12_000
    @Volatile
    private var pendingPickFilesResult: MethodChannel.Result? = null
    @Volatile
    private var pendingPickFolderResult: MethodChannel.Result? = null
    @Volatile
    private var pendingWebLoginResult: MethodChannel.Result? = null
    @Volatile
    private var pendingPickTextResult: MethodChannel.Result? = null
    @Volatile
    private var pendingPickTextExtensions: Set<String> = emptySet()
    @Volatile
    private var pendingExportTextResult: MethodChannel.Result? = null
    @Volatile
    private var pendingExportTextContent: String = ""
    @Volatile
    private var pendingScanQrResult: MethodChannel.Result? = null

    init {
        channel.setMethodCallHandler(this)
        sensorChannel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                sensorSink = events
                startGravitySensor()
            }

            override fun onCancel(arguments: Any?) {
                stopGravitySensor()
                sensorSink = null
            }
        })
        downloadsChannel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                downloadsSink = events
            }

            override fun onCancel(arguments: Any?) {
                downloadsSink = null
            }
        })
        tvKeyEventChannel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                tvKeySink = events
            }

            override fun onCancel(arguments: Any?) {
                tvKeySink = null
            }
        })
    }

    fun emitTvKeyFallback(
        key: String,
        isRepeat: Boolean = false,
        keyCode: Int = 0,
        delayMs: Long = 0L,
    ): Boolean {
        if (tvKeySink == null) return false
        val payload = mapOf(
            "type" to "key",
            "key" to key,
            "repeat" to isRepeat,
            "keyCode" to keyCode,
        )
        val dispatch = Runnable {
            try {
                tvKeySink?.success(payload)
            } catch (_: Exception) {
            }
        }
        if (delayMs > 0L) {
            mainHandler.postDelayed(dispatch, delayMs)
        } else {
            mainHandler.post(dispatch)
        }
        return true
    }

    fun emitTvFocusSignal(reason: String = "window_focus_gained"): Boolean {
        if (tvKeySink == null) return false
        val payload = mapOf(
            "type" to "focus",
            "key" to reason,
            "repeat" to false,
            "keyCode" to 0,
        )
        mainHandler.post {
            try {
                tvKeySink?.success(payload)
            } catch (_: Exception) {
            }
        }
        return true
    }

    private fun emitDownloadEvent(payload: Map<String, Any?>) {
        if (downloadsSink == null) return
        mainHandler.post {
            try {
                downloadsSink?.success(payload)
            } catch (_: Exception) {
            }
        }
    }

    private fun startGravitySensor() {
        stopGravitySensor()
        val sm = (activity.getSystemService(Context.SENSOR_SERVICE) as? SensorManager) ?: return
        sensorManager = sm
        val sensor = sm.getDefaultSensor(Sensor.TYPE_GRAVITY)
            ?: sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
            ?: return
        val isAccel = sensor.type == Sensor.TYPE_ACCELEROMETER
        val listener = object : SensorEventListener {
            override fun onSensorChanged(ev: SensorEvent) {
                val now = ev.timestamp
                if (now - lastSensorEmitNs < 12_000_000L) return
                lastSensorEmitNs = now
                val alpha = if (isAccel) 0.18f else 0.35f
                lpGx = lpGx + alpha * (ev.values[0] - lpGx)
                lpGy = lpGy + alpha * (ev.values[1] - lpGy)
                lpGz = lpGz + alpha * (ev.values[2] - lpGz)
                val payload = mapOf(
                    "gx" to lpGx.toDouble(),
                    "gy" to lpGy.toDouble(),
                    "gz" to lpGz.toDouble(),
                )
                mainHandler.post { sensorSink?.success(payload) }
            }

            override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
        }
        gravityListener = listener
        sm.registerListener(listener, sensor, SensorManager.SENSOR_DELAY_GAME)
    }

    private fun stopGravitySensor() {
        gravityListener?.let { l -> sensorManager?.unregisterListener(l) }
        gravityListener = null
    }

    fun dispose() {
        stopGravitySensor()
        audioMatchRecorder.stop()
        sensorChannel.setStreamHandler(null)
        downloadsChannel.setStreamHandler(null)
        downloadsSink = null
        tvKeyEventChannel.setStreamHandler(null)
        tvKeySink = null
        channel.setMethodCallHandler(null)
        pendingPermResult = null
        pendingNotifResult = null
        pendingMicResult = null
        pendingPickFilesResult = null
        pendingPickFolderResult = null
        pendingWebLoginResult = null
        pendingPickTextResult = null
        pendingExportTextResult = null
        pendingScanQrResult = null
        activeDownloadCalls.values.forEach { runCatching { it.cancel() } }
        activeDownloadCalls.clear()
        runCatching { lanHostServer?.shutdown() }
        lanHostServer = null
        pendingLanEvents.clear()
        downloadExecutor.shutdownNow()
        ioExecutor.shutdownNow()
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        when (requestCode) {
            REQ_PICK_AUDIO_FILES -> {
                val res = pendingPickFilesResult ?: return
                pendingPickFilesResult = null
                if (resultCode != Activity.RESULT_OK || data == null) {
                    mainHandler.post { res.success(mapOf("cancelled" to true, "paths" to emptyList<String>())) }
                    return
                }
                val uris = ArrayList<String>()
                val clip = data.clipData
                if (clip != null) {
                    for (i in 0 until clip.itemCount) {
                        clip.getItemAt(i)?.uri?.let { u ->
                            runCatching {
                                activity.contentResolver.takePersistableUriPermission(
                                    u,
                                    Intent.FLAG_GRANT_READ_URI_PERMISSION,
                                )
                            }
                            uris.add(u.toString())
                        }
                    }
                } else {
                    data.data?.let { u ->
                        runCatching {
                            activity.contentResolver.takePersistableUriPermission(
                                u,
                                Intent.FLAG_GRANT_READ_URI_PERMISSION,
                            )
                        }
                        uris.add(u.toString())
                    }
                }
                mainHandler.post { res.success(mapOf("cancelled" to uris.isEmpty(), "paths" to uris)) }
            }

            REQ_PICK_AUDIO_FOLDER -> {
                val res = pendingPickFolderResult ?: return
                pendingPickFolderResult = null
                val treeUri = data?.data
                if (resultCode != Activity.RESULT_OK || treeUri == null) {
                    mainHandler.post { res.success(mapOf("cancelled" to true)) }
                    return
                }
                val flags = data.flags
                val rwFlags = flags and (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                runCatching {
                    activity.contentResolver.takePersistableUriPermission(
                        treeUri,
                        if (rwFlags != 0) rwFlags else Intent.FLAG_GRANT_READ_URI_PERMISSION,
                    )
                }.onFailure {
                    runCatching {
                        activity.contentResolver.takePersistableUriPermission(
                            treeUri,
                            Intent.FLAG_GRANT_READ_URI_PERMISSION,
                        )
                    }
                }
                val docId = runCatching { DocumentsContract.getTreeDocumentId(treeUri) }.getOrDefault("")
                val (relPath, label) = parseSafTreeDocumentId(docId)
                val uriStr = treeUri.toString()
                mainHandler.post {
                    res.success(
                        mapOf(
                            "cancelled" to false,
                            "treeUri" to uriStr,
                            "uri" to uriStr,
                            "path" to relPath,
                            "label" to label,
                        ),
                    )
                }
            }

            REQ_WEB_LOGIN -> {
                val res = pendingWebLoginResult ?: return
                pendingWebLoginResult = null
                if (data == null) {
                    mainHandler.post {
                        res.success(
                            mapOf(
                                "ok" to false,
                                "cancelled" to (resultCode == Activity.RESULT_CANCELED),
                                "url" to "",
                                "finalUrl" to "",
                                "cookie" to "",
                                "cookies" to emptyMap<String, String>(),
                                "error" to "",
                            ),
                        )
                    }
                    return
                }
                val ok = data.getBooleanExtra(EchoWebAuthActivity.EXTRA_RESULT_OK, false)
                val cancelled = data.getBooleanExtra(
                    EchoWebAuthActivity.EXTRA_RESULT_CANCELLED,
                    resultCode == Activity.RESULT_CANCELED,
                )
                val finalUrl = data.getStringExtra(EchoWebAuthActivity.EXTRA_RESULT_URL).orEmpty()
                val cookie = data.getStringExtra(EchoWebAuthActivity.EXTRA_RESULT_COOKIE).orEmpty()
                val cookiesJson = data.getStringExtra(EchoWebAuthActivity.EXTRA_RESULT_COOKIES_JSON).orEmpty()
                val err = data.getStringExtra(EchoWebAuthActivity.EXTRA_RESULT_ERROR).orEmpty()
                val cookiesMap = LinkedHashMap<String, String>()
                runCatching {
                    if (cookiesJson.isNotBlank()) {
                        val obj = JSONObject(cookiesJson)
                        val keys = obj.keys()
                        while (keys.hasNext()) {
                            val k = keys.next()
                            cookiesMap[k] = obj.optString(k, "")
                        }
                    }
                }
                mainHandler.post {
                    res.success(
                        mapOf(
                            "ok" to ok,
                            "cancelled" to cancelled,
                            "url" to finalUrl,
                            "finalUrl" to finalUrl,
                            "cookie" to cookie,
                            "cookies" to cookiesMap,
                            "error" to err,
                        ),
                    )
                }
            }

            REQ_PICK_FILE_TEXT -> {
                val res = pendingPickTextResult ?: return
                val allowedExts = pendingPickTextExtensions
                pendingPickTextResult = null
                pendingPickTextExtensions = emptySet()
                val uri = data?.data
                if (resultCode != Activity.RESULT_OK || uri == null) {
                    mainHandler.post {
                        res.success(mapOf("ok" to false, "cancelled" to true, "name" to "", "text" to ""))
                    }
                    return
                }
                ioExecutor.execute {
                    try {
                        var displayName = ""
                        activity.contentResolver.query(
                            uri,
                            arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
                            null,
                            null,
                            null,
                        )?.use { c ->
                            if (c.moveToFirst()) {
                                val nameIdx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                                if (nameIdx >= 0) displayName = c.getString(nameIdx).orEmpty()
                            }
                        }
                        if (displayName.isBlank()) {
                            displayName = uri.lastPathSegment?.substringAfterLast('/')?.substringAfterLast(':') ?: "file.txt"
                        }
                        if (allowedExts.isNotEmpty()) {
                            val ext = displayName.substringAfterLast('.', "").lowercase()
                            if (ext.isEmpty() || ext !in allowedExts) {
                                mainHandler.post {
                                    res.success(
                                        mapOf(
                                            "ok" to false,
                                            "cancelled" to false,
                                            "name" to displayName,
                                            "text" to "",
                                            "error" to "不支持的文件后缀 .$ext（允许：${allowedExts.joinToString(", ")}）",
                                        ),
                                    )
                                }
                                return@execute
                            }
                        }
                        val maxBytes = 10 * 1024 * 1024
                        val out = ByteArrayOutputStream()
                        activity.contentResolver.openInputStream(uri)?.use { stream ->
                            val buf = ByteArray(16 * 1024)
                            var total = 0
                            while (true) {
                                val n = stream.read(buf)
                                if (n <= 0) break
                                total += n
                                if (total > maxBytes) {
                                    throw IllegalStateException("文件体积超过 10 MB 限制")
                                }
                                out.write(buf, 0, n)
                            }
                        } ?: throw IllegalStateException("无法打开所选文件")

                        val text = LocalAudioTagParser.decodeTextBytesAuto(out.toByteArray())
                        mainHandler.post {
                            res.success(
                                mapOf(
                                    "ok" to true,
                                    "cancelled" to false,
                                    "name" to displayName,
                                    "text" to text,
                                ),
                            )
                        }
                    } catch (e: Exception) {
                        mainHandler.post {
                            res.success(
                                mapOf(
                                    "ok" to false,
                                    "cancelled" to false,
                                    "name" to "",
                                    "text" to "",
                                    "error" to (e.message ?: "读取文件失败"),
                                ),
                            )
                        }
                    }
                }
            }

            REQ_EXPORT_TEXT_FILE -> {
                val res = pendingExportTextResult ?: return
                val content = pendingExportTextContent
                pendingExportTextResult = null
                pendingExportTextContent = ""
                val uri = data?.data
                if (resultCode != Activity.RESULT_OK || uri == null) {
                    mainHandler.post {
                        res.success(mapOf("ok" to false, "cancelled" to true, "message" to "已取消导出", "path" to ""))
                    }
                    return
                }
                ioExecutor.execute {
                    try {
                        activity.contentResolver.openOutputStream(uri, "wt")?.use { os ->
                            os.write(content.toByteArray(StandardCharsets.UTF_8))
                            os.flush()
                        } ?: throw IllegalStateException("无法写入目标文件")
                        mainHandler.post {
                            res.success(
                                mapOf(
                                    "ok" to true,
                                    "cancelled" to false,
                                    "message" to "导出成功",
                                    "path" to uri.toString(),
                                ),
                            )
                        }
                    } catch (e: Exception) {
                        mainHandler.post {
                            res.success(
                                mapOf(
                                    "ok" to false,
                                    "cancelled" to false,
                                    "message" to (e.message ?: "导出失败"),
                                    "path" to "",
                                ),
                            )
                        }
                    }
                }
            }

            REQ_SCAN_QR -> {
                val res = pendingScanQrResult ?: return
                pendingScanQrResult = null
                if (resultCode != Activity.RESULT_OK || data == null) {
                    mainHandler.post {
                        res.success(mapOf("ok" to false, "cancelled" to true, "content" to "", "error" to ""))
                    }
                    return
                }
                val content = data.getStringExtra(QrScannerActivity.EXTRA_QR_TEXT)?.trim().orEmpty()
                mainHandler.post {
                    res.success(
                        mapOf(
                            "ok" to content.isNotEmpty(),
                            "cancelled" to content.isEmpty(),
                            "content" to content,
                            "error" to "",
                        ),
                    )
                }
            }
        }
    }

    fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray) {
        if (requestCode == REQ_AUDIO_PERMISSION) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingPermResult?.let { res ->
                pendingPermResult = null
                mainHandler.post { res.success(granted) }
            }
        } else if (requestCode == REQ_NOTIF_PERMISSION) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingNotifResult?.let { res ->
                pendingNotifResult = null
                mainHandler.post { res.success(granted) }
            }
        } else if (requestCode == REQ_MIC_PERMISSION) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingMicResult?.let { res ->
                pendingMicResult = null
                if (!granted) {
                    mainHandler.post {
                        res.success(mapOf("granted" to false, "started" to false, "error" to "未授予麦克风权限，无法听歌识曲"))
                    }
                } else {
                    val started = audioMatchRecorder.start(pendingMicMaxMs)
                    mainHandler.post {
                        res.success(
                            mapOf(
                                "granted" to true,
                                "started" to started,
                                "error" to if (started) "" else "麦克风初始化失败，请检查是否被其他应用占用",
                            ),
                        )
                    }
                }
            }
        }
    }

    private fun hasNotificationPermission(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(activity, Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED && NotificationManagerCompat.from(activity).areNotificationsEnabled()
        } else {
            NotificationManagerCompat.from(activity).areNotificationsEnabled()
        }
    }

    private fun isIgnoringBattery(): Boolean {
        val pm = activity.getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return false
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            pm.isIgnoringBatteryOptimizations(activity.packageName)
        } else {
            true
        }
    }

    private fun requiredAudioPermission(): String =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.READ_MEDIA_AUDIO
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }

    private fun hasAudioPermission(): Boolean =
        ContextCompat.checkSelfPermission(activity, requiredAudioPermission()) == PackageManager.PERMISSION_GRANTED

    private fun isPackageInstalled(pkg: String): Boolean = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            activity.packageManager.getPackageInfo(pkg, PackageManager.PackageInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION")
            activity.packageManager.getPackageInfo(pkg, 0)
        }
        true
    } catch (_: Exception) {
        false
    }

    private fun saveBytesToGallery(bytes: ByteArray, fileName: String, mime: String): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val cv = ContentValues().apply {
                    put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
                    put(MediaStore.Images.Media.MIME_TYPE, mime)
                    put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/MELUNE")
                }
                val resolver = activity.contentResolver
                val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, cv) ?: return false
                resolver.openOutputStream(uri)?.use { it.write(bytes) }
                true
            } else {
                @Suppress("DEPRECATION")
                val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES), "MELUNE")
                if (!dir.exists()) dir.mkdirs()
                FileOutputStream(File(dir, fileName)).use { it.write(bytes) }
                true
            }
        } catch (_: Exception) {
            false
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "haptic" -> {
                val style = call.argument<String>("style") ?: "light"
                mainHandler.post {
                    val view = activity.window?.decorView
                    val code = when (style) {
                        "selection" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                            HapticFeedbackConstants.TEXT_HANDLE_MOVE
                        } else {
                            HapticFeedbackConstants.KEYBOARD_TAP
                        }
                        "medium" -> HapticFeedbackConstants.LONG_PRESS
                        else -> HapticFeedbackConstants.CLOCK_TICK
                    }
                    view?.performHapticFeedback(code)
                }
                result.success(true)
            }

            "setScreenOrientation" -> {
                val mode = call.argument<String>("mode") ?: "auto"
                mainHandler.post {
                    if (BuildConfig.MELUNE_EDITION == "tv" || BuildConfig.MELUNE_EDITION == "car") {
                        activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                    } else {
                        activity.requestedOrientation = when (mode) {
                            "portrait" -> ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
                            "landscape" -> ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                            // UNSPECIFIED honors tablets, foldables & emulators' natural landscape orientation!
                            else -> ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
                        }
                    }
                }
                result.success(true)
            }

            "setKeepScreenOn" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                mainHandler.post {
                    if (enabled) {
                        activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                }
                result.success(true)
            }

            "setImmersiveSystemBars" -> {
                val hidden = call.argument<Boolean>("hidden") ?: false
                if (BuildConfig.MELUNE_EDITION != "tv" && BuildConfig.MELUNE_EDITION != "car") {
                    mainHandler.post {
                        runCatching {
                            val controller = WindowInsetsControllerCompat(
                                activity.window,
                                activity.window.decorView,
                            )
                            if (hidden) {
                                controller.systemBarsBehavior =
                                    WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                                controller.hide(WindowInsetsCompat.Type.statusBars())
                            } else {
                                controller.show(WindowInsetsCompat.Type.statusBars())
                            }
                        }
                    }
                }
                result.success(true)
            }

            "saveImageToGallery" -> {
                val url = (call.argument<String>("url") ?: "").trim()
                val title = (call.argument<String>("title") ?: "MELUNE_Cover").replace(Regex("[^\\w\\u4e00-\\u9fa5-]"), "_")
                if (url.isEmpty()) {
                    result.success(mapOf("ok" to false, "error" to "封面地址为空"))
                    return
                }
                ioExecutor.execute {
                    try {
                        val req = Request.Builder().url(url).build()
                        val bytes = httpClient.newCall(req).execute().use { resp ->
                            if (!resp.isSuccessful) throw IllegalStateException("HTTP ${resp.code}")
                            resp.body?.bytes() ?: throw IllegalStateException("Empty body")
                        }
                        val fileName = "${title}_${System.currentTimeMillis()}.jpg"
                        val saved = saveBytesToGallery(bytes, fileName, "image/jpeg")
                        mainHandler.post {
                            result.success(mapOf("ok" to saved, "fileName" to fileName))
                        }
                    } catch (e: Exception) {
                        mainHandler.post { result.success(mapOf("ok" to false, "error" to (e.message ?: "保存失败"))) }
                    }
                }
            }

            "saveBase64Image" -> {
                val rawB64 = (call.argument<String>("base64Image") ?: "").trim()
                val fileName = (call.argument<String>("fileName") ?: "MELUNE_QR_${System.currentTimeMillis()}.png")
                    .replace(Regex("[^a-zA-Z0-9._-]"), "_")
                if (rawB64.isEmpty()) {
                    result.success(mapOf("ok" to false, "error" to "图片数据为空"))
                    return
                }
                ioExecutor.execute {
                    try {
                        val clean = rawB64.substringAfter("base64,", rawB64)
                        val bytes = Base64.decode(clean, Base64.DEFAULT)
                        val mime = if (fileName.endsWith(".jpg", true)) "image/jpeg" else "image/png"
                        val ok = saveBytesToGallery(bytes, fileName, mime)
                        mainHandler.post { result.success(mapOf("ok" to ok, "fileName" to fileName)) }
                    } catch (e: Exception) {
                        mainHandler.post { result.success(mapOf("ok" to false, "error" to (e.message ?: "保存失败"))) }
                    }
                }
            }

            "launchWeChatScanWithQr" -> {
                val rawB64 = (call.argument<String>("base64Image") ?: "").trim()
                if (rawB64.isEmpty()) {
                    result.success(mapOf("launched" to false, "message" to "二维码数据为空"))
                    return
                }
                ioExecutor.execute {
                    val clean = rawB64.substringAfter("base64,", rawB64)
                    val bytes = runCatching { Base64.decode(clean, Base64.DEFAULT) }.getOrNull()
                    val saved = if (bytes != null) {
                        saveBytesToGallery(bytes, "melune_wx_login_${System.currentTimeMillis()}.jpg", "image/jpeg")
                    } else false

                    if (!isPackageInstalled(WECHAT_PKG)) {
                        mainHandler.post {
                            result.success(
                                mapOf(
                                    "launched" to false,
                                    "savedToGallery" to saved,
                                    "message" to "未检测到微信客户端，请直接扫码或换用其他方式",
                                ),
                            )
                        }
                        return@execute
                    }
                    val launched = runCatching {
                        val intent = Intent().apply {
                            component = ComponentName(WECHAT_PKG, "com.tencent.mm.ui.LauncherUI")
                            action = Intent.ACTION_VIEW
                            putExtra("LauncherUI.From.Scaner.Shortcut", true)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                        }
                        activity.startActivity(intent)
                        true
                    }.getOrElse {
                        runCatching {
                            val fallback = activity.packageManager.getLaunchIntentForPackage(WECHAT_PKG)
                            if (fallback != null) {
                                fallback.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                activity.startActivity(fallback)
                                true
                            } else false
                        }.getOrDefault(false)
                    }
                    mainHandler.post {
                        result.success(
                            mapOf(
                                "launched" to launched,
                                "savedToGallery" to saved,
                                "message" to if (launched) "已存相册首张并唤起微信扫一扫" else "未能自动唤起微信",
                            ),
                        )
                    }
                }
            }

            "shareQrToWeChat" -> {
                val rawB64 = (call.argument<String>("base64Image") ?: "").trim()
                if (rawB64.isEmpty()) {
                    result.success(mapOf("launched" to false, "message" to "二维码数据为空"))
                    return
                }
                ioExecutor.execute {
                    try {
                        val clean = rawB64.substringAfter("base64,", rawB64)
                        val bytes = Base64.decode(clean, Base64.DEFAULT)
                        val shareDir = File(activity.cacheDir, "share").apply { if (!exists()) mkdirs() }
                        val outFile = File(shareDir, "melune_wx_qr.jpg")
                        outFile.writeBytes(bytes)
                        val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.fileprovider", outFile)
                        val intent = Intent(Intent.ACTION_SEND).apply {
                            type = "image/jpeg"
                            putExtra(Intent.EXTRA_STREAM, uri)
                            if (isPackageInstalled(WECHAT_PKG)) {
                                setPackage(WECHAT_PKG)
                            }
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        activity.startActivity(Intent.createChooser(intent, "发送到微信识别登录").apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        })
                        mainHandler.post { result.success(mapOf("launched" to true, "message" to "已唤起微信分享")) }
                    } catch (e: Exception) {
                        mainHandler.post { result.success(mapOf("launched" to false, "message" to (e.message ?: "唤起分享失败"))) }
                    }
                }
            }

            "shareImageFile" -> {
                val rawB64 = (call.argument<String>("bytesBase64") ?: call.argument<String>("base64Image") ?: "").trim()
                val title = (call.argument<String>("title") ?: "分享图片").trim().ifEmpty { "分享图片" }
                val extraText = call.argument<String>("text")?.trim().orEmpty()
                if (rawB64.isEmpty()) {
                    result.success(mapOf("ok" to false, "error" to "图片数据为空"))
                    return
                }
                ioExecutor.execute {
                    try {
                        val clean = rawB64.substringAfter("base64,", rawB64)
                        val bytes = Base64.decode(clean, Base64.DEFAULT)
                        val mime = AudioTagWriter.detectImageMime(bytes)
                        val ext = when (mime) {
                            "image/png" -> "png"
                            "image/webp" -> "webp"
                            "image/gif" -> "gif"
                            else -> "jpg"
                        }
                        val shareDir = File(activity.cacheDir, "share").apply { if (!exists()) mkdirs() }
                        val outFile = File(shareDir, "melune_share_${System.currentTimeMillis()}.$ext")
                        outFile.writeBytes(bytes)
                        val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.fileprovider", outFile)
                        val sendIntent = Intent(Intent.ACTION_SEND).apply {
                            type = mime
                            putExtra(Intent.EXTRA_STREAM, uri)
                            if (extraText.isNotEmpty()) putExtra(Intent.EXTRA_TEXT, extraText)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        val chooser = Intent.createChooser(sendIntent, title).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        mainHandler.post {
                            runCatching {
                                activity.startActivity(chooser)
                                result.success(mapOf("ok" to true))
                            }.onFailure { e ->
                                result.success(mapOf("ok" to false, "error" to (e.message ?: "分享失败")))
                            }
                        }
                    } catch (e: Exception) {
                        mainHandler.post { result.success(mapOf("ok" to false, "error" to (e.message ?: "分享图片失败"))) }
                    }
                }
            }

            "shareText" -> {
                val text = (call.argument<String>("text") ?: "").trim()
                val subject = (call.argument<String>("subject") ?: "").trim()
                if (text.isEmpty()) {
                    result.success(mapOf("ok" to false, "error" to "分享内容为空"))
                    return
                }
                val ok = runCatching {
                    val sendIntent = Intent(Intent.ACTION_SEND).apply {
                        type = "text/plain"
                        putExtra(Intent.EXTRA_TEXT, text)
                        if (subject.isNotEmpty()) putExtra(Intent.EXTRA_SUBJECT, subject)
                    }
                    val chooser = Intent.createChooser(sendIntent, subject.ifEmpty { "分享" }).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    activity.startActivity(chooser)
                    true
                }.getOrDefault(false)
                result.success(mapOf("ok" to ok, "error" to if (ok) "" else "无法调起系统分享"))
            }

            "openExternalUrl" -> {
                val url = (call.argument<String>("url") ?: "").trim()
                if (url.isEmpty()) {
                    result.success(false)
                    return
                }
                val ok = runCatching {
                    val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    activity.startActivity(intent)
                    true
                }.getOrDefault(false)
                result.success(ok)
            }

            "openFolder" -> {
                val rawPath = (call.argument<String>("path") ?: "").trim()
                val ok = runCatching {
                    val intent = if (rawPath.startsWith("content://")) {
                        Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(Uri.parse(rawPath), DocumentsContract.Document.MIME_TYPE_DIR)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                    } else {
                        Intent(Intent.ACTION_VIEW).apply {
                            val downloadsUri = Uri.parse("content://com.android.externalstorage.documents/document/primary%3AMusic%2FMELUNE")
                            setDataAndType(downloadsUri, "vnd.android.document/directory")
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                    }
                    activity.startActivity(intent)
                    true
                }.getOrElse {
                    runCatching {
                        val fallback = Intent(android.app.DownloadManager.ACTION_VIEW_DOWNLOADS).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        activity.startActivity(fallback)
                        true
                    }.getOrDefault(false)
                }
                result.success(ok)
            }

            "hasAudioPermission" -> {
                result.success(hasAudioPermission())
            }

            "requestAudioPermission" -> {
                if (hasAudioPermission()) {
                    result.success(true)
                } else {
                    pendingPermResult = result
                    ActivityCompat.requestPermissions(
                        activity,
                        arrayOf(requiredAudioPermission()),
                        REQ_AUDIO_PERMISSION,
                    )
                }
            }

            "pickLocalAudioFolder" -> {
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                    addFlags(
                        Intent.FLAG_GRANT_READ_URI_PERMISSION or
                            Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                            Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                            Intent.FLAG_GRANT_PREFIX_URI_PERMISSION,
                    )
                }
                if (intent.resolveActivity(activity.packageManager) == null) {
                    result.success(mapOf("cancelled" to true))
                    return
                }
                pendingPickFolderResult = result
                runCatching {
                    @Suppress("DEPRECATION")
                    activity.startActivityForResult(intent, REQ_PICK_AUDIO_FOLDER)
                }.onFailure {
                    pendingPickFolderResult = null
                    result.success(mapOf("cancelled" to true))
                }
            }

            "scanLocalAudio" -> {
                handleScanLocalAudio(call, result)
            }

            "readLocalAudioLyrics" -> {
                val uriStr = (call.argument<String>("uri") ?: call.argument<String>("contentUri") ?: "").trim()
                val format = (call.argument<String>("format") ?: "").trim()
                if (uriStr.isEmpty()) {
                    result.success("")
                    return
                }
                ioExecutor.execute {
                    val lrc = LocalAudioTagParser.extractEmbeddedLyricsFromUri(activity.applicationContext, uriStr, format)
                    mainHandler.post { result.success(lrc) }
                }
            }

            "readLocalCoverBytes" -> {
                val uriStr = (call.argument<String>("uri") ?: "").trim()
                val contentUriStr = (call.argument<String>("contentUri") ?: "").trim()
                val format = (call.argument<String>("format") ?: "").trim()
                val maxSize = ((call.argument<Number>("maxSize"))?.toInt() ?: 512).coerceIn(64, 1024)
                if (uriStr.isEmpty() && contentUriStr.isEmpty()) {
                    result.success(null)
                    return
                }
                ioExecutor.execute {
                    val bytes = readLocalCoverBytesSync(
                        primaryUri = uriStr,
                        contentUri = contentUriStr,
                        formatHint = format,
                        maxDimPx = maxSize,
                    )
                    mainHandler.post { result.success(bytes) }
                }
            }

            "moveTaskToBack" -> {
                val nonRoot = call.argument<Boolean>("nonRoot") ?: true
                mainHandler.post {
                    runCatching { activity.moveTaskToBack(nonRoot) }
                    result.success(true)
                }
            }

            "downloadAudioFile" -> {
                handleDownloadAudioFile(call, result)
            }

            "cancelAudioDownload" -> {
                val taskId = (call.argument<String>("taskId") ?: "").trim()
                if (taskId.isNotEmpty()) {
                    cancelledDownloadIds.add(taskId)
                    activeDownloadCalls.remove(taskId)?.cancel()
                    emitDownloadEvent(
                        mapOf(
                            "kind" to "audio",
                            "taskId" to taskId,
                            "receivedBytes" to 0L,
                            "totalBytes" to 0L,
                            "speedBytesPerSec" to 0L,
                            "progress" to 0,
                            "stage" to "cancelled",
                        ),
                    )
                }
                result.success(mapOf("cancelled" to true, "taskId" to taskId))
            }

            "openWebLogin" -> {
                val url = (call.argument<String>("url") ?: "").trim()
                if (!EchoWebAuthActivity.isAllowedAuthUrl(url)) {
                    result.success(
                        mapOf(
                            "ok" to false,
                            "cancelled" to false,
                            "url" to "",
                            "finalUrl" to "",
                            "cookie" to "",
                            "cookies" to emptyMap<String, String>(),
                            "error" to "目标登录地址不在白名单域名内，已拦截",
                        ),
                    )
                    return
                }
                val title = (call.argument<String>("title") ?: "网页授权登录").trim()
                val userAgent = (call.argument<String>("userAgent") ?: "").trim()
                val clearExisting = call.argument<Boolean>("clearExistingCookies") ?: true
                val timeoutMs = ((call.argument<Number>("timeoutMs"))?.toLong() ?: 300_000L).coerceIn(30_000L, 600_000L)

                val cookieUrls = ArrayList<String>()
                extractStringList(call.argument<Any?>("cookieUrls")).forEach { cookieUrls.add(it) }
                val cookieDomains = ArrayList<String>()
                extractStringList(call.argument<Any?>("cookieDomains")).forEach { cookieDomains.add(it) }
                val successPatterns = ArrayList<String>()
                extractStringList(call.argument<Any?>("successUrlPatterns")).forEach { successPatterns.add(it) }

                val rawGroups = call.argument<Any?>("requiredCookieGroups")
                val groupsJson = when (rawGroups) {
                    is String -> rawGroups
                    is List<*> -> {
                        val outer = JSONArray()
                        for (g in rawGroups) {
                            if (g is List<*>) {
                                val inner = JSONArray()
                                g.forEach { n -> n?.toString()?.trim()?.takeIf { it.isNotEmpty() }?.let { inner.put(it) } }
                                if (inner.length() > 0) outer.put(inner)
                            } else if (g is String && g.trim().isNotEmpty()) {
                                outer.put(g.trim())
                            }
                        }
                        outer.toString()
                    }
                    else -> ""
                }

                val intent = Intent(activity, EchoWebAuthActivity::class.java).apply {
                    putExtra(EchoWebAuthActivity.EXTRA_URL, url)
                    putExtra(EchoWebAuthActivity.EXTRA_TITLE, title)
                    putExtra(EchoWebAuthActivity.EXTRA_USER_AGENT, userAgent)
                    putExtra(EchoWebAuthActivity.EXTRA_CLEAR_EXISTING, clearExisting)
                    putExtra(EchoWebAuthActivity.EXTRA_TIMEOUT_MS, timeoutMs)
                    putStringArrayListExtra(EchoWebAuthActivity.EXTRA_COOKIE_URLS, cookieUrls)
                    putStringArrayListExtra(EchoWebAuthActivity.EXTRA_COOKIE_DOMAINS, cookieDomains)
                    putStringArrayListExtra(EchoWebAuthActivity.EXTRA_SUCCESS_URL_PATTERNS, successPatterns)
                    if (groupsJson.isNotEmpty()) {
                        putExtra(EchoWebAuthActivity.EXTRA_REQUIRED_COOKIE_GROUPS_JSON, groupsJson)
                    }
                }
                pendingWebLoginResult = result
                runCatching {
                    @Suppress("DEPRECATION")
                    activity.startActivityForResult(intent, REQ_WEB_LOGIN)
                }.onFailure { e ->
                    pendingWebLoginResult = null
                    result.success(
                        mapOf(
                            "ok" to false,
                            "cancelled" to false,
                            "url" to "",
                            "finalUrl" to "",
                            "cookie" to "",
                            "cookies" to emptyMap<String, String>(),
                            "error" to (e.message ?: "无法打开网页登录窗口"),
                        ),
                    )
                }
            }

            "downloadAndInstallApk" -> {
                handleDownloadAndInstallApk(call, result)
            }

            "pickFileText" -> {
                val exts = extractStringList(call.argument<Any?>("extensions"))
                    .map { it.trim().trimStart('.').lowercase() }
                    .filter { it.isNotEmpty() }
                    .toSet()
                pendingPickTextResult = result
                pendingPickTextExtensions = exts
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "*/*"
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                runCatching {
                    @Suppress("DEPRECATION")
                    activity.startActivityForResult(intent, REQ_PICK_FILE_TEXT)
                }.onFailure { e ->
                    pendingPickTextResult = null
                    pendingPickTextExtensions = emptySet()
                    result.success(mapOf("ok" to false, "cancelled" to true, "name" to "", "text" to "", "error" to (e.message ?: "")))
                }
            }

            "exportTextFile" -> {
                val rawName = (call.argument<String>("fileName") ?: "melune_export.json").trim()
                val text = call.argument<String>("text") ?: ""
                val mimeType = (call.argument<String>("mimeType") ?: "application/json").trim().ifEmpty { "text/plain" }
                val usePicker = call.argument<Boolean>("usePicker") ?: false

                val safeName = sanitizeFileNamePreserveExt(rawName, "melune_export.json")
                if (usePicker) {
                    pendingExportTextResult = result
                    pendingExportTextContent = text
                    val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = mimeType
                        putExtra(Intent.EXTRA_TITLE, safeName)
                    }
                    runCatching {
                        @Suppress("DEPRECATION")
                        activity.startActivityForResult(intent, REQ_EXPORT_TEXT_FILE)
                    }.onFailure { e ->
                        pendingExportTextResult = null
                        pendingExportTextContent = ""
                        result.success(mapOf("ok" to false, "cancelled" to true, "message" to (e.message ?: "无法打开保存选择器"), "path" to ""))
                    }
                    return
                }

                ioExecutor.execute {
                    try {
                        val bytes = text.toByteArray(StandardCharsets.UTF_8)
                        val (savedPath, contentUri) = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                            val relDir = "${Environment.DIRECTORY_DOWNLOADS}/MELUNE"
                            val cv = ContentValues().apply {
                                put(MediaStore.Downloads.DISPLAY_NAME, safeName)
                                put(MediaStore.Downloads.MIME_TYPE, mimeType)
                                put(MediaStore.Downloads.RELATIVE_PATH, relDir)
                                put(MediaStore.Downloads.IS_PENDING, 1)
                            }
                            val resolver = activity.contentResolver
                            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, cv)
                                ?: throw IllegalStateException("无法创建下载目录文件")
                            try {
                                resolver.openOutputStream(uri)?.use { os ->
                                    os.write(bytes)
                                    os.flush()
                                } ?: throw IllegalStateException("无法写入目标文件")
                                cv.clear()
                                cv.put(MediaStore.Downloads.IS_PENDING, 0)
                                resolver.update(uri, cv, null, null)
                            } catch (e: Exception) {
                                runCatching { resolver.delete(uri, null, null) }
                                throw e
                            }
                            "$relDir/$safeName" to uri.toString()
                        } else {
                            @Suppress("DEPRECATION")
                            val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "MELUNE")
                            if (!dir.exists()) dir.mkdirs()
                            val outFile = File(dir, safeName)
                            FileOutputStream(outFile).use { it.write(bytes) }
                            outFile.absolutePath to Uri.fromFile(outFile).toString()
                        }
                        mainHandler.post {
                            result.success(
                                mapOf(
                                    "ok" to true,
                                    "cancelled" to false,
                                    "message" to "已导出至 $savedPath",
                                    "path" to savedPath,
                                    "contentUri" to contentUri,
                                ),
                            )
                        }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.success(
                                mapOf(
                                    "ok" to false,
                                    "cancelled" to false,
                                    "message" to (e.message ?: "导出文件失败"),
                                    "path" to "",
                                ),
                            )
                        }
                    }
                }
            }

            "scanQrCode" -> {
                pendingScanQrResult = result
                runCatching {
                    val intent = Intent(activity, QrScannerActivity::class.java)
                    @Suppress("DEPRECATION")
                    activity.startActivityForResult(intent, REQ_SCAN_QR)
                }.onFailure { e ->
                    pendingScanQrResult = null
                    result.success(
                        mapOf(
                            "ok" to false,
                            "cancelled" to false,
                            "content" to "",
                            "error" to (e.message ?: "扫码组件暂不可用"),
                        ),
                    )
                }
            }

            "getDeviceInfo" -> {
                result.success(
                    mapOf(
                        "brand" to (Build.BRAND ?: "Android"),
                        "model" to (Build.MODEL ?: "Phone"),
                        "manufacturer" to (Build.MANUFACTURER ?: "Android"),
                        "sdkInt" to Build.VERSION.SDK_INT,
                        "versionName" to BuildConfig.VERSION_NAME,
                        "versionCode" to BuildConfig.VERSION_CODE,
                        "edition" to BuildConfig.MELUNE_EDITION,
                    ),
                )
            }

            "checkOverlayPermission" -> {
                result.success(DesktopLyricsOverlayManager.hasOverlayPermission(activity))
            }

            "openOverlayPermissionSettings" -> {
                val ok = runCatching {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        val intent = Intent(
                            Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                            Uri.parse("package:${activity.packageName}"),
                        ).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) }
                        activity.startActivity(intent)
                        true
                    } else true
                }.getOrDefault(false)
                result.success(ok)
            }

            "getDesktopLyricsConfig" -> {
                val cfg = DesktopLyricsOverlayManager.readConfig(activity)
                result.success(
                    mapOf(
                        "enabled" to cfg.enabled,
                        "locked" to cfg.locked,
                        "dualLine" to cfg.dualLine,
                        "fontSize" to cfg.fontSize,
                        "colorPreset" to cfg.colorPreset,
                        "style" to cfg.style,
                        "showInForeground" to cfg.showInForeground,
                        "hasPermission" to DesktopLyricsOverlayManager.hasOverlayPermission(activity),
                    ),
                )
            }

            "setDesktopLyricsConfig" -> {
                val (cfg, missingPerm) = DesktopLyricsOverlayManager.updateConfig(
                    context = activity,
                    enabled = call.argument<Boolean>("enabled"),
                    locked = call.argument<Boolean>("locked"),
                    dualLine = call.argument<Boolean>("dualLine"),
                    fontSize = call.argument<String>("fontSize"),
                    colorPreset = call.argument<String>("colorPreset"),
                    style = call.argument<String>("style"),
                    showInForeground = call.argument<Boolean>("showInForeground"),
                )
                result.success(
                    mapOf(
                        "enabled" to cfg.enabled,
                        "locked" to cfg.locked,
                        "hasPermission" to !missingPerm,
                    ),
                )
            }

            "previewDesktopLyrics" -> {
                val dur = (call.argument<Number>("durationMs")?.toLong() ?: 4500L)
                result.success(DesktopLyricsOverlayManager.previewForDuration(activity, dur))
            }

            "unlockDesktopLyrics" -> {
                DesktopLyricsOverlayManager.setLocked(activity, false)
                result.success(true)
            }

            "checkNotificationPermission" -> {
                result.success(hasNotificationPermission())
            }

            "requestNotificationPermission" -> {
                if (hasNotificationPermission()) {
                    result.success(true)
                } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    pendingNotifResult = result
                    ActivityCompat.requestPermissions(
                        activity,
                        arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                        REQ_NOTIF_PERMISSION,
                    )
                } else {
                    result.success(false)
                }
            }

            "openNotificationSettings" -> {
                val ok = runCatching {
                    val intent = Intent().apply {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            action = Settings.ACTION_APP_NOTIFICATION_SETTINGS
                            putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
                        } else {
                            action = Settings.ACTION_APPLICATION_DETAILS_SETTINGS
                            data = Uri.parse("package:${activity.packageName}")
                        }
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    activity.startActivity(intent)
                    true
                }.getOrDefault(false)
                result.success(ok)
            }

            "isIgnoringBatteryOptimizations" -> {
                result.success(isIgnoringBattery())
            }

            "openBatteryOptimizationSettings" -> {
                val ok = runCatching {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && !isIgnoringBattery()) {
                        val intent = Intent(
                            Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                            Uri.parse("package:${activity.packageName}"),
                        ).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) }
                        activity.startActivity(intent)
                        true
                    } else {
                        val intent = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        activity.startActivity(intent)
                        true
                    }
                }.getOrElse {
                    runCatching {
                        val fallback = Intent(
                            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            Uri.parse("package:${activity.packageName}"),
                        ).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) }
                        activity.startActivity(fallback)
                        true
                    }.getOrDefault(false)
                }
                result.success(ok)
            }

            "openOemBackgroundSettings" -> {
                val oemIntents = listOf(
                    ComponentName("com.miui.securitycenter", "com.miui.permcenter.autostart.AutoStartManagementActivity"),
                    ComponentName("com.coloros.safecenter", "com.coloros.safecenter.permission.startup.StartupAppListActivity"),
                    ComponentName("com.oplus.safecenter", "com.oplus.safecenter.startupapp.StartupAppListActivity"),
                    ComponentName("com.iqoo.secure", "com.iqoo.secure.ui.phoneoptimize.BgStartUpManager"),
                    ComponentName("com.vivo.permissionmanager", "com.vivo.permissionmanager.activity.BgStartUpManagerActivity"),
                    ComponentName("com.huawei.systemmanager", "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity"),
                    ComponentName("com.hihonor.systemmanager", "com.hihonor.systemmanager.startupmgr.ui.StartupNormalAppListActivity"),
                )
                var opened = false
                for (cn in oemIntents) {
                    opened = runCatching {
                        val i = Intent().setComponent(cn).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        activity.startActivity(i)
                        true
                    }.getOrDefault(false)
                    if (opened) break
                }
                if (!opened) {
                    opened = runCatching {
                        val i = Intent(
                            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            Uri.parse("package:${activity.packageName}"),
                        ).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) }
                        activity.startActivity(i)
                        true
                    }.getOrDefault(false)
                }
                result.success(opened)
            }

            "startAudioMatchCapture" -> {
                val maxMs = (call.argument<Number>("maxDurationMs")?.toInt() ?: 12_000)
                val hasMic = ContextCompat.checkSelfPermission(activity, Manifest.permission.RECORD_AUDIO) ==
                    PackageManager.PERMISSION_GRANTED
                if (!hasMic) {
                    pendingMicMaxMs = maxMs
                    pendingMicResult = result
                    ActivityCompat.requestPermissions(
                        activity,
                        arrayOf(Manifest.permission.RECORD_AUDIO),
                        REQ_MIC_PERMISSION,
                    )
                } else {
                    val started = audioMatchRecorder.start(maxMs)
                    result.success(
                        mapOf(
                            "granted" to true,
                            "started" to started,
                            "error" to if (started) "" else "麦克风启动失败",
                        ),
                    )
                }
            }

            "getAudioMatchSnapshot" -> {
                val includePcm = call.argument<Boolean>("includePcm") ?: false
                val snap = audioMatchRecorder.snapshot(includePcm)
                result.success(
                    mapOf(
                        "pcmBase64" to snap.pcmBase64,
                        "bytesCount" to snap.bytesCount,
                        "durationMs" to snap.durationMs,
                        "level" to snap.level,
                        "active" to snap.isRecording,
                    ),
                )
            }

            "stopAudioMatchCapture" -> {
                audioMatchRecorder.stop()
                result.success(true)
            }

            "pickLocalAudioFiles" -> {
                pendingPickFilesResult = result
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "audio/*"
                    putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                }
                runCatching {
                    @Suppress("DEPRECATION")
                    activity.startActivityForResult(intent, REQ_PICK_AUDIO_FILES)
                }.onFailure {
                    pendingPickFilesResult = null
                    result.success(mapOf("cancelled" to true, "paths" to emptyList<String>()))
                }
            }

            "probeUploadAudioFile" -> {
                val pathOrUri = (call.argument<String>("pathOrUri") ?: "").trim()
                if (pathOrUri.isEmpty()) {
                    result.success(mapOf("ok" to false, "error" to "文件路径为空"))
                    return
                }
                ioExecutor.execute {
                    try {
                        val uri = Uri.parse(pathOrUri)
                        var fileName = "audio.mp3"
                        var sizeBytes = 0L
                        if (pathOrUri.startsWith("content://")) {
                            activity.contentResolver.query(uri, null, null, null, null)?.use { c ->
                                if (c.moveToFirst()) {
                                    val nameIdx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                                    val sizeIdx = c.getColumnIndex(OpenableColumns.SIZE)
                                    if (nameIdx >= 0) fileName = c.getString(nameIdx) ?: fileName
                                    if (sizeIdx >= 0) sizeBytes = c.getLong(sizeIdx)
                                }
                            }
                        } else {
                            val f = File(pathOrUri)
                            fileName = f.name
                            sizeBytes = f.length()
                        }

                        var title = ""
                        var artist = ""
                        var durationMs = 0L
                        var bitrateKbps = 320
                        val mmr = MediaMetadataRetriever()
                        runCatching {
                            if (pathOrUri.startsWith("content://")) {
                                mmr.setDataSource(activity, uri)
                            } else {
                                mmr.setDataSource(pathOrUri)
                            }
                            title = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_TITLE) ?: ""
                            artist = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ARTIST) ?: ""
                            durationMs = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
                            val bps = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_BITRATE)?.toIntOrNull() ?: 320000
                            bitrateKbps = (bps / 1000).coerceAtLeast(128)
                        }
                        runCatching { mmr.release() }

                        val md = MessageDigest.getInstance("MD5")
                        var counted = 0L
                        val input = if (pathOrUri.startsWith("content://")) {
                            activity.contentResolver.openInputStream(uri)
                        } else {
                            File(pathOrUri).inputStream()
                        } ?: throw IllegalStateException("无法打开文件流")

                        input.use { stream ->
                            val buf = ByteArray(65536)
                            while (true) {
                                val r = stream.read(buf)
                                if (r <= 0) break
                                md.update(buf, 0, r)
                                counted += r
                            }
                        }
                        if (sizeBytes <= 0L) sizeBytes = counted
                        val md5Hex = md.digest().joinToString("") { "%02x".format(it) }
                        val ext = fileName.substringAfterLast('.', "mp3").lowercase()
                        val supported = setOf("mp3", "flac", "wav", "m4a", "aac", "ogg", "ape", "wma", "opus").contains(ext)
                        mainHandler.post {
                            result.success(
                                mapOf(
                                    "ok" to true,
                                    "fileName" to fileName,
                                    "ext" to ext,
                                    "sizeBytes" to sizeBytes,
                                    "md5" to md5Hex,
                                    "title" to title,
                                    "artist" to artist,
                                    "durationMs" to durationMs,
                                    "bitrateKbps" to bitrateKbps,
                                    "supported" to supported,
                                    "tooLarge" to (sizeBytes > 100L * 1024L * 1024L),
                                ),
                            )
                        }
                    } catch (e: Exception) {
                        mainHandler.post { result.success(mapOf("ok" to false, "error" to (e.message ?: "读取音频失败"))) }
                    }
                }
            }

            "readUploadFileSlice" -> {
                val pathOrUri = (call.argument<String>("pathOrUri") ?: "").trim()
                val offset = (call.argument<Number>("offset")?.toLong() ?: 0L).coerceAtLeast(0L)
                val length = (call.argument<Number>("length")?.toInt() ?: (1024 * 1024)).coerceIn(1, 2 * 1024 * 1024)
                ioExecutor.execute {
                    try {
                        val input = if (pathOrUri.startsWith("content://")) {
                            activity.contentResolver.openInputStream(Uri.parse(pathOrUri))
                        } else {
                            File(pathOrUri).inputStream()
                        } ?: throw IllegalStateException("无法打开音频流")
                        val bytes: ByteArray
                        input.use { stream ->
                            var remainingSkip = offset
                            while (remainingSkip > 0) {
                                val skipped = stream.skip(remainingSkip)
                                if (skipped <= 0) {
                                    if (stream.read() < 0) break
                                    remainingSkip -= 1
                                } else {
                                    remainingSkip -= skipped
                                }
                            }
                            val buf = ByteArray(length)
                            var totalRead = 0
                            while (totalRead < length) {
                                val r = stream.read(buf, totalRead, length - totalRead)
                                if (r <= 0) break
                                totalRead += r
                            }
                            bytes = if (totalRead == length) buf else buf.copyOf(totalRead)
                        }
                        val b64 = Base64.encodeToString(bytes, Base64.NO_WRAP)
                        mainHandler.post {
                            result.success(mapOf("base64" to b64, "bytesRead" to bytes.size))
                        }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.success(mapOf("base64" to "", "bytesRead" to 0, "error" to (e.message ?: "读取分片失败")))
                        }
                    }
                }
            }

            "getAppDataDir" -> {
                result.success(activity.applicationContext.filesDir.absolutePath)
            }

            // ---- Built-in MELUNE Connect 2.0 LAN Host Server & UDP Discovery ----

            "lanHostStart" -> {
                val accountSecret = call.argument<String>("accountSecret").orEmpty()
                val deviceName = call.argument<String>("deviceName").orEmpty()
                ioExecutor.execute {
                    val srv = getOrCreateLanHostServer()
                    if (accountSecret.isNotBlank()) srv.setAccountSecret(accountSecret)
                    if (deviceName.isNotBlank()) srv.setDeviceName(deviceName)
                    val info = srv.start()
                    mainHandler.post { result.success(info.toString()) }
                }
            }

            "lanHostStop" -> {
                ioExecutor.execute {
                    val info = lanHostServer?.stop() ?: JSONObject().put("running", false)
                    mainHandler.post { result.success(info.toString()) }
                }
            }

            "lanHostStatus" -> {
                val info = lanHostServer?.getInfoJson() ?: JSONObject().apply {
                    put("running", false)
                    put("hostIp", MeluneLanHostServer.detectLocalLanIpv4())
                    put("port", 0)
                    put("pin", "")
                    put("peers", JSONArray())
                    put("connectedClients", JSONArray())
                }
                result.success(info.toString())
            }

            "lanHostRotatePin" -> {
                val srv = getOrCreateLanHostServer()
                result.success(srv.rotatePin().toString())
            }

            "lanHostSetAccountSecret" -> {
                val secret = call.argument<String>("accountSecret").orEmpty()
                val srv = lanHostServer
                if (srv != null) {
                    srv.setAccountSecret(secret)
                    result.success(srv.getInfoJson().toString())
                } else {
                    result.success(JSONObject().put("running", false).toString())
                }
            }

            "lanHostSetDeviceName" -> {
                val name = (call.argument<String>("deviceName") ?: call.argument<String>("name")).orEmpty()
                val srv = getOrCreateLanHostServer()
                srv.setCustomDeviceName(name)
                result.success(srv.getInfoJson().toString())
            }

            "setLanHostDeviceName" -> {
                val name = (call.argument<String>("name") ?: call.argument<String>("deviceName")).orEmpty()
                val srv = getOrCreateLanHostServer()
                val appliedName = srv.setCustomDeviceName(name)
                val infoMap = jsonObjectToPlatformMap(srv.getInfoJson()).toMutableMap()
                infoMap["ok"] = true
                infoMap["deviceName"] = appliedName
                result.success(infoMap)
            }

            "lanHostDisconnectClient" -> {
                val cid = call.argument<String>("deviceId").orEmpty()
                val srv = getOrCreateLanHostServer()
                srv.disconnectClient(cid)
                result.success(srv.getInfoJson().toString())
            }

            "disconnectLanClient" -> {
                val cid = call.argument<String>("deviceId").orEmpty()
                val srv = getOrCreateLanHostServer()
                val disconnected = srv.disconnectClient(cid)
                val infoMap = jsonObjectToPlatformMap(srv.getInfoJson())
                val response = HashMap<String, Any?>(infoMap.size + 3)
                response.putAll(infoMap)
                response["ok"] = disconnected
                response["disconnected"] = disconnected
                response["info"] = infoMap
                result.success(response)
            }

            "lanHostUpdateSnapshot" -> {
                val raw = call.argument<String>("snapshotJson").orEmpty()
                if (raw.isNotEmpty()) {
                    runCatching {
                        lanHostServer?.updateSnapshot(JSONObject(raw))
                    }
                }
                result.success(true)
            }

            "lanHostUpdateLibrary" -> {
                val raw = call.argument<String>("tracksJson").orEmpty()
                ioExecutor.execute {
                    val info = runCatching {
                        val srv = getOrCreateLanHostServer()
                        val arr = if (raw.isNotEmpty()) JSONArray(raw) else JSONArray()
                        srv.syncLocalLibrary(arr)
                    }.getOrElse { JSONObject().put("running", false) }
                    mainHandler.post { result.success(info.toString()) }
                }
            }

            "lanHostPollCommands" -> {
                val arr = JSONArray()
                var count = 0
                while (count < 40) {
                    val item = pendingLanEvents.poll() ?: break
                    runCatching { arr.put(JSONObject(item)) }
                    count++
                }
                result.success(arr.toString())
            }

            "lanDiscoverPeers" -> {
                val timeoutMs = (call.argument<Number>("timeoutMs")?.toInt() ?: 2200)
                val selfId = lanHostServer?.getDeviceId().orEmpty()
                ioExecutor.execute {
                    val peers = MeluneLanHostServer.discoverLanPeers(
                        context = activity.applicationContext,
                        selfDeviceId = selfId,
                        timeoutMs = timeoutMs,
                    )
                    mainHandler.post { result.success(peers.toString()) }
                }
            }

            else -> result.notImplemented()
        }
    }

    private fun getOrCreateLanHostServer(): MeluneLanHostServer {
        val existing = lanHostServer
        if (existing != null) return existing
        val created = MeluneLanHostServer(activity.applicationContext) { ev ->
            if (pendingLanEvents.size > 120) pendingLanEvents.poll()
            pendingLanEvents.offer(ev.toString())
        }
        lanHostServer = created
        return created
    }

    private fun jsonObjectToPlatformMap(obj: JSONObject): Map<String, Any?> {
        val out = LinkedHashMap<String, Any?>()
        val keys = obj.keys()
        while (keys.hasNext()) {
            val k = keys.next()
            out[k] = jsonValueToPlatform(obj.opt(k))
        }
        return out
    }

    private fun jsonArrayToPlatformList(arr: JSONArray): List<Any?> {
        val out = ArrayList<Any?>(arr.length())
        for (i in 0 until arr.length()) {
            out.add(jsonValueToPlatform(arr.opt(i)))
        }
        return out
    }

    private fun jsonValueToPlatform(value: Any?): Any? = when (value) {
        null, JSONObject.NULL -> null
        is JSONObject -> jsonObjectToPlatformMap(value)
        is JSONArray -> jsonArrayToPlatformList(value)
        else -> value
    }

    // =========================================================================
    // Upgraded Local Audio Scanner (MediaStore + SAF + LocalAudioTagParser)
    // =========================================================================

    private fun handleScanLocalAudio(call: MethodCall, result: MethodChannel.Result) {
        val folderUris = LinkedHashSet<String>().apply {
            addAll(extractStringList(call.argument<Any?>("folderUris")))
            addAll(extractStringList(call.argument<Any?>("safTreeUris")))
        }.toList()
        val mediaGranted = hasAudioPermission()
        if (!mediaGranted && folderUris.isEmpty()) {
            result.success(
                mapOf(
                    "permissionDenied" to true,
                    "granted" to false,
                    "total" to 0,
                    "tracks" to emptyList<Any>(),
                    "folders" to emptyList<Any>(),
                ),
            )
            return
        }

        val minDurationSec = ((call.argument<Number>("minDurationSec"))?.toInt() ?: 15).coerceIn(0, 600)
        val limit = ((call.argument<Number>("limit"))?.toInt() ?: 20000).coerceIn(1, 50000)
        val excludeRecordings = call.argument<Boolean>("excludeRecordings") ?: true
        val includeFolders = extractStringList(call.argument<Any?>("includeFolders"))
        val excludeFolders = extractStringList(call.argument<Any?>("excludeFolders"))
        val includeEmbeddedLyrics = call.argument<Boolean>("includeEmbeddedLyrics") ?: true

        ioExecutor.execute {
            val tracks = ArrayList<Map<String, Any?>>()
            val folderStats = LinkedHashMap<String, LocalFolderStat>()
            val seenDedupeKeys = HashSet<String>()
            val coverDir = File(activity.applicationContext.cacheDir, "local_covers").apply { mkdirs() }
            val extractDeadline = SystemClock.elapsedRealtime() + 18_000L
            var freshCoverCount = 0
            var inlineCoverBytesBudget = 240 * 1024 // Stay well below Android 1 MB Binder transaction limit
            var inlineLyricsBytesBudget = 180 * 1024

            if (mediaGranted) {
                runCatching {
                    val useRelativePath = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
                    @Suppress("DEPRECATION")
                    val pathCol = if (useRelativePath) MediaStore.Audio.Media.RELATIVE_PATH else MediaStore.Audio.Media.DATA
                    val cols = mutableListOf(
                        MediaStore.Audio.Media._ID,
                        MediaStore.Audio.Media.TITLE,
                        MediaStore.Audio.Media.ARTIST,
                        MediaStore.Audio.Media.ALBUM,
                        MediaStore.Audio.Media.DURATION,
                        MediaStore.Audio.Media.SIZE,
                        MediaStore.Audio.Media.DISPLAY_NAME,
                        MediaStore.Audio.Media.MIME_TYPE,
                        MediaStore.Audio.Media.ALBUM_ID,
                        MediaStore.Audio.Media.DATE_ADDED,
                        MediaStore.Audio.Media.TRACK,
                        MediaStore.Audio.Media.IS_MUSIC,
                        pathCol,
                    )
                    if (useRelativePath) {
                        @Suppress("DEPRECATION")
                        cols.add(MediaStore.Audio.Media.DATA)
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        cols.add(MediaStore.Audio.Media.IS_ALARM)
                        cols.add(MediaStore.Audio.Media.IS_NOTIFICATION)
                        cols.add(MediaStore.Audio.Media.IS_RINGTONE)
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        cols.add(MediaStore.Audio.Media.IS_RECORDING)
                    }

                    val selection = if (minDurationSec > 0) "${MediaStore.Audio.Media.DURATION} >= ?" else null
                    val selectionArgs = if (minDurationSec > 0) arrayOf((minDurationSec * 1000L).toString()) else null
                    val sortOrder = "${MediaStore.Audio.Media.DATE_ADDED} DESC"

                    activity.contentResolver.query(
                        MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                        cols.toTypedArray(),
                        selection,
                        selectionArgs,
                        sortOrder,
                    )?.use { cursor ->
                        val idCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media._ID)
                        val titleCol = cursor.getColumnIndex(MediaStore.Audio.Media.TITLE)
                        val artistCol = cursor.getColumnIndex(MediaStore.Audio.Media.ARTIST)
                        val albumCol = cursor.getColumnIndex(MediaStore.Audio.Media.ALBUM)
                        val durCol = cursor.getColumnIndex(MediaStore.Audio.Media.DURATION)
                        val sizeCol = cursor.getColumnIndex(MediaStore.Audio.Media.SIZE)
                        val nameCol = cursor.getColumnIndex(MediaStore.Audio.Media.DISPLAY_NAME)
                        val mimeCol = cursor.getColumnIndex(MediaStore.Audio.Media.MIME_TYPE)
                        val albumIdCol = cursor.getColumnIndex(MediaStore.Audio.Media.ALBUM_ID)
                        val addedCol = cursor.getColumnIndex(MediaStore.Audio.Media.DATE_ADDED)
                        val trackCol = cursor.getColumnIndex(MediaStore.Audio.Media.TRACK)
                        val musicCol = cursor.getColumnIndex(MediaStore.Audio.Media.IS_MUSIC)
                        val pathIdx = cursor.getColumnIndex(pathCol)
                        @Suppress("DEPRECATION")
                        val legacyDataIdx = if (useRelativePath) cursor.getColumnIndex(MediaStore.Audio.Media.DATA) else -1
                        val alarmIdx = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) cursor.getColumnIndex(MediaStore.Audio.Media.IS_ALARM) else -1
                        val notifIdx = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) cursor.getColumnIndex(MediaStore.Audio.Media.IS_NOTIFICATION) else -1
                        val ringIdx = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) cursor.getColumnIndex(MediaStore.Audio.Media.IS_RINGTONE) else -1
                        val recIdx = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) cursor.getColumnIndex(MediaStore.Audio.Media.IS_RECORDING) else -1

                        while (cursor.moveToNext()) {
                            val id = cursor.getLong(idCol)
                            val durationMs = if (durCol >= 0) cursor.getLong(durCol).coerceAtLeast(0L) else 0L
                            val sizeBytes = if (sizeCol >= 0) cursor.getLong(sizeCol).coerceAtLeast(0L) else 0L
                            val displayName = if (nameCol >= 0) cursor.getString(nameCol).orEmpty() else ""
                            val mimeType = if (mimeCol >= 0) cursor.getString(mimeCol).orEmpty() else ""

                            if (!isEligibleLocalAudio(durationMs, sizeBytes, displayName, mimeType, minDurationSec)) continue

                            val primaryPath = if (pathIdx >= 0) cursor.getString(pathIdx).orEmpty() else ""
                            val fallbackPath = if (legacyDataIdx >= 0) cursor.getString(legacyDataIdx).orEmpty() else ""
                            val relPath = when {
                                primaryPath.isNotBlank() -> extractRelativeFolderPath(primaryPath, useRelativePath)
                                fallbackPath.isNotBlank() -> extractRelativeFolderPath(fallbackPath, isRelativeColumn = false)
                                else -> "根目录"
                            }
                            val folder = normalizeLocalAudioFolder(relPath)
                            val rawArtistPreview = if (artistCol >= 0) cursor.getString(artistCol)?.trim().orEmpty() else ""
                            val isMusicFlag = if (musicCol >= 0) cursor.getInt(musicCol) != 0 else null
                            val sysRec = (alarmIdx >= 0 && cursor.getInt(alarmIdx) == 1) ||
                                (notifIdx >= 0 && cursor.getInt(notifIdx) == 1) ||
                                (ringIdx >= 0 && cursor.getInt(ringIdx) == 1) ||
                                (recIdx >= 0 && cursor.getInt(recIdx) == 1)
                            val looksRec = sysRec || isRecordingPath(relPath, displayName, rawArtistPreview, isMusicFlag)
                            val selected = isFolderSelected(relPath, folder, looksRec, includeFolders, excludeFolders, excludeRecordings)

                            val prev = folderStats[relPath]
                            folderStats[relPath] = LocalFolderStat(
                                displayName = folder,
                                totalCount = (prev?.totalCount ?: 0) + 1,
                                includedCount = (prev?.includedCount ?: 0) + if (selected && tracks.size < limit) 1 else 0,
                                isRecordingLike = (prev?.isRecordingLike ?: false) || looksRec,
                            )
                            if (tracks.size >= limit || !selected) continue

                            val rawTitle = if (titleCol >= 0) cursor.getString(titleCol)?.trim().orEmpty() else ""
                            val rawArtist = if (artistCol >= 0) cursor.getString(artistCol)?.trim().orEmpty() else ""
                            val rawAlbum = if (albumCol >= 0) cursor.getString(albumCol)?.trim().orEmpty() else ""
                            val albumId = if (albumIdCol >= 0) cursor.getLong(albumIdCol) else 0L
                            val dateAdded = if (addedCol >= 0) cursor.getLong(addedCol).coerceAtLeast(0L) else 0L
                            val rawTrackCol = if (trackCol >= 0) cursor.getInt(trackCol).coerceAtLeast(0) else 0
                            val discNumber = if (rawTrackCol >= 1000) rawTrackCol / 1000 else if (rawTrackCol > 0) 1 else 0
                            val trackNumber = if (rawTrackCol >= 1000) rawTrackCol % 1000 else rawTrackCol

                            val contentUri = ContentUris.withAppendedId(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, id).toString()
                            val format = inferAudioFormatLabel(displayName, mimeType)
                            val (inferredTitle, inferredArtist) = inferTitleArtistFromFileName(displayName)
                            val baseNoExt = displayName.substringBeforeLast('.').trim()

                            val needsEmbeddedTags = LocalAudioTagParser.isUnknownTagValue(rawArtist) ||
                                LocalAudioTagParser.isUnknownTagValue(rawAlbum) ||
                                rawTitle.isEmpty() ||
                                rawTitle.equals(baseNoExt, ignoreCase = true) ||
                                LocalAudioTagParser.repairMojibake(rawTitle) != rawTitle ||
                                LocalAudioTagParser.repairMojibake(rawArtist) != rawArtist

                            val allowFresh = freshCoverCount < 1200 && SystemClock.elapsedRealtime() < extractDeadline
                            val (coverFilePath, coverDataUrl, embeddedTags, didExtract) = extractLocalTrackMetadata(
                                contentUri = contentUri,
                                sizeBytes = sizeBytes,
                                formatHint = format,
                                coverDir = coverDir,
                                needTags = needsEmbeddedTags,
                                allowFresh = allowFresh,
                                includeCoverDataUrl = inlineCoverBytesBudget > 8192,
                            )
                            if (didExtract) freshCoverCount += 1
                            if (coverDataUrl.isNotEmpty()) {
                                inlineCoverBytesBudget = (inlineCoverBytesBudget - coverDataUrl.length).coerceAtLeast(0)
                            }

                            var embeddedLyrics = ""
                            if (includeEmbeddedLyrics &&
                                inlineLyricsBytesBudget > 2048 &&
                                (format == "MP3" || format == "FLAC") &&
                                SystemClock.elapsedRealtime() < extractDeadline
                            ) {
                                val lrc = LocalAudioTagParser.extractEmbeddedLyricsFromUri(activity.applicationContext, contentUri, format)
                                if (lrc.isNotEmpty() && lrc.length <= 8192) {
                                    embeddedLyrics = lrc
                                    inlineLyricsBytesBudget = (inlineLyricsBytesBudget - lrc.length).coerceAtLeast(0)
                                }
                            }

                            val merged = LocalAudioTagParser.mergeBestLocalTags(
                                mediaStoreTitle = rawTitle,
                                mediaStoreArtist = rawArtist,
                                mediaStoreAlbum = rawAlbum,
                                embedded = embeddedTags,
                                displayName = displayName,
                                inferredTitle = inferredTitle,
                                inferredArtist = inferredArtist,
                            )

                            val resolvedDurMs = if (durationMs > 0L) durationMs else merged.durationMs
                            val artUri = when {
                                coverFilePath.isNotEmpty() -> Uri.fromFile(File(coverFilePath)).toString()
                                albumId > 0L -> ContentUris.withAppendedId(
                                    Uri.parse("content://media/external/audio/albumart"),
                                    albumId,
                                ).toString()
                                else -> ""
                            }

                            seenDedupeKeys.add(buildDedupeKey(relPath, displayName, sizeBytes))
                            tracks.add(
                                mapOf(
                                    "id" to "local_$id",
                                    "contentUri" to contentUri,
                                    "uri" to contentUri,
                                    "title" to merged.title,
                                    "artist" to merged.artist,
                                    "album" to merged.album.ifEmpty { "本地音乐" },
                                    "duration" to (resolvedDurMs / 1000L).toInt(),
                                    "durationMs" to resolvedDurMs,
                                    "size" to sizeBytes,
                                    "sizeBytes" to sizeBytes,
                                    "relativePath" to relPath,
                                    "folder" to folder,
                                    "fileName" to displayName,
                                    "trackNumber" to trackNumber,
                                    "discNumber" to discNumber,
                                    "format" to format,
                                    "mime" to mimeType,
                                    "mimeType" to mimeType,
                                    "coverUrl" to artUri,
                                    "coverFilePath" to coverFilePath,
                                    "coverDataUrl" to coverDataUrl,
                                    "embeddedLyrics" to embeddedLyrics,
                                    "dateAdded" to dateAdded,
                                ),
                            )
                        }
                    }
                }
            }

            // Supplemental SAF tree scan
            if (folderUris.isNotEmpty() && tracks.size < limit) {
                scanSafTrees(
                    safUris = folderUris,
                    limit = limit,
                    tracks = tracks,
                    folderStats = folderStats,
                    seenDedupeKeys = seenDedupeKeys,
                    coverDir = coverDir,
                    excludeRecordings = excludeRecordings,
                    excludeFolders = excludeFolders,
                    includeEmbeddedLyrics = includeEmbeddedLyrics,
                    inlineCoverBudget = { inlineCoverBytesBudget },
                    consumeCoverBudget = { n -> inlineCoverBytesBudget = (inlineCoverBytesBudget - n).coerceAtLeast(0) },
                    inlineLyricsBudget = { inlineLyricsBytesBudget },
                    consumeLyricsBudget = { n -> inlineLyricsBytesBudget = (inlineLyricsBytesBudget - n).coerceAtLeast(0) },
                )
            }

            val foldersOut = folderStats.entries
                .sortedByDescending { it.value.totalCount }
                .map { (path, st) ->
                    mapOf(
                        "name" to st.displayName,
                        "path" to path,
                        "count" to st.totalCount,
                        "includedCount" to st.includedCount,
                        "isRecordingLike" to st.isRecordingLike,
                    )
                }

            mainHandler.post {
                result.success(
                    mapOf(
                        "permissionDenied" to false,
                        "granted" to true,
                        "total" to tracks.size,
                        "tracks" to tracks,
                        "folders" to foldersOut,
                    ),
                )
            }
        }
    }

    private fun scanSafTrees(
        safUris: List<String>,
        limit: Int,
        tracks: MutableList<Map<String, Any?>>,
        folderStats: LinkedHashMap<String, LocalFolderStat>,
        seenDedupeKeys: HashSet<String>,
        coverDir: File,
        excludeRecordings: Boolean,
        excludeFolders: List<String>,
        includeEmbeddedLyrics: Boolean,
        inlineCoverBudget: () -> Int,
        consumeCoverBudget: (Int) -> Unit,
        inlineLyricsBudget: () -> Int,
        consumeLyricsBudget: (Int) -> Unit,
    ) {
        val safDeadline = SystemClock.elapsedRealtime() + 15_000L
        var safAdded = 0
        val safMaxAdded = (limit - tracks.size).coerceAtLeast(0)
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
        )

        for (rawUri in safUris) {
            if (tracks.size >= limit || safAdded >= safMaxAdded || SystemClock.elapsedRealtime() > safDeadline) break
            val treeUri = runCatching { Uri.parse(rawUri) }.getOrNull() ?: continue
            val rootDocId = runCatching { DocumentsContract.getTreeDocumentId(treeUri) }.getOrNull() ?: continue
            val (baseRelPath, _) = parseSafTreeDocumentId(rootDocId)
            val queue = ArrayDeque<Triple<String, String, Int>>()
            queue.addLast(Triple(rootDocId, baseRelPath, 0))

            while (queue.isNotEmpty() && tracks.size < limit && safAdded < safMaxAdded) {
                if (SystemClock.elapsedRealtime() > safDeadline) break
                val (docId, curRelPath, depth) = queue.removeFirst()
                val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, docId)
                runCatching {
                    activity.contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
                        val idIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                        val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                        val mimeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
                        val sizeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)
                        val modIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED)

                        while (cursor.moveToNext() && tracks.size < limit && safAdded < safMaxAdded) {
                            if (SystemClock.elapsedRealtime() > safDeadline) break
                            val childDocId = if (idIdx >= 0) cursor.getString(idIdx).orEmpty() else ""
                            if (childDocId.isEmpty()) continue
                            val displayName = if (nameIdx >= 0) cursor.getString(nameIdx).orEmpty() else ""
                            val mimeType = if (mimeIdx >= 0) cursor.getString(mimeIdx).orEmpty() else ""
                            val sizeBytes = if (sizeIdx >= 0) cursor.getLong(sizeIdx).coerceAtLeast(0L) else 0L
                            val lastMod = if (modIdx >= 0) cursor.getLong(modIdx).coerceAtLeast(0L) else 0L

                            if (mimeType == DocumentsContract.Document.MIME_TYPE_DIR) {
                                if (depth < 4 && !displayName.startsWith(".")) {
                                    val subRel = if (curRelPath == "根目录") displayName else "$curRelPath/$displayName"
                                    queue.addLast(Triple(childDocId, subRel, depth + 1))
                                }
                                continue
                            }

                            if (!isEligibleLocalAudio(0L, sizeBytes, displayName, mimeType, minDurationSec = 0)) continue

                            val folderDisplay = normalizeLocalAudioFolder(curRelPath)
                            val looksRec = isRecordingPath(curRelPath, displayName, "", null)
                            val allowed = isFolderSelected(curRelPath, folderDisplay, looksRec, emptyList(), excludeFolders, excludeRecordings)
                            val dedupeKey = buildDedupeKey(curRelPath, displayName, sizeBytes)
                            if (!seenDedupeKeys.add(dedupeKey)) continue

                            val prev = folderStats[curRelPath]
                            folderStats[curRelPath] = LocalFolderStat(
                                displayName = folderDisplay,
                                totalCount = (prev?.totalCount ?: 0) + 1,
                                includedCount = (prev?.includedCount ?: 0) + if (allowed) 1 else 0,
                                isRecordingLike = (prev?.isRecordingLike ?: false) || looksRec,
                            )
                            if (!allowed) continue

                            val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, childDocId).toString()
                            val format = inferAudioFormatLabel(displayName, mimeType)
                            val (inferredTitle, inferredArtist) = inferTitleArtistFromFileName(displayName)
                            val (coverPath, coverDataUrl, embedded, _) = extractLocalTrackMetadata(
                                contentUri = docUri,
                                sizeBytes = sizeBytes,
                                formatHint = format,
                                coverDir = coverDir,
                                needTags = true,
                                allowFresh = safAdded < 600 && SystemClock.elapsedRealtime() < safDeadline,
                                includeCoverDataUrl = inlineCoverBudget() > 8192,
                            )
                            if (coverDataUrl.isNotEmpty()) consumeCoverBudget(coverDataUrl.length)

                            var embeddedLyrics = ""
                            if (includeEmbeddedLyrics && inlineLyricsBudget() > 2048 && (format == "MP3" || format == "FLAC")) {
                                val lrc = LocalAudioTagParser.extractEmbeddedLyricsFromUri(activity.applicationContext, docUri, format)
                                if (lrc.isNotEmpty() && lrc.length <= 8192) {
                                    embeddedLyrics = lrc
                                    consumeLyricsBudget(lrc.length)
                                }
                            }

                            val merged = LocalAudioTagParser.mergeBestLocalTags(
                                mediaStoreTitle = "",
                                mediaStoreArtist = "",
                                mediaStoreAlbum = "",
                                embedded = embedded,
                                displayName = displayName,
                                inferredTitle = inferredTitle,
                                inferredArtist = inferredArtist,
                            )
                            val coverUrl = if (coverPath.isNotEmpty()) Uri.fromFile(File(coverPath)).toString() else ""

                            tracks.add(
                                mapOf(
                                    "id" to "saf_${dedupeKey.hashCode()}",
                                    "contentUri" to docUri,
                                    "uri" to docUri,
                                    "title" to merged.title,
                                    "artist" to merged.artist,
                                    "album" to merged.album.ifEmpty { folderDisplay },
                                    "duration" to (merged.durationMs / 1000L).toInt(),
                                    "durationMs" to merged.durationMs,
                                    "size" to sizeBytes,
                                    "sizeBytes" to sizeBytes,
                                    "relativePath" to curRelPath,
                                    "folder" to folderDisplay,
                                    "fileName" to displayName,
                                    "trackNumber" to 0,
                                    "discNumber" to 0,
                                    "format" to format,
                                    "mime" to mimeType,
                                    "mimeType" to mimeType,
                                    "coverUrl" to coverUrl,
                                    "coverFilePath" to coverPath,
                                    "coverDataUrl" to coverDataUrl,
                                    "embeddedLyrics" to embeddedLyrics,
                                    "dateAdded" to (lastMod / 1000L),
                                ),
                            )
                            safAdded += 1
                        }
                    }
                }
            }
        }
    }

    private data class LocalTrackExtractResult(
        val coverFilePath: String,
        val coverDataUrl: String,
        val tags: ExtractedAudioTags?,
        val didExtractFresh: Boolean,
    )

    private fun extractLocalTrackMetadata(
        contentUri: String,
        sizeBytes: Long,
        formatHint: String,
        coverDir: File,
        needTags: Boolean,
        allowFresh: Boolean,
        includeCoverDataUrl: Boolean,
    ): LocalTrackExtractResult {
        if (contentUri.isBlank()) return LocalTrackExtractResult("", "", null, false)
        val key = sha256Hex("${contentUri}_${sizeBytes}".toByteArray(Charsets.UTF_8)).take(20)
        val imgFile = File(coverDir, "$key.jpg")
        val missFile = File(coverDir, "$key.none")
        val tagsFile = File(coverDir, "$key.tags.json")

        val hasCachedCover = imgFile.isFile && imgFile.length() > 128L
        val coverKnown = hasCachedCover || missFile.isFile
        val cachedTags = readCachedTags(tagsFile)
        val tagsKnown = !needTags || cachedTags != null

        fun encodeCoverDataUrl(file: File): String {
            if (!includeCoverDataUrl || !file.isFile || file.length() > 24 * 1024L) return ""
            return runCatching {
                "data:image/jpeg;base64," + Base64.encodeToString(file.readBytes(), Base64.NO_WRAP)
            }.getOrDefault("")
        }

        if (coverKnown && tagsKnown) {
            return LocalTrackExtractResult(
                coverFilePath = if (hasCachedCover) imgFile.absolutePath else "",
                coverDataUrl = if (hasCachedCover) encodeCoverDataUrl(imgFile) else "",
                tags = cachedTags,
                didExtractFresh = false,
            )
        }
        if (!allowFresh) {
            return LocalTrackExtractResult(
                coverFilePath = if (hasCachedCover) imgFile.absolutePath else "",
                coverDataUrl = if (hasCachedCover) encodeCoverDataUrl(imgFile) else "",
                tags = cachedTags,
                didExtractFresh = false,
            )
        }

        val uri = runCatching { Uri.parse(contentUri) }.getOrNull()
            ?: return LocalTrackExtractResult("", "", cachedTags, false)

        var bmp: Bitmap? = null
        var title = ""
        var artist = ""
        var album = ""
        var durMs = 0L

        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(activity.applicationContext, uri)
            if (!coverKnown) {
                val pic = retriever.embeddedPicture
                if (pic != null && pic.size > 64) {
                    bmp = decodeScaledBitmap(pic, 180)
                }
            }
            if (!tagsKnown) {
                title = LocalAudioTagParser.repairMojibake(retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_TITLE))
                val rawArt = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ARTIST)
                    ?: retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ALBUMARTIST)
                artist = LocalAudioTagParser.repairMojibake(rawArt)
                album = LocalAudioTagParser.repairMojibake(retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ALBUM))
                durMs = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
            }
        } catch (_: Exception) {
        } finally {
            runCatching { retriever.release() }
        }

        // Binary parser fallback for FLAC / ID3v2 when MediaMetadataRetriever misses artwork or mojibake tags
        if (!coverKnown && bmp == null && (formatHint == "MP3" || formatHint == "FLAC")) {
            val rawPic = LocalAudioTagParser.extractEmbeddedCoverBytesFromUri(activity.applicationContext, contentUri, formatHint)
            if (rawPic != null && rawPic.size > 64) {
                bmp = decodeScaledBitmap(rawPic, 180)
            }
        }

        var finalTags = if (title.isNotEmpty() || artist.isNotEmpty() || album.isNotEmpty() || durMs > 0L) {
            ExtractedAudioTags(title = title, artist = artist, album = album, durationMs = durMs)
        } else null

        if (!tagsKnown && (finalTags == null || LocalAudioTagParser.isUnknownTagValue(finalTags.artist))) {
            val binTags = LocalAudioTagParser.parseEmbeddedTagsFromUri(activity.applicationContext, contentUri, formatHint)
            if (binTags != null) {
                finalTags = ExtractedAudioTags(
                    title = binTags.title.ifEmpty { finalTags?.title.orEmpty() },
                    artist = binTags.artist.ifEmpty { finalTags?.artist.orEmpty() },
                    album = binTags.album.ifEmpty { finalTags?.album.orEmpty() },
                    durationMs = finalTags?.durationMs ?: 0L,
                )
            }
        }

        if (!tagsKnown) {
            writeCachedTags(tagsFile, finalTags ?: ExtractedAudioTags())
        }

        var coverPath = if (hasCachedCover) imgFile.absolutePath else ""
        if (!coverKnown) {
            if (bmp != null) {
                runCatching {
                    FileOutputStream(imgFile).use { fos ->
                        bmp.compress(Bitmap.CompressFormat.JPEG, 72, fos)
                    }
                    coverPath = imgFile.absolutePath
                }
                bmp.recycle()
            } else {
                runCatching { missFile.createNewFile() }
            }
        }

        return LocalTrackExtractResult(
            coverFilePath = coverPath,
            coverDataUrl = if (coverPath.isNotEmpty()) encodeCoverDataUrl(imgFile) else "",
            tags = finalTags ?: cachedTags,
            didExtractFresh = true,
        )
    }

    private fun readLocalCoverBytesSync(
        primaryUri: String,
        contentUri: String,
        formatHint: String,
        maxDimPx: Int,
    ): ByteArray? {
        val ctx = activity.applicationContext

        fun readDirectImageUri(raw: String): ByteArray? {
            if (raw.isEmpty()) return null
            if (raw.startsWith("file://", ignoreCase = true)) {
                val path = runCatching { Uri.parse(raw).path }.getOrNull().orEmpty()
                val f = if (path.isNotEmpty()) File(path) else null
                if (f != null && f.isFile && f.length() in 65L..(16L * 1024 * 1024)) {
                    val rawBytes = runCatching { f.readBytes() }.getOrNull() ?: return null
                    return normalizeCoverImageBytes(rawBytes, maxDimPx)
                }
                return null
            }
            if (raw.startsWith("/")) {
                val f = File(raw)
                if (f.isFile && f.length() in 65L..(16L * 1024 * 1024)) {
                    val lower = f.name.lowercase()
                    if (lower.endsWith(".jpg") || lower.endsWith(".jpeg") || lower.endsWith(".png") || lower.endsWith(".webp")) {
                        val rawBytes = runCatching { f.readBytes() }.getOrNull() ?: return null
                        return normalizeCoverImageBytes(rawBytes, maxDimPx)
                    }
                }
                return null
            }
            if (raw.startsWith("content://", ignoreCase = true)) {
                val lower = raw.lowercase()
                val isAlbumArt = lower.contains("/albumart")
                val mime = if (isAlbumArt) "image/*" else runCatching { ctx.contentResolver.getType(Uri.parse(raw)) }.getOrNull().orEmpty()
                if (isAlbumArt || mime.startsWith("image/", ignoreCase = true)) {
                    val rawBytes = runCatching {
                        ctx.contentResolver.openInputStream(Uri.parse(raw))?.use { stream ->
                            val out = ByteArrayOutputStream()
                            val buf = ByteArray(16 * 1024)
                            var total = 0
                            while (true) {
                                val n = stream.read(buf)
                                if (n <= 0) break
                                total += n
                                if (total > 12 * 1024 * 1024) return@use null
                                out.write(buf, 0, n)
                            }
                            out.toByteArray()
                        }
                    }.getOrNull()
                    if (rawBytes != null && rawBytes.size > 64) {
                        val normalized = normalizeCoverImageBytes(rawBytes, maxDimPx)
                        if (normalized != null) return normalized
                    }
                }
            }
            return null
        }

        // 1. Try direct albumart / cached cover image URI first.
        readDirectImageUri(primaryUri)?.let { return it }
        if (contentUri.isNotEmpty() && contentUri != primaryUri) {
            readDirectImageUri(contentUri)?.let { return it }
        }

        // 2. Fall back to embedded artwork extraction from the audio URI itself.
        val audioCandidates = linkedSetOf<String>()
        if (contentUri.isNotEmpty()) audioCandidates.add(contentUri)
        if (primaryUri.isNotEmpty() && !primaryUri.lowercase().contains("/albumart")) {
            audioCandidates.add(primaryUri)
        }

        for (audioUriStr in audioCandidates) {
            val resolvedUri = when {
                audioUriStr.startsWith("content://", ignoreCase = true) ||
                    audioUriStr.startsWith("file://", ignoreCase = true) -> runCatching { Uri.parse(audioUriStr) }.getOrNull()
                audioUriStr.startsWith("/") -> Uri.fromFile(File(audioUriStr))
                else -> null
            } ?: continue
            val normalizedUriStr = resolvedUri.toString()

            // 2a. Fast pure-Kotlin binary tag parser (FLAC METADATA_BLOCK_PICTURE / MP3 ID3v2 APIC/PIC).
            val parsedPic = LocalAudioTagParser.extractEmbeddedCoverBytesFromUri(ctx, normalizedUriStr, formatHint)
            if (parsedPic != null && parsedPic.size > 64) {
                normalizeCoverImageBytes(parsedPic, maxDimPx)?.let { return it }
            }

            // 2b. MediaMetadataRetriever embedded picture (handles M4A/MP4/OGG/OPUS/WMA and fallback MP3/FLAC).
            val retrieverPic = run {
                val retriever = MediaMetadataRetriever()
                try {
                    retriever.setDataSource(ctx, resolvedUri)
                    retriever.embeddedPicture
                } catch (_: Exception) {
                    null
                } finally {
                    runCatching { retriever.release() }
                }
            }
            if (retrieverPic != null && retrieverPic.size > 64) {
                normalizeCoverImageBytes(retrieverPic, maxDimPx)?.let { return it }
            }

            // 2c. Android Q+ MediaStore thumbnail fallback.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
                normalizedUriStr.startsWith("content://media/", ignoreCase = true)
            ) {
                val thumbBmp = runCatching {
                    ctx.contentResolver.loadThumbnail(resolvedUri, Size(maxDimPx, maxDimPx), null)
                }.getOrNull()
                if (thumbBmp != null) {
                    val encoded = runCatching {
                        val baos = ByteArrayOutputStream()
                        thumbBmp.compress(Bitmap.CompressFormat.JPEG, 88, baos)
                        baos.toByteArray()
                    }.getOrNull()
                    thumbBmp.recycle()
                    if (encoded != null && encoded.size > 64) return encoded
                }
            }
        }
        return null
    }

    private fun normalizeCoverImageBytes(rawBytes: ByteArray, maxDimPx: Int): ByteArray? {
        if (rawBytes.size <= 64) return null
        return runCatching {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size, bounds)
            val origW = bounds.outWidth
            val origH = bounds.outHeight
            if (origW <= 0 || origH <= 0) return null
            val maxSide = maxOf(origW, origH)
            if (maxSide <= maxDimPx && rawBytes.size <= 256 * 1024) {
                return rawBytes
            }
            var sample = 1
            while (maxSide / (sample * 2) >= maxDimPx) {
                sample *= 2
            }
            val decodeOpts = BitmapFactory.Options().apply { inSampleSize = sample }
            val decoded = BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size, decodeOpts) ?: return null
            val finalBmp = if (maxOf(decoded.width, decoded.height) > maxDimPx) {
                val scale = maxDimPx.toFloat() / maxOf(decoded.width, decoded.height).toFloat()
                val dstW = (decoded.width * scale).toInt().coerceAtLeast(1)
                val dstH = (decoded.height * scale).toInt().coerceAtLeast(1)
                Bitmap.createScaledBitmap(decoded, dstW, dstH, true).also {
                    if (it !== decoded) decoded.recycle()
                }
            } else {
                decoded
            }
            val out = ByteArrayOutputStream()
            finalBmp.compress(Bitmap.CompressFormat.JPEG, 88, out)
            finalBmp.recycle()
            out.toByteArray().takeIf { it.size > 64 }
        }.getOrNull()
    }

    private fun decodeScaledBitmap(bytes: ByteArray, maxDimPx: Int): Bitmap? {
        return runCatching {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
            var sample = 1
            val maxDim = maxOf(bounds.outWidth, bounds.outHeight)
            while (maxDim / sample > maxDimPx) sample *= 2
            val opts = BitmapFactory.Options().apply { inSampleSize = sample }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
        }.getOrNull()
    }

    private fun readCachedTags(file: File): ExtractedAudioTags? {
        if (!file.isFile || file.length() <= 2L) return null
        return runCatching {
            val obj = JSONObject(file.readText(Charsets.UTF_8))
            ExtractedAudioTags(
                title = obj.optString("title", ""),
                artist = obj.optString("artist", ""),
                album = obj.optString("album", ""),
                durationMs = obj.optLong("durationMs", 0L).coerceAtLeast(0L),
            )
        }.getOrNull()
    }

    private fun writeCachedTags(file: File, tags: ExtractedAudioTags) {
        runCatching {
            val obj = JSONObject()
                .put("title", tags.title)
                .put("artist", tags.artist)
                .put("album", tags.album)
                .put("durationMs", tags.durationMs)
            file.writeText(obj.toString(), Charsets.UTF_8)
        }
    }

    // =========================================================================
    // Streaming Audio Downloader + AudioTagWriter + `downloads` EventChannel
    // =========================================================================

    private fun handleDownloadAudioFile(call: MethodCall, result: MethodChannel.Result) {
        val taskId = (call.argument<String>("taskId") ?: "").trim().ifEmpty { "dl_${System.currentTimeMillis()}" }
        val url = (call.argument<String>("url") ?: "").trim()
        if (url.isEmpty()) {
            result.success(mapOf("ok" to false, "error" to "音频下载地址为空"))
            return
        }
        val headersRaw = call.argument<Map<*, *>>("headers")
        val title = (call.argument<String>("title") ?: "").trim()
        val artist = (call.argument<String>("artist") ?: "").trim()
        val album = (call.argument<String>("album") ?: "").trim()
        val ext = (call.argument<String>("ext") ?: "mp3").trim().lowercase().replace(".", "")
            .takeIf { it in setOf("mp3", "flac", "ogg", "m4a", "wav", "aac") } ?: "mp3"
        val coverUrl = (call.argument<String>("coverUrl") ?: "").trim()
        val lyrics = (call.argument<String>("lyrics") ?: call.argument<String>("lyricsText") ?: "").trim()
        val lrcContent = (call.argument<String>("lrcContent") ?: lyrics).trim()
        val writeLrc = call.argument<Boolean>("writeLrc") ?: lrcContent.isNotEmpty()
        val embedTags = call.argument<Boolean>("embedTags") ?: true
        val skipExisting = call.argument<Boolean>("skipExisting") ?: false
        val safTreeUriStr = (call.argument<String>("safTreeUri") ?: "").trim()
        val rawSubfolder = (call.argument<String>("subfolder") ?: "").trim()
            .replace('\\', '/')
            .split('/')
            .map { AudioTagWriter.sanitizeFileName(it, "") }
            .filter { it.isNotEmpty() }
            .joinToString("/")

        val defaultBaseName = when {
            artist.isNotEmpty() && title.isNotEmpty() -> "$artist - $title"
            title.isNotEmpty() -> title
            else -> "MELUNE_${System.currentTimeMillis()}"
        }
        val baseFileName = AudioTagWriter.sanitizeFileName(
            call.argument<String>("baseFileName")?.trim()?.takeIf { it.isNotEmpty() } ?: defaultBaseName,
            "MELUNE_${System.currentTimeMillis()}",
        )
        val fullFileName = "$baseFileName.$ext"

        cancelledDownloadIds.remove(taskId)

        downloadExecutor.execute {
            val dlCacheDir = File(activity.cacheDir, "melune-downloads").apply { mkdirs() }
            val tempFile = File(dlCacheDir, "${AudioTagWriter.sanitizeFileName(taskId)}.part")
            try {
                if (skipExisting) {
                    val existing = findExistingAudioTarget(safTreeUriStr, rawSubfolder, fullFileName)
                    if (existing != null) {
                        mainHandler.post {
                            result.success(
                                mapOf(
                                    "ok" to true,
                                    "skipped" to true,
                                    "savedPath" to existing.first,
                                    "path" to existing.first,
                                    "contentUri" to existing.second,
                                    "bytesWritten" to 0L,
                                    "tagged" to false,
                                    "lrcWritten" to false,
                                ),
                            )
                        }
                        return@execute
                    }
                }

                val reqBuilder = Request.Builder()
                    .url(url)
                    .header("User-Agent", DOWNLOAD_UA)
                if (headersRaw != null) {
                    for ((k, v) in headersRaw.entries) {
                        val key = k?.toString()?.trim().orEmpty()
                        val value = v?.toString()?.trim().orEmpty()
                        if (key.isNotEmpty() && value.isNotEmpty()) {
                            reqBuilder.header(key, value)
                        }
                    }
                }

                val httpCall = httpClient.newCall(reqBuilder.build())
                activeDownloadCalls[taskId] = httpCall

                var receivedBytes = 0L
                var totalBytes = -1L
                httpCall.execute().use { resp ->
                    if (!resp.isSuccessful) throw IllegalStateException("HTTP ${resp.code} 下载失败")
                    val body = resp.body ?: throw IllegalStateException("音频响应为空")
                    totalBytes = body.contentLength()
                    val buf = ByteArray(32 * 1024)
                    var lastEmitMs = 0L
                    var winStart = System.currentTimeMillis()
                    var winBytes = 0L

                    body.byteStream().use { input ->
                        BufferedOutputStream(FileOutputStream(tempFile), 64 * 1024).use { output ->
                            while (true) {
                                if (cancelledDownloadIds.contains(taskId)) {
                                    throw IllegalStateException("下载已取消")
                                }
                                val read = input.read(buf)
                                if (read <= 0) break
                                output.write(buf, 0, read)
                                receivedBytes += read
                                winBytes += read
                                val now = System.currentTimeMillis()
                                if (now - lastEmitMs >= 250L) {
                                    val elapsedSec = ((now - winStart).coerceAtLeast(1L)).toDouble() / 1000.0
                                    val speed = (winBytes / elapsedSec).toLong()
                                    val pct = if (totalBytes > 0L) ((receivedBytes * 100L) / totalBytes).toInt().coerceIn(0, 99) else 0
                                    emitDownloadEvent(
                                        mapOf(
                                            "kind" to "audio",
                                            "taskId" to taskId,
                                            "receivedBytes" to receivedBytes,
                                            "totalBytes" to totalBytes,
                                            "speedBytesPerSec" to speed,
                                            "progress" to pct,
                                            "stage" to "downloading",
                                        ),
                                    )
                                    lastEmitMs = now
                                    if (now - winStart >= 1500L) {
                                        winStart = now
                                        winBytes = 0L
                                    }
                                }
                            }
                            output.flush()
                        }
                    }
                }

                activeDownloadCalls.remove(taskId)
                if (cancelledDownloadIds.contains(taskId)) throw IllegalStateException("下载已取消")

                emitDownloadEvent(
                    mapOf(
                        "kind" to "audio",
                        "taskId" to taskId,
                        "receivedBytes" to receivedBytes,
                        "totalBytes" to totalBytes,
                        "speedBytesPerSec" to 0L,
                        "progress" to 99,
                        "stage" to "tagging",
                    ),
                )

                var coverBytes: ByteArray? = null
                if (embedTags && coverUrl.isNotEmpty() && (ext == "mp3" || ext == "flac")) {
                    coverBytes = fetchCoverBytesCapped(coverUrl, 4 * 1024 * 1024)
                }

                val mimeType = resolveAudioMime(ext)
                val meta = AudioTagMetadata(title = title, artist = artist, album = album, lyrics = lyrics)
                val shouldEmbed = embedTags && (ext == "mp3" || ext == "flac")

                val saved = if (safTreeUriStr.isNotEmpty()) {
                    writeAudioToSafTree(safTreeUriStr, rawSubfolder, fullFileName, mimeType, tempFile, shouldEmbed, ext, meta, coverBytes)
                } else {
                    writeAudioToMediaStore(rawSubfolder, fullFileName, mimeType, tempFile, shouldEmbed, ext, meta, coverBytes)
                }

                var lrcWritten = false
                if (writeLrc && lrcContent.isNotEmpty()) {
                    lrcWritten = writeLrcSidecarFile(safTreeUriStr, rawSubfolder, "$baseFileName.lrc", lrcContent)
                }

                emitDownloadEvent(
                    mapOf(
                        "kind" to "audio",
                        "taskId" to taskId,
                        "receivedBytes" to saved.bytesWritten,
                        "totalBytes" to saved.bytesWritten,
                        "speedBytesPerSec" to 0L,
                        "progress" to 100,
                        "stage" to "completed",
                        "savedPath" to saved.savedPath,
                        "contentUri" to saved.contentUri,
                    ),
                )

                mainHandler.post {
                    result.success(
                        mapOf(
                            "ok" to true,
                            "skipped" to false,
                            "savedPath" to saved.savedPath,
                            "path" to saved.savedPath,
                            "contentUri" to saved.contentUri,
                            "bytesWritten" to saved.bytesWritten,
                            "tagged" to saved.tagged,
                            "lrcWritten" to lrcWritten,
                        ),
                    )
                }
            } catch (e: Exception) {
                val cancelled = cancelledDownloadIds.contains(taskId)
                val errMsg = if (cancelled) "下载已取消" else (e.message ?: "音频下载失败")
                emitDownloadEvent(
                    mapOf(
                        "kind" to "audio",
                        "taskId" to taskId,
                        "receivedBytes" to 0L,
                        "totalBytes" to 0L,
                        "speedBytesPerSec" to 0L,
                        "progress" to 0,
                        "stage" to if (cancelled) "cancelled" else "error",
                        "error" to errMsg,
                    ),
                )
                mainHandler.post {
                    result.success(
                        mapOf(
                            "ok" to false,
                            "cancelled" to cancelled,
                            "error" to errMsg,
                        ),
                    )
                }
            } finally {
                activeDownloadCalls.remove(taskId)
                cancelledDownloadIds.remove(taskId)
                if (tempFile.exists()) tempFile.delete()
            }
        }
    }

    // =========================================================================
    // OTA APK Downloader & FileProvider Installer (`cacheDir/ota/`)
    // =========================================================================

    private fun handleDownloadAndInstallApk(call: MethodCall, result: MethodChannel.Result) {
        val url = (call.argument<String>("url") ?: "").trim()
        val versionName = (call.argument<String>("versionName") ?: "latest").trim().ifEmpty { "latest" }
        val expectedSha256 = (call.argument<String>("expectedSha256") ?: "").trim().lowercase()
        val rawName = (call.argument<String>("fileName") ?: "MELUNE_${versionName}.apk").trim()
        val safeName = sanitizeFileNamePreserveExt(
            if (rawName.endsWith(".apk", ignoreCase = true)) rawName else "$rawName.apk",
            "MELUNE_update.apk",
        )

        if (!url.startsWith("https://", ignoreCase = true) && !url.startsWith("http://", ignoreCase = true)) {
            result.success(mapOf("ok" to false, "needsInstallPermission" to false, "error" to "无效的安装包下载地址"))
            return
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !activity.packageManager.canRequestPackageInstalls()) {
            runCatching {
                val permIntent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES).apply {
                    data = Uri.parse("package:${activity.packageName}")
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                activity.startActivity(permIntent)
            }
            result.success(
                mapOf(
                    "ok" to false,
                    "needsInstallPermission" to true,
                    "message" to "请先开启「允许安装未知应用」，返回后再点击安装",
                    "error" to "缺少未知来源应用安装权限",
                ),
            )
            return
        }

        if (!otaDownloadInProgress.compareAndSet(false, true)) {
            result.success(mapOf("ok" to false, "needsInstallPermission" to false, "error" to "更新包正在下载中，请稍候"))
            return
        }

        val taskId = "ota_$versionName"
        ioExecutor.execute {
            val otaDir = File(activity.cacheDir, "ota").apply { mkdirs() }
            val apkFile = File(otaDir, safeName)
            try {
                if (apkFile.exists()) apkFile.delete()
                emitDownloadEvent(
                    mapOf(
                        "kind" to "ota",
                        "taskId" to taskId,
                        "versionName" to versionName,
                        "receivedBytes" to 0L,
                        "totalBytes" to 0L,
                        "speedBytesPerSec" to 0L,
                        "progress" to 1,
                        "stage" to "downloading",
                        "done" to false,
                    ),
                )

                val req = Request.Builder()
                    .url(url)
                    .header("User-Agent", "MELUNE-Android/${BuildConfig.VERSION_NAME}")
                    .header("Accept-Encoding", "identity")
                    .build()

                val shaDigest = MessageDigest.getInstance("SHA-256")
                var downloaded = 0L
                var total = -1L
                httpClient.newCall(req).execute().use { resp ->
                    if (!resp.isSuccessful) throw IllegalStateException("HTTP ${resp.code} 下载安装包失败")
                    val body = resp.body ?: throw IllegalStateException("安装包响应为空")
                    total = body.contentLength()
                    val buf = ByteArray(32 * 1024)
                    val header = ByteArray(4)
                    var headerRead = 0
                    var lastEmit = 0L
                    val startedAt = System.currentTimeMillis()

                    body.byteStream().use { input ->
                        BufferedOutputStream(FileOutputStream(apkFile), 64 * 1024).use { out ->
                            while (true) {
                                val read = input.read(buf)
                                if (read <= 0) break
                                if (headerRead < 4) {
                                    val copy = minOf(read, 4 - headerRead)
                                    System.arraycopy(buf, 0, header, headerRead, copy)
                                    headerRead += copy
                                    if (headerRead == 4 && !isValidApkHeader(header)) {
                                        throw IllegalStateException("下载内容不是有效的 APK 文件")
                                    }
                                }
                                out.write(buf, 0, read)
                                shaDigest.update(buf, 0, read)
                                downloaded += read
                                val now = System.currentTimeMillis()
                                if (now - lastEmit >= 180L) {
                                    lastEmit = now
                                    val elapsedMs = (now - startedAt).coerceAtLeast(1L)
                                    val speedBps = (downloaded * 1000L) / elapsedMs
                                    val pct = if (total > 0L) ((downloaded * 100L) / total).toInt().coerceIn(2, 99) else 50
                                    emitDownloadEvent(
                                        mapOf(
                                            "kind" to "ota",
                                            "taskId" to taskId,
                                            "versionName" to versionName,
                                            "receivedBytes" to downloaded,
                                            "totalBytes" to total,
                                            "speedBytesPerSec" to speedBps,
                                            "progress" to pct,
                                            "stage" to "downloading",
                                            "done" to false,
                                        ),
                                    )
                                }
                            }
                            out.flush()
                        }
                    }
                }

                if (expectedSha256.length == 64) {
                    val actualSha = shaDigest.digest().joinToString("") { "%02x".format(it) }
                    if (!actualSha.equals(expectedSha256, ignoreCase = true)) {
                        apkFile.delete()
                        throw IllegalStateException("APK SHA-256 校验失败，已终止安装")
                    }
                }

                val apkUri = FileProvider.getUriForFile(activity, "${activity.packageName}.fileprovider", apkFile)
                val installIntent = Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(apkUri, "application/vnd.android.package-archive")
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                }

                emitDownloadEvent(
                    mapOf(
                        "kind" to "ota",
                        "taskId" to taskId,
                        "versionName" to versionName,
                        "receivedBytes" to downloaded,
                        "totalBytes" to if (total > 0L) total else downloaded,
                        "speedBytesPerSec" to 0L,
                        "progress" to 100,
                        "stage" to "installing",
                        "done" to true,
                    ),
                )

                mainHandler.post {
                    runCatching {
                        activity.startActivity(installIntent)
                        result.success(
                            mapOf(
                                "ok" to true,
                                "needsInstallPermission" to false,
                                "path" to apkFile.absolutePath,
                                "versionName" to versionName,
                                "message" to "已唤起系统安装器",
                            ),
                        )
                    }.onFailure { e ->
                        result.success(
                            mapOf(
                                "ok" to false,
                                "needsInstallPermission" to false,
                                "error" to (e.message ?: "唤起系统安装器失败"),
                            ),
                        )
                    }
                }
            } catch (e: Exception) {
                if (apkFile.exists()) apkFile.delete()
                val msg = e.message ?: "更新包下载失败"
                emitDownloadEvent(
                    mapOf(
                        "kind" to "ota",
                        "taskId" to taskId,
                        "versionName" to versionName,
                        "receivedBytes" to 0L,
                        "totalBytes" to 0L,
                        "speedBytesPerSec" to 0L,
                        "progress" to 0,
                        "stage" to "error",
                        "done" to true,
                        "error" to msg,
                    ),
                )
                mainHandler.post {
                    result.success(mapOf("ok" to false, "needsInstallPermission" to false, "error" to msg))
                }
            } finally {
                otaDownloadInProgress.set(false)
            }
        }
    }

    // =========================================================================
    // Storage, Tagging & File Helpers
    // =========================================================================

    private fun isValidApkHeader(header: ByteArray): Boolean {
        return header.size >= 4 &&
            header[0] == 0x50.toByte() &&
            header[1] == 0x4B.toByte() &&
            header[2] == 0x03.toByte() &&
            header[3] == 0x04.toByte()
    }

    private fun resolveAudioMime(ext: String): String = when (ext) {
        "flac" -> "audio/flac"
        "ogg" -> "audio/ogg"
        "m4a" -> "audio/mp4"
        "wav" -> "audio/wav"
        "aac" -> "audio/aac"
        else -> "audio/mpeg"
    }

    private fun fetchCoverBytesCapped(coverUrl: String, maxBytes: Int): ByteArray? {
        return runCatching {
            val req = Request.Builder().url(coverUrl).header("User-Agent", DOWNLOAD_UA).build()
            httpClient.newCall(req).execute().use { res ->
                if (!res.isSuccessful) return null
                val body = res.body ?: return null
                val out = ByteArrayOutputStream()
                val buf = ByteArray(16 * 1024)
                var total = 0
                body.byteStream().use { ins ->
                    while (true) {
                        val n = ins.read(buf)
                        if (n <= 0) break
                        total += n
                        if (total > maxBytes) return null
                        out.write(buf, 0, n)
                    }
                }
                out.toByteArray()
            }
        }.getOrNull()
    }

    private fun writeTaggedOrRaw(
        source: File,
        target: OutputStream,
        shouldEmbed: Boolean,
        ext: String,
        meta: AudioTagMetadata,
        coverBytes: ByteArray?,
    ): Boolean {
        val tagged = if (shouldEmbed && ext == "mp3") {
            AudioTagWriter.writeMp3WithId3v23(source, target, meta, coverBytes)
        } else if (shouldEmbed && ext == "flac") {
            AudioTagWriter.writeFlacWithMetadata(source, target, meta, coverBytes)
        } else {
            FileInputStream(source).use { fis ->
                val buf = ByteArray(64 * 1024)
                while (true) {
                    val n = fis.read(buf)
                    if (n <= 0) break
                    target.write(buf, 0, n)
                }
            }
            false
        }
        target.flush()
        return tagged
    }

    private fun findSafChildUri(parentDocUri: Uri, treeUri: Uri, targetName: String): Uri? {
        val parentId = runCatching { DocumentsContract.getDocumentId(parentDocUri) }.getOrNull() ?: return null
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentId)
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
        )
        activity.contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
            val idIdx = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
            val nameIdx = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            while (cursor.moveToNext()) {
                val name = cursor.getString(nameIdx) ?: continue
                if (name.equals(targetName, ignoreCase = true)) {
                    val docId = cursor.getString(idIdx) ?: continue
                    return DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
                }
            }
        }
        return null
    }

    private fun resolveOrCreateSafDir(treeUri: Uri, subfolder: String): Uri {
        val rootDocId = DocumentsContract.getTreeDocumentId(treeUri)
        var curUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, rootDocId)
        if (subfolder.isEmpty()) return curUri
        for (seg in subfolder.split('/').filter { it.isNotBlank() }) {
            val existing = findSafChildUri(curUri, treeUri, seg)
            curUri = existing ?: DocumentsContract.createDocument(
                activity.contentResolver,
                curUri,
                DocumentsContract.Document.MIME_TYPE_DIR,
                seg,
            ) ?: throw IllegalStateException("无法在所选目录创建子文件夹：$seg")
        }
        return curUri
    }

    private fun findExistingAudioTarget(safTreeUriStr: String, subfolder: String, fullFileName: String): Pair<String, String>? {
        return runCatching {
            if (safTreeUriStr.isNotEmpty()) {
                val treeUri = Uri.parse(safTreeUriStr)
                val parentUri = resolveOrCreateSafDir(treeUri, subfolder)
                val hit = findSafChildUri(parentUri, treeUri, fullFileName) ?: return null
                val (_, label) = parseSafTreeDocumentId(DocumentsContract.getTreeDocumentId(treeUri))
                val pathLabel = if (subfolder.isNotEmpty()) "$label/$subfolder/$fullFileName" else "$label/$fullFileName"
                pathLabel to hit.toString()
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val relDir = if (subfolder.isNotEmpty()) "${Environment.DIRECTORY_MUSIC}/MELUNE/$subfolder/" else "${Environment.DIRECTORY_MUSIC}/MELUNE/"
                val selection = "${MediaStore.Audio.Media.DISPLAY_NAME} = ? AND ${MediaStore.Audio.Media.RELATIVE_PATH} = ?"
                activity.contentResolver.query(
                    MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                    arrayOf(MediaStore.Audio.Media._ID, MediaStore.Audio.Media.SIZE),
                    selection,
                    arrayOf(fullFileName, relDir),
                    null,
                )?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val id = cursor.getLong(cursor.getColumnIndexOrThrow(MediaStore.Audio.Media._ID))
                        val size = cursor.getLong(cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.SIZE))
                        if (size > 1024L) {
                            val uri = ContentUris.withAppendedId(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, id)
                            return@use "$relDir$fullFileName" to uri.toString()
                        }
                    }
                }
                null
            } else {
                @Suppress("DEPRECATION")
                val baseDir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MUSIC), "MELUNE")
                val dir = if (subfolder.isNotEmpty()) File(baseDir, subfolder) else baseDir
                val target = File(dir, fullFileName)
                if (target.exists() && target.length() > 1024L) target.absolutePath to Uri.fromFile(target).toString() else null
            }
        }.getOrNull()
    }

    private fun writeAudioToSafTree(
        safTreeUriStr: String,
        subfolder: String,
        fullFileName: String,
        mimeType: String,
        source: File,
        shouldEmbed: Boolean,
        ext: String,
        meta: AudioTagMetadata,
        coverBytes: ByteArray?,
    ): SavedAudioResult {
        val treeUri = Uri.parse(safTreeUriStr)
        val dirUri = resolveOrCreateSafDir(treeUri, subfolder)
        findSafChildUri(dirUri, treeUri, fullFileName)?.let { oldUri ->
            runCatching { DocumentsContract.deleteDocument(activity.contentResolver, oldUri) }
        }
        val docUri = DocumentsContract.createDocument(activity.contentResolver, dirUri, mimeType, fullFileName)
            ?: throw IllegalStateException("无法在所选目录创建音频文件（请重新授权读写权限）")
        var tagged = false
        try {
            activity.contentResolver.openOutputStream(docUri, "w")?.use { os ->
                BufferedOutputStream(os, 64 * 1024).use { bos ->
                    tagged = writeTaggedOrRaw(source, bos, shouldEmbed, ext, meta, coverBytes)
                }
            } ?: throw IllegalStateException("无法写入所选 SAF 文档")
        } catch (e: Exception) {
            runCatching { DocumentsContract.deleteDocument(activity.contentResolver, docUri) }
            throw e
        }
        val (_, rootLabel) = parseSafTreeDocumentId(DocumentsContract.getTreeDocumentId(treeUri))
        val displayPath = if (subfolder.isNotEmpty()) "$rootLabel/$subfolder/$fullFileName" else "$rootLabel/$fullFileName"
        return SavedAudioResult(displayPath, docUri.toString(), source.length(), tagged)
    }

    private fun writeAudioToMediaStore(
        subfolder: String,
        fullFileName: String,
        mimeType: String,
        source: File,
        shouldEmbed: Boolean,
        ext: String,
        meta: AudioTagMetadata,
        coverBytes: ByteArray?,
    ): SavedAudioResult {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val relDir = if (subfolder.isNotEmpty()) "${Environment.DIRECTORY_MUSIC}/MELUNE/$subfolder" else "${Environment.DIRECTORY_MUSIC}/MELUNE"
            val values = ContentValues().apply {
                put(MediaStore.Audio.Media.DISPLAY_NAME, fullFileName)
                put(MediaStore.Audio.Media.MIME_TYPE, mimeType)
                put(MediaStore.Audio.Media.RELATIVE_PATH, relDir)
                put(MediaStore.Audio.Media.IS_MUSIC, 1)
                if (meta.title.isNotEmpty()) put(MediaStore.Audio.Media.TITLE, meta.title)
                put(MediaStore.Audio.Media.IS_PENDING, 1)
            }
            val resolver = activity.contentResolver
            val uri = resolver.insert(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("MediaStore 创建音频记录失败")
            var tagged = false
            try {
                resolver.openOutputStream(uri)?.use { os ->
                    BufferedOutputStream(os, 64 * 1024).use { bos ->
                        tagged = writeTaggedOrRaw(source, bos, shouldEmbed, ext, meta, coverBytes)
                    }
                } ?: throw IllegalStateException("MediaStore 写入流打开失败")
                values.clear()
                values.put(MediaStore.Audio.Media.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
            } catch (e: Exception) {
                runCatching { resolver.delete(uri, null, null) }
                throw e
            }
            return SavedAudioResult("$relDir/$fullFileName", uri.toString(), source.length(), tagged)
        } else {
            @Suppress("DEPRECATION")
            val baseDir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MUSIC), "MELUNE")
            val dir = if (subfolder.isNotEmpty()) File(baseDir, subfolder) else baseDir
            if (!dir.exists()) dir.mkdirs()
            val outFile = File(dir, fullFileName)
            var tagged = false
            BufferedOutputStream(FileOutputStream(outFile), 64 * 1024).use { bos ->
                tagged = writeTaggedOrRaw(source, bos, shouldEmbed, ext, meta, coverBytes)
            }
            MediaScannerConnection.scanFile(activity, arrayOf(outFile.absolutePath), arrayOf(mimeType), null)
            return SavedAudioResult(outFile.absolutePath, Uri.fromFile(outFile).toString(), outFile.length(), tagged)
        }
    }

    private fun writeLrcSidecarFile(safTreeUriStr: String, subfolder: String, lrcFileName: String, content: String): Boolean {
        return runCatching {
            val bytes = content.toByteArray(StandardCharsets.UTF_8)
            if (safTreeUriStr.isNotEmpty()) {
                val treeUri = Uri.parse(safTreeUriStr)
                val dirUri = resolveOrCreateSafDir(treeUri, subfolder)
                findSafChildUri(dirUri, treeUri, lrcFileName)?.let { old ->
                    runCatching { DocumentsContract.deleteDocument(activity.contentResolver, old) }
                }
                val docUri = DocumentsContract.createDocument(activity.contentResolver, dirUri, "text/plain", lrcFileName) ?: return false
                activity.contentResolver.openOutputStream(docUri, "w")?.use { it.write(bytes) }
                true
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val relDir = if (subfolder.isNotEmpty()) "${Environment.DIRECTORY_DOWNLOADS}/MELUNE/$subfolder" else "${Environment.DIRECTORY_DOWNLOADS}/MELUNE"
                val cv = ContentValues().apply {
                    put(MediaStore.Downloads.DISPLAY_NAME, lrcFileName)
                    put(MediaStore.Downloads.MIME_TYPE, "text/plain")
                    put(MediaStore.Downloads.RELATIVE_PATH, relDir)
                }
                val uri = activity.contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, cv) ?: return false
                activity.contentResolver.openOutputStream(uri)?.use { it.write(bytes) }
                true
            } else {
                @Suppress("DEPRECATION")
                val baseDir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MUSIC), "MELUNE")
                val dir = if (subfolder.isNotEmpty()) File(baseDir, subfolder) else baseDir
                if (!dir.exists()) dir.mkdirs()
                FileOutputStream(File(dir, lrcFileName)).use { it.write(bytes) }
                true
            }
        }.getOrDefault(false)
    }

    private fun extractStringList(raw: Any?): List<String> {
        return when (raw) {
            is List<*> -> raw.mapNotNull { it?.toString()?.trim()?.takeIf { s -> s.isNotEmpty() } }
            is Array<*> -> raw.mapNotNull { it?.toString()?.trim()?.takeIf { s -> s.isNotEmpty() } }
            else -> emptyList()
        }
    }

    private fun parseSafTreeDocumentId(docId: String): Pair<String, String> {
        val clean = docId.trim()
        if (clean.isEmpty()) return "根目录" to "所选文件夹"
        val afterColon = clean.substringAfter(':', clean).trim().trim('/')
        val relPath = if (afterColon.isEmpty()) "根目录" else afterColon
        val label = relPath.substringAfterLast('/').ifEmpty { relPath }
        return relPath to label
    }

    private fun sanitizeFileNamePreserveExt(raw: String, fallback: String): String {
        val clean = raw.replace(Regex("""[<>:"/\\|?*\u0000-\u001F]"""), "_").trim(' ', '.')
        return if (clean.isEmpty()) fallback else clean.take(120)
    }

    private fun sha256Hex(bytes: ByteArray): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
        return digest.joinToString("") { "%02x".format(it) }
    }

    private fun isEligibleLocalAudio(
        durationMs: Long,
        sizeBytes: Long,
        displayName: String,
        mimeType: String,
        minDurationSec: Int,
    ): Boolean {
        if (minDurationSec > 0 && durationMs > 0L && durationMs < minDurationSec * 1000L) return false
        if (sizeBytes in 1L..16_384L) return false
        val ext = displayName.substringAfterLast('.', "").lowercase()
        if (ext in setOf("mp3", "flac", "wav", "m4a", "aac", "ogg", "oga", "opus", "ape", "dsf", "dff", "wma", "alac", "aiff")) {
            return true
        }
        return mimeType.startsWith("audio/", ignoreCase = true)
    }

    private fun extractRelativeFolderPath(raw: String, isRelativeColumn: Boolean): String {
        val norm = raw.replace('\\', '/').trim()
        if (isRelativeColumn) {
            return norm.trim('/').ifEmpty { "根目录" }
        }
        val parent = norm.substringBeforeLast('/', "")
        val idx = parent.indexOf("/0/")
        val stripped = if (idx >= 0) parent.substring(idx + 3) else parent.trimStart('/')
        return stripped.trim('/').ifEmpty { "根目录" }
    }

    private fun normalizeLocalAudioFolder(relPath: String): String {
        val clean = relPath.replace('\\', '/').trim().trim('/')
        if (clean.isEmpty() || clean == "根目录") return "根目录"
        return clean.substringAfterLast('/').ifEmpty { clean }
    }

    private fun isRecordingPath(relPath: String, displayName: String, rawArtist: String, isMusic: Boolean?): Boolean {
        if (isMusic == false) return true
        val lower = "${relPath.lowercase()}/${displayName.lowercase()}"
        val recKeywords = listOf(
            "recordings", "callrecord", "soundrecorder", "voicerecorder",
            "ringtones", "alarms", "notifications", "weixin/voice", "tencent/micromsg", "录音",
        )
        if (recKeywords.any { lower.contains(it) }) return true
        if (rawArtist.equals("CallRecord", ignoreCase = true)) return true
        return false
    }

    private fun isFolderSelected(
        relPath: String,
        displayFolder: String,
        looksRecording: Boolean,
        includeFolders: List<String>,
        excludeFolders: List<String>,
        excludeRecordings: Boolean,
    ): Boolean {
        if (excludeRecordings && looksRecording) return false
        val normRel = relPath.replace('\\', '/').trim().trim('/')
        if (excludeFolders.any { ex ->
                val clean = ex.replace('\\', '/').trim().trim('/')
                clean.isNotEmpty() && (normRel.equals(clean, ignoreCase = true) || normRel.startsWith("$clean/", ignoreCase = true) || displayFolder.equals(clean, ignoreCase = true))
            }
        ) {
            return false
        }
        if (includeFolders.isNotEmpty()) {
            return includeFolders.any { inc ->
                val clean = inc.replace('\\', '/').trim().trim('/')
                clean.isNotEmpty() && (normRel.equals(clean, ignoreCase = true) || normRel.startsWith("$clean/", ignoreCase = true) || displayFolder.equals(clean, ignoreCase = true))
            }
        }
        return true
    }

    private fun inferTitleArtistFromFileName(displayName: String): Pair<String, String> {
        val base = displayName.substringBeforeLast('.').trim()
        if (base.isEmpty()) return "" to ""
        val sepIdx = base.indexOf(" - ")
        if (sepIdx > 0 && sepIdx + 3 < base.length) {
            val left = base.substring(0, sepIdx).trim()
            val right = base.substring(sepIdx + 3).trim()
            if (left.isNotEmpty() && right.isNotEmpty()) {
                return right to left
            }
        }
        return base to ""
    }

    private fun inferAudioFormatLabel(displayName: String, mimeType: String): String {
        val ext = displayName.substringAfterLast('.', "").uppercase()
        if (ext in setOf("FLAC", "MP3", "WAV", "M4A", "AAC", "OGG", "OPUS", "APE", "DSF", "DFF", "WMA", "ALAC")) {
            return ext
        }
        val m = mimeType.lowercase()
        return when {
            m.contains("flac") -> "FLAC"
            m.contains("mpeg") || m.contains("mp3") -> "MP3"
            m.contains("wav") -> "WAV"
            m.contains("mp4") || m.contains("m4a") -> "M4A"
            m.contains("aac") -> "AAC"
            m.contains("ogg") -> "OGG"
            m.contains("opus") -> "OPUS"
            else -> "AUDIO"
        }
    }

    private fun buildDedupeKey(relPath: String, fileName: String, sizeBytes: Long): String {
        return "${relPath.lowercase()}|${fileName.lowercase()}|$sizeBytes"
    }

    companion object {
        const val CHANNEL_NAME = "com.xhd2005.puretone.v3/system"
        const val SENSOR_CHANNEL_NAME = "com.xhd2005.puretone.v3/sensors"
        const val DOWNLOADS_CHANNEL_NAME = "com.xhd2005.puretone.v3/downloads"
        const val TV_KEYS_CHANNEL_NAME = "com.xhd2005.puretone.v3/tv_keys"

        private const val WECHAT_PKG = "com.tencent.mm"
        private const val DOWNLOAD_UA = "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 MELUNE/3.0"

        private const val REQ_AUDIO_PERMISSION = 49031
        private const val REQ_NOTIF_PERMISSION = 49032
        private const val REQ_MIC_PERMISSION = 49033
        private const val REQ_PICK_AUDIO_FILES = 49034
        private const val REQ_PICK_AUDIO_FOLDER = 49035
        private const val REQ_WEB_LOGIN = 49036
        private const val REQ_PICK_FILE_TEXT = 49037
        private const val REQ_EXPORT_TEXT_FILE = 49038
        private const val REQ_SCAN_QR = 49039
    }
}
