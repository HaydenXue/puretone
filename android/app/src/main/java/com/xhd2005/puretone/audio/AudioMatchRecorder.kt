package com.xhd2005.puretone.audio

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.util.Base64
import java.io.ByteArrayOutputStream
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.sqrt

/**
 * Lightweight 8 kHz Mono 16-bit PCM microphone capture helper for KuGou Audio Recognition (/audio/match).
 * Supports progressive snapshot reads (e.g. 3s / 6s / 10s) without interrupting active capture.
 */
internal class AudioMatchRecorder {

    data class CaptureSnapshot(
        val pcmBase64: String,
        val durationMs: Int,
        val level: Double,
        val isRecording: Boolean,
    )

    private val recording = AtomicBoolean(false)
    private val bufferLock = Any()
    private var pcmBuffer = ByteArrayOutputStream()
    private var audioRecord: AudioRecord? = null
    private var captureThread: Thread? = null

    @Volatile
    private var currentLevel: Double = 0.0

    @Volatile
    private var startedAtMs: Long = 0L

    @SuppressLint("MissingPermission")
    fun start(): Boolean {
        stop()
        val minBuf = AudioRecord.getMinBufferSize(
            SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        if (minBuf <= 0) return false

        val bufBytes = maxOf(minBuf * 2, READ_CHUNK_BYTES * 4)
        val recorder = try {
            AudioRecord(
                MediaRecorder.AudioSource.MIC,
                SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                bufBytes,
            )
        } catch (_: Exception) {
            return false
        }

        if (recorder.state != AudioRecord.STATE_INITIALIZED) {
            recorder.release()
            return false
        }

        synchronized(bufferLock) {
            pcmBuffer = ByteArrayOutputStream(MAX_CAPTURE_BYTES)
        }
        currentLevel = 0.0
        startedAtMs = System.currentTimeMillis()
        audioRecord = recorder
        recording.set(true)

        try {
            recorder.startRecording()
        } catch (_: Exception) {
            recording.set(false)
            recorder.release()
            audioRecord = null
            return false
        }

        val worker = Thread({
            val chunk = ByteArray(READ_CHUNK_BYTES)
            while (recording.get()) {
                val readCount = try {
                    recorder.read(chunk, 0, chunk.size)
                } catch (_: Exception) {
                    -1
                }
                if (readCount <= 0) {
                    if (readCount < 0) break
                    continue
                }

                // Compute normalized RMS mic level for smooth waveform animation
                var sqSum = 0.0
                val sampleCount = readCount / 2
                for (i in 0 until sampleCount) {
                    val lo = chunk[i * 2].toInt() and 0xFF
                    val hi = chunk[i * 2 + 1].toInt()
                    val sample = ((hi shl 8) or lo) / 32768.0
                    sqSum += sample * sample
                }
                val rms = if (sampleCount > 0) sqrt(sqSum / sampleCount) else 0.0
                currentLevel = (rms * 4.5).coerceIn(0.0, 1.0)

                synchronized(bufferLock) {
                    val remaining = MAX_CAPTURE_BYTES - pcmBuffer.size()
                    if (remaining > 0) {
                        pcmBuffer.write(chunk, 0, readCount.coerceAtMost(remaining))
                    } else {
                        recording.set(false)
                    }
                }
            }
        }, "melune-audio-match").apply {
            isDaemon = true
            start()
        }
        captureThread = worker
        return true
    }

    fun snapshot(): CaptureSnapshot {
        val bytes: ByteArray
        synchronized(bufferLock) {
            bytes = pcmBuffer.toByteArray()
        }
        val durationMs = ((bytes.size.toLong() * 1000L) / BYTES_PER_SECOND).toInt()
        val encoded = if (bytes.isNotEmpty()) Base64.encodeToString(bytes, Base64.NO_WRAP) else ""
        return CaptureSnapshot(
            pcmBase64 = encoded,
            durationMs = durationMs,
            level = currentLevel,
            isRecording = recording.get(),
        )
    }

    fun stop() {
        recording.set(false)
        val rec = audioRecord
        audioRecord = null
        if (rec != null) {
            try {
                if (rec.recordingState == AudioRecord.RECORDSTATE_RECORDING) {
                    rec.stop()
                }
            } catch (_: Exception) {
            }
            try {
                rec.release()
            } catch (_: Exception) {
            }
        }
        captureThread?.let { t ->
            try {
                t.join(250L)
            } catch (_: InterruptedException) {
            }
        }
        captureThread = null
        currentLevel = 0.0
    }

    companion object {
        const val SAMPLE_RATE = 8000
        private const val BYTES_PER_SECOND = SAMPLE_RATE * 2
        private const val READ_CHUNK_BYTES = 1280 // 80ms @ 8kHz mono 16-bit
        private const val MAX_CAPTURE_BYTES = BYTES_PER_SECOND * 12 // 12 seconds cap (~192 KB)
    }
}
