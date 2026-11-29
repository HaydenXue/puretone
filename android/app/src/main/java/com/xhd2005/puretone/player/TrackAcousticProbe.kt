package com.xhd2005.puretone.player

import android.content.Context
import android.media.MediaCodec
import android.media.MediaDataSource
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.os.Build
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.SimpleCache
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.sqrt

/**
 * Low-overhead offline acoustic probe for local (`content://`/`file://`) and already-cached
 * (`SimpleCache`) audio tracks. Decodes short body + tail PCM windows to measure:
 * 1. ITU-R BS.1770 K-weighted LUFS (for instant frame-0 loudness leveling);
 * 2. Dominant tempo (BPM in 70..175 BPM) for beat-aligned crossfades;
 * 3. Intro / outro soft cue timestamps (`introSoftEndMs`, `outroSoftAtMs`) for natural transitions.
 */
@OptIn(UnstableApi::class)
object TrackAcousticProbe {

    private const val MAX_INTRO_SCAN_MS = 12_000L
    private const val MAX_TAIL_SCAN_MS = 14_000L
    private const val FRAME_WINDOW_MS = 20L

    /**
     * Decodes local files or already-cached spans without touching the network.
     * Returns null safely if codec initialization fails or media is uncached remote HTTP.
     */
    suspend fun probeTrack(
        context: Context,
        trackKey: String,
        url: String,
        cacheKey: String?,
        cache: SimpleCache?,
    ): TrackAcousticProfile? = withContext(Dispatchers.IO) {
        if (trackKey.isBlank() || url.isBlank()) return@withContext null
        val isLocal = EchoPlaybackService.isLocalAudioUri(url)
        val cleanCacheKey = cacheKey?.trim().orEmpty()
        if (!isLocal && (cleanCacheKey.isEmpty() || cache == null)) {
            return@withContext null
        }

        val extractor = MediaExtractor()
        var cacheSource: CacheMediaDataSource? = null
        try {
            if (isLocal) {
                extractor.setDataSource(context, Uri.parse(url), null)
            } else {
                val cachedBytes = try {
                    val contentLen = androidx.media3.datasource.cache.ContentMetadata.getContentLength(
                        cache!!.getContentMetadata(cleanCacheKey),
                    )
                    if (contentLen > 0L) cache.getCachedBytes(cleanCacheKey, 0L, contentLen) else 0L
                } catch (_: Exception) {
                    0L
                }
                if (cachedBytes < 128 * 1024L) {
                    return@withContext null
                }
                cacheSource = CacheMediaDataSource(cache!!, url, cleanCacheKey)
                extractor.setDataSource(cacheSource)
            }

            var audioTrackIndex = -1
            var format: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val fmt = extractor.getTrackFormat(i)
                val mime = fmt.getString(MediaFormat.KEY_MIME).orEmpty()
                if (mime.startsWith("audio/")) {
                    audioTrackIndex = i
                    format = fmt
                    break
                }
            }
            if (audioTrackIndex < 0 || format == null) return@withContext null

            extractor.selectTrack(audioTrackIndex)
            val mime = format.getString(MediaFormat.KEY_MIME).orEmpty()
            val durationUs = if (format.containsKey(MediaFormat.KEY_DURATION)) {
                format.getLong(MediaFormat.KEY_DURATION)
            } else {
                0L
            }
            val durationMs = (durationUs / 1000L).coerceAtLeast(0L)

            val codec = MediaCodec.createDecoderByType(mime)
            try {
                codec.configure(format, null, null, 0)
                codec.start()

                val introScanStartUs = if (durationMs > 45_000L) 15_000_000L else 0L
                val bodyStats = decodeWindow(
                    extractor = extractor,
                    codec = codec,
                    seekUs = introScanStartUs,
                    windowDurationUs = MAX_INTRO_SCAN_MS * 1000L,
                )
                if (bodyStats.frameCount <= 0) return@withContext null

                val tailStats = if (durationMs > 32_000L && isLocal) {
                    val tailStartMs = (durationMs - MAX_TAIL_SCAN_MS).coerceAtLeast(0L)
                    codec.flush()
                    decodeWindow(
                        extractor = extractor,
                        codec = codec,
                        seekUs = tailStartMs * 1000L,
                        windowDurationUs = MAX_TAIL_SCAN_MS * 1000L,
                    )
                } else {
                    null
                }

                val integratedLufs = PureToneDspAudioProcessor.meanSqToLufs(bodyStats.meanKPowerSum)
                if (!integratedLufs.isFinite() || integratedLufs <= -65.0) {
                    return@withContext null
                }
                val estimatedBpm = estimateBpmFromOnsets(bodyStats.envelope20ms)
                val introSoftEndMs = if (introScanStartUs == 0L) {
                    detectIntroSoftEndMs(bodyStats.envelope20ms, bodyStats.peakEnvelope)
                } else {
                    0L
                }
                val outroSoftAtMs = if (tailStats != null && durationMs > 32_000L) {
                    val tailStartMs = (durationMs - MAX_TAIL_SCAN_MS).coerceAtLeast(0L)
                    detectOutroSoftAtMs(
                        envelope20ms = tailStats.envelope20ms,
                        referenceRms = bodyStats.meanRms,
                        tailStartMs = tailStartMs,
                        totalDurationMs = durationMs,
                    )
                } else {
                    0L
                }

                TrackAcousticProfile(
                    trackKey = trackKey,
                    measuredLufs = integratedLufs,
                    estimatedBpm = estimatedBpm,
                    introSoftEndMs = introSoftEndMs,
                    outroSoftAtMs = outroSoftAtMs,
                    updatedAtMs = System.currentTimeMillis(),
                )
            } finally {
                try {
                    codec.stop()
                } catch (_: Exception) {
                }
                try {
                    codec.release()
                } catch (_: Exception) {
                }
            }
        } catch (_: Exception) {
            null
        } finally {
            try {
                extractor.release()
            } catch (_: Exception) {
            }
            try {
                cacheSource?.close()
            } catch (_: Exception) {
            }
        }
    }

    private class DecodedWindowStats(
        val meanKPowerSum: Double,
        val meanRms: Double,
        val peakEnvelope: Double,
        val frameCount: Long,
        val envelope20ms: DoubleArray,
    )

    private fun decodeWindow(
        extractor: MediaExtractor,
        codec: MediaCodec,
        seekUs: Long,
        windowDurationUs: Long,
    ): DecodedWindowStats {
        if (seekUs > 0L) {
            extractor.seekTo(seekUs, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
        }
        val info = MediaCodec.BufferInfo()
        var sampleRate = 48000
        var channels = 2
        var encodingFloat = false
        var stage1 = PureToneDspAudioProcessor.computeKWeightingCoeffs(sampleRate.toDouble()).first
        var stage2 = PureToneDspAudioProcessor.computeKWeightingCoeffs(sampleRate.toDouble()).second
        var kState1 = DoubleArray(channels)
        var kState2 = DoubleArray(channels)
        var kZ1 = Array(channels) { DoubleArray(2) }
        var kZ2 = Array(channels) { DoubleArray(2) }

        var kPowerAccum = 0.0
        var rawSqAccum = 0.0
        var totalFrames = 0L

        var bucketEnergy = 0.0
        var bucketFrames = 0
        var framesPer20ms = (sampleRate * FRAME_WINDOW_MS / 1000L).toInt().coerceAtLeast(64)
        val envList = ArrayList<Double>(640)
        var peakEnv = 0.0

        var inputDone = false
        var outputDone = false
        val endLimitUs = seekUs + windowDurationUs
        var iterations = 0

        while (!outputDone && iterations < 1200) {
            iterations++
            if (!inputDone) {
                val inIdx = codec.dequeueInputBuffer(5_000L)
                if (inIdx >= 0) {
                    val inBuf = codec.getInputBuffer(inIdx)
                    val sampleSize = if (inBuf != null) extractor.readSampleData(inBuf, 0) else -1
                    val ptsUs = extractor.sampleTime
                    if (sampleSize < 0 || (ptsUs >= 0L && ptsUs > endLimitUs && totalFrames > 0L)) {
                        codec.queueInputBuffer(inIdx, 0, 0, 0L, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        inputDone = true
                    } else {
                        codec.queueInputBuffer(inIdx, 0, sampleSize, ptsUs.coerceAtLeast(0L), 0)
                        extractor.advance()
                    }
                }
            }

            val outIdx = codec.dequeueOutputBuffer(info, 5_000L)
            if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                val outFmt = codec.outputFormat
                sampleRate = if (outFmt.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                    outFmt.getInteger(MediaFormat.KEY_SAMPLE_RATE).coerceIn(8000, 192000)
                } else {
                    48000
                }
                channels = if (outFmt.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                    outFmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceIn(1, 8)
                } else {
                    2
                }
                encodingFloat = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
                    outFmt.containsKey(MediaFormat.KEY_PCM_ENCODING)
                ) {
                    outFmt.getInteger(MediaFormat.KEY_PCM_ENCODING) == android.media.AudioFormat.ENCODING_PCM_FLOAT
                } else {
                    false
                }
                val pair = PureToneDspAudioProcessor.computeKWeightingCoeffs(sampleRate.toDouble())
                stage1 = pair.first
                stage2 = pair.second
                kState1 = DoubleArray(channels)
                kState2 = DoubleArray(channels)
                kZ1 = Array(channels) { DoubleArray(2) }
                kZ2 = Array(channels) { DoubleArray(2) }
                framesPer20ms = (sampleRate * FRAME_WINDOW_MS / 1000L).toInt().coerceAtLeast(64)
            } else if (outIdx >= 0) {
                val outBuf = codec.getOutputBuffer(outIdx)
                if (outBuf != null && info.size > 0) {
                    outBuf.position(info.offset)
                    outBuf.limit(info.offset + info.size)
                    outBuf.order(ByteOrder.LITTLE_ENDIAN)
                    val bytesPerSample = if (encodingFloat) 4 else 2
                    val frames = info.size / (bytesPerSample * channels)
                    for (f in 0 until frames) {
                        var frameKSum = 0.0
                        var frameRawSq = 0.0
                        for (c in 0 until channels) {
                            val s = if (encodingFloat) {
                                outBuf.getFloat().toDouble()
                            } else {
                                outBuf.getShort().toDouble() / 32768.0
                            }
                            frameRawSq += s * s
                            // Stage 1 K-weighting
                            val y1 = stage1.b0 * s + kZ1[c][0]
                            kZ1[c][0] = stage1.b1 * s - stage1.a1 * y1 + kZ1[c][1]
                            kZ1[c][1] = stage1.b2 * s - stage1.a2 * y1
                            // Stage 2 K-weighting
                            val y2 = stage2.b0 * y1 + kZ2[c][0]
                            kZ2[c][0] = stage2.b1 * y1 - stage2.a1 * y2 + kZ2[c][1]
                            kZ2[c][1] = stage2.b2 * y1 - stage2.a2 * y2
                            kState1[c] = y1
                            kState2[c] = y2
                            frameKSum += y2 * y2
                        }
                        val monoPower = frameRawSq / channels.toDouble()
                        // Gate extreme digital silence (< -65 dBFS) from diluting K-power average
                        if (frameKSum > 1e-7) {
                            kPowerAccum += frameKSum
                            totalFrames++
                        }
                        rawSqAccum += monoPower
                        bucketEnergy += monoPower
                        bucketFrames++
                        if (bucketFrames >= framesPer20ms) {
                            val rms = sqrt((bucketEnergy / bucketFrames).coerceAtLeast(0.0))
                            envList.add(rms)
                            if (rms > peakEnv) peakEnv = rms
                            bucketEnergy = 0.0
                            bucketFrames = 0
                        }
                    }
                }
                codec.releaseOutputBuffer(outIdx, false)
                if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                    outputDone = true
                }
            }
        }

        val meanK = if (totalFrames > 0L) kPowerAccum / totalFrames.toDouble() else 0.0
        val totalBucketCount = envList.size * framesPer20ms + bucketFrames
        val meanRms = if (totalBucketCount > 0) sqrt(rawSqAccum / totalBucketCount.toDouble()) else 0.0
        return DecodedWindowStats(
            meanKPowerSum = meanK,
            meanRms = meanRms,
            peakEnvelope = peakEnv,
            frameCount = totalFrames,
            envelope20ms = envList.toDoubleArray(),
        )
    }

    /**
     * Pure-JVM tempo estimator using half-wave rectified energy flux autocorrelation over 70..175 BPM.
     */
    internal fun estimateBpmFromOnsets(envelope20ms: DoubleArray): Double {
        if (envelope20ms.size < 120) return 0.0
        val flux = DoubleArray(envelope20ms.size)
        for (i in 1 until envelope20ms.size) {
            val diff = envelope20ms[i] - envelope20ms[i - 1]
            flux[i] = if (diff > 0.0) diff else 0.0
        }
        // Normalize flux
        val meanFlux = flux.average()
        if (meanFlux <= 1e-6) return 0.0

        // 20ms per bin -> 50 Hz envelope sample rate.
        // Lag bounds: 175 BPM => lag = 50 * 60 / 175 = 17 bins; 70 BPM => lag = 50 * 60 / 70 = 43 bins
        val minLag = 17
        val maxLag = 43
        var bestLag = 0
        var bestCorr = -1.0
        for (lag in minLag..maxLag) {
            var corr = 0.0
            var count = 0
            for (i in 0 until flux.size - lag) {
                corr += (flux[i] - meanFlux) * (flux[i + lag] - meanFlux)
                count++
            }
            if (count > 0) {
                val norm = corr / count.toDouble()
                if (norm > bestCorr) {
                    bestCorr = norm
                    bestLag = lag
                }
            }
        }
        if (bestLag <= 0 || bestCorr <= 0.0) return 0.0
        var bpm = 3000.0 / bestLag.toDouble() // 60 * 50 / lag
        // Avoid octave confusion around common pop range
        while (bpm < 78.0) bpm *= 2.0
        while (bpm > 172.0) bpm *= 0.5
        return (bpm * 10.0).toInt() / 10.0
    }

    internal fun detectIntroSoftEndMs(envelope20ms: DoubleArray, peakEnvelope: Double): Long {
        if (envelope20ms.isEmpty() || peakEnvelope <= 1e-4) return 0L
        val threshold = peakEnvelope * 0.22
        for (i in envelope20ms.indices) {
            if (envelope20ms[i] >= threshold) {
                return (i.toLong() * FRAME_WINDOW_MS).coerceIn(0L, 6_000L)
            }
        }
        return 0L
    }

    internal fun detectOutroSoftAtMs(
        envelope20ms: DoubleArray,
        referenceRms: Double,
        tailStartMs: Long,
        totalDurationMs: Long,
    ): Long {
        if (envelope20ms.isEmpty() || referenceRms <= 1e-4 || totalDurationMs <= 20_000L) return 0L
        val softThreshold = referenceRms * 0.28 // ~ -11 dB below body level
        // Walk backwards from end to find where sustained soft outro starts
        var softBins = 0
        for (i in envelope20ms.indices.reversed()) {
            if (envelope20ms[i] <= softThreshold) {
                softBins++
            } else {
                break
            }
        }
        val softMs = softBins.toLong() * FRAME_WINDOW_MS
        if (softMs < 600L) return 0L
        return (totalDurationMs - softMs).coerceIn(tailStartMs, totalDurationMs - 400L)
    }

    /**
     * Zero-network MediaDataSource reading solely from Media3 [SimpleCache].
     */
    private class CacheMediaDataSource(
        private val cache: SimpleCache,
        private val url: String,
        private val cacheKey: String,
    ) : MediaDataSource() {
        private val dataSource: CacheDataSource = CacheDataSource.Factory()
            .setCache(cache)
            .setUpstreamDataSourceFactory(null)
            .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
            .createDataSource()

        private var curPos = -1L

        override fun getSize(): Long {
            return try {
                androidx.media3.datasource.cache.ContentMetadata.getContentLength(
                    cache.getContentMetadata(cacheKey),
                )
            } catch (_: Exception) {
                -1L
            }
        }

        override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
            if (size <= 0) return 0
            return try {
                if (curPos != position) {
                    try {
                        dataSource.close()
                    } catch (_: Exception) {
                    }
                    val spec = DataSpec.Builder()
                        .setUri(Uri.parse(url))
                        .setKey(cacheKey)
                        .setPosition(position)
                        .build()
                    dataSource.open(spec)
                    curPos = position
                }
                val read = dataSource.read(buffer, offset, size)
                if (read <= 0) -1 else {
                    curPos += read
                    read
                }
            } catch (_: Exception) {
                -1
            }
        }

        override fun close() {
            try {
                dataSource.close()
            } catch (_: Exception) {
            }
        }
    }
}
