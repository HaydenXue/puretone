package com.xhd2005.puretone.player

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.os.Build
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.ContentMetadata
import androidx.media3.datasource.cache.SimpleCache
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.security.MessageDigest
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * On-device AI Ultra-Clean Accompaniment Separator powered by Microsoft ONNX Runtime (`arm64-v8a`)
 * and Ultimate Vocal Remover (UVR) MDX-Net `.onnx` models downloaded on demand via China mirrors.
 *
 * Pipeline:
 * 1. Downloads & caches official UVR MDX-Net `.onnx` weights into `filesDir/ai_models/`.
 * 2. Decodes source track (local URI or cached/remote HTTP audio) via `MediaExtractor + MediaCodec`
 *    to 44.1 kHz stereo float PCM.
 * 3. Runs overlapped chunked STFT -> ONNX inference `[1, 4, dim_f, dim_t]` -> iSTFT reconstruction.
 * 4. Exports standard 16-bit 44.1 kHz stereo WAV stems to `filesDir/ai_stems/` with 300 MB LRU pruning.
 */
class OnnxVocalSeparator(private val context: Context) {

    enum class PrimaryStem { VOCALS, INSTRUMENTAL }

    data class ModelParams(
        val nFft: Int,
        val hopLength: Int,
        val dimF: Int,
        val dimT: Int,
        val compensate: Double,
        val primaryStem: PrimaryStem,
    )

    data class ModelCatalogItem(
        val id: String,
        val title: String,
        val fileName: String,
        val expectedBytes: Long,
        val releaseUrl: String,
        val defaultParams: ModelParams,
    )

    data class ModelStatus(
        val id: String,
        val title: String,
        val fileName: String,
        val expectedBytes: Long,
        val downloaded: Boolean,
        val fileBytes: Long,
    )

    data class AiCacheStats(
        val cacheBytes: Long,
        val cacheCount: Int,
        val maxCacheBytes: Long,
    )

    data class SeparationResult(
        val ok: Boolean,
        val cancelled: Boolean = false,
        val stemPath: String = "",
        val error: String = "",
        val inferenceMs: Long = 0L,
        val audioDurationMs: Long = 0L,
        val modelId: String = "",
        val modelBytes: Long = 0L,
    )

    data class CustomImportResult(
        val ok: Boolean,
        val cancelled: Boolean = false,
        val fileName: String = "",
        val fileBytes: Long = 0L,
        val dimF: Int = 0,
        val dimT: Int = 0,
        val primaryStem: String = "instrumental",
        val error: String = "",
    )

    private val httpClient = OkHttpClient.Builder()
        .connectTimeout(25, TimeUnit.SECONDS)
        .readTimeout(120, TimeUnit.SECONDS)
        .followRedirects(true)
        .followSslRedirects(true)
        .build()

    private val modelsDir: File by lazy {
        File(context.filesDir, "ai_models").apply { mkdirs() }
    }
    private val stemsDir: File by lazy {
        File(context.filesDir, "ai_stems").apply { mkdirs() }
    }

    private val downloadCancelled = AtomicBoolean(false)
    private val activeDownloadCall = AtomicReference<okhttp3.Call?>(null)
    private val separationCancelled = AtomicBoolean(false)

    private var cachedSessionModelId: String? = null
    private var cachedSession: OrtSession? = null
    private var cachedEnv: OrtEnvironment? = null

    fun modelFile(modelId: String): File {
        val spec = resolveSpec(modelId)
        return File(modelsDir, spec.fileName)
    }

    fun stemFile(trackKey: String, modelId: String): File {
        val safeKey = sanitizeCacheKey(trackKey)
        val cleanModel = resolveSpec(modelId).id
        return File(stemsDir, "${safeKey}_${cleanModel}.wav")
    }

    private fun resolveSpec(modelId: String): ModelCatalogItem {
        return if (modelId == MODEL_CUSTOM_ID) resolveCustomSpec() else findModelSpec(modelId)
    }

    private val customPrefs by lazy {
        context.getSharedPreferences(CUSTOM_PREFS_NAME, Context.MODE_PRIVATE)
    }

    private fun minModelBytes(modelId: String): Long {
        return if (modelId == MODEL_CUSTOM_ID) MIN_CUSTOM_MODEL_BYTES else MIN_VALID_MODEL_BYTES
    }

    private fun resolveCustomSpec(): ModelCatalogItem {
        val displayTitle = customPrefs.getString(KEY_CUSTOM_TITLE, null)?.takeIf { it.isNotBlank() }
            ?: "自定义本地 ONNX 模型"
        val stemRaw = customPrefs.getString(KEY_CUSTOM_STEM, "instrumental") ?: "instrumental"
        val stem = if (stemRaw == "vocals") PrimaryStem.VOCALS else PrimaryStem.INSTRUMENTAL
        return ModelCatalogItem(
            id = MODEL_CUSTOM_ID,
            title = displayTitle,
            fileName = CUSTOM_MODEL_FILE_NAME,
            expectedBytes = 8_000_000L,
            releaseUrl = "",
            defaultParams = ModelParams(
                nFft = 4096,
                hopLength = 1024,
                dimF = 2048,
                dimT = 256,
                compensate = 1.0,
                primaryStem = stem,
            ),
        )
    }

    fun getInstalledModels(): List<ModelStatus> {
        val list = MODEL_CATALOG.map { spec ->
            val f = File(modelsDir, spec.fileName)
            val valid = f.isFile && f.length() > MIN_VALID_MODEL_BYTES
            ModelStatus(
                id = spec.id,
                title = spec.title,
                fileName = spec.fileName,
                expectedBytes = spec.expectedBytes,
                downloaded = valid,
                fileBytes = if (valid) f.length() else 0L,
            )
        }.toMutableList()

        val customFile = File(modelsDir, CUSTOM_MODEL_FILE_NAME)
        if (customFile.isFile && customFile.length() >= MIN_CUSTOM_MODEL_BYTES) {
            val customSpec = resolveCustomSpec()
            list.add(
                ModelStatus(
                    id = customSpec.id,
                    title = customSpec.title,
                    fileName = customSpec.fileName,
                    expectedBytes = customFile.length(),
                    downloaded = true,
                    fileBytes = customFile.length(),
                ),
            )
        }
        return list
    }

    fun hasModel(modelId: String): Boolean {
        val f = modelFile(modelId)
        return f.isFile && f.length() >= minModelBytes(modelId)
    }

    fun importCustomModelFromUri(uri: Uri, originalFileName: String? = null): CustomImportResult {
        val partFile = File(modelsDir, "$CUSTOM_MODEL_FILE_NAME.part")
        val targetFile = File(modelsDir, CUSTOM_MODEL_FILE_NAME)
        var probeSession: OrtSession? = null
        try {
            if (partFile.exists()) partFile.delete()
            context.contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(partFile).use { output ->
                    val buf = ByteArray(65536)
                    var total = 0L
                    while (true) {
                        val n = input.read(buf)
                        if (n <= 0) break
                        total += n
                        if (total > MAX_CUSTOM_MODEL_BYTES) {
                            return CustomImportResult(ok = false, error = "自定义模型文件过大（上限 320 MB）")
                        }
                        output.write(buf, 0, n)
                    }
                    output.flush()
                }
            } ?: return CustomImportResult(ok = false, error = "无法读取所选 ONNX 文件")

            val fileBytes = partFile.length()
            if (fileBytes < MIN_CUSTOM_MODEL_BYTES) {
                return CustomImportResult(ok = false, error = "文件过小或不是有效的 ONNX 模型（需 >= 512 KB）")
            }

            val env = cachedEnv ?: OrtEnvironment.getEnvironment().also { cachedEnv = it }
            val opts = OrtSession.SessionOptions().apply {
                setIntraOpNumThreads(1)
                setInterOpNumThreads(1)
            }
            probeSession = env.createSession(partFile.absolutePath, opts)
            val inputName = probeSession.inputNames.firstOrNull() ?: "input"
            val shape = extractInputShape(probeSession, inputName)
            if (shape == null || shape.size != 4 || (shape[1] > 0L && shape[1] != 4L)) {
                return CustomImportResult(
                    ok = false,
                    error = "模型输入张量不兼容：需 4D 复数谱 [1, 4, dim_f, dim_t]",
                )
            }
            val dimF = shape[2].toInt().let { if (it in 512..4096) it else 2048 }
            val dimT = shape[3].toInt().let { if (it in 64..1024) it else 256 }
            try {
                probeSession.close()
            } catch (_: Exception) {
            }
            probeSession = null

            synchronized(this) {
                if (cachedSessionModelId == MODEL_CUSTOM_ID) {
                    try {
                        cachedSession?.close()
                    } catch (_: Exception) {
                    }
                    cachedSession = null
                    cachedSessionModelId = null
                }
                if (targetFile.exists()) targetFile.delete()
                if (!partFile.renameTo(targetFile)) {
                    partFile.copyTo(targetFile, overwrite = true)
                    partFile.delete()
                }
            }

            // Clear old cached stems generated by any previous custom model
            stemsDir.listFiles()?.forEach { f ->
                if (f.isFile && f.name.endsWith("_${MODEL_CUSTOM_ID}.wav")) {
                    f.delete()
                }
            }

            val cleanName = originalFileName?.trim()?.takeIf { it.isNotEmpty() } ?: CUSTOM_MODEL_FILE_NAME
            val lowerName = cleanName.lowercase()
            val uvrMeta = lookupModelMeta(computeUvrModelHash(targetFile))
            val primaryStem = when {
                uvrMeta != null -> if (uvrMeta.primaryStem == PrimaryStem.VOCALS) "vocals" else "instrumental"
                (lowerName.contains("vocal") || lowerName.contains("kara")) && !lowerName.contains("inst") -> "vocals"
                else -> "instrumental"
            }
            val mbText = String.format(java.util.Locale.US, "%.1f MB", fileBytes / (1024.0 * 1024.0))
            val title = "自定义 · ${cleanName.removeSuffix(".onnx").take(26)} ($mbText)"
            customPrefs.edit()
                .putString(KEY_CUSTOM_TITLE, title)
                .putString(KEY_CUSTOM_STEM, primaryStem)
                .apply()

            return CustomImportResult(
                ok = true,
                cancelled = false,
                fileName = cleanName,
                fileBytes = fileBytes,
                dimF = dimF,
                dimT = dimT,
                primaryStem = primaryStem,
            )
        } catch (err: Exception) {
            return CustomImportResult(
                ok = false,
                error = "ONNX 模型解析失败：${err.message ?: "请检查算子兼容性"}",
            )
        } finally {
            try {
                probeSession?.close()
            } catch (_: Exception) {
            }
            if (partFile.exists()) partFile.delete()
        }
    }

    fun hasCachedStem(trackKey: String, modelId: String): Boolean {
        if (trackKey.isBlank()) return false
        val f = stemFile(trackKey, modelId)
        return f.isFile && f.length() > 44L
    }

    fun touchStemIfPresent(trackKey: String, modelId: String): String? {
        if (trackKey.isBlank()) return null
        val f = stemFile(trackKey, modelId)
        if (!f.isFile || f.length() <= 44L) return null
        f.setLastModified(System.currentTimeMillis())
        return f.absolutePath
    }

    fun getCacheStats(): AiCacheStats {
        val files = stemsDir.listFiles()?.filter { it.isFile && it.name.endsWith(".wav") } ?: emptyList()
        val total = files.sumOf { it.length() }
        return AiCacheStats(
            cacheBytes = total,
            cacheCount = files.size,
            maxCacheBytes = MAX_STEM_CACHE_BYTES,
        )
    }

    fun clearStemCache(): Boolean {
        val files = stemsDir.listFiles() ?: return true
        var ok = true
        for (f in files) {
            if (f.isFile && !f.delete()) ok = false
        }
        return ok
    }

    fun deleteModel(modelId: String): Boolean {
        if (cachedSessionModelId == modelId) {
            try {
                cachedSession?.close()
            } catch (_: Exception) {
            }
            cachedSession = null
            cachedSessionModelId = null
        }
        val f = modelFile(modelId)
        val tmp = File(modelsDir, "${f.name}.tmp")
        if (tmp.exists()) tmp.delete()
        if (modelId == MODEL_CUSTOM_ID) {
            customPrefs.edit().clear().apply()
            stemsDir.listFiles()?.forEach { stem ->
                if (stem.isFile && stem.name.endsWith("_${MODEL_CUSTOM_ID}.wav")) {
                    stem.delete()
                }
            }
        }
        return !f.exists() || f.delete()
    }

    fun cancelModelDownload() {
        downloadCancelled.set(true)
        try {
            activeDownloadCall.get()?.cancel()
        } catch (_: Exception) {
        }
    }

    fun cancelSeparation() {
        separationCancelled.set(true)
    }

    fun downloadModel(
        modelId: String,
        extraMirrors: List<String> = emptyList(),
        onProgress: (progressPct: Int, receivedBytes: Long, totalBytes: Long, speedBytesPerSec: Long, stage: String) -> Unit,
    ): Result<File> {
        val spec = findModelSpec(modelId)
        val target = File(modelsDir, spec.fileName)
        if (target.isFile && target.length() > MIN_VALID_MODEL_BYTES) {
            onProgress(100, target.length(), target.length(), 0L, "ready")
            return Result.success(target)
        }

        downloadCancelled.set(false)
        val tmp = File(modelsDir, "${spec.fileName}.tmp")
        val candidates = buildMirrorCandidates(spec.releaseUrl, extraMirrors)
        var lastError = "下载失败"

        for (url in candidates) {
            if (downloadCancelled.get()) {
                if (tmp.exists()) tmp.delete()
                return Result.failure(IllegalStateException("已取消模型下载"))
            }
            try {
                if (tmp.exists()) tmp.delete()
                val req = Request.Builder()
                    .url(url)
                    .header("Accept-Encoding", "identity")
                    .header("User-Agent", "MELUNE-Android/2.7.1")
                    .build()
                val call = httpClient.newCall(req)
                activeDownloadCall.set(call)
                call.execute().use { resp ->
                    if (!resp.isSuccessful) {
                        lastError = "HTTP ${resp.code}"
                        return@use
                    }
                    val body = resp.body ?: run {
                        lastError = "空响应体"
                        return@use
                    }
                    val reportedLen = body.contentLength()
                    val totalBytes = if (reportedLen > 0L) reportedLen else spec.expectedBytes
                    var received = 0L
                    var lastEmitAt = 0L
                    var lastEmitBytes = 0L
                    val buf = ByteArray(65536)

                    body.byteStream().use { input ->
                        FileOutputStream(tmp).use { fos ->
                            while (true) {
                                if (downloadCancelled.get()) {
                                    throw InterruptedException("已取消模型下载")
                                }
                                val read = input.read(buf)
                                if (read == -1) break
                                fos.write(buf, 0, read)
                                received += read
                                val now = System.currentTimeMillis()
                                if (now - lastEmitAt >= 180L || received >= totalBytes) {
                                    val dt = max(1L, now - lastEmitAt)
                                    val speed = ((received - lastEmitBytes) * 1000L) / dt
                                    lastEmitAt = now
                                    lastEmitBytes = received
                                    val pct = if (totalBytes > 0L) {
                                        ((received * 100L) / totalBytes).toInt().coerceIn(0, 99)
                                    } else {
                                        0
                                    }
                                    onProgress(pct, received, totalBytes, speed, "downloading")
                                }
                            }
                        }
                    }

                    if (tmp.length() < MIN_VALID_MODEL_BYTES) {
                        lastError = "下载文件不完整 (${tmp.length()} bytes)"
                        tmp.delete()
                        return@use
                    }
                    if (target.exists()) target.delete()
                    if (!tmp.renameTo(target)) {
                        tmp.copyTo(target, overwrite = true)
                        tmp.delete()
                    }
                    onProgress(100, target.length(), target.length(), 0L, "ready")
                    return Result.success(target)
                }
            } catch (err: Exception) {
                lastError = err.message ?: "网络异常"
                if (tmp.exists()) tmp.delete()
                if (downloadCancelled.get()) {
                    return Result.failure(IllegalStateException("已取消模型下载"))
                }
            } finally {
                activeDownloadCall.set(null)
            }
        }
        return Result.failure(IllegalStateException(lastError))
    }

    @OptIn(UnstableApi::class)
    fun separateTrackToWav(
        trackKey: String,
        sourceUrl: String,
        headers: Map<String, String>,
        modelId: String,
        cacheKey: String? = null,
        audioCache: SimpleCache? = null,
        onProgress: (pct: Int, stage: String) -> Unit,
    ): SeparationResult {
        val spec = resolveSpec(modelId)
        val modelPath = File(modelsDir, spec.fileName)
        if (!modelPath.isFile || modelPath.length() < minModelBytes(spec.id)) {
            return SeparationResult(ok = false, error = "AI 伴奏模型尚未下载")
        }

        val targetWav = stemFile(trackKey, spec.id)
        if (targetWav.isFile && targetWav.length() > 44L) {
            targetWav.setLastModified(System.currentTimeMillis())
            onProgress(100, "cached")
            return SeparationResult(
                ok = true,
                stemPath = targetWav.absolutePath,
                modelId = spec.id,
                modelBytes = modelPath.length(),
            )
        }

        separationCancelled.set(false)
        var tempSourceFile: File? = null
        var tempPcmFile: File? = null
        val tempWav = File(stemsDir, "${targetWav.name}.tmp")

        try {
            onProgress(2, "preparing")
            val localSource = resolveOrFetchLocalAudio(
                sourceUrl = sourceUrl,
                headers = headers,
                cacheKey = cacheKey,
                audioCache = audioCache,
            ) { dlFile ->
                tempSourceFile = dlFile
            } ?: return SeparationResult(
                ok = false,
                cancelled = separationCancelled.get(),
                error = if (separationCancelled.get()) "已取消分离" else "无法读取当前曲目音频源",
            )

            if (separationCancelled.get()) {
                return SeparationResult(ok = false, cancelled = true, error = "已取消分离")
            }

            onProgress(6, "decoding")
            val pcmFile = File.createTempFile("melune_ai_pcm_", ".raw", context.cacheDir)
            tempPcmFile = pcmFile
            val totalFrames = decodeAudioToTempPcm44kStereo(localSource, pcmFile, separationCancelled)
            if (separationCancelled.get()) {
                return SeparationResult(ok = false, cancelled = true, error = "已取消分离")
            }
            if (totalFrames < 4096L) {
                return SeparationResult(ok = false, error = "音频解码失败或时长过短，无法进行 AI 分离")
            }
            // Release compressed source temp early before loading ONNX session
            tempSourceFile?.let {
                try {
                    it.delete()
                } catch (_: Exception) {
                }
                tempSourceFile = null
            }

            onProgress(14, "loading_model")
            val (env, session) = getOrCreateSession(spec.id, modelPath)
            val md5 = computeUvrModelHash(modelPath)
            val inputNodeName = session.inputNames.firstOrNull() ?: "input"
            val outputNodeName = session.outputNames.firstOrNull() ?: "output"
            val inputShape = extractInputShape(session, inputNodeName)
            val params = resolveModelParams(md5, spec, inputShape)

            if (tempWav.exists()) tempWav.delete()
            val inferStartNs = System.nanoTime()
            val ok = runChunkedMdxInferenceStreaming(
                env = env,
                session = session,
                inputName = inputNodeName,
                outputName = outputNodeName,
                params = params,
                pcmFile = pcmFile,
                totalFrames = totalFrames,
                wavOutFile = tempWav,
                cancelled = separationCancelled,
            ) { fraction ->
                val pct = 16 + (fraction * 80.0).roundToInt().coerceIn(0, 80)
                onProgress(pct, "separating")
            }
            val inferenceMs = ((System.nanoTime() - inferStartNs) / 1_000_000L).coerceAtLeast(1L)
            val audioDurationMs = ((totalFrames * 1000L) / TARGET_SAMPLE_RATE.toLong()).coerceAtLeast(1L)

            if (!ok) {
                return SeparationResult(
                    ok = false,
                    cancelled = true,
                    error = "已取消分离",
                )
            }

            onProgress(98, "saving")
            if (targetWav.exists()) targetWav.delete()
            if (!tempWav.renameTo(targetWav)) {
                tempWav.copyTo(targetWav, overwrite = true)
                tempWav.delete()
            }
            pruneStemCache(stemsDir, MAX_STEM_CACHE_BYTES, keepFile = targetWav)
            onProgress(100, "done")
            return SeparationResult(
                ok = true,
                stemPath = targetWav.absolutePath,
                inferenceMs = inferenceMs,
                audioDurationMs = audioDurationMs,
                modelId = spec.id,
                modelBytes = modelPath.length(),
            )
        } catch (oom: OutOfMemoryError) {
            return SeparationResult(
                ok = false,
                cancelled = false,
                error = "内存不足，建议先使用 28.3 MB 极速模型或更轻量自研模型",
            )
        } catch (err: Throwable) {
            return SeparationResult(
                ok = false,
                cancelled = separationCancelled.get(),
                error = err.message ?: "AI 分离处理失败",
            )
        } finally {
            releaseCachedSession()
            if (tempWav.exists()) tempWav.delete()
            try {
                tempPcmFile?.delete()
            } catch (_: Exception) {
            }
            try {
                tempSourceFile?.delete()
            } catch (_: Exception) {
            }
        }
    }

    @Synchronized
    private fun releaseCachedSession() {
        try {
            cachedSession?.close()
        } catch (_: Exception) {
        }
        cachedSession = null
        cachedSessionModelId = null
    }

    @Synchronized
    private fun getOrCreateSession(modelId: String, file: File): Pair<OrtEnvironment, OrtSession> {
        val existingEnv = cachedEnv ?: OrtEnvironment.getEnvironment().also { cachedEnv = it }
        val existingSession = cachedSession
        if (existingSession != null && cachedSessionModelId == modelId) {
            return existingEnv to existingSession
        }
        releaseCachedSession()
        val opts = OrtSession.SessionOptions().apply {
            val threads = Runtime.getRuntime().availableProcessors().coerceIn(2, 3)
            setIntraOpNumThreads(threads)
            setInterOpNumThreads(1)
            setOptimizationLevel(OrtSession.SessionOptions.OptLevel.BASIC_OPT)
            // Keep Android RSS bounded so OEM LMK never kills audio playback during AI separation
            setMemoryPatternOptimization(false)
            setCPUArenaAllocator(false)
            try {
                addXnnpack(mapOf("intra_op_num_threads" to threads.toString()))
            } catch (_: Throwable) {
            }
        }
        val session = existingEnv.createSession(file.absolutePath, opts)
        cachedSession = session
        cachedSessionModelId = modelId
        return existingEnv to session
    }

    private fun extractInputShape(session: OrtSession, inputName: String): LongArray? {
        return try {
            val info = session.inputInfo[inputName]?.info
            if (info is ai.onnxruntime.TensorInfo) info.shape else null
        } catch (_: Exception) {
            null
        }
    }

    private fun runChunkedMdxInferenceStreaming(
        env: OrtEnvironment,
        session: OrtSession,
        inputName: String,
        outputName: String,
        params: ModelParams,
        pcmFile: File,
        totalFrames: Long,
        wavOutFile: File,
        cancelled: AtomicBoolean,
        onChunkProgress: (Double) -> Unit,
    ): Boolean {
        val nFft = params.nFft
        val hop = params.hopLength
        val dimF = params.dimF
        val dimT = params.dimT
        val nBins = nFft / 2 + 1
        val trim = nFft / 2
        val rawChunkSamples = dimT * hop
        val chunkMargin = 2 * hop
        val stepSamples = max(hop * 4, rawChunkSamples - 2 * chunkMargin)
        val overlapLen = (rawChunkSamples - stepSamples).coerceAtLeast(0)

        val fft = MixedRadixFft(nFft)
        val hann = MixedRadixFft.periodicHannWindow(nFft)

        val readSpanFrames = (dimT - 1) * hop + nFft
        val pcmChunkL = FloatArray(readSpanFrames)
        val pcmChunkR = FloatArray(readSpanFrames)
        val pcmRawBytes = ByteArray(readSpanFrames * 4)

        val bufL = DoubleArray(nFft)
        val imBufL = DoubleArray(nFft)
        val bufR = DoubleArray(nFft)
        val imBufR = DoubleArray(nFft)
        val tensorCount = 4 * dimF * dimT
        val inputFloats = FloatArray(tensorCount)
        val planeStride = dimF * dimT
        val specMixLRe = DoubleArray(nBins * dimT)
        val specMixLIm = DoubleArray(nBins * dimT)
        val specMixRRe = DoubleArray(nBins * dimT)
        val specMixRIm = DoubleArray(nBins * dimT)
        val chunkOutL = DoubleArray(rawChunkSamples)
        val chunkOutR = DoubleArray(rawChunkSamples)
        val chunkWinNorm = DoubleArray(rawChunkSamples)

        // Small OLA tail buffer carried across chunk boundaries (only 4*hop samples ≈ 48 KB)
        val overlapL = FloatArray(max(1, overlapLen))
        val overlapR = FloatArray(max(1, overlapLen))
        val overlapW = FloatArray(max(1, overlapLen))

        val chunkFade = FloatArray(rawChunkSamples) { i ->
            when {
                i < chunkMargin -> (0.5 * (1.0 - cos(PI * i.toDouble() / chunkMargin.toDouble()))).toFloat()
                i >= rawChunkSamples - chunkMargin -> {
                    val tailIdx = rawChunkSamples - 1 - i
                    (0.5 * (1.0 - cos(PI * tailIdx.toDouble() / chunkMargin.toDouble()))).toFloat()
                }
                else -> 1.0f
            }
        }

        val numChunks = max(1L, (totalFrames + stepSamples - 1L) / stepSamples.toLong())
        var chunkIdx = 0L
        var chunkStart = 0L
        var emittedFrames = 0L
        val writeChunkBuf = ByteBuffer.allocate(16384 * 4).order(ByteOrder.LITTLE_ENDIAN)

        BufferedOutputStream(FileOutputStream(wavOutFile), 65536).use { wavOut ->
            wavOut.write(buildStereoWavHeader(totalFrames, TARGET_SAMPLE_RATE))

            RandomAccessFile(pcmFile, "r").use { pcmRaf ->
                while (chunkStart < totalFrames) {
                    if (cancelled.get()) return false

                    // 1. Read single chunk PCM window from disk (~1 MB) instead of keeping whole song in heap
                    pcmChunkL.fill(0f)
                    pcmChunkR.fill(0f)
                    val minReadFrame = chunkStart - trim
                    val maxReadFrame = chunkStart + readSpanFrames.toLong() - trim
                    val clampedStart = max(0L, minReadFrame)
                    val clampedEnd = min(totalFrames, maxReadFrame)
                    if (clampedEnd > clampedStart) {
                        val framesToRead = (clampedEnd - clampedStart).toInt()
                        val bytesToRead = framesToRead * 4
                        pcmRaf.seek(clampedStart * 4L)
                        var bytesRead = 0
                        while (bytesRead < bytesToRead) {
                            val r = pcmRaf.read(pcmRawBytes, bytesRead, bytesToRead - bytesRead)
                            if (r <= 0) break
                            bytesRead += r
                        }
                        val validReadFrames = bytesRead / 4
                        val dstOffset = (clampedStart - minReadFrame).toInt()
                        val rawView = ByteBuffer.wrap(pcmRawBytes, 0, validReadFrames * 4).order(ByteOrder.LITTLE_ENDIAN)
                        for (i in 0 until validReadFrames) {
                            val dst = dstOffset + i
                            pcmChunkL[dst] = rawView.getShort().toFloat() / 32768.0f
                            pcmChunkR[dst] = rawView.getShort().toFloat() / 32768.0f
                        }
                    }

                    // 2. Compute chunk STFT tensor [1, 4, dimF, dimT]
                    for (t in 0 until dimT) {
                        val srcBase = t * hop
                        for (i in 0 until nFft) {
                            val w = hann[i]
                            val srcIdx = srcBase + i
                            bufL[i] = pcmChunkL[srcIdx].toDouble() * w
                            bufR[i] = pcmChunkR[srcIdx].toDouble() * w
                            imBufL[i] = 0.0
                            imBufR[i] = 0.0
                        }
                        fft.forward(bufL, imBufL)
                        fft.forward(bufR, imBufR)

                        for (f in 0 until nBins) {
                            val specIdx = f * dimT + t
                            specMixLRe[specIdx] = bufL[f]
                            specMixLIm[specIdx] = imBufL[f]
                            specMixRRe[specIdx] = bufR[f]
                            specMixRIm[specIdx] = imBufR[f]
                            if (f < dimF) {
                                inputFloats[specIdx] = bufL[f].toFloat()
                                inputFloats[planeStride + specIdx] = imBufL[f].toFloat()
                                inputFloats[2 * planeStride + specIdx] = bufR[f].toFloat()
                                inputFloats[3 * planeStride + specIdx] = imBufR[f].toFloat()
                            }
                        }
                    }

                    if (cancelled.get()) return false

                    // 3. Run ONNX Runtime chunk inference
                    val shape = longArrayOf(1L, 4L, dimF.toLong(), dimT.toLong())
                    val outFloats = OnnxTensor.createTensor(env, FloatBuffer.wrap(inputFloats), shape).use { inTensor ->
                        session.run(mapOf(inputName to inTensor), setOf(outputName)).use { result ->
                            val outVal = result[outputName].orElse(null) as? OnnxTensor
                                ?: throw IllegalStateException("ONNX 输出张量缺失")
                            val fb = outVal.floatBuffer
                            val arr = FloatArray(fb.remaining())
                            fb.get(arr)
                            arr
                        }
                    }

                    if (cancelled.get()) return false

                    chunkOutL.fill(0.0)
                    chunkOutR.fill(0.0)
                    chunkWinNorm.fill(0.0)
                    val comp = params.compensate
                    val isVocalPrimary = params.primaryStem == PrimaryStem.VOCALS

                    // 4. iSTFT chunk reconstruction
                    for (t in 0 until dimT) {
                        bufL.fill(0.0)
                        imBufL.fill(0.0)
                        bufR.fill(0.0)
                        imBufR.fill(0.0)

                        for (f in 0 until nBins) {
                            val specIdx = f * dimT + t
                            val mixLR = specMixLRe[specIdx]
                            val mixLI = specMixLIm[specIdx]
                            val mixRR = specMixRRe[specIdx]
                            val mixRI = specMixRIm[specIdx]

                            val instLR: Double
                            val instLI: Double
                            val instRR: Double
                            val instRI: Double

                            if (f < dimF) {
                                val predLR = outFloats[specIdx].toDouble()
                                val predLI = outFloats[planeStride + specIdx].toDouble()
                                val predRR = outFloats[2 * planeStride + specIdx].toDouble()
                                val predRI = outFloats[3 * planeStride + specIdx].toDouble()

                                if (isVocalPrimary) {
                                    instLR = mixLR - predLR * comp
                                    instLI = mixLI - predLI * comp
                                    instRR = mixRR - predRR * comp
                                    instRI = mixRI - predRI * comp
                                } else {
                                    instLR = predLR * comp
                                    instLI = predLI * comp
                                    instRR = predRR * comp
                                    instRI = predRI * comp
                                }
                            } else {
                                val highAtten = if (isVocalPrimary) 0.92 else 0.65
                                instLR = mixLR * highAtten
                                instLI = mixLI * highAtten
                                instRR = mixRR * highAtten
                                instRI = mixRI * highAtten
                            }

                            bufL[f] = instLR
                            imBufL[f] = instLI
                            bufR[f] = instRR
                            imBufR[f] = instRI
                            if (f in 1 until (nFft / 2)) {
                                val conj = nFft - f
                                bufL[conj] = instLR
                                imBufL[conj] = -instLI
                                bufR[conj] = instRR
                                imBufR[conj] = -instRI
                            }
                        }
                        imBufL[0] = 0.0
                        imBufR[0] = 0.0
                        if (nFft % 2 == 0) {
                            imBufL[nFft / 2] = 0.0
                            imBufR[nFft / 2] = 0.0
                        }

                        fft.inverse(bufL, imBufL)
                        fft.inverse(bufR, imBufR)

                        val centerOffset = t * hop
                        for (i in 0 until nFft) {
                            val localIdx = centerOffset - trim + i
                            if (localIdx in 0 until rawChunkSamples) {
                                val w = hann[i]
                                chunkOutL[localIdx] += bufL[i] * w
                                chunkOutR[localIdx] += bufR[i] * w
                                chunkWinNorm[localIdx] += w * w
                            }
                        }
                    }

                    // 5. Stream finalized step frames directly to WAV & carry overlap tail to next chunk
                    val nextChunkStart = chunkStart + stepSamples.toLong()
                    val isLastChunk = nextChunkStart >= totalFrames
                    val validChunkLen = min(rawChunkSamples.toLong(), totalFrames - chunkStart).toInt()
                    val finalizeCount = if (isLastChunk) validChunkLen else min(stepSamples, validChunkLen)

                    var cursor = 0
                    while (cursor < finalizeCount) {
                        writeChunkBuf.clear()
                        val batchEnd = min(finalizeCount, cursor + 16384)
                        for (i in cursor until batchEnd) {
                            val norm = chunkWinNorm[i]
                            var sL = if (norm > 1e-6) (chunkOutL[i] / norm).toFloat() else 0f
                            var sR = if (norm > 1e-6) (chunkOutR[i] / norm).toFloat() else 0f
                            val globalPos = chunkStart + i
                            var w = if (chunkIdx == 0L && i < chunkMargin) {
                                1.0f
                            } else if (globalPos >= totalFrames - chunkMargin) {
                                1.0f
                            } else {
                                chunkFade[i]
                            }
                            var accL = sL * w
                            var accR = sR * w
                            if (chunkIdx > 0L && i < overlapLen) {
                                accL += overlapL[i]
                                accR += overlapR[i]
                                w += overlapW[i]
                            }
                            val finalL = if (w > 1e-5f) (accL / w).coerceIn(-0.995f, 0.995f) else 0f
                            val finalR = if (w > 1e-5f) (accR / w).coerceIn(-0.995f, 0.995f) else 0f
                            writeChunkBuf.putShort((finalL * 32767.0f).roundToInt().coerceIn(-32768, 32767).toShort())
                            writeChunkBuf.putShort((finalR * 32767.0f).roundToInt().coerceIn(-32768, 32767).toShort())
                        }
                        wavOut.write(writeChunkBuf.array(), 0, writeChunkBuf.position())
                        cursor = batchEnd
                    }
                    emittedFrames += finalizeCount.toLong()

                    if (!isLastChunk && overlapLen > 0) {
                        for (j in 0 until overlapLen) {
                            val i = stepSamples + j
                            if (i < rawChunkSamples) {
                                val norm = chunkWinNorm[i]
                                val sL = if (norm > 1e-6) (chunkOutL[i] / norm).toFloat() else 0f
                                val sR = if (norm > 1e-6) (chunkOutR[i] / norm).toFloat() else 0f
                                val globalPos = chunkStart + i
                                var w = if (globalPos >= totalFrames - chunkMargin) 1.0f else chunkFade[i]
                                var accL = sL * w
                                var accR = sR * w
                                if (chunkIdx > 0L && i < overlapLen) {
                                    accL += overlapL[i]
                                    accR += overlapR[i]
                                    w += overlapW[i]
                                }
                                overlapL[j] = accL
                                overlapR[j] = accR
                                overlapW[j] = w
                            } else {
                                overlapL[j] = 0f
                                overlapR[j] = 0f
                                overlapW[j] = 0f
                            }
                        }
                    }

                    chunkIdx++
                    onChunkProgress(min(1.0, chunkIdx.toDouble() / numChunks.toDouble()))
                    chunkStart = nextChunkStart
                }
            }
            wavOut.flush()
        }

        patchWavHeaderSizes(wavOutFile, emittedFrames)
        return true
    }

    @OptIn(UnstableApi::class)
    private fun resolveOrFetchLocalAudio(
        sourceUrl: String,
        headers: Map<String, String>,
        cacheKey: String? = null,
        audioCache: SimpleCache? = null,
        registerTemp: (File) -> Unit,
    ): String? {
        if (sourceUrl.isBlank()) return null
        if (sourceUrl.startsWith("/") || sourceUrl.startsWith("file://") || sourceUrl.startsWith("content://")) {
            return sourceUrl
        }

        // Reuse Media3 SimpleCache when the full track is already cached locally (zero repeat download!)
        val cleanCacheKey = cacheKey?.trim().orEmpty()
        if (audioCache != null && cleanCacheKey.isNotEmpty()) {
            try {
                val contentLen = ContentMetadata.getContentLength(audioCache.getContentMetadata(cleanCacheKey))
                val cachedBytes = if (contentLen > 1024L) audioCache.getCachedBytes(cleanCacheKey, 0L, contentLen) else 0L
                if (contentLen > 1024L && cachedBytes >= contentLen) {
                    val tmpCached = File.createTempFile("melune_ai_cache_", ".audio", context.cacheDir)
                    registerTemp(tmpCached)
                    val cacheDs = CacheDataSource.Factory()
                        .setCache(audioCache)
                        .setUpstreamDataSourceFactory(null)
                        .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
                        .createDataSource()
                    try {
                        val spec = DataSpec.Builder()
                            .setUri(Uri.parse(sourceUrl))
                            .setKey(cleanCacheKey)
                            .setPosition(0L)
                            .build()
                        cacheDs.open(spec)
                        val buf = ByteArray(65536)
                        FileOutputStream(tmpCached).use { out ->
                            while (!separationCancelled.get()) {
                                val r = cacheDs.read(buf, 0, buf.size)
                                if (r <= 0) break
                                out.write(buf, 0, r)
                            }
                        }
                        if (tmpCached.length() >= contentLen * 95L / 100L) {
                            return tmpCached.absolutePath
                        }
                    } finally {
                        try {
                            cacheDs.close()
                        } catch (_: Exception) {
                        }
                    }
                }
            } catch (_: Exception) {
            }
        }

        // Download HTTP stream directly to temp cache
        val tmpAudio = File.createTempFile("melune_ai_src_", ".audio", context.cacheDir)
        registerTemp(tmpAudio)
        val reqBuilder = Request.Builder().url(sourceUrl)
        for ((k, v) in headers) {
            if (k.isNotBlank() && v.isNotBlank()) {
                reqBuilder.header(k, v)
            }
        }
        if (headers.keys.none { it.equals("User-Agent", ignoreCase = true) }) {
            reqBuilder.header("User-Agent", "MELUNE-Android/2.7.1")
        }
        val call = httpClient.newCall(reqBuilder.build())
        call.execute().use { resp ->
            if (!resp.isSuccessful) return null
            val body = resp.body ?: return null
            val buf = ByteArray(65536)
            body.byteStream().use { inp ->
                FileOutputStream(tmpAudio).use { out ->
                    while (true) {
                        if (separationCancelled.get()) return null
                        val r = inp.read(buf)
                        if (r == -1) break
                        out.write(buf, 0, r)
                    }
                }
            }
        }
        return if (tmpAudio.length() > 1024L) tmpAudio.absolutePath else null
    }

    private fun decodeAudioToTempPcm44kStereo(
        source: String,
        pcmOutFile: File,
        cancelled: AtomicBoolean,
    ): Long {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            if (source.startsWith("content://")) {
                extractor.setDataSource(context, Uri.parse(source), null)
            } else if (source.startsWith("file://")) {
                extractor.setDataSource(Uri.parse(source).path ?: source.removePrefix("file://"))
            } else {
                extractor.setDataSource(source)
            }

            var audioTrackIndex = -1
            var trackFormat: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val fmt = extractor.getTrackFormat(i)
                val mime = fmt.getString(MediaFormat.KEY_MIME) ?: ""
                if (mime.startsWith("audio/")) {
                    audioTrackIndex = i
                    trackFormat = fmt
                    break
                }
            }
            if (audioTrackIndex < 0 || trackFormat == null) return 0L

            extractor.selectTrack(audioTrackIndex)
            val mime = trackFormat.getString(MediaFormat.KEY_MIME) ?: return 0L
            codec = MediaCodec.createDecoderByType(mime)
            codec.configure(trackFormat, null, null, 0)
            codec.start()

            var sampleRate = if (trackFormat.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                trackFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            } else {
                TARGET_SAMPLE_RATE
            }
            var channelCount = if (trackFormat.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                trackFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
            } else {
                2
            }
            var pcmEncoding = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
                trackFormat.containsKey(MediaFormat.KEY_PCM_ENCODING)
            ) {
                trackFormat.getInteger(MediaFormat.KEY_PCM_ENCODING)
            } else {
                AudioFormat.ENCODING_PCM_16BIT
            }

            var totalFramesOut = 0L
            var hasPrevSample = false
            var prevL = 0f
            var prevR = 0f
            var resampFrac = 0.0
            var tmpInL = FloatArray(8192)
            var tmpInR = FloatArray(8192)
            val ioBuf = ByteBuffer.allocate(16384 * 4).order(ByteOrder.LITTLE_ENDIAN)

            BufferedOutputStream(FileOutputStream(pcmOutFile), 65536).use { out ->
                val info = MediaCodec.BufferInfo()
                var sawInputEos = false
                var sawOutputEos = false

                while (!sawOutputEos && !cancelled.get()) {
                    if (!sawInputEos) {
                        val inIdx = codec.dequeueInputBuffer(10_000L)
                        if (inIdx >= 0) {
                            val inBuf = codec.getInputBuffer(inIdx)
                            val sampleSize = if (inBuf != null) extractor.readSampleData(inBuf, 0) else -1
                            if (sampleSize < 0) {
                                codec.queueInputBuffer(inIdx, 0, 0, 0L, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                                sawInputEos = true
                            } else {
                                codec.queueInputBuffer(inIdx, 0, sampleSize, extractor.sampleTime, 0)
                                extractor.advance()
                            }
                        }
                    }

                    val outIdx = codec.dequeueOutputBuffer(info, 10_000L)
                    when {
                        outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                            val outFmt = codec.outputFormat
                            if (outFmt.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                                sampleRate = outFmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                            }
                            if (outFmt.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                                channelCount = outFmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
                            }
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
                                outFmt.containsKey(MediaFormat.KEY_PCM_ENCODING)
                            ) {
                                pcmEncoding = outFmt.getInteger(MediaFormat.KEY_PCM_ENCODING)
                            }
                        }
                        outIdx >= 0 -> {
                            val outBuf = codec.getOutputBuffer(outIdx)
                            if (outBuf != null && info.size > 0) {
                                outBuf.position(info.offset)
                                outBuf.limit(info.offset + info.size)
                                outBuf.order(ByteOrder.LITTLE_ENDIAN)
                                val isPcmFloat = pcmEncoding == AudioFormat.ENCODING_PCM_FLOAT
                                val isPcm24 = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                                    pcmEncoding == AudioFormat.ENCODING_PCM_24BIT_PACKED
                                val isPcm32 = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                                    pcmEncoding == AudioFormat.ENCODING_PCM_32BIT
                                val bytesPerSample = when {
                                    isPcmFloat || isPcm32 -> 4
                                    isPcm24 -> 3
                                    else -> 2
                                }
                                val decodedFrames = info.size / (bytesPerSample * channelCount)
                                if (decodedFrames > tmpInL.size) {
                                    tmpInL = FloatArray(decodedFrames)
                                    tmpInR = FloatArray(decodedFrames)
                                }
                                when {
                                    isPcmFloat -> {
                                        for (f in 0 until decodedFrames) {
                                            val c0 = outBuf.getFloat()
                                            val c1 = if (channelCount > 1) outBuf.getFloat() else c0
                                            for (extra in 2 until channelCount) outBuf.getFloat()
                                            tmpInL[f] = c0
                                            tmpInR[f] = c1
                                        }
                                    }
                                    isPcm24 -> {
                                        for (f in 0 until decodedFrames) {
                                            val c0 = readPcm24Float(outBuf)
                                            val c1 = if (channelCount > 1) readPcm24Float(outBuf) else c0
                                            for (extra in 2 until channelCount) readPcm24Float(outBuf)
                                            tmpInL[f] = c0
                                            tmpInR[f] = c1
                                        }
                                    }
                                    isPcm32 -> {
                                        for (f in 0 until decodedFrames) {
                                            val c0 = outBuf.getInt().toFloat() / 2147483648.0f
                                            val c1 = if (channelCount > 1) outBuf.getInt().toFloat() / 2147483648.0f else c0
                                            for (extra in 2 until channelCount) outBuf.getInt()
                                            tmpInL[f] = c0
                                            tmpInR[f] = c1
                                        }
                                    }
                                    else -> {
                                        for (f in 0 until decodedFrames) {
                                            val c0 = outBuf.getShort().toFloat() / 32768.0f
                                            val c1 = if (channelCount > 1) outBuf.getShort().toFloat() / 32768.0f else c0
                                            for (extra in 2 until channelCount) outBuf.getShort()
                                            tmpInL[f] = c0
                                            tmpInR[f] = c1
                                        }
                                    }
                                }

                                if (decodedFrames > 0) {
                                    if (sampleRate == TARGET_SAMPLE_RATE) {
                                        var idx = 0
                                        while (idx < decodedFrames) {
                                            ioBuf.clear()
                                            val end = min(decodedFrames, idx + 16384)
                                            for (f in idx until end) {
                                                val sL = (tmpInL[f] * 32767.0f).roundToInt().coerceIn(-32768, 32767)
                                                val sR = (tmpInR[f] * 32767.0f).roundToInt().coerceIn(-32768, 32767)
                                                ioBuf.putShort(sL.toShort())
                                                ioBuf.putShort(sR.toShort())
                                            }
                                            out.write(ioBuf.array(), 0, ioBuf.position())
                                            totalFramesOut += (end - idx).toLong()
                                            idx = end
                                        }
                                    } else {
                                        // Streaming linear interpolation from srcRate -> 44100 Hz
                                        val step = sampleRate.toDouble() / TARGET_SAMPLE_RATE.toDouble()
                                        var pos = if (hasPrevSample) resampFrac else 0.0
                                        ioBuf.clear()
                                        while (pos < decodedFrames - 1.0) {
                                            val i0 = pos.toInt()
                                            val frac = (pos - i0).toFloat()
                                            val s0L = if (i0 < 0 && hasPrevSample) prevL else tmpInL[max(0, i0)]
                                            val s0R = if (i0 < 0 && hasPrevSample) prevR else tmpInR[max(0, i0)]
                                            val s1L = tmpInL[min(decodedFrames - 1, i0 + 1)]
                                            val s1R = tmpInR[min(decodedFrames - 1, i0 + 1)]
                                            val outL = s0L + (s1L - s0L) * frac
                                            val outR = s0R + (s1R - s0R) * frac
                                            ioBuf.putShort((outL * 32767.0f).roundToInt().coerceIn(-32768, 32767).toShort())
                                            ioBuf.putShort((outR * 32767.0f).roundToInt().coerceIn(-32768, 32767).toShort())
                                            totalFramesOut++
                                            if (ioBuf.position() >= ioBuf.capacity() - 4) {
                                                out.write(ioBuf.array(), 0, ioBuf.position())
                                                ioBuf.clear()
                                            }
                                            pos += step
                                        }
                                        if (ioBuf.position() > 0) {
                                            out.write(ioBuf.array(), 0, ioBuf.position())
                                        }
                                        prevL = tmpInL[decodedFrames - 1]
                                        prevR = tmpInR[decodedFrames - 1]
                                        hasPrevSample = true
                                        resampFrac = pos - decodedFrames
                                    }
                                }
                            }
                            codec.releaseOutputBuffer(outIdx, false)
                            if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                                sawOutputEos = true
                            }
                        }
                    }
                }
                out.flush()
            }
            return if (cancelled.get()) 0L else totalFramesOut
        } catch (_: Throwable) {
            return 0L
        } finally {
            try {
                codec?.stop()
            } catch (_: Exception) {
            }
            try {
                codec?.release()
            } catch (_: Exception) {
            }
            try {
                extractor.release()
            } catch (_: Exception) {
            }
        }
    }

    private fun readPcm24Float(buf: ByteBuffer): Float {
        val b0 = buf.get().toInt() and 0xFF
        val b1 = buf.get().toInt() and 0xFF
        val b2 = buf.get().toInt()
        val sample24 = b0 or (b1 shl 8) or (b2 shl 16)
        return sample24.toFloat() / 8388608.0f
    }

    companion object {
        const val TARGET_SAMPLE_RATE = 44100
        const val MIN_VALID_MODEL_BYTES = 5_000_000L
        const val MIN_CUSTOM_MODEL_BYTES = 512L * 1024L
        const val MAX_CUSTOM_MODEL_BYTES = 320L * 1024L * 1024L
        const val MAX_STEM_CACHE_BYTES = 300L * 1024L * 1024L

        const val MODEL_KARA_ID = "kara"
        const val MODEL_INST_MAIN_ID = "inst_main"
        const val MODEL_CUSTOM_ID = "custom"
        const val CUSTOM_MODEL_FILE_NAME = "custom_karaoke.onnx"
        private const val CUSTOM_PREFS_NAME = "melune_ai_karaoke_custom_v1"
        private const val KEY_CUSTOM_TITLE = "custom_title"
        private const val KEY_CUSTOM_STEM = "custom_stem"

        val MODEL_CATALOG: List<ModelCatalogItem> = listOf(
            ModelCatalogItem(
                id = MODEL_KARA_ID,
                title = "极速主唱消除版 (28.3 MB · 推荐)",
                fileName = "UVR_MDXNET_KARA.onnx",
                expectedBytes = 29_700_000L,
                releaseUrl = "https://github.com/TRvlvr/model_repo/releases/download/all_public_uvr_models/UVR_MDXNET_KARA.onnx",
                defaultParams = ModelParams(
                    nFft = 6144,
                    hopLength = 1024,
                    dimF = 2048,
                    dimT = 256,
                    compensate = 1.035,
                    primaryStem = PrimaryStem.VOCALS,
                ),
            ),
            ModelCatalogItem(
                id = MODEL_INST_MAIN_ID,
                title = "全消和声超清版 (50.3 MB)",
                fileName = "UVR-MDX-NET-Inst_Main.onnx",
                expectedBytes = 52_700_000L,
                releaseUrl = "https://github.com/TRvlvr/model_repo/releases/download/all_public_uvr_models/UVR-MDX-NET-Inst_Main.onnx",
                defaultParams = ModelParams(
                    nFft = 6144,
                    hopLength = 1024,
                    dimF = 3072,
                    dimT = 256,
                    compensate = 1.035,
                    primaryStem = PrimaryStem.INSTRUMENTAL,
                ),
            ),
        )

        private val BUILTIN_CHINA_MIRRORS = listOf(
            "https://ghfast.top/",
            "https://gh-proxy.com/",
            "https://github.akams.cn/",
            "https://ghproxy.net/",
        )

        // Verified UVR `model_data_new.json` MD5 tail-10MB signatures
        private val UVR_MODEL_HASH_TABLE: Map<String, ModelParams> = mapOf(
            // UVR_MDXNET_KARA
            "2f5501189a2f6db6349916fabe8c90de" to ModelParams(6144, 1024, 2048, 256, 1.035, PrimaryStem.VOCALS),
            // UVR_MDXNET_KARA_2 (Instrumental / is_karaoke)
            "1d64a6d2c30f709b8c9b4ce1366d96ee" to ModelParams(5120, 1024, 2048, 256, 1.065, PrimaryStem.INSTRUMENTAL),
            // UVR-MDX-NET-Inst variants (6144 / 7680 / 5120)
            "b06327a00d5e5fbc7d96e1781bbdb596" to ModelParams(6144, 1024, 3072, 256, 1.035, PrimaryStem.INSTRUMENTAL),
            "94ff780b977d3ca07c7a343dab2e25dd" to ModelParams(6144, 1024, 3072, 256, 1.039, PrimaryStem.INSTRUMENTAL),
            "203f2a3955221b64df85a41af87cf8f0" to ModelParams(6144, 1024, 3072, 256, 1.035, PrimaryStem.INSTRUMENTAL),
            "ead8d05dab12ec571d67549b3aab03fc" to ModelParams(6144, 1024, 3072, 256, 1.035, PrimaryStem.INSTRUMENTAL),
            "cc63408db3d80b4d85b0287d1d7c9632" to ModelParams(6144, 1024, 3072, 256, 1.033, PrimaryStem.INSTRUMENTAL),
            "55657dd70583b0fedfba5f67df11d711" to ModelParams(6144, 1024, 3072, 256, 1.022, PrimaryStem.INSTRUMENTAL),
            "1c56ec0224f1d559c42fd6fd2a67b154" to ModelParams(5120, 1024, 2048, 256, 1.025, PrimaryStem.INSTRUMENTAL),
            "8a88db95c7fb5dbe6a095ff2ffb428b1" to ModelParams(5120, 1024, 2048, 256, 1.026, PrimaryStem.INSTRUMENTAL),
            "0f2a6bc5b49d87d64728ee40e23bceb1" to ModelParams(5120, 1024, 2560, 256, 1.019, PrimaryStem.INSTRUMENTAL),
            "cb790d0c913647ced70fc6b38f5bea1a" to ModelParams(5120, 1024, 2560, 256, 1.010, PrimaryStem.INSTRUMENTAL),
            "2cdd429caac38f0194b133884160f2c6" to ModelParams(7680, 1024, 3072, 256, 1.045, PrimaryStem.INSTRUMENTAL),
            "488b3e6f8bd3717d9d7c428476be2d75" to ModelParams(7680, 1024, 3072, 256, 1.035, PrimaryStem.INSTRUMENTAL),
            "e5572e58abf111f80d8241d2e44e7fa4" to ModelParams(7680, 1024, 3072, 256, 1.028, PrimaryStem.INSTRUMENTAL),
            "f2df6d6863d8f435436d8b561594ff49" to ModelParams(7680, 1024, 3072, 256, 1.035, PrimaryStem.INSTRUMENTAL),
            "b6bccda408a436db8500083ef3491e8b" to ModelParams(7680, 1024, 3072, 256, 1.020, PrimaryStem.INSTRUMENTAL),
            "b78da4afc6512f98e4756f5977f5c6b9" to ModelParams(7680, 1024, 3072, 256, 1.021, PrimaryStem.INSTRUMENTAL),
        )

        fun findModelSpec(modelId: String): ModelCatalogItem {
            if (modelId == MODEL_CUSTOM_ID) {
                return ModelCatalogItem(
                    id = MODEL_CUSTOM_ID,
                    title = "自定义本地 ONNX 模型",
                    fileName = CUSTOM_MODEL_FILE_NAME,
                    expectedBytes = 8_000_000L,
                    releaseUrl = "",
                    defaultParams = ModelParams(
                        nFft = 4096,
                        hopLength = 1024,
                        dimF = 2048,
                        dimT = 256,
                        compensate = 1.0,
                        primaryStem = PrimaryStem.INSTRUMENTAL,
                    ),
                )
            }
            return MODEL_CATALOG.firstOrNull { it.id == modelId } ?: MODEL_CATALOG.first()
        }

        internal fun lookupModelMeta(md5: String?): ModelParams? {
            if (md5.isNullOrBlank()) return null
            return UVR_MODEL_HASH_TABLE[md5.trim().lowercase()]
        }

        internal fun resolveModelParams(
            md5: String?,
            spec: ModelCatalogItem,
            inputShape: LongArray?,
        ): ModelParams {
            val base = lookupModelMeta(md5) ?: spec.defaultParams
            if (inputShape != null && inputShape.size == 4) {
                val tensorF = inputShape[2].toInt()
                val tensorT = inputShape[3].toInt()
                val safeF = if (tensorF in 512..4096) tensorF else base.dimF
                val safeT = if (tensorT in 64..1024) tensorT else base.dimT
                val safeFft = if (safeF != base.dimF) {
                    when (safeF) {
                        2048 -> if (spec.defaultParams.nFft >= 6144) 6144 else 5120
                        2560 -> 5120
                        3072 -> if (base.nFft >= 7680) 7680 else 6144
                        else -> max(base.nFft, safeF * 2)
                    }
                } else {
                    base.nFft
                }
                return base.copy(nFft = safeFft, dimF = safeF, dimT = safeT)
            }
            return base
        }

        /**
         * Matches UVR's `MDXModel.get_model_hash`: MD5 of the last up to 10,000,000 bytes.
         */
        internal fun computeUvrModelHash(file: File): String {
            if (!file.isFile) return ""
            val len = file.length()
            val tailBytes = min(len, 10_000_000L).toInt()
            val offset = max(0L, len - tailBytes.toLong())
            val digest = MessageDigest.getInstance("MD5")
            RandomAccessFile(file, "r").use { raf ->
                raf.seek(offset)
                val buf = ByteArray(65536)
                var remaining = tailBytes
                while (remaining > 0) {
                    val toRead = min(buf.size, remaining)
                    val read = raf.read(buf, 0, toRead)
                    if (read <= 0) break
                    digest.update(buf, 0, read)
                    remaining -= read
                }
            }
            return digest.digest().joinToString("") { "%02x".format(it) }
        }

        internal fun buildMirrorCandidates(releaseUrl: String, extraMirrors: List<String>): List<String> {
            val urls = LinkedHashSet<String>()
            for (prefix in extraMirrors) {
                val clean = prefix.trim()
                if (clean.startsWith("http://") || clean.startsWith("https://")) {
                    val slash = if (clean.endsWith("/")) clean else "$clean/"
                    urls.add("$slash$releaseUrl")
                }
            }
            for (mirror in BUILTIN_CHINA_MIRRORS) {
                urls.add("$mirror$releaseUrl")
            }
            urls.add(releaseUrl)
            return urls.toList()
        }

        internal fun sanitizeCacheKey(raw: String): String {
            val cleaned = raw.trim().replace(Regex("[^a-zA-Z0-9._-]"), "_")
            return if (cleaned.length > 96) {
                val md5 = MessageDigest.getInstance("SHA-256")
                    .digest(raw.toByteArray(Charsets.UTF_8))
                    .joinToString("") { "%02x".format(it) }
                md5.take(40)
            } else {
                cleaned.ifBlank { "track" }
            }
        }

        internal fun buildStereoWavHeader(numFrames: Long, sampleRate: Int): ByteArray {
            val safeFrames = max(0L, numFrames)
            val dataBytes = (safeFrames * 4L).coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
            val totalRiffSize = 36 + dataBytes
            return ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN).apply {
                put("RIFF".toByteArray(Charsets.US_ASCII))
                putInt(totalRiffSize)
                put("WAVE".toByteArray(Charsets.US_ASCII))
                put("fmt ".toByteArray(Charsets.US_ASCII))
                putInt(16)
                putShort(1.toShort())
                putShort(2.toShort())
                putInt(sampleRate)
                putInt(sampleRate * 4)
                putShort(4.toShort())
                putShort(16.toShort())
                put("data".toByteArray(Charsets.US_ASCII))
                putInt(dataBytes)
            }.array()
        }

        internal fun patchWavHeaderSizes(file: File, totalFrames: Long) {
            val safeFrames = max(0L, totalFrames)
            val dataBytes = (safeFrames * 4L).coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
            val totalRiffSize = 36 + dataBytes
            val intBuf = ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN)
            RandomAccessFile(file, "rw").use { raf ->
                raf.seek(4L)
                intBuf.clear()
                intBuf.putInt(totalRiffSize)
                raf.write(intBuf.array())
                raf.seek(40L)
                intBuf.clear()
                intBuf.putInt(dataBytes)
                raf.write(intBuf.array())
            }
        }

        internal fun computeRtf(inferenceMs: Long, audioDurationMs: Long): Double {
            if (inferenceMs <= 0L || audioDurationMs <= 0L) return 0.0
            val raw = inferenceMs.toDouble() / audioDurationMs.toDouble()
            return (raw * 100.0).roundToInt() / 100.0
        }

        internal fun writeStereoWav16(
            file: File,
            left: FloatArray,
            right: FloatArray,
            sampleRate: Int,
        ) {
            val numFrames = min(left.size, right.size)
            val dataBytes = numFrames * 4 // 2 channels * 2 bytes
            val totalRiffSize = 36 + dataBytes

            val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN).apply {
                put("RIFF".toByteArray(Charsets.US_ASCII))
                putInt(totalRiffSize)
                put("WAVE".toByteArray(Charsets.US_ASCII))
                put("fmt ".toByteArray(Charsets.US_ASCII))
                putInt(16) // PCM fmt chunk size
                putShort(1.toShort()) // AudioFormat = 1 (PCM)
                putShort(2.toShort()) // NumChannels = 2
                putInt(sampleRate)
                putInt(sampleRate * 4) // ByteRate
                putShort(4.toShort()) // BlockAlign
                putShort(16.toShort()) // BitsPerSample
                put("data".toByteArray(Charsets.US_ASCII))
                putInt(dataBytes)
            }

            BufferedOutputStream(FileOutputStream(file), 65536).use { out ->
                out.write(header.array())
                val chunk = ByteBuffer.allocate(16384 * 4).order(ByteOrder.LITTLE_ENDIAN)
                var idx = 0
                while (idx < numFrames) {
                    chunk.clear()
                    val end = min(numFrames, idx + 16384)
                    for (i in idx until end) {
                        val sL = (left[i].toDouble() * 32767.0).roundToInt().coerceIn(-32768, 32767)
                        val sR = (right[i].toDouble() * 32767.0).roundToInt().coerceIn(-32768, 32767)
                        chunk.putShort(sL.toShort())
                        chunk.putShort(sR.toShort())
                    }
                    out.write(chunk.array(), 0, chunk.position())
                    idx = end
                }
                out.flush()
            }
        }

        internal fun pruneStemCache(dir: File, maxBytes: Long, keepFile: File? = null) {
            val files = dir.listFiles()?.filter { it.isFile && it.name.endsWith(".wav") } ?: return
            var total = files.sumOf { it.length() }
            if (total <= maxBytes) return
            val ordered = files.sortedBy { it.lastModified() }
            for (f in ordered) {
                if (total <= maxBytes) break
                if (keepFile != null && f.absolutePath == keepFile.absolutePath) continue
                val len = f.length()
                if (f.delete()) {
                    total -= len
                }
            }
        }

        internal fun resampleLinear(input: FloatArray, srcRate: Int, dstRate: Int): FloatArray {
            if (input.isEmpty() || srcRate <= 0 || srcRate == dstRate) return input
            val outLen = max(1, ((input.size.toLong() * dstRate.toLong()) / srcRate.toLong()).toInt())
            val out = FloatArray(outLen)
            val ratio = srcRate.toDouble() / dstRate.toDouble()
            for (i in 0 until outLen) {
                val srcPos = i * ratio
                val idx0 = srcPos.toInt().coerceIn(0, input.lastIndex)
                val idx1 = min(input.lastIndex, idx0 + 1)
                val frac = (srcPos - idx0).toFloat()
                out[i] = input[idx0] + (input[idx1] - input[idx0]) * frac
            }
            return out
        }
    }
}
