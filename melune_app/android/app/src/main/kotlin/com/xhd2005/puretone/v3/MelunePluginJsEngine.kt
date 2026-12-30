package com.xhd2005.puretone.v3

import android.annotation.SuppressLint
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.webkit.JavascriptInterface
import android.webkit.WebView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import okhttp3.ConnectionPool
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.EOFException
import java.io.IOException
import java.io.InputStream
import java.net.SocketException
import java.net.URI
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import javax.crypto.Cipher
import javax.crypto.spec.SecretKeySpec

/**
 * Headless V8/Chromium JS sandbox for 100% real `melune-ext/v1` plugins on Android:
 * - Serialized single-WebView bootstrap queue (zero duplicate WebView / dropped eval race)
 * - Full CORS-free OkHttp bridge (`followRedirects`, `bodyEncoding`, `responseType`, `setCookies`, final `url`)
 * - True synchronous `@JavascriptInterface` APIs (`crypto.*`, `kugou.getActiveAccount/listAccounts`, `player.getCurrentTrack/isPlaying`)
 * - Safe JSON encoding for all host bridge return values (including plain String returns)
 * - Complete `melune-ext/v1` hook dispatch (audio resolvers, candidates, search, lyric filters/providers, workspaces, lifecycle)
 */
class MelunePluginJsEngine(
    private val appContext: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {

    private data class RuntimeSnapshot(
        val activeAccountJson: String = "null",
        val accountsJson: String = "[]",
        val currentTrackJson: String = "null",
        val isPlaying: Boolean = false,
        val connectStatusJson: String = "{\"running\":false,\"hostIp\":\"127.0.0.1\",\"port\":43828,\"pin\":\"\",\"connectedCount\":0,\"discoveredCount\":0,\"activeRemoteName\":\"\",\"webdavEnabled\":false,\"lastSyncSummary\":\"\"}",
        val listenTogetherStatusJson: String = "{\"joined\":false,\"roomId\":\"\",\"roomName\":\"\",\"memberCount\":0,\"isOwner\":false,\"currentSongTitle\":\"\"}",
    )

    private val channel = MethodChannel(messenger, CHANNEL_NAME)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioExecutor = Executors.newCachedThreadPool()
    private val httpClient = OkHttpClient.Builder()
        .connectionPool(ConnectionPool(4, 25, TimeUnit.SECONDS))
        .connectTimeout(12, TimeUnit.SECONDS)
        .readTimeout(20, TimeUnit.SECONDS)
        .writeTimeout(15, TimeUnit.SECONDS)
        .retryOnConnectionFailure(true)
        .followRedirects(true)
        .followSslRedirects(true)
        .build()

    private val reqSeq = AtomicInteger(1)
    private val pendingResults = ConcurrentHashMap<Int, MethodChannel.Result>()
    private val runtimeSnapshot = AtomicReference(RuntimeSnapshot())

    // Main-thread-confined WebView bootstrap state
    private var webView: WebView? = null
    private var bootstrapped = false
    private var bootstrapping = false
    private val pendingEvals = mutableListOf<() -> Unit>()

    init {
        channel.setMethodCallHandler(this)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        pendingResults.clear()
        ioExecutor.shutdownNow()
        mainHandler.post {
            pendingEvals.clear()
            runCatching { webView?.destroy() }
            webView = null
            bootstrapped = false
            bootstrapping = false
        }
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun ensureBootstrapped(onReady: () -> Unit) {
        mainHandler.post {
            if (bootstrapped && webView != null) {
                onReady()
                return@post
            }
            pendingEvals.add(onReady)
            if (bootstrapping) {
                return@post
            }
            bootstrapping = true

            val wv = runCatching {
                WebView(appContext).apply {
                    settings.javaScriptEnabled = true
                    settings.domStorageEnabled = false
                    addJavascriptInterface(JsHostBridge(), "__meluneNative")
                }
            }.getOrNull()

            if (wv == null) {
                bootstrapping = false
                drainPendingEvals()
                return@post
            }

            webView = wv
            val bootstrapWithVersion = "window.__meluneAppVersion = ${JSONObject.quote(BuildConfig.VERSION_NAME)};\n$BOOTSTRAP_JS"
            wv.evaluateJavascript(bootstrapWithVersion) {
                bootstrapped = true
                bootstrapping = false
                drainPendingEvals()
            }
        }
    }

    private fun drainPendingEvals() {
        while (pendingEvals.isNotEmpty()) {
            val next = pendingEvals.removeAt(0)
            try {
                next()
            } catch (_: Exception) {
            }
        }
    }

    private fun evalInSandbox(js: String) {
        mainHandler.post {
            webView?.evaluateJavascript(js, null)
        }
    }

    private fun callSandboxAsync(fnName: String, argsJson: String, result: MethodChannel.Result) {
        ensureBootstrapped {
            val wv = webView
            if (wv == null) {
                result.error("NO_JS_ENGINE", "Headless JS runtime unavailable", null)
                return@ensureBootstrapped
            }
            val id = reqSeq.getAndIncrement()
            pendingResults[id] = result
            val payloadQuoted = JSONObject.quote(argsJson)
            wv.evaluateJavascript("window.__meluneDispatch($id, '$fnName', JSON.parse($payloadQuoted));", null)
        }
    }

    private fun jsonArg(call: MethodCall, key: String, defaultObj: Any = JSONObject()): Any {
        val v = call.argument<Any?>(key) ?: return defaultObj
        return toJsonValue(v)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "updateRuntimeSnapshot" -> {
                val cur = runtimeSnapshot.get()
                val nextActiveAccount = if (call.hasArgument("activeAccountJson")) {
                    encodeSnapshotField(call.argument<Any?>("activeAccountJson"), "null")
                } else {
                    cur.activeAccountJson
                }
                val nextAccounts = if (call.hasArgument("accountsJson")) {
                    encodeSnapshotField(call.argument<Any?>("accountsJson"), "[]")
                } else {
                    cur.accountsJson
                }
                val nextTrack = if (call.hasArgument("currentTrackJson")) {
                    encodeSnapshotField(call.argument<Any?>("currentTrackJson"), "null")
                } else {
                    cur.currentTrackJson
                }
                val nextIsPlaying = if (call.hasArgument("isPlaying")) {
                    call.argument<Boolean>("isPlaying") ?: false
                } else {
                    cur.isPlaying
                }
                val nextConnect = if (call.hasArgument("connectStatusJson")) {
                    encodeSnapshotField(call.argument<Any?>("connectStatusJson"), cur.connectStatusJson)
                } else {
                    cur.connectStatusJson
                }
                val nextListenTogether = if (call.hasArgument("listenTogetherStatusJson")) {
                    encodeSnapshotField(call.argument<Any?>("listenTogetherStatusJson"), cur.listenTogetherStatusJson)
                } else {
                    cur.listenTogetherStatusJson
                }
                runtimeSnapshot.set(
                    RuntimeSnapshot(
                        activeAccountJson = nextActiveAccount,
                        accountsJson = nextAccounts,
                        currentTrackJson = nextTrack,
                        isPlaying = nextIsPlaying,
                        connectStatusJson = nextConnect,
                        listenTogetherStatusJson = nextListenTogether,
                    ),
                )
                result.success(true)
            }

            "loadPlugin" -> {
                val args = JSONObject().apply {
                    put("id", call.argument<String>("id") ?: "")
                    put("code", call.argument<String>("code") ?: "")
                    put("manifest", jsonArg(call, "manifest", JSONObject()))
                }
                callSandboxAsync("loadPlugin", args.toString(), result)
            }

            "unloadPlugin" -> {
                val args = JSONObject().put("id", call.argument<String>("id") ?: "")
                callSandboxAsync("unloadPlugin", args.toString(), result)
            }

            "renderPanel" -> {
                val args = JSONObject().put("id", call.argument<String>("id") ?: "")
                callSandboxAsync("renderPanel", args.toString(), result)
            }

            "invokePanelAction" -> {
                val args = JSONObject().apply {
                    put("id", call.argument<String>("id") ?: "")
                    put("action", call.argument<String>("action") ?: "")
                    put("payload", jsonArg(call, "payload", JSONObject()))
                }
                callSandboxAsync("invokePanelAction", args.toString(), result)
            }

            "resolveAudio" -> {
                val args = JSONObject().apply {
                    put("pluginId", call.argument<String>("pluginId") ?: "")
                    put("song", jsonArg(call, "song", JSONObject()))
                    put("quality", call.argument<String>("quality") ?: "flac")
                    put("priorityOrder", jsonArg(call, "priorityOrder", JSONArray()))
                    put("excludePluginIds", jsonArg(call, "excludePluginIds", JSONArray()))
                }
                callSandboxAsync("resolveAudio", args.toString(), result)
            }

            "searchAudioCandidates" -> {
                val args = JSONObject().apply {
                    put("pluginId", call.argument<String>("pluginId") ?: "")
                    put("song", jsonArg(call, "song", JSONObject()))
                    put("quality", call.argument<String>("quality") ?: "flac")
                }
                callSandboxAsync("searchAudioCandidates", args.toString(), result)
            }

            "resolveAudioCandidate" -> {
                val args = JSONObject().apply {
                    put("pluginId", call.argument<String>("pluginId") ?: "")
                    put("candidate", jsonArg(call, "candidate", JSONObject()))
                    put("quality", call.argument<String>("quality") ?: "flac")
                    put("expectedDurationSec", (call.argument<Number>("expectedDurationSec"))?.toDouble() ?: 0.0)
                }
                callSandboxAsync("resolveAudioCandidate", args.toString(), result)
            }

            "searchPluginTracks" -> {
                val args = JSONObject().apply {
                    put("pluginId", call.argument<String>("pluginId") ?: "")
                    put("providerId", call.argument<String>("providerId") ?: "")
                    put("query", call.argument<String>("query") ?: "")
                    put("page", (call.argument<Number>("page"))?.toInt() ?: 1)
                    put("pageSize", (call.argument<Number>("pageSize"))?.toInt() ?: 30)
                }
                callSandboxAsync("searchPluginTracks", args.toString(), result)
            }

            "filterLyrics" -> {
                val args = JSONObject().apply {
                    put("lyrics", jsonArg(call, "lyrics", JSONObject()))
                    put("song", jsonArg(call, "song", JSONObject()))
                }
                callSandboxAsync("filterLyrics", args.toString(), result)
            }

            "provideLyrics" -> {
                val args = JSONObject().apply {
                    put("pluginId", call.argument<String>("pluginId") ?: "")
                    put("song", jsonArg(call, "song", JSONObject()))
                }
                callSandboxAsync("provideLyrics", args.toString(), result)
            }

            "getSourceWorkspace" -> {
                val args = JSONObject().apply {
                    put("pluginId", call.argument<String>("pluginId") ?: "")
                    put("action", call.argument<String>("action") ?: "list")
                    put("workspaceId", call.argument<String>("workspaceId") ?: "")
                    put("workspaceAction", call.argument<String>("workspaceAction") ?: "")
                    put("payload", jsonArg(call, "payload", JSONObject()))
                    put("options", jsonArg(call, "options", JSONObject()))
                }
                callSandboxAsync("getSourceWorkspace", args.toString(), result)
            }

            "getPanelBadge" -> {
                val args = JSONObject().put("id", call.argument<String>("id") ?: "")
                callSandboxAsync("getPanelBadge", args.toString(), result)
            }

            "getPluginCapabilities" -> {
                val args = JSONObject().put("id", call.argument<String>("id") ?: "")
                callSandboxAsync("getPluginCapabilities", args.toString(), result)
            }

            "dispatchTrackChange" -> {
                val args = JSONObject().apply {
                    val track = call.argument<Any?>("track")
                    put("track", if (track == null) JSONObject.NULL else toJsonValue(track))
                }
                callSandboxAsync("dispatchTrackChange", args.toString(), result)
            }

            "dispatchAuthLogin" -> {
                val args = JSONObject().put("userid", call.argument<String>("userid") ?: "")
                callSandboxAsync("dispatchAuthLogin", args.toString(), result)
            }

            "dispatchDownloadProgress" -> {
                val rawEvent = call.argument<Any?>("event") ?: call.arguments
                val args = JSONObject().put("event", toJsonValue(rawEvent))
                callSandboxAsync("dispatchDownloadProgress", args.toString(), result)
            }

            "enqueueMediaDownload" -> {
                val args = JSONObject().apply {
                    put("songs", jsonArg(call, "songs", JSONArray()))
                    put("playlistName", call.argument<String>("playlistName") ?: "")
                }
                callSandboxAsync("enqueueMediaDownload", args.toString(), result)
            }

            "runLaunchHooks" -> {
                callSandboxAsync("runLaunchHooks", "{}", result)
            }

            else -> result.notImplemented()
        }
    }

    private fun isAllowedHttpUrl(rawUrl: String): Boolean {
        val clean = rawUrl.trim()
        if (clean.isEmpty()) return false
        return try {
            val uri = URI(clean)
            val scheme = uri.scheme?.lowercase()
            (scheme == "http" || scheme == "https") && !uri.host.isNullOrBlank()
        } catch (_: Exception) {
            false
        }
    }

    private fun isTransientStaleSocketError(e: IOException): Boolean {
        if (e is EOFException || e is SocketException) return true
        val msg = e.message?.lowercase().orEmpty()
        return msg.contains("unexpected end of stream") ||
            msg.contains("connection reset") ||
            msg.contains("broken pipe") ||
            msg.contains("software caused connection abort")
    }

    @Throws(IOException::class)
    private fun readBoundedBytes(stream: InputStream, maxBytes: Int = MAX_HTTP_RESPONSE_BYTES): ByteArray {
        val cap = maxBytes.coerceAtLeast(1)
        val out = ByteArrayOutputStream()
        val buf = ByteArray(16 * 1024)
        var total = 0
        while (true) {
            val n = stream.read(buf)
            if (n == -1) break
            total += n
            if (total > cap) {
                throw IOException("Response body exceeds $cap bytes safety limit")
            }
            out.write(buf, 0, n)
        }
        return out.toByteArray()
    }

    inner class JsHostBridge {
        @JavascriptInterface
        fun onDispatchResult(callId: Int, ok: Boolean, jsonResult: String) {
            val res = pendingResults.remove(callId) ?: return
            mainHandler.post {
                if (ok) {
                    res.success(jsonResult)
                } else {
                    res.error("PLUGIN_JS_ERROR", jsonResult, null)
                }
            }
        }

        // ---- Synchronous Crypto & Runtime Snapshot APIs ----

        @JavascriptInterface
        fun md5HexSync(text: String): String {
            return runCatching {
                val digest = MessageDigest.getInstance("MD5").digest(text.toByteArray(Charsets.UTF_8))
                bytesToHex(digest, uppercase = false)
            }.getOrDefault("")
        }

        @JavascriptInterface
        fun sha256HexSync(text: String): String {
            return runCatching {
                val digest = MessageDigest.getInstance("SHA-256").digest(text.toByteArray(Charsets.UTF_8))
                bytesToHex(digest, uppercase = false)
            }.getOrDefault("")
        }

        @JavascriptInterface
        fun aes128EcbHexSync(plainText: String, key: String): String {
            return runCatching {
                val rawKey = key.toByteArray(Charsets.UTF_8)
                val keyBytes = when (rawKey.size) {
                    16, 24, 32 -> rawKey
                    else -> ByteArray(16).also { dst ->
                        System.arraycopy(rawKey, 0, dst, 0, minOf(rawKey.size, 16))
                    }
                }
                val cipher = Cipher.getInstance("AES/ECB/PKCS5Padding")
                cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(keyBytes, "AES"))
                val encrypted = cipher.doFinal(plainText.toByteArray(Charsets.UTF_8))
                bytesToHex(encrypted, uppercase = true)
            }.getOrDefault("")
        }

        @JavascriptInterface
        fun getActiveAccountJsonSync(): String = runtimeSnapshot.get().activeAccountJson

        @JavascriptInterface
        fun listAccountsJsonSync(): String = runtimeSnapshot.get().accountsJson

        @JavascriptInterface
        fun getCurrentTrackJsonSync(): String = runtimeSnapshot.get().currentTrackJson

        @JavascriptInterface
        fun isPlayingSync(): Boolean = runtimeSnapshot.get().isPlaying

        @JavascriptInterface
        fun getConnectStatusJsonSync(): String = runtimeSnapshot.get().connectStatusJson

        @JavascriptInterface
        fun getListenTogetherStatusJsonSync(): String = runtimeSnapshot.get().listenTogetherStatusJson

        // ---- Plugin Isolated Storage ----

        @JavascriptInterface
        fun storageGet(pluginId: String, key: String): String? {
            val prefs = appContext.getSharedPreferences("melune_ext_$pluginId", Context.MODE_PRIVATE)
            return prefs.getString(key, null)
        }

        @JavascriptInterface
        fun storageSet(pluginId: String, key: String, value: String) {
            val prefs = appContext.getSharedPreferences("melune_ext_$pluginId", Context.MODE_PRIVATE)
            prefs.edit().putString(key, value).apply()
        }

        @JavascriptInterface
        fun storageRemove(pluginId: String, key: String) {
            val prefs = appContext.getSharedPreferences("melune_ext_$pluginId", Context.MODE_PRIVATE)
            prefs.edit().remove(key).apply()
        }

        // ---- Native OkHttp CORS-free HTTP Bridge ----

        @JavascriptInterface
        fun httpRequest(reqId: Int, optionsJson: String) {
            ioExecutor.execute {
                val reply = JSONObject()
                try {
                    val opts = JSONObject(optionsJson)
                    val url = opts.optString("url", "").trim()
                    if (!isAllowedHttpUrl(url)) {
                        throw IllegalArgumentException("Unsupported URL scheme; only http/https are permitted")
                    }
                    val method = opts.optString("method", "GET").trim().ifEmpty { "GET" }.uppercase()
                    val headers = opts.optJSONObject("headers")
                    val bodyStr = if (opts.has("body") && !opts.isNull("body")) {
                        val raw = opts.get("body")
                        if (raw is String) raw else raw.toString()
                    } else null
                    val bodyEncoding = opts.optString("bodyEncoding", "utf8").trim().lowercase()
                    val responseType = opts.optString("responseType", "text").trim().lowercase()
                    val followRedirects = if (opts.has("followRedirects") && !opts.isNull("followRedirects")) {
                        opts.optBoolean("followRedirects", true)
                    } else {
                        true
                    }
                    val unifiedTimeoutMs = if (opts.has("timeoutMs") && !opts.isNull("timeoutMs")) {
                        opts.optInt("timeoutMs", 0).takeIf { it > 0 }
                    } else {
                        null
                    }
                    val connectTimeoutMs = (
                        if (opts.has("connectTimeoutMs") && !opts.isNull("connectTimeoutMs")) {
                            opts.optInt("connectTimeoutMs", unifiedTimeoutMs ?: 12000)
                        } else {
                            unifiedTimeoutMs ?: 12000
                        }
                        ).coerceIn(1000, 60000)
                    val readTimeoutMs = (
                        if (opts.has("readTimeoutMs") && !opts.isNull("readTimeoutMs")) {
                            opts.optInt("readTimeoutMs", unifiedTimeoutMs ?: 20000)
                        } else {
                            unifiedTimeoutMs ?: 20000
                        }
                        ).coerceIn(1000, 120000)
                    val defaultCallTimeoutMs = maxOf(readTimeoutMs + 3000, 22000)
                    val callTimeoutMs = (
                        if (opts.has("callTimeoutMs") && !opts.isNull("callTimeoutMs")) {
                            opts.optInt("callTimeoutMs", defaultCallTimeoutMs)
                        } else {
                            defaultCallTimeoutMs
                        }
                        ).coerceIn(3000, 120000)

                    val perCallClient = httpClient.newBuilder()
                        .connectTimeout(connectTimeoutMs.toLong(), TimeUnit.MILLISECONDS)
                        .readTimeout(readTimeoutMs.toLong(), TimeUnit.MILLISECONDS)
                        .callTimeout(callTimeoutMs.toLong(), TimeUnit.MILLISECONDS)
                        .followRedirects(followRedirects)
                        .followSslRedirects(followRedirects)
                        .build()

                    val builder = Request.Builder().url(url)
                    var contentTypeHeader: String? = null
                    if (headers != null) {
                        val keys = headers.keys()
                        while (keys.hasNext()) {
                            val k = keys.next()
                            if (headers.isNull(k)) continue
                            val v = headers.optString(k, "")
                            if (k.equals("content-type", ignoreCase = true)) {
                                contentTypeHeader = v
                            }
                            builder.header(k, v)
                        }
                    }

                    val requestBody = if (method != "GET" && method != "HEAD") {
                        val defaultMime = if (bodyEncoding == "base64") {
                            "application/octet-stream"
                        } else {
                            "application/json; charset=utf-8"
                        }
                        val mediaType = (contentTypeHeader ?: defaultMime).toMediaTypeOrNull()
                        val bytes = when {
                            bodyStr == null -> ByteArray(0)
                            bodyEncoding == "base64" -> Base64.decode(bodyStr, Base64.DEFAULT)
                            else -> bodyStr.toByteArray(Charsets.UTF_8)
                        }
                        bytes.toRequestBody(mediaType)
                    } else {
                        null
                    }
                    builder.method(method, requestBody)

                    val req = builder.build()
                    val executeOnce = {
                        perCallClient.newCall(req).execute().use { resp ->
                            val respHeaders = JSONObject()
                            for (name in resp.headers.names()) {
                                respHeaders.put(name.lowercase(), resp.header(name) ?: "")
                            }
                            val setCookies = JSONArray()
                            for (cookie in resp.headers.values("Set-Cookie")) {
                                setCookies.put(cookie)
                            }
                            val body = resp.body
                            if (body != null && body.contentLength() > MAX_HTTP_RESPONSE_BYTES.toLong()) {
                                throw IOException("Response exceeds 16 MB safety limit")
                            }
                            val rawBytes = if (body != null) {
                                body.byteStream().use { readBoundedBytes(it, MAX_HTTP_RESPONSE_BYTES) }
                            } else {
                                ByteArray(0)
                            }

                            reply.put("status", resp.code)
                            reply.put("ok", resp.code in 200..299)
                            reply.put("url", resp.request.url.toString())
                            reply.put("headers", respHeaders)
                            reply.put("setCookies", setCookies)

                            if (responseType == "base64") {
                                val b64 = Base64.encodeToString(rawBytes, Base64.NO_WRAP)
                                reply.put("body", b64)
                                reply.put("text", b64)
                                reply.put("bodyEncoding", "base64")
                            } else {
                                val text = String(rawBytes, Charsets.UTF_8)
                                reply.put("body", text)
                                reply.put("text", text)
                                reply.put("bodyEncoding", "utf8")
                                runCatching {
                                    val trimmed = text.trim()
                                    if (trimmed.startsWith("{")) {
                                        reply.put("data", JSONObject(trimmed))
                                    } else if (trimmed.startsWith("[")) {
                                        reply.put("data", JSONArray(trimmed))
                                    } else {
                                        reply.put("data", text)
                                    }
                                }
                            }
                        }
                    }

                    try {
                        executeOnce()
                    } catch (e: IOException) {
                        if (isTransientStaleSocketError(e)) {
                            runCatching { httpClient.connectionPool.evictAll() }
                            executeOnce()
                        } else {
                            throw e
                        }
                    }
                } catch (e: Exception) {
                    reply.put("__error", e.message ?: "Network error")
                }
                val quoted = JSONObject.quote(reply.toString())
                evalInSandbox("window.__meluneResolveHost($reqId, JSON.parse($quoted));")
            }
        }

        // ---- Flutter Host Bridge Invocation ----

        @JavascriptInterface
        fun hostInvoke(reqId: Int, pluginId: String, method: String, argsJson: String) {
            mainHandler.post {
                channel.invokeMethod(
                    "hostBridgeCall",
                    mapOf(
                        "pluginId" to pluginId,
                        "method" to method,
                        "argsJson" to argsJson,
                    ),
                    object : MethodChannel.Result {
                        override fun success(res: Any?) {
                            val jsonLiteral = toJsonLiteral(res)
                            val quoted = JSONObject.quote(jsonLiteral)
                            evalInSandbox("window.__meluneResolveHost($reqId, JSON.parse($quoted));")
                        }

                        override fun error(code: String, msg: String?, details: Any?) {
                            val err = JSONObject().put("__error", msg ?: code).toString()
                            evalInSandbox("window.__meluneResolveHost($reqId, JSON.parse(${JSONObject.quote(err)}));")
                        }

                        override fun notImplemented() {
                            evalInSandbox("window.__meluneResolveHost($reqId, null);")
                        }
                    },
                )
            }
        }
    }

    companion object {
        const val CHANNEL_NAME = "com.xhd2005.puretone.v3/plugin_js"
        private const val MAX_HTTP_RESPONSE_BYTES = 16 * 1024 * 1024

        private val HEX_LOWER = "0123456789abcdef".toCharArray()
        private val HEX_UPPER = "0123456789ABCDEF".toCharArray()

        private fun bytesToHex(bytes: ByteArray, uppercase: Boolean): String {
            val table = if (uppercase) HEX_UPPER else HEX_LOWER
            val out = CharArray(bytes.size * 2)
            for (i in bytes.indices) {
                val v = bytes[i].toInt() and 0xFF
                out[i * 2] = table[v ushr 4]
                out[i * 2 + 1] = table[v and 0x0F]
            }
            return String(out)
        }

        private fun encodeSnapshotField(value: Any?, fallback: String): String {
            return when (value) {
                null -> fallback
                is String -> value.trim().ifEmpty { fallback }
                else -> toJsonLiteral(value)
            }
        }

        private fun toJsonValue(value: Any?): Any {
            return when (value) {
                null -> JSONObject.NULL
                is JSONObject, is JSONArray -> value
                is Boolean, is String -> value
                is Double -> if (value.isFinite()) value else JSONObject.NULL
                is Float -> if (value.isFinite()) value.toDouble() else JSONObject.NULL
                is Number -> value
                is Map<*, *> -> {
                    val obj = JSONObject()
                    for ((k, v) in value.entries) {
                        if (k != null) {
                            obj.put(k.toString(), toJsonValue(v))
                        }
                    }
                    obj
                }
                is Iterable<*> -> {
                    val arr = JSONArray()
                    for (item in value) {
                        arr.put(toJsonValue(item))
                    }
                    arr
                }
                is Array<*> -> {
                    val arr = JSONArray()
                    for (item in value) {
                        arr.put(toJsonValue(item))
                    }
                    arr
                }
                else -> value.toString()
            }
        }

        private fun toJsonLiteral(value: Any?): String {
            return when (value) {
                null -> "null"
                is String -> JSONObject.quote(value)
                is Boolean -> value.toString()
                is Double -> if (value.isFinite()) value.toString() else "null"
                is Float -> if (value.isFinite()) value.toString() else "null"
                is Number -> value.toString()
                is JSONObject -> value.toString()
                is JSONArray -> value.toString()
                is Map<*, *> -> toJsonValue(value).toString()
                is Iterable<*> -> toJsonValue(value).toString()
                is Array<*> -> toJsonValue(value).toString()
                else -> JSONObject.quote(value.toString())
            }
        }

        private val BOOTSTRAP_JS = """
            (function() {
              if (window.__meluneBooted) return;
              window.__meluneBooted = true;
              const plugins = new Map();
              const hostCallbacks = new Map();
              let hostSeq = 1;
              let crossPluginResolveDepth = 0;

              window.__meluneResolveHost = function(id, payload) {
                const entry = hostCallbacks.get(id);
                if (!entry) return;
                hostCallbacks.delete(id);
                if (payload && typeof payload === 'object' && payload.__error) {
                  entry.reject(new Error(String(payload.__error)));
                } else {
                  entry.resolve(payload);
                }
              };

              function callHost(pluginId, method, args) {
                return new Promise((resolve, reject) => {
                  const id = hostSeq++;
                  hostCallbacks.set(id, { resolve, reject });
                  __meluneNative.hostInvoke(id, pluginId, method, JSON.stringify(args === undefined ? {} : args));
                });
              }

              function callHttp(options) {
                return new Promise((resolve, reject) => {
                  const id = hostSeq++;
                  hostCallbacks.set(id, { resolve, reject });
                  __meluneNative.httpRequest(id, JSON.stringify(options || {}));
                });
              }

              function withTimeout(promise, ms) {
                return new Promise((resolve, reject) => {
                  const timer = setTimeout(() => reject(new Error('扫描超时')), ms);
                  Promise.resolve(promise).then(
                    (v) => { clearTimeout(timer); resolve(v); },
                    (e) => { clearTimeout(timer); reject(e); }
                  );
                });
              }

              async function invokeSingleAudioResolver(resolver, song, quality) {
                if (!resolver) return null;
                if (typeof resolver.resolveFallback === 'function') {
                  return await resolver.resolveFallback(song, quality);
                }
                if (typeof resolver.resolve === 'function') {
                  return await resolver.resolve(song, { quality });
                }
                if (typeof resolver === 'function') {
                  return await resolver(song, { quality });
                }
                return null;
              }

              async function resolveFromOtherAudioPlugins(callerPluginId, song, quality) {
                if (crossPluginResolveDepth >= 1) return null;
                crossPluginResolveDepth += 1;
                try {
                  for (const [otherId, rec] of plugins.entries()) {
                    if (otherId === callerPluginId || !rec.audioResolvers.length) continue;
                    for (const resolver of rec.audioResolvers) {
                      try {
                        const res = await invokeSingleAudioResolver(resolver, song, quality);
                        if (res && res.url && /^https?:\/\//i.test(res.url)) {
                          return Object.assign({ pluginId: otherId }, res);
                        }
                      } catch {}
                    }
                  }
                  return null;
                } finally {
                  crossPluginResolveDepth = Math.max(0, crossPluginResolveDepth - 1);
                }
              }

              window.defineMelunePlugin = function(def) { return def; };

              function buildContext(pluginId, manifest, record) {
                const logFn = function(level, message) {
                  const entry = { ts: Date.now(), level: String(level || 'info'), message: String(message || '') };
                  record.logs.push(entry);
                  if (record.logs.length > 30) record.logs.shift();
                };
                logFn.info = (...a) => logFn('info', a.join(' '));
                logFn.warn = (...a) => logFn('warn', a.join(' '));
                logFn.error = (...a) => logFn('error', a.join(' '));

                const httpApi = {
                  request: (opts) => callHttp(opts),
                  get: (url, opts) => callHttp(Object.assign({}, opts || {}, { url, method: 'GET' })),
                  post: (url, body, opts) => callHttp(Object.assign({}, opts || {}, { url, method: 'POST', body })),
                  async getText(url, headers, timeoutMs) {
                    try {
                      const r = await callHttp({
                        url,
                        method: 'GET',
                        headers: headers || {},
                        connectTimeoutMs: 4200,
                        readTimeoutMs: timeoutMs || 6000,
                      });
                      if (r && r.status >= 200 && r.status < 300) {
                        return {
                          status: r.status,
                          url: r.url || url,
                          body: r.body !== undefined ? r.body : (r.text || ''),
                          headers: r.headers || {},
                        };
                      }
                    } catch {}
                    return null;
                  },
                  async getJson(url, headers, timeoutMs) {
                    const t = await httpApi.getText(url, headers, timeoutMs);
                    if (!t || !t.body) return null;
                    try { return JSON.parse(t.body); } catch { return null; }
                  },
                  async postJson(url, body, headers, timeoutMs) {
                    const hdrs = Object.assign(
                      { 'Content-Type': 'application/json', Accept: 'application/json' },
                      headers || {}
                    );
                    const r = await callHttp({
                      url,
                      method: 'POST',
                      headers: hdrs,
                      body: typeof body === 'string' ? body : JSON.stringify(body == null ? {} : body),
                      connectTimeoutMs: 4500,
                      readTimeoutMs: timeoutMs || 7000,
                    });
                    const rawBody = r && r.body !== undefined ? r.body : (r && r.text ? r.text : '');
                    let parsed = null;
                    try { parsed = rawBody ? JSON.parse(rawBody) : null; } catch {}
                    return { status: (r && r.status) || 0, json: parsed, body: rawBody };
                  },
                };

                const permissionsList = Object.freeze(
                  Array.isArray(manifest && manifest.permissions) ? manifest.permissions.slice() : []
                );

                const ctx = {
                  pluginId,
                  manifest,
                  platform: 'android',
                  appVersion: window.__meluneAppVersion || '3.0.0',
                  env: Object.freeze({ platform: 'android', os: 'android', isDesktop: false }),
                  permissions: permissionsList,
                  storage: {
                    async get(key, fallback) {
                      const raw = __meluneNative.storageGet(pluginId, String(key));
                      if (raw === null || raw === undefined) return fallback;
                      try { return JSON.parse(raw); } catch { return raw; }
                    },
                    async set(key, val) {
                      __meluneNative.storageSet(pluginId, String(key), JSON.stringify(val));
                    },
                    async remove(key) {
                      __meluneNative.storageRemove(pluginId, String(key));
                    },
                  },
                  http: httpApi,
                  auth: {
                    isWebLoginSupported: () => true,
                    openWebLogin: (opts) => callHost(pluginId, 'auth.openWebLogin', opts || {}),
                  },
                  crypto: {
                    md5Hex: (text) => __meluneNative.md5HexSync(String(text == null ? '' : text)),
                    sha256Hex: (text) => __meluneNative.sha256HexSync(String(text == null ? '' : text)),
                    aes128EcbHex: (plainText, key) => __meluneNative.aes128EcbHexSync(
                      String(plainText == null ? '' : plainText),
                      String(key == null ? '' : key)
                    ),
                  },
                  ui: {
                    showToast: (msg, dur) => callHost(pluginId, 'showToast', { message: String(msg || ''), durationMs: dur || 2200 }),
                    toast: (msg, dur) => callHost(pluginId, 'showToast', { message: String(msg || ''), durationMs: dur || 2200 }),
                    haptic: (style) => callHost(pluginId, 'haptic', { style: style || 'light' }),
                    copy: (text) => callHost(pluginId, 'ui.copy', { text: String(text || '') }),
                    refreshPanel: () => callHost(pluginId, 'ui.refreshPanel', {}),
                    setBadge: (badge) => { record.badge = badge || null; callHost(pluginId, 'setBadge', { badge: record.badge }); },
                    registerPanel: (provider) => { record.panelProvider = provider; },
                    registerPlayerFooterAction: (action) => { if (action) record.footerActions.push(action); },
                    openSelfPanel: () => callHost(pluginId, 'ui.openPanel', { pluginId }),
                    openPanel: (targetPluginId) => callHost(pluginId, 'ui.openPanel', { pluginId: targetPluginId || pluginId }),
                    openPlaylist: (opts) => callHost(
                      pluginId,
                      'ui.openPlaylist',
                      (opts && typeof opts === 'object') ? opts : { playlistId: String(opts || '') }
                    ),
                    openHostWorkbench: (name, opts) => callHost(
                      pluginId,
                      'ui.openHostWorkbench',
                      Object.assign({ target: name, name: name }, opts || {})
                    ),
                    getLyricStyle: () => 'karaoke',
                    setLyricStyle: (styleId) => callHost(pluginId, 'ui.setLyricStyle', { styleId }),
                    getLandscapeStage: () => 'studio',
                    setLandscapeStage: (stageId) => callHost(pluginId, 'ui.setLandscapeStage', { stageId }),
                    previewLandscapeStage: (stageId) => callHost(pluginId, 'ui.previewLandscapeStage', { stageId }),
                    openPortraitCoverWall: (tab) => callHost(pluginId, 'ui.openPortraitCoverWall', { tab: tab || 'albums' }),
                    getPlayerShortcutVisible: () => true,
                    setPlayerShortcutVisible: (visible) => callHost(pluginId, 'ui.setPlayerShortcutVisible', { visible: Boolean(visible) }),
                  },
                  kugou: {
                    callRoute: (route, params, opts) => callHost(pluginId, 'kugou.callRoute', {
                      route,
                      params: params || {},
                      userid: opts && opts.userid,
                      options: opts || {},
                    }),
                    searchSongs: (kw, page, pageSize) => callHost(pluginId, 'kugou.searchSongs', {
                      keyword: kw,
                      page: page || 1,
                      pagesize: pageSize || 15,
                      pageSize: pageSize || 15,
                    }),
                    listUserPlaylists: () => callHost(pluginId, 'kugou.listUserPlaylists', {}),
                    createPlaylist: (name, opts) => callHost(
                      pluginId,
                      'kugou.createPlaylist',
                      (opts && typeof opts === 'object') ? Object.assign({ name }, opts) : { name, isPrivate: Boolean(opts) }
                    ),
                    addTracksToPlaylist: (listId, songs) => callHost(pluginId, 'kugou.addTracksToPlaylist', {
                      listId,
                      tracks: songs || [],
                      songs: songs || [],
                    }),
                    refreshPlaylists: () => callHost(pluginId, 'kugou.refreshPlaylists', {}),
                    getPlaylistTracks: (optsOrListId, gcid) => callHost(
                      pluginId,
                      'kugou.getPlaylistTracks',
                      (optsOrListId && typeof optsOrListId === 'object')
                        ? optsOrListId
                        : { listId: optsOrListId, globalCollectionId: gcid }
                    ),
                    getSongUrl: (songOrHash, quality, opts) => {
                      const payload = (songOrHash && typeof songOrHash === 'object')
                        ? Object.assign({ song: songOrHash, hash: songOrHash.hash || '', quality: quality || '320' }, opts || {})
                        : Object.assign({ hash: String(songOrHash || ''), quality: quality || '320' }, opts || {});
                      return callHost(pluginId, 'kugou.getSongUrl', payload);
                    },
                    resolveTrackDownload: (song, quality, enablePluginFallback) => callHost(pluginId, 'kugou.resolveTrackDownload', {
                      song,
                      quality: quality || '320',
                      enablePluginFallback: enablePluginFallback !== false,
                    }),
                    fetchFormattedLyrics: (song, preferBilingual) => callHost(pluginId, 'kugou.fetchFormattedLyrics', {
                      song,
                      preferBilingual: preferBilingual !== false,
                    }),
                    resolveSongEffectUrl: (song, effectId) => callHost(pluginId, 'kugou.resolveSongEffectUrl', { song, effectId }),
                    getActiveAccount: () => {
                      try { return JSON.parse(__meluneNative.getActiveAccountJsonSync() || 'null'); } catch { return null; }
                    },
                    listAccounts: () => {
                      try {
                        const arr = JSON.parse(__meluneNative.listAccountsJsonSync() || '[]');
                        return Array.isArray(arr) ? arr : [];
                      } catch {
                        return [];
                      }
                    },
                    refreshAccount: (userid) => callHost(pluginId, 'kugou.refreshAccount', { userid }),
                    claimDayVip: (receiveDay, userid) => callHost(pluginId, 'kugou.claimDayVip', { receiveDay, userid }),
                    upgradeDayVip: (userid) => callHost(pluginId, 'kugou.upgradeDayVip', { userid }),
                    claimConceptAd: (userid) => callHost(pluginId, 'kugou.claimConceptAd', { userid }),
                    user: {
                      getVipMonthRecord: (opts) => callHost(pluginId, 'kugou.callRoute', {
                        route: '/youth/month/vip/record',
                        params: (opts && typeof opts === 'object') ? opts : {},
                        userid: opts && opts.userid,
                      }).then((r) => (r && typeof r === 'object' && r.body && typeof r.body === 'object') ? r.body : r),
                      getVipDetail: (opts) => callHost(pluginId, 'kugou.callRoute', {
                        route: '/user/vip/detail',
                        params: (opts && typeof opts === 'object') ? opts : {},
                        userid: opts && opts.userid,
                      }).then((r) => (r && typeof r === 'object' && r.body && typeof r.body === 'object') ? r.body : r),
                      claimDayVip: (receiveDay, opts) => callHost(pluginId, 'kugou.claimDayVip', {
                        receiveDay: receiveDay || '',
                        userid: (opts && typeof opts === 'object') ? opts.userid : opts,
                      }),
                      upgradeDayVip: (opts) => callHost(pluginId, 'kugou.upgradeDayVip', {
                        userid: (opts && typeof opts === 'object') ? opts.userid : opts,
                      }),
                      claimConceptAd: (opts) => callHost(pluginId, 'kugou.claimConceptAd', {
                        userid: (opts && typeof opts === 'object') ? opts.userid : opts,
                      }),
                      reportListenTime: (payload) => callHost(pluginId, 'kugou.callRoute', {
                        route: '/user/grade/info',
                        params: (payload && typeof payload === 'object') ? payload : {},
                      }).then((r) => (r && typeof r === 'object' && r.body && typeof r.body === 'object') ? r.body : r),
                      reportListeningEvent: (payload) => callHost(pluginId, 'kugou.callRoute', {
                        route: '/user/listen/report',
                        params: (payload && typeof payload === 'object') ? payload : {},
                      }).then((r) => (r && typeof r === 'object' && r.body && typeof r.body === 'object') ? r.body : r),
                      uploadPlayHistory: (mixsongid) => callHost(pluginId, 'kugou.callRoute', {
                        route: '/playhistory/upload',
                        params: (mixsongid && typeof mixsongid === 'object') ? mixsongid : { mixsongid },
                      }).then((r) => (r && typeof r === 'object' && r.body && typeof r.body === 'object') ? r.body : r),
                    },
                    request: (route, params, opts) => callHost(pluginId, 'kugou.callRoute', {
                      route,
                      params: params || {},
                      userid: opts && opts.userid,
                    }),
                  },
                  localPlaylists: {
                    list: () => callHost(pluginId, 'localPlaylists.list', {}),
                    create: (name, opts) => callHost(
                      pluginId,
                      'localPlaylists.create',
                      (opts && typeof opts === 'object') ? Object.assign({ name }, opts) : { name, description: String(opts || '') }
                    ),
                    addTracks: (id, songs) => callHost(pluginId, 'localPlaylists.addTracks', {
                      id,
                      listId: id,
                      songs: songs || [],
                      tracks: songs || [],
                    }),
                    removeTrack: (id, key) => callHost(pluginId, 'localPlaylists.removeTrack', {
                      id,
                      listId: id,
                      key,
                      trackKey: key,
                    }),
                    getTracks: (id) => callHost(pluginId, 'localPlaylists.getTracks', { id, listId: id }),
                  },
                  player: {
                    getCurrentTrack: () => {
                      try { return JSON.parse(__meluneNative.getCurrentTrackJsonSync() || 'null'); } catch { return null; }
                    },
                    isPlaying: () => Boolean(__meluneNative.isPlayingSync()),
                    playTracks: (songs, idx) => callHost(pluginId, 'player.playTracks', {
                      tracks: songs || [],
                      songs: songs || [],
                      startIndex: idx || 0,
                    }),
                    pause: () => callHost(pluginId, 'player.pause', {}),
                    favoriteTrack: (song) => callHost(pluginId, 'player.favoriteTrack', { song }),
                    setArtworkOverride: (url) => callHost(pluginId, 'player.setArtworkOverride', { url: String(url || '') }),
                    setEqBands: (bands, presetId) => callHost(
                      pluginId,
                      'audio.setEqBands',
                      (bands && !Array.isArray(bands) && typeof bands === 'object')
                        ? bands
                        : { bands, presetId }
                    ),
                    onTrackChange: (cb) => { if (typeof cb === 'function') record.onTrackChangeHandlers.push(cb); },
                  },
                  audio: {
                    registerResolver: (resolver) => { if (resolver) record.audioResolvers.push(resolver); },
                    listOtherSourceIds: () => {
                      const out = [];
                      for (const [otherId, otherRec] of plugins.entries()) {
                        if (otherId !== pluginId && otherRec.audioResolvers.length > 0) {
                          out.push(otherId);
                        }
                      }
                      return out;
                    },
                    resolveFromInstalledSources: (song, quality) => resolveFromOtherAudioPlugins(pluginId, song, quality),
                    setVocalRemoval: (cfg) => callHost(pluginId, 'audio.setVocalRemoval', cfg || {}),
                    getVocalRemoval: () => ({ enabled: false, strength: 1 }),
                    swapTrackVariant: (opts) => callHost(pluginId, 'audio.swapTrackVariant', opts || {}),
                    selectVariantAudioTrack: (audioTrackIndex, variantId) => callHost(pluginId, 'audio.selectVariantAudioTrack', { audioTrackIndex, variantId }),
                    restoreOriginalTrack: () => callHost(pluginId, 'audio.restoreOriginalTrack', {}),
                    getTrackVariantStatus: () => callHost(pluginId, 'audio.getTrackVariantStatus', {}),
                    setEqBands: (bands, presetId) => callHost(
                      pluginId,
                      'audio.setEqBands',
                      (bands && !Array.isArray(bands) && typeof bands === 'object')
                        ? bands
                        : { bands, presetId }
                    ),
                    getEqState: () => callHost(pluginId, 'audio.getEqState', {}),
                    resetEq: () => callHost(pluginId, 'audio.resetEq', {}),
                  },
                  lyrics: {
                    registerFilter: (filter) => { if (typeof filter === 'function') record.lyricFilters.push(filter); },
                    registerProvider: (provider) => { if (provider && typeof provider.getLyrics === 'function') record.lyricProviders.push(provider); },
                    reloadCurrent: () => callHost(pluginId, 'lyrics.reloadCurrent', {}),
                  },
                  media: {
                    checkPermission: () => callHost(pluginId, 'media.checkPermission', {}),
                    requestPermission: () => callHost(pluginId, 'media.requestPermission', {}),
                    pickFolder: () => callHost(pluginId, 'media.pickFolder', {}),
                    scanLocalAudio: (opts) => callHost(pluginId, 'media.scanLocalAudio', opts || {}),
                    openFolder: (path) => callHost(pluginId, 'media.openFolder', { path: path || '' }),
                    downloadAudioFile: (opts) => callHost(pluginId, 'media.downloadAudioFile', opts || {}),
                    cancelAudioDownload: (taskId) => callHost(pluginId, 'media.cancelAudioDownload', { taskId: String(taskId || '') }),
                    onDownloadProgress: async (cb) => {
                      if (typeof cb !== 'function') return () => {};
                      record.downloadProgressHandlers.push(cb);
                      return () => {
                        const idx = record.downloadProgressHandlers.indexOf(cb);
                        if (idx >= 0) record.downloadProgressHandlers.splice(idx, 1);
                      };
                    },
                  },
                  connect: {
                    activate: () => callHost(pluginId, 'connect.activate', {}),
                    deactivate: () => callHost(pluginId, 'connect.deactivate', {}),
                    openWorkbench: () => callHost(pluginId, 'ui.openHostWorkbench', { target: 'connect', name: 'connect' }),
                    getStatus: () => {
                      try { return JSON.parse(__meluneNative.getConnectStatusJsonSync() || '{}'); } catch {
                        return { running: false, hostIp: '127.0.0.1', port: 43828, pin: '', connectedCount: 0, discoveredCount: 0, activeRemoteName: '', webdavEnabled: false, lastSyncSummary: '' };
                      }
                    },
                    syncLanStatsNow: () => callHost(pluginId, 'connect.syncLanStatsNow', {}),
                    syncLanPluginsNow: (includeConfigs) => callHost(pluginId, 'connect.syncLanPluginsNow', { includeConfigs: Boolean(includeConfigs) }),
                    syncWebDavFullNow: () => callHost(pluginId, 'connect.syncWebDavFullNow', {}),
                    scanQrCode: () => callHost(pluginId, 'connect.scanQrCode', {}),
                  },
                  listenTogether: {
                    openWorkbench: () => callHost(pluginId, 'ui.openHostWorkbench', { target: 'listen-together', name: 'listen-together' }),
                    getStatus: () => {
                      try { return JSON.parse(__meluneNative.getListenTogetherStatusJsonSync() || '{}'); } catch {
                        return { joined: false, roomId: '', roomName: '', memberCount: 0, isOwner: false, currentSongTitle: '' };
                      }
                    },
                    joinRoomById: (roomId) => callHost(pluginId, 'listenTogether.joinRoomById', { roomId }),
                    leaveRoom: () => callHost(pluginId, 'listenTogether.leaveRoom', {}),
                  },
                  lifecycle: {
                    onLaunch: (fn) => { if (typeof fn === 'function') record.onAppLaunchHandlers.push(fn); },
                  },
                  log: logFn,
                  // Top-level melune-ext/v1 registrations
                  registerPanel: (provider) => { record.panelProvider = provider; },
                  registerAudioResolver: (resolver) => { if (resolver) record.audioResolvers.push(resolver); },
                  registerSearchProvider: (provider) => {
                    if (provider && typeof provider.search === 'function') record.searchProviders.push(provider);
                  },
                  registerSourceWorkspaceProvider: (provider) => {
                    if (provider && typeof provider.listWorkspaces === 'function') record.sourceWorkspaceProviders.push(provider);
                  },
                  registerAudioEffect: (handler) => { record.audioEffect = handler; },
                  registerLyricFilter: (filter) => { if (typeof filter === 'function') record.lyricFilters.push(filter); },
                  registerLyricProvider: (provider) => {
                    if (provider && typeof provider.getLyrics === 'function') record.lyricProviders.push(provider);
                  },
                  registerLyricStyle: (preset) => {
                    if (!preset || !preset.id) return;
                    const idx = record.lyricStyles.findIndex((s) => s.id === preset.id);
                    if (idx >= 0) record.lyricStyles[idx] = preset; else record.lyricStyles.push(preset);
                  },
                  registerLandscapeStage: (preset) => {
                    if (!preset || !preset.id) return;
                    const idx = record.landscapeStages.findIndex((s) => s.id === preset.id);
                    if (idx >= 0) record.landscapeStages[idx] = preset; else record.landscapeStages.push(preset);
                  },
                  clearLandscapeStages: () => { record.landscapeStages = []; },
                  registerMediaDownloader: (h) => { if (h) record.mediaDownloaders.push(h); },
                  registerDeviceConnect: (h) => { record.deviceConnect = h || {}; },
                  registerListenTogether: (h) => { record.listenTogether = h || {}; },
                  registerPlayerAction: (action) => { if (action) record.footerActions.push(action); },
                  onAppLaunch: (fn) => { if (typeof fn === 'function') record.onAppLaunchHandlers.push(fn); },
                  onAuthLogin: (fn) => { if (typeof fn === 'function') record.onAuthLoginHandlers.push(fn); },
                };
                return ctx;
              }

              function normalizeCode(raw) {
                let s = String(raw || '');
                s = s.replace(/^\s*export\s+default\s+/m, 'module.exports = ');
                s = s.replace(/\bexport\s+function\s+/g, 'function ');
                s = s.replace(/\bexport\s+const\s+/g, 'const ');
                return s;
              }

              function summarizeCapabilities(rec) {
                let badge = rec.badge || null;
                if (!badge && rec.panelProvider && typeof rec.panelProvider.getBadge === 'function') {
                  try { badge = rec.panelProvider.getBadge() || null; } catch {}
                }
                return {
                  id: rec.id,
                  loaded: true,
                  hasPanel: Boolean(rec.panelProvider),
                  hasAudioResolver: rec.audioResolvers.length > 0,
                  hasLyricFilter: rec.lyricFilters.length > 0,
                  hasLyricProvider: rec.lyricProviders.length > 0,
                  hasSearchProvider: rec.searchProviders.length > 0,
                  hasSourceWorkspace: rec.sourceWorkspaceProviders.length > 0,
                  hasMediaDownloader: rec.mediaDownloaders.length > 0,
                  hasLandscapeStage: rec.landscapeStages.length > 0,
                  hasLyricStyle: rec.lyricStyles.length > 0,
                  hasDeviceConnect: Boolean(rec.deviceConnect),
                  hasListenTogether: Boolean(rec.listenTogether),
                  hasAudioEffect: Boolean(rec.audioEffect),
                  hasLaunchHook: rec.onAppLaunchHandlers.length > 0 || rec.onAuthLoginHandlers.length > 0,
                  searchProviders: rec.searchProviders.map((sp) => ({
                    id: String(sp.id || rec.id),
                    pluginId: rec.id,
                    label: String(sp.label || (rec.manifest && rec.manifest.name) || rec.id),
                    badge: sp.badge || null,
                  })),
                  landscapeStages: rec.landscapeStages.slice(),
                  lyricStyles: rec.lyricStyles.slice(),
                  badge: badge,
                };
              }

              const handlers = {
                async loadPlugin({ id, code, manifest }) {
                  if (plugins.has(id)) {
                    const prev = plugins.get(id);
                    try { if (prev.teardown) await prev.teardown(); } catch {}
                    plugins.delete(id);
                  }
                  const mod = { exports: {} };
                  const definePlugin = (def) => def;
                  const fn = new Function(
                    'module',
                    'exports',
                    'defineMelunePlugin',
                    '"use strict";\n' + normalizeCode(code) + '\nreturn module.exports;'
                  );
                  const ret = fn(mod, mod.exports, definePlugin);
                  const rawExp = (ret !== undefined && ret !== mod.exports) ? ret : mod.exports;
                  const def = (rawExp && rawExp.default) ? rawExp.default : rawExp;
                  const record = {
                    id,
                    manifest: manifest || {},
                    def,
                    panelProvider: null,
                    audioResolvers: [],
                    lyricFilters: [],
                    lyricProviders: [],
                    searchProviders: [],
                    sourceWorkspaceProviders: [],
                    mediaDownloaders: [],
                    landscapeStages: [],
                    lyricStyles: [],
                    audioEffect: null,
                    deviceConnect: null,
                    listenTogether: null,
                    footerActions: [],
                    onAppLaunchHandlers: [],
                    onAuthLoginHandlers: [],
                    onTrackChangeHandlers: [],
                    downloadProgressHandlers: [],
                    badge: null,
                    logs: [],
                    teardown: null,
                  };
                  const ctx = buildContext(id, record.manifest, record);
                  if (def && typeof def.setup === 'function') {
                    const res = await def.setup(ctx);
                    if (typeof res === 'function') record.teardown = res;
                    else if (typeof def.teardown === 'function') record.teardown = () => def.teardown();
                  } else if (typeof def === 'function') {
                    const res = await def(ctx);
                    if (typeof res === 'function') record.teardown = res;
                  }
                  plugins.set(id, record);
                  return summarizeCapabilities(record);
                },

                async unloadPlugin({ id }) {
                  const rec = plugins.get(id);
                  if (rec) {
                    try { if (rec.teardown) await rec.teardown(); } catch {}
                    plugins.delete(id);
                  }
                  return { unloaded: true };
                },

                async renderPanel({ id }) {
                  const rec = plugins.get(id);
                  if (!rec || !rec.panelProvider) return null;
                  if (typeof rec.panelProvider === 'function') return await rec.panelProvider();
                  if (typeof rec.panelProvider.render === 'function') return await rec.panelProvider.render();
                  return null;
                },

                async invokePanelAction({ id, action, payload }) {
                  const rec = plugins.get(id);
                  if (!rec || !rec.panelProvider || typeof rec.panelProvider.onAction !== 'function') return { ok: false };
                  const out = await rec.panelProvider.onAction(action, payload || {});
                  return out === undefined ? { ok: true } : out;
                },

                async getPanelBadge({ id }) {
                  const rec = plugins.get(id);
                  if (!rec) return null;
                  if (rec.panelProvider && typeof rec.panelProvider.getBadge === 'function') {
                    try {
                      const b = rec.panelProvider.getBadge();
                      if (b && b.text) return { text: String(b.text).slice(0, 24), tone: b.tone || 'muted' };
                    } catch {}
                  }
                  return rec.badge || null;
                },

                async getPluginCapabilities({ id }) {
                  if (id) {
                    const rec = plugins.get(id);
                    return rec ? summarizeCapabilities(rec) : { id, loaded: false };
                  }
                  const list = [];
                  const allSearchProviders = [];
                  const allLandscapeStages = [];
                  const allLyricStyles = [];
                  for (const rec of plugins.values()) {
                    const cap = summarizeCapabilities(rec);
                    list.push(cap);
                    for (const sp of cap.searchProviders) allSearchProviders.push(sp);
                    for (const st of cap.landscapeStages) allLandscapeStages.push(Object.assign({ pluginId: rec.id }, st));
                    for (const ls of cap.lyricStyles) allLyricStyles.push(Object.assign({ pluginId: rec.id }, ls));
                  }
                  return {
                    plugins: list,
                    searchProviders: allSearchProviders,
                    landscapeStages: allLandscapeStages,
                    lyricStyles: allLyricStyles,
                  };
                },

                async resolveAudio({ pluginId, song, quality, priorityOrder, excludePluginIds }) {
                  const excluded = new Set(Array.isArray(excludePluginIds) ? excludePluginIds.filter(Boolean) : []);
                  let targetRecs = [];
                  if (pluginId) {
                    const rec = plugins.get(pluginId);
                    if (rec && !excluded.has(rec.id)) targetRecs.push(rec);
                  } else {
                    targetRecs = Array.from(plugins.values()).filter((r) => !excluded.has(r.id) && r.audioResolvers.length > 0);
                    if (Array.isArray(priorityOrder) && priorityOrder.length) {
                      const rank = new Map();
                      priorityOrder.forEach((pid, idx) => rank.set(pid, idx));
                      targetRecs.sort((a, b) => (rank.has(a.id) ? rank.get(a.id) : 9999) - (rank.has(b.id) ? rank.get(b.id) : 9999));
                    }
                  }
                  for (const rec of targetRecs) {
                    for (const resolver of rec.audioResolvers) {
                      try {
                        const res = await invokeSingleAudioResolver(resolver, song, quality);
                        if (res && res.url && /^https?:\/\//i.test(res.url)) {
                          return Object.assign({ pluginId: rec.id }, res);
                        }
                      } catch {}
                    }
                  }
                  return null;
                },

                async searchAudioCandidates({ pluginId, song, quality }) {
                  const targets = [];
                  if (pluginId) {
                    const rec = plugins.get(pluginId);
                    if (rec && rec.audioResolvers.length) targets.push(rec);
                  } else {
                    for (const rec of plugins.values()) {
                      if (rec.audioResolvers.length) targets.push(rec);
                    }
                  }
                  if (!targets.length) return { candidates: [], diagnostics: [] };

                  const settled = await Promise.all(targets.map(async (rec) => {
                    const found = [];
                    let hadErr = '';
                    for (const r of rec.audioResolvers) {
                      if (typeof r.searchCandidates !== 'function') continue;
                      try {
                        const list = await withTimeout(r.searchCandidates(song, quality), 8500);
                        if (Array.isArray(list)) {
                          for (const c of list) {
                            if (c) found.push(Object.assign({ pluginId: rec.id }, c));
                          }
                        }
                      } catch (e) {
                        hadErr = String((e && e.message) || '扫描失败');
                      }
                    }
                    const status = found.length > 0 ? 'matched' : (hadErr ? 'error' : 'empty');
                    return {
                      found,
                      diag: {
                        pluginId: rec.id,
                        pluginName: (rec.manifest && rec.manifest.name) || rec.id,
                        count: found.length,
                        status,
                        hint: hadErr || undefined,
                      },
                    };
                  }));

                  const merged = [];
                  const diagnostics = [];
                  for (const row of settled) {
                    for (const item of row.found) merged.push(item);
                    diagnostics.push(row.diag);
                  }
                  merged.sort((a, b) => (Number(b.score) || 0) - (Number(a.score) || 0));
                  return { candidates: merged.slice(0, 20), diagnostics };
                },

                async resolveAudioCandidate({ pluginId, candidate, quality, expectedDurationSec }) {
                  const targets = [];
                  const preferredId = pluginId || (candidate && candidate.pluginId) || '';
                  if (preferredId && plugins.has(preferredId)) {
                    targets.push(plugins.get(preferredId));
                  }
                  for (const rec of plugins.values()) {
                    if (rec.id !== preferredId && rec.audioResolvers.length) targets.push(rec);
                  }
                  for (const rec of targets) {
                    for (const r of rec.audioResolvers) {
                      if (typeof r.resolveCandidate !== 'function') continue;
                      try {
                        const res = await r.resolveCandidate(candidate, quality, expectedDurationSec || 0);
                        if (res && res.url && /^https?:\/\//i.test(res.url)) {
                          return Object.assign({ pluginId: rec.id }, res);
                        }
                      } catch {}
                    }
                  }
                  return null;
                },

                async searchPluginTracks({ pluginId, providerId, query, page, pageSize }) {
                  const kw = String(query || '').trim();
                  if (!kw) return { songs: [], total: 0 };
                  const cleanTarget = String(providerId || pluginId || '').trim();
                  for (const rec of plugins.values()) {
                    if (!rec.searchProviders.length) continue;
                    for (const sp of rec.searchProviders) {
                      const spId = String(sp.id || rec.id).trim();
                      if (cleanTarget && spId !== cleanTarget && rec.id !== cleanTarget) continue;
                      try {
                        const res = await sp.search(kw, page || 1, pageSize || 30);
                        const rawSongs = Array.isArray(res && res.songs) ? res.songs : [];
                        const songs = rawSongs.map((s) => Object.assign({}, s, { sourcePluginId: s.sourcePluginId || rec.id }));
                        return { songs, total: Number((res && res.total) != null ? res.total : songs.length) || songs.length };
                      } catch {
                        return { songs: [], total: 0 };
                      }
                    }
                  }
                  return { songs: [], total: 0 };
                },

                async filterLyrics({ lyrics, song }) {
                  if (!lyrics || !Array.isArray(lyrics.lines) || !lyrics.lines.length) return lyrics;
                  let current = lyrics;
                  for (const rec of plugins.values()) {
                    for (const filter of rec.lyricFilters) {
                      try {
                        const next = await filter(current, song);
                        if (next && Array.isArray(next.lines)) current = next;
                      } catch {}
                    }
                  }
                  return current;
                },

                async provideLyrics({ pluginId, song }) {
                  if (!song) return null;
                  const targets = pluginId ? (plugins.has(pluginId) ? [plugins.get(pluginId)] : []) : Array.from(plugins.values());
                  for (const rec of targets) {
                    for (const provider of rec.lyricProviders) {
                      try {
                        const res = await provider.getLyrics(song);
                        if (res && (String(res.lyric || '').trim() || String(res.crlyric || '').trim())) {
                          return Object.assign({ pluginId: rec.id }, res);
                        }
                      } catch {}
                    }
                  }
                  return null;
                },

                async getSourceWorkspace({ pluginId, action, workspaceId, workspaceAction, payload, options }) {
                  const mode = String(action || 'list').trim();
                  if (mode === 'list') {
                    const out = [];
                    const targets = pluginId ? (plugins.has(pluginId) ? [plugins.get(pluginId)] : []) : Array.from(plugins.values());
                    for (const rec of targets) {
                      for (const provider of rec.sourceWorkspaceProviders) {
                        try {
                          const raw = await provider.listWorkspaces();
                          if (!Array.isArray(raw)) continue;
                          for (const ws of raw) {
                            const wsId = String((ws && ws.id) || '').trim();
                            const wsLabel = String((ws && ws.label) || '').trim();
                            if (!wsId || !wsLabel) continue;
                            out.push({
                              id: wsId,
                              key: rec.id + ':' + wsId,
                              pluginId: rec.id,
                              pluginName: (rec.manifest && rec.manifest.name) || rec.id,
                              label: wsLabel,
                              shortLabel: (ws.shortLabel && String(ws.shortLabel).trim()) || wsLabel,
                              badge: ws.badge || null,
                              accentColor: ws.accentColor || null,
                              icon: ws.icon || null,
                            });
                          }
                        } catch {}
                      }
                    }
                    return out;
                  }
                  const rec = plugins.get(pluginId);
                  if (!rec || !rec.sourceWorkspaceProviders.length) return null;
                  const provider = rec.sourceWorkspaceProviders[0];
                  if (mode === 'homeFeed') {
                    const feed = await provider.getHomeFeed(workspaceId, options || {});
                    if (!feed || typeof feed !== 'object') return null;
                    if (Array.isArray(feed.tracks)) {
                      feed.tracks = feed.tracks.map((s) => Object.assign({}, s, {
                        sourcePluginId: s.sourcePluginId || pluginId,
                        sourcePlatform: s.sourcePlatform || (workspaceId !== 'omni' ? workspaceId : undefined),
                      }));
                    }
                    return feed;
                  }
                  if (mode === 'profile') {
                    return await provider.getProfile(workspaceId);
                  }
                  if (mode === 'action' || mode === 'dispatchAction') {
                    const actName = workspaceAction || (payload && payload.action) || '';
                    if (typeof provider.onAction === 'function') {
                      await provider.onAction(workspaceId, actName, payload || {});
                      return { ok: true };
                    }
                    if (rec.panelProvider && typeof rec.panelProvider.onAction === 'function') {
                      await rec.panelProvider.onAction(actName, payload || {});
                      return { ok: true };
                    }
                    return { ok: false };
                  }
                  return null;
                },

                async dispatchTrackChange({ track }) {
                  for (const rec of plugins.values()) {
                    for (const fn of rec.onTrackChangeHandlers) {
                      try { fn(track || null); } catch {}
                    }
                  }
                  return { ok: true };
                },

                async dispatchAuthLogin({ userid }) {
                  for (const rec of plugins.values()) {
                    for (const fn of rec.onAuthLoginHandlers) {
                      try { await fn(String(userid || '')); } catch {}
                    }
                  }
                  return { ok: true };
                },

                async dispatchDownloadProgress({ event }) {
                  for (const rec of plugins.values()) {
                    for (const fn of rec.downloadProgressHandlers) {
                      try { fn(event || {}); } catch {}
                    }
                  }
                  return { ok: true };
                },

                async enqueueMediaDownload({ songs, playlistName }) {
                  const list = Array.isArray(songs) ? songs : [];
                  if (!list.length) return { ok: false, error: '没有可下载曲目' };
                  for (const rec of plugins.values()) {
                    for (const h of rec.mediaDownloaders) {
                      try {
                        if (h && typeof h.enqueueTracks === 'function') {
                          await h.enqueueTracks(list, { playlistName: String(playlistName || '') });
                          return { ok: true, pluginId: rec.id };
                        }
                        if (typeof h === 'function') {
                          await h(list, { playlistName: String(playlistName || '') });
                          return { ok: true, pluginId: rec.id };
                        }
                      } catch (e) {
                        return { ok: false, error: String((e && e.message) || e || '插件下载失败') };
                      }
                    }
                  }
                  return { ok: false, error: '未启用歌曲下载插件' };
                },

                async runLaunchHooks() {
                  for (const rec of plugins.values()) {
                    for (const fn of rec.onAppLaunchHandlers) {
                      try { await fn(); } catch {}
                    }
                  }
                  return { ok: true };
                },
              };

              window.__meluneDispatch = async function(callId, method, args) {
                try {
                  const h = handlers[method];
                  if (!h) throw new Error('Unknown sandbox method: ' + method);
                  const out = await h(args || {});
                  __meluneNative.onDispatchResult(callId, true, JSON.stringify(out === undefined ? null : out));
                } catch (e) {
                  __meluneNative.onDispatchResult(callId, false, String((e && e.message) || e || 'Sandbox error'));
                }
              };
            })();
        """.trimIndent()
    }
}
