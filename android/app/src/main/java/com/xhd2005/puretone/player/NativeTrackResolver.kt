package com.xhd2005.puretone.player

import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.net.URLEncoder
import java.security.MessageDigest
import java.util.TreeMap

data class NativeKugouSession(
    val dfid: String = "-",
    val mid: String = "",
    val userid: String = "",
    val token: String = "",
    val vipType: Int = 0,
    val quality: String = "320",
    val fmMode: String = "normal",
    val fmPoolId: Int = 0,
    val fmStationId: String = "",
    val fmStationType: Int = 2,
) {
    fun hasValidDeviceIdentity(): Boolean = mid.isNotBlank()
}

data class NativeCatalogTrack(
    val id: String,
    val hash: String,
    val hash320: String = "",
    val hashFlac: String = "",
    val hashHigh: String = "",
    val title: String,
    val artist: String,
    val album: String = "",
    val coverUrl: String? = null,
    val durationMs: Long = 0L,
    val albumId: String = "",
    val mixSongId: Long = 0L,
    val resolvedUrl: String = "",
) {
    fun toMetadataPayload(): TrackMetadataPayload = TrackMetadataPayload(
        title = title.ifBlank { "未知歌曲" },
        artist = artist.ifBlank { "未知歌手" },
        album = album,
        coverUrl = coverUrl,
        durationMs = durationMs,
    )
}

data class ResolvedNativeStream(
    val url: String,
    val quality: String,
    val cacheKey: String?,
    val durationMs: Long,
    val isTrial: Boolean,
)

/**
 * Pure-Kotlin autonomous KuGou playback URL & Personal FM fallback resolver.
 * Runs exclusively inside [EchoPlaybackService] over OkHttp when background WebView JS
 * is frozen or throttled by aggressive OEM ROMs (ColorOS Hans, OriginOS, HyperOS, etc.),
 * keeping playlists and Personal FM playing indefinitely with zero WebView dependency.
 *
 * Security boundary: session credentials exist ONLY in process RAM (never persisted plaintext).
 */
object NativeTrackResolver {

    const val LITE_APPID = "3116"
    const val LITE_CLIENTVER = "11621"
    const val STD_APPID = "1005"
    const val STD_CLIENTVER = "12029"

    private const val LITE_ANDROID_SALT = "LnT6xpN3khm36zse0QzvmgTZ3waWdRSA"
    private const val STD_ANDROID_SALT = "OIlwieks28dk2k092lksi2UIkp"
    private const val LITE_KEY_SALT = "185672dd44712f60bb1736df5a377e82"
    private const val STD_KEY_SALT = "57ae12eb6890223e355ccfcb74edf70d"
    private const val GATEWAY_BASE = "https://gateway.kugou.com"
    private const val DEFAULT_UA = "Android15-1070-11083-46-0-DiscoveryDRADProtocol-wifi"

    fun md5Hex(input: String): String {
        val digest = MessageDigest.getInstance("MD5").digest(input.toByteArray(Charsets.UTF_8))
        val sb = StringBuilder(digest.size * 2)
        for (b in digest) {
            val v = b.toInt() and 0xFF
            if (v < 0x10) sb.append('0')
            sb.append(Integer.toHexString(v))
        }
        return sb.toString()
    }

    /**
     * Exact byte-for-byte Kotlin equivalent of `signKey()` in KuGouMusicApi `util/helper.js`.
     */
    fun signKey(
        hash: String,
        mid: String,
        userid: String = "0",
        appid: String = LITE_APPID,
        isLite: Boolean = true,
    ): String {
        val salt = if (isLite) LITE_KEY_SALT else STD_KEY_SALT
        val safeUid = userid.ifBlank { "0" }
        return md5Hex("${hash}${salt}${appid}${mid}${safeUid}")
    }

    /**
     * Exact byte-for-byte Kotlin equivalent of `signParamsKey()` in KuGouMusicApi `util/helper.js`.
     */
    fun signParamsKey(
        data: String,
        appid: String = LITE_APPID,
        clientver: String = LITE_CLIENTVER,
        isLite: Boolean = true,
    ): String {
        val salt = if (isLite) LITE_ANDROID_SALT else STD_ANDROID_SALT
        return md5Hex("${appid}${salt}${clientver}${data}")
    }

    /**
     * Exact byte-for-byte Kotlin equivalent of `signatureAndroidParams()` in KuGouMusicApi `util/helper.js`.
     */
    fun signatureAndroidParams(
        params: Map<String, String>,
        body: String = "",
        isLite: Boolean = true,
    ): String {
        val salt = if (isLite) LITE_ANDROID_SALT else STD_ANDROID_SALT
        val sorted = TreeMap<String, String>(params)
        val joined = buildString {
            for ((k, v) in sorted) {
                append(k)
                append('=')
                append(v)
            }
        }
        return md5Hex("${salt}${joined}${body}${salt}")
    }

    fun buildQualityFallbackOrder(preferredQuality: String, track: NativeCatalogTrack): List<Pair<String, String>> {
        val cleanPref = preferredQuality.trim().lowercase()
        val baseHash = track.hash.trim()
        val h320 = track.hash320.trim().ifEmpty { baseHash }
        val hFlac = track.hashFlac.trim().ifEmpty { baseHash }
        val hHigh = track.hashHigh.trim().ifEmpty { hFlac }

        val ordered = mutableListOf<Pair<String, String>>()
        fun addTier(q: String, h: String) {
            if (h.length < 16) return
            if (ordered.none { it.first == q && it.second.equals(h, ignoreCase = true) }) {
                ordered.add(q to h)
            }
        }

        when (cleanPref) {
            "high" -> {
                if (track.hashHigh.trim().length >= 16) addTier("high", hHigh)
                if (track.hashFlac.trim().length >= 16) addTier("flac", hFlac)
                addTier("320", h320)
                addTier("128", baseHash)
            }
            "flac" -> {
                if (track.hashFlac.trim().length >= 16) addTier("flac", hFlac)
                addTier("320", h320)
                addTier("128", baseHash)
            }
            "320" -> {
                addTier("320", h320)
                addTier("128", baseHash)
            }
            else -> {
                addTier("128", baseHash)
                if (h320 != baseHash) addTier("320", h320)
            }
        }
        return ordered
    }

    fun buildNativeCacheKey(track: NativeCatalogTrack, quality: String, isTrial: Boolean): String? {
        if (isTrial) return null
        val key = track.hash.trim().lowercase().ifEmpty { track.id.trim().lowercase() }
        if (key.isEmpty()) return null
        return "v2:$key:$quality:official"
    }

    fun resolveFreshTrackUrl(
        client: OkHttpClient,
        track: NativeCatalogTrack,
        session: NativeKugouSession,
    ): ResolvedNativeStream? {
        // Local content:// or file:// URIs resolve at 0ms offline without network
        val directLocal = track.resolvedUrl.trim()
        if (EchoPlaybackService.isLocalAudioUri(directLocal)) {
            return ResolvedNativeStream(
                url = directLocal,
                quality = "local",
                cacheKey = null,
                durationMs = track.durationMs,
                isTrial = false,
            )
        }

        if (!session.hasValidDeviceIdentity()) return null
        val tiers = buildQualityFallbackOrder(session.quality, track)
        if (tiers.isEmpty()) return null

        var trialFallback: ResolvedNativeStream? = null
        for ((tierQuality, tierHash) in tiers) {
            val stream = requestV5TrackUrl(client, track, tierHash, tierQuality, session) ?: continue
            if (!stream.isTrial) {
                return stream
            }
            if (trialFallback == null) {
                trialFallback = stream
            }
        }
        return trialFallback
    }

    private fun requestV5TrackUrl(
        client: OkHttpClient,
        track: NativeCatalogTrack,
        targetHash: String,
        quality: String,
        session: NativeKugouSession,
    ): ResolvedNativeStream? {
        return try {
            val cleanHash = targetHash.trim().lowercase()
            val dfid = session.dfid.ifBlank { "-" }
            val mid = session.mid.trim()
            val userid = session.userid.trim()
            val token = session.token.trim()
            val clienttime = (System.currentTimeMillis() / 1000L).toString()

            val params = LinkedHashMap<String, String>()
            params["dfid"] = dfid
            params["mid"] = mid
            params["uuid"] = "-"
            params["appid"] = LITE_APPID
            params["clientver"] = "11430"
            params["clienttime"] = clienttime
            if (token.isNotEmpty()) params["token"] = token
            if (userid.isNotEmpty() && userid != "0") params["userid"] = userid
            params["album_id"] = (track.albumId.toLongOrNull() ?: 0L).toString()
            params["area_code"] = "1"
            params["hash"] = cleanHash
            params["ssa_flag"] = "is_fromtrack"
            params["version"] = "11430"
            params["page_id"] = "967177915"
            params["quality"] = quality
            params["album_audio_id"] = track.mixSongId.coerceAtLeast(0L).toString()
            params["behavior"] = "play"
            params["pid"] = "411"
            params["cmd"] = "26"
            params["pidversion"] = "3001"
            params["IsFreePart"] = "0"
            params["ppage_id"] = "356753938,823673182,96745191"
            params["cdnBackup"] = "1"
            params["module"] = ""
            params["key"] = signKey(cleanHash, mid, userid.ifEmpty { "0" }, LITE_APPID, isLite = true)
            params["signature"] = signatureAndroidParams(params, "", isLite = true)

            val query = params.entries.joinToString("&") { (k, v) ->
                "${URLEncoder.encode(k, "UTF-8")}=${URLEncoder.encode(v, "UTF-8")}"
            }
            val req = Request.Builder()
                .url("$GATEWAY_BASE/v5/url?$query")
                .get()
                .header("User-Agent", DEFAULT_UA)
                .header("x-router", "trackercdn.kugou.com")
                .header("dfid", dfid)
                .header("mid", mid)
                .header("clienttime", clienttime)
                .header("kg-rc", "1")
                .header("kg-thash", "5d816a0")
                .header("kg-rec", "1")
                .header("kg-rf", "B9EDA08A64250DEFFBCADDEE00F8F25F")
                .build()

            client.newCall(req).execute().use { res ->
                if (!res.isSuccessful) return null
                val raw = res.body?.string().orEmpty()
                if (raw.isBlank()) return null
                parseV5UrlResponse(raw, track, quality)
            }
        } catch (_: Exception) {
            null
        }
    }

    fun parseV5UrlResponse(
        rawJson: String,
        track: NativeCatalogTrack,
        quality: String,
    ): ResolvedNativeStream? {
        return try {
            val root = JSONObject(rawJson)
            val urls = mutableListOf<String>()
            fun collectUrls(arr: JSONArray?) {
                if (arr == null) return
                for (i in 0 until arr.length()) {
                    val u = arr.optString(i, "").trim()
                    if (u.startsWith("http://") || u.startsWith("https://")) {
                        urls.add(u)
                    }
                }
            }
            collectUrls(root.optJSONArray("url"))
            collectUrls(root.optJSONArray("backupUrl"))
            val dataObj = root.optJSONObject("data")
            if (dataObj != null) {
                collectUrls(dataObj.optJSONArray("url"))
                val playUrl = dataObj.optString("play_url", "").trim()
                if (playUrl.startsWith("http://") || playUrl.startsWith("https://")) {
                    urls.add(playUrl)
                }
            }
            val chosen = urls.firstOrNull() ?: return null

            val timeLenSec = root.optLong("timeLength", 0L).takeIf { it > 0L }
                ?: dataObj?.optLong("timelength", 0L)?.let { if (it > 10_000L) it / 1000L else it }
                ?: 0L
            val resolvedDurMs = if (timeLenSec > 0L) timeLenSec * 1000L else track.durationMs
            val isTrialByDuration = track.durationMs >= 100_000L &&
                resolvedDurMs in 1L..75_000L &&
                (track.durationMs - resolvedDurMs) >= 30_000L
            val isTrialByFlag = root.optInt("is_free_part", 0) == 1 ||
                root.optInt("priv_status", 0) == 10
            val isTrial = isTrialByDuration || isTrialByFlag
            ResolvedNativeStream(
                url = chosen,
                quality = quality,
                cacheKey = buildNativeCacheKey(track, quality, isTrial),
                durationMs = resolvedDurMs,
                isTrial = isTrial,
            )
        } catch (_: Exception) {
            null
        }
    }

    /**
     * Autonomously fetches the next Personal FM song batch directly from KuGou when
     * WebView JS is asleep/frozen during background FM playback.
     */
    fun fetchNextFmBatch(
        client: OkHttpClient,
        session: NativeKugouSession,
        lastTrack: NativeCatalogTrack? = null,
    ): List<NativeCatalogTrack> {
        if (!session.hasValidDeviceIdentity()) return emptyList()
        if (session.fmMode == "radio") return emptyList()
        return try {
            val dfid = session.dfid.ifBlank { "-" }
            val mid = session.mid.trim()
            val userid = session.userid.trim()
            val token = session.token.trim()
            val nowMs = System.currentTimeMillis()
            val clienttimeSec = (nowMs / 1000L).toString()
            val mode = when (session.fmMode.trim().lowercase()) {
                "small", "peak" -> session.fmMode.trim().lowercase()
                else -> "normal"
            }

            val bodyJson = JSONObject().apply {
                put("appid", LITE_APPID.toInt())
                put("clienttime", nowMs)
                put("mid", mid)
                put("action", "play")
                put("recommend_source_locked", 0)
                put("song_pool_id", session.fmPoolId.coerceIn(0, 2))
                put("callerid", 0)
                put("m_type", 1)
                put("platform", "ios")
                put("area_code", 1)
                put("remain_songcnt", 1)
                put("clientver", LITE_CLIENTVER.toInt())
                put("is_overplay", 0)
                put("mode", mode)
                put("fakem", "ca981cfc583a4c37f28d2d49000013c16a0a")
                put("key", signParamsKey(nowMs.toString(), LITE_APPID, LITE_CLIENTVER, isLite = true))
                val uidNum = userid.toLongOrNull() ?: 0L
                if (uidNum > 0L) {
                    put("userid", uidNum)
                    put("kguid", uidNum)
                }
                if (token.isNotEmpty()) put("token", token)
                if (session.vipType > 0) put("vip_type", session.vipType)
                if (lastTrack != null && lastTrack.hash.isNotBlank()) {
                    put("hash", lastTrack.hash)
                }
            }
            val bodyStr = bodyJson.toString()

            val params = LinkedHashMap<String, String>()
            params["dfid"] = dfid
            params["mid"] = mid
            params["uuid"] = "-"
            params["appid"] = LITE_APPID
            params["clientver"] = LITE_CLIENTVER
            params["clienttime"] = clienttimeSec
            if (token.isNotEmpty()) params["token"] = token
            if (userid.isNotEmpty() && userid != "0") params["userid"] = userid
            params["signature"] = signatureAndroidParams(params, bodyStr, isLite = true)

            val query = params.entries.joinToString("&") { (k, v) ->
                "${URLEncoder.encode(k, "UTF-8")}=${URLEncoder.encode(v, "UTF-8")}"
            }
            val req = Request.Builder()
                .url("$GATEWAY_BASE/v2/personal_recommend?$query")
                .post(bodyStr.toRequestBody("application/json; charset=utf-8".toMediaType()))
                .header("User-Agent", DEFAULT_UA)
                .header("x-router", "persnfm.service.kugou.com")
                .header("dfid", dfid)
                .header("mid", mid)
                .header("clienttime", clienttimeSec)
                .header("kg-rc", "1")
                .header("kg-thash", "5d816a0")
                .header("kg-rec", "1")
                .header("kg-rf", "B9EDA08A64250DEFFBCADDEE00F8F25F")
                .build()

            client.newCall(req).execute().use { res ->
                if (!res.isSuccessful) return emptyList()
                val raw = res.body?.string().orEmpty()
                if (raw.isBlank()) return emptyList()
                parsePersonalFmResponse(raw)
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    fun parsePersonalFmResponse(rawJson: String): List<NativeCatalogTrack> {
        return try {
            val root = JSONObject(rawJson)
            val data = root.optJSONObject("data") ?: root
            val list = data.optJSONArray("song_list")
                ?: data.optJSONArray("list")
                ?: data.optJSONArray("info")
                ?: return emptyList()
            val out = ArrayList<NativeCatalogTrack>(list.length())
            for (i in 0 until list.length()) {
                val item = list.optJSONObject(i) ?: continue
                val hash = item.optString("hash", "").trim()
                    .ifEmpty { item.optString("Hash", "").trim() }
                    .ifEmpty { item.optString("audio_hash", "").trim() }
                if (hash.length < 16) continue
                val rawTitle = item.optString("songname", "").trim()
                    .ifEmpty { item.optString("name", "").trim() }
                    .ifEmpty { item.optString("ori_audio_name", "").trim() }
                    .ifEmpty { item.optString("filename", "").trim() }
                val rawArtist = item.optString("author_name", "").trim()
                    .ifEmpty { item.optString("singername", "").trim() }
                val title = if (rawArtist.isNotEmpty() && rawTitle.startsWith("$rawArtist - ")) {
                    rawTitle.removePrefix("$rawArtist - ").trim()
                } else {
                    rawTitle.ifEmpty { "未知歌曲" }
                }
                val artist = rawArtist.ifEmpty { "未知歌手" }
                val album = item.optString("album_name", "").trim()
                val cover = item.optString("sizable_cover", "").trim()
                    .ifEmpty { item.optString("union_cover", "").trim() }
                    .ifEmpty { item.optString("cover", "").trim() }
                    .replace("{size}", "400")
                    .takeIf { it.isNotBlank() }
                val rawDur = item.optLong("time_length", 0L).takeIf { it > 0L }
                    ?: item.optLong("timelength", 0L).takeIf { it > 0L }
                    ?: item.optLong("duration", 0L)
                val durMs = when {
                    rawDur <= 0L -> 0L
                    rawDur > 10_000L -> rawDur
                    else -> rawDur * 1000L
                }
                val albumId = item.optString("album_id", "").trim()
                val mixSongId = item.optLong("album_audio_id", 0L).takeIf { it > 0L }
                    ?: item.optLong("mixsongid", 0L)
                out.add(
                    NativeCatalogTrack(
                        id = "kg_${hash.lowercase()}",
                        hash = hash,
                        hash320 = item.optString("hash_320", "").trim().ifEmpty { item.optString("320hash", "").trim() },
                        hashFlac = item.optString("hash_flac", "").trim().ifEmpty { item.optString("sqhash", "").trim() },
                        hashHigh = item.optString("hash_high", "").trim().ifEmpty { item.optString("highhash", "").trim() },
                        title = title,
                        artist = artist,
                        album = album,
                        coverUrl = cover,
                        durationMs = durMs,
                        albumId = albumId,
                        mixSongId = mixSongId,
                    ),
                )
            }
            out
        } catch (_: Exception) {
            emptyList()
        }
    }
}
