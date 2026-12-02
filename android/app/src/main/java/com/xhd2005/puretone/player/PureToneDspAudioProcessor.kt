package com.xhd2005.puretone.player

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.log10
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.math.tan
import kotlin.math.tanh

/**
 * Pure software 32-bit Float / 16-bit PCM DSP processor mounted directly in ExoPlayer's
 * [androidx.media3.exoplayer.audio.DefaultAudioSink].
 *
 * Replaces OEM Android [android.media.audiofx.Equalizer] / [android.media.audiofx.BassBoost] /
 * [android.media.audiofx.LoudnessEnhancer] to achieve:
 * 1. Mathematically zero-pop preset & loudness switching (35ms dual-bank cosine crossfade).
 * 2. True ITU-R BS.1770-4 K-weighted loudness measurement with bidirectional AGC
 *    (-15.9 dB attenuation .. +11.0 dB boost), 22ms fast attack / 2.0s smooth release,
 *    per-track initial gain pre-seeding, and real-time telemetry reporting.
 * 3. Transparent -0.3 dBFS soft-knee tanh limiter so peaks never digitally clip or crackle.
 * 4. True Bit-Perfect passthrough when preset == "flat" and volumeLeveling == false.
 */
@OptIn(UnstableApi::class)
class PureToneDspAudioProcessor : BaseAudioProcessor() {

    data class LoudnessSnapshot(
        val measuredLufs: Double,
        val targetLufs: Double,
        val appliedGainDb: Double,
        val levelingEnabled: Boolean,
        val integratedLufs: Double,
    )

    internal class BiquadCoeffs(
        var b0: Double = 1.0,
        var b1: Double = 0.0,
        var b2: Double = 0.0,
        var a1: Double = 0.0,
        var a2: Double = 0.0,
    ) {
        fun setIdentity() {
            b0 = 1.0
            b1 = 0.0
            b2 = 0.0
            a1 = 0.0
            a2 = 0.0
        }

        fun copyFrom(other: BiquadCoeffs) {
            b0 = other.b0
            b1 = other.b1
            b2 = other.b2
            a1 = other.a1
            a2 = other.a2
        }
    }

    private class BiquadChannelBank(bandCount: Int) {
        val z1 = DoubleArray(bandCount)
        val z2 = DoubleArray(bandCount)

        fun reset() {
            z1.fill(0.0)
            z2.fill(0.0)
        }

        fun processSample(input: Double, coeffs: Array<BiquadCoeffs>): Double {
            var x = input
            for (b in coeffs.indices) {
                val c = coeffs[b]
                val y = c.b0 * x + z1[b]
                z1[b] = c.b1 * x - c.a1 * y + z2[b]
                z2[b] = c.b2 * x - c.a2 * y
                x = y
            }
            return x
        }
    }

    private class CascadedBiquad {
        private var s0z1 = 0.0
        private var s0z2 = 0.0
        private var s1z1 = 0.0
        private var s1z2 = 0.0

        fun reset() {
            s0z1 = 0.0
            s0z2 = 0.0
            s1z1 = 0.0
            s1z2 = 0.0
        }

        fun processSample(input: Double, c: BiquadCoeffs): Double {
            val y0 = c.b0 * input + s0z1
            s0z1 = c.b1 * input - c.a1 * y0 + s0z2
            s0z2 = c.b2 * input - c.a2 * y0
            val y1 = c.b0 * y0 + s1z1
            s1z1 = c.b1 * y0 - c.a1 * y1 + s1z2
            s1z2 = c.b2 * y0 - c.a2 * y1
            return y1
        }
    }

    @Volatile
    private var desiredPreset: String = "flat"

    @Volatile
    private var desiredCustomBands: DoubleArray = DoubleArray(BAND_FREQS_HZ.size) { 0.0 }

    private val customBandsVersion = AtomicInteger(0)
    private var appliedCustomBandsVersion = -1

    @Volatile
    private var desiredVocalRemovalEnabled: Boolean = false

    @Volatile
    private var desiredVocalRemovalStrength: Double = 1.0

    @Volatile
    private var desiredVocalRemovalLowCutHz: Double = DEFAULT_VOCAL_LOW_CUT_HZ

    @Volatile
    private var desiredVocalRemovalHighCutHz: Double = DEFAULT_VOCAL_HIGH_CUT_HZ

    @Volatile
    private var desiredVocalRemovalBassBoostDb: Double = DEFAULT_VOCAL_BASS_BOOST_DB

    @Volatile
    private var desiredLeveling: Boolean = false

    @Volatile
    private var desiredOutputGainDb: Double = 0.0

    @Volatile
    private var desiredTargetLufs: Double = DEFAULT_TARGET_LUFS

    @Volatile
    private var desiredInitialGainDb: Double = 0.0

    @Volatile
    private var lastMeasuredLufs: Double = DEFAULT_TARGET_LUFS

    @Volatile
    private var lastAppliedGainDb: Double = 0.0

    @Volatile
    private var lastIntegratedLufs: Double = -70.0

    private val configVersion = AtomicInteger(0)
    private val trackResetVersion = AtomicInteger(0)
    private val processedFrames = AtomicLong(0L)
    private var appliedVersion = -1
    private var appliedTrackResetVersion = -1

    fun getProcessedFrames(): Long = processedFrames.get()

    private var currentPreset: String = "flat"
    private var currentTargetLufs: Double = DEFAULT_TARGET_LUFS
    private var activeBankIndex: Int = 0
    private val bankCoeffs: Array<Array<BiquadCoeffs>> = Array(2) {
        Array(BAND_FREQS_HZ.size) { BiquadCoeffs() }
    }
    private var channelBanks: Array<Array<BiquadChannelBank>> = emptyArray()

    // ITU-R BS.1770-4 K-weighting analysis side-chain (never alters audio path directly)
    private val kWeightCoeffs: Array<BiquadCoeffs> = Array(2) { BiquadCoeffs() }
    private var kWeightBanks: Array<BiquadChannelBank> = emptyArray()

    // Dual-bank crossfade state (35ms cosine equal-power ramp for mathematically click-free switch)
    private var crossfadeTotalFrames: Int = 1543
    private var crossfadeRemainingFrames: Int = 0

    // Per-sample smoothed makeup gain (linear)
    private var currentMakeupLinear: Double = 1.0
    private var startMakeupLinear: Double = 1.0
    private var targetMakeupLinear: Double = 1.0

    // Per-sample smoothed loudness leveling wet factor (0.0 .. 1.0)
    private var currentLevelerWet: Double = 0.0
    private var targetLevelerWet: Double = 0.0
    private var levelerWetStep: Double = 0.001

    // Smooth stereo stage width factor for "live" preset (0.0 .. 1.0)
    private var currentLiveWidthWet: Double = 0.0
    private var targetLiveWidthWet: Double = 0.0

    // Smooth output loudness compensation gain (0.0 .. +6.0 dB)
    private var currentOutputGainLinear: Double = 1.0
    private var targetOutputGainLinear: Double = 1.0

    // Zero-FFT 3-band Linkwitz-Riley 4th-order time-domain vocal remover (0ms delay, ultra-low CPU)
    private var currentVocalWet: Double = 0.0
    private var targetVocalWet: Double = 0.0
    private var currentVocalStrength: Double = 1.0
    private var currentVocalLowCutHz: Double = -1.0
    private var currentVocalHighCutHz: Double = -1.0
    private var currentVocalBassBoostDb: Double = -1.0
    private val vocalRemover = TimeDomainVocalRemover()
    private val vocalFramePair = DoubleArray(2)

    // Uniformly partitioned overlap-add FFT stereo spatial convolver (.irs / .wav)
    private val convolver = ConvolverDsp()
    private val convolverFramePair = DoubleArray(2)

    // BS.1770 K-weighted momentary power envelope + asymmetric bidirectional AGC
    private var kPowerEnvelope: Double = lufsToKMeanSqSum(DEFAULT_TARGET_LUFS)
    private var smoothedLevelerGain: Double = 1.0
    private var kAttackAlpha: Double = 0.001
    private var kMomentaryReleaseAlpha: Double = 0.0001
    private var gainDownAttackAlpha: Double = 0.001
    private var gainUpReleaseAlpha: Double = 0.00001
    private var gainFastInitialAlpha: Double = 0.0002
    private var framesSinceTrackReset: Long = 0L
    private var initialLockFrames: Long = 21600L

    // Gated integrated loudness accumulator for cross-session TrackLoudnessStore memory
    private var integratedKPowerSum: Double = 0.0
    private var integratedFrameCount: Long = 0L
    private var telemetryEmitCounter: Int = 0
    private var telemetryIntervalFrames: Int = 4800

    fun setPreset(preset: String) {
        val clean = sanitizePreset(preset)
        desiredPreset = clean
        desiredCustomBands = presetGainsDb(clean)
        configVersion.incrementAndGet()
    }

    fun setCustomEqBands(gainsDb: DoubleArray) {
        val clean = DoubleArray(BAND_FREQS_HZ.size) { idx ->
            val v = if (idx < gainsDb.size) gainsDb[idx] else 0.0
            if (v.isFinite()) v.coerceIn(-12.0, 12.0) else 0.0
        }
        desiredCustomBands = clean
        desiredPreset = if (clean.all { abs(it) < 0.05 }) "flat" else "custom"
        customBandsVersion.incrementAndGet()
        configVersion.incrementAndGet()
    }

    fun setSpatialImpulse(effectId: String, wavBytes: ByteArray?, wetMix: Double): Boolean {
        val ok = convolver.loadImpulseBytes(effectId, wavBytes, wetMix)
        configVersion.incrementAndGet()
        return ok
    }

    fun setSpatialWetMix(wetMix: Double) {
        convolver.setWetMix(wetMix)
        configVersion.incrementAndGet()
    }

    fun clearSpatialEffect() {
        convolver.clearImpulse()
        configVersion.incrementAndGet()
    }

    fun setVocalRemovalConfig(
        enabled: Boolean,
        strength: Double = 1.0,
        lowCutHz: Double = DEFAULT_VOCAL_LOW_CUT_HZ,
        highCutHz: Double = DEFAULT_VOCAL_HIGH_CUT_HZ,
        bassBoostDb: Double = DEFAULT_VOCAL_BASS_BOOST_DB,
    ) {
        val cleanStrength = sanitizeVocalStrength(strength)
        val cleanLow = sanitizeVocalLowCutHz(lowCutHz)
        val cleanHigh = sanitizeVocalHighCutHz(highCutHz)
        val cleanBass = sanitizeVocalBassBoostDb(bassBoostDb)
        if (desiredVocalRemovalEnabled != enabled ||
            abs(desiredVocalRemovalStrength - cleanStrength) > 1e-4 ||
            abs(desiredVocalRemovalLowCutHz - cleanLow) > 1e-2 ||
            abs(desiredVocalRemovalHighCutHz - cleanHigh) > 1e-2 ||
            abs(desiredVocalRemovalBassBoostDb - cleanBass) > 1e-4
        ) {
            desiredVocalRemovalEnabled = enabled
            desiredVocalRemovalStrength = cleanStrength
            desiredVocalRemovalLowCutHz = cleanLow
            desiredVocalRemovalHighCutHz = cleanHigh
            desiredVocalRemovalBassBoostDb = cleanBass
            configVersion.incrementAndGet()
        }
    }

    fun setVolumeLeveling(enabled: Boolean) {
        if (desiredLeveling != enabled) {
            desiredLeveling = enabled
            configVersion.incrementAndGet()
        }
    }

    fun setOutputGainDb(gainDb: Double) {
        val clean = sanitizeOutputGainDb(gainDb)
        if (abs(desiredOutputGainDb - clean) > 1e-4) {
            desiredOutputGainDb = clean
            configVersion.incrementAndGet()
        }
    }

    fun getOutputGainDb(): Double = desiredOutputGainDb

    fun setTargetLufs(targetLufs: Double) {
        val clean = sanitizeTargetLufs(targetLufs)
        if (abs(desiredTargetLufs - clean) > 1e-4) {
            desiredTargetLufs = clean
            if (lastMeasuredLufs > NOISE_FLOOR_LUFS) {
                lastAppliedGainDb = (clean - lastMeasuredLufs).coerceIn(MIN_GAIN_DB, MAX_GAIN_DB)
            }
            configVersion.incrementAndGet()
        }
    }

    /**
     * Pre-seeds initial gain for an incoming track whose LUFS is already known from
     * [TrackLoudnessStore] or [TrackAcousticProbe], eliminating frame-0 volume jumps.
     */
    fun setTrackInitialGainDb(gainDb: Double) {
        desiredInitialGainDb = if (gainDb.isFinite()) gainDb.coerceIn(MIN_GAIN_DB, MAX_GAIN_DB) else 0.0
        trackResetVersion.incrementAndGet()
        configVersion.incrementAndGet()
    }

    /**
     * Convenience helper that derives frame-0 initial gain from a pre-measured track LUFS.
     */
    fun seedKnownTrackLoudness(measuredLufs: Double?) {
        if (measuredLufs == null || !measuredLufs.isFinite() || measuredLufs <= NOISE_FLOOR_LUFS || measuredLufs > 0.0) {
            setTrackInitialGainDb(0.0)
            return
        }
        val gainDb = (desiredTargetLufs - measuredLufs).coerceIn(MIN_GAIN_DB, MAX_GAIN_DB)
        lastMeasuredLufs = measuredLufs
        lastIntegratedLufs = measuredLufs
        lastAppliedGainDb = gainDb
        setTrackInitialGainDb(gainDb)
    }

    fun getPreset(): String = desiredPreset

    fun isVolumeLevelingEnabled(): Boolean = desiredLeveling

    fun getTargetLufs(): Double = desiredTargetLufs

    fun getLoudnessSnapshot(): LoudnessSnapshot {
        val enabled = desiredLeveling
        val target = desiredTargetLufs
        val measured = lastMeasuredLufs
        val applied = if (enabled) lastAppliedGainDb else 0.0
        return LoudnessSnapshot(
            measuredLufs = measured,
            targetLufs = target,
            appliedGainDb = applied,
            levelingEnabled = enabled,
            integratedLufs = lastIntegratedLufs,
        )
    }

    override fun onConfigure(inputAudioFormat: AudioFormat): AudioFormat {
        val encoding = inputAudioFormat.encoding
        if (encoding != C.ENCODING_PCM_FLOAT &&
            encoding != C.ENCODING_PCM_16BIT &&
            encoding != C.ENCODING_PCM_24BIT &&
            encoding != C.ENCODING_PCM_32BIT
        ) {
            throw AudioProcessor.UnhandledAudioFormatException(inputAudioFormat)
        }
        val channels = inputAudioFormat.channelCount.coerceAtLeast(1)
        val sampleRate = inputAudioFormat.sampleRate.coerceAtLeast(8000)

        channelBanks = Array(2) {
            Array(channels) { BiquadChannelBank(BAND_FREQS_HZ.size) }
        }
        val kPair = computeKWeightingCoeffs(sampleRate.toDouble())
        kWeightCoeffs[0].copyFrom(kPair.first)
        kWeightCoeffs[1].copyFrom(kPair.second)
        kWeightBanks = Array(channels) { BiquadChannelBank(2) }

        crossfadeTotalFrames = (sampleRate * CROSSFADE_SECONDS).roundToInt().coerceAtLeast(128)
        levelerWetStep = 1.0 / crossfadeTotalFrames.toDouble()
        kAttackAlpha = 1.0 - exp(-1.0 / (sampleRate * LEVELER_ATTACK_SECONDS))
        kMomentaryReleaseAlpha = 1.0 - exp(-1.0 / (sampleRate * LEVELER_WINDOW_RELEASE_SECONDS))
        gainDownAttackAlpha = 1.0 - exp(-1.0 / (sampleRate * LEVELER_ATTACK_SECONDS))
        gainUpReleaseAlpha = 1.0 - exp(-1.0 / (sampleRate * LEVELER_RELEASE_SECONDS))
        gainFastInitialAlpha = 1.0 - exp(-1.0 / (sampleRate * 0.140))
        initialLockFrames = (sampleRate * 4.5).roundToInt().toLong()
        telemetryIntervalFrames = (sampleRate * 0.10).roundToInt().coerceAtLeast(512)

        // Initialize active bank directly to current desired settings (no stale state after format change)
        val preset = desiredPreset
        val leveling = desiredLeveling
        currentTargetLufs = desiredTargetLufs
        currentPreset = preset
        activeBankIndex = 0
        if (preset == "custom") {
            computeBandsCoeffs(desiredCustomBands, sampleRate.toDouble(), bankCoeffs[0])
        } else {
            computePresetCoeffs(preset, sampleRate.toDouble(), bankCoeffs[0])
        }
        computePresetCoeffs("flat", sampleRate.toDouble(), bankCoeffs[1])
        crossfadeRemainingFrames = 0
        targetMakeupLinear = dbToLinear(presetMakeupGainDb(preset))
        currentMakeupLinear = targetMakeupLinear
        startMakeupLinear = targetMakeupLinear
        targetLevelerWet = if (leveling) 1.0 else 0.0
        currentLevelerWet = targetLevelerWet
        targetLiveWidthWet = if (sanitizePreset(preset) == "live") 1.0 else 0.0
        currentLiveWidthWet = targetLiveWidthWet
        targetOutputGainLinear = dbToLinear(sanitizeOutputGainDb(desiredOutputGainDb))
        currentOutputGainLinear = targetOutputGainLinear
        convolver.configureSampleRate(sampleRate.toDouble())
        syncVocalRemovalState(sampleRate.toDouble(), immediate = true)
        resetLoudnessState(resetTrackAccumulators = true)
        appliedVersion = configVersion.get()
        appliedCustomBandsVersion = customBandsVersion.get()
        appliedTrackResetVersion = trackResetVersion.get()

        return inputAudioFormat
    }

    private fun resetLoudnessState(resetTrackAccumulators: Boolean) {
        val initDb = desiredInitialGainDb
        val seedGain = if (initDb.isFinite()) {
            dbToLinear(initDb).coerceIn(LEVELER_MIN_GAIN, LEVELER_MAX_GAIN)
        } else {
            1.0
        }
        smoothedLevelerGain = seedGain
        val impliedLufs = (currentTargetLufs - linearToDb(seedGain)).coerceIn(-60.0, 0.0)
        kPowerEnvelope = lufsToKMeanSqSum(impliedLufs)
        framesSinceTrackReset = 0L
        telemetryEmitCounter = 0
        lastMeasuredLufs = impliedLufs
        lastAppliedGainDb = linearToDb(seedGain)
        if (resetTrackAccumulators) {
            integratedKPowerSum = 0.0
            integratedFrameCount = 0L
            lastIntegratedLufs = if (abs(initDb) > 1e-4) impliedLufs else -70.0
        }
    }

    override fun onFlush() {
        for (bank in channelBanks) {
            for (ch in bank) ch.reset()
        }
        for (ch in kWeightBanks) ch.reset()
        convolver.reset()
        resetVocalRemovalFilters()
        crossfadeRemainingFrames = 0
        currentMakeupLinear = targetMakeupLinear
        currentLevelerWet = targetLevelerWet
        currentLiveWidthWet = targetLiveWidthWet
        currentOutputGainLinear = targetOutputGainLinear
        currentVocalWet = targetVocalWet
        resetLoudnessState(resetTrackAccumulators = false)
    }

    private fun resetVocalRemovalFilters() {
        vocalRemover.reset()
    }

    private fun syncVocalRemovalState(sampleRateHz: Double, immediate: Boolean) {
        val wasOff = currentVocalWet <= 1e-6 && targetVocalWet <= 1e-6
        val nextEnabled = desiredVocalRemovalEnabled
        val nextStrength = sanitizeVocalStrength(desiredVocalRemovalStrength)
        val nextLow = sanitizeVocalLowCutHz(desiredVocalRemovalLowCutHz).coerceAtMost(sampleRateHz * 0.25)
        val nextHigh = sanitizeVocalHighCutHz(desiredVocalRemovalHighCutHz).coerceAtMost(sampleRateHz * 0.44)
        val nextBass = sanitizeVocalBassBoostDb(desiredVocalRemovalBassBoostDb)

        targetVocalWet = if (nextEnabled && nextStrength > 1e-4) 1.0 else 0.0
        currentVocalStrength = nextStrength

        if (abs(currentVocalLowCutHz - nextLow) > 0.5 ||
            abs(currentVocalHighCutHz - nextHigh) > 0.5 ||
            abs(currentVocalBassBoostDb - nextBass) > 0.05
        ) {
            currentVocalLowCutHz = nextLow
            currentVocalHighCutHz = nextHigh
            currentVocalBassBoostDb = nextBass
            vocalRemover.configure(
                sampleRateHz = sampleRateHz,
                lowCutHz = nextLow,
                highCutHz = nextHigh,
                bassBoostDb = nextBass,
            )
        }
        if (wasOff && targetVocalWet > 0.0) {
            resetVocalRemovalFilters()
        }
        if (immediate) {
            currentVocalWet = targetVocalWet
            resetVocalRemovalFilters()
        }
    }

    override fun onReset() {
        channelBanks = emptyArray()
        kWeightBanks = emptyArray()
        convolver.reset()
        resetVocalRemovalFilters()
        currentVocalLowCutHz = -1.0
        currentVocalHighCutHz = -1.0
        currentVocalBassBoostDb = -1.0
        crossfadeRemainingFrames = 0
        appliedVersion = -1
        appliedCustomBandsVersion = -1
        appliedTrackResetVersion = -1
    }

    private fun syncPendingConfig(sampleRateHz: Double) {
        val tVer = trackResetVersion.get()
        val cVer = customBandsVersion.get()
        val ver = configVersion.get()
        if (ver == appliedVersion && cVer == appliedCustomBandsVersion && tVer == appliedTrackResetVersion) return
        appliedVersion = ver

        currentTargetLufs = desiredTargetLufs
        val nextPreset = desiredPreset
        val nextLeveling = desiredLeveling
        targetLevelerWet = if (nextLeveling) 1.0 else 0.0
        targetLiveWidthWet = if (nextPreset == "live") 1.0 else 0.0
        targetOutputGainLinear = dbToLinear(sanitizeOutputGainDb(desiredOutputGainDb))
        syncVocalRemovalState(sampleRateHz, immediate = false)

        if (tVer != appliedTrackResetVersion) {
            appliedTrackResetVersion = tVer
            resetLoudnessState(resetTrackAccumulators = true)
        }

        val customChanged = cVer != appliedCustomBandsVersion
        appliedCustomBandsVersion = cVer
        if (nextPreset != currentPreset || (nextPreset == "custom" && customChanged)) {
            val incomingBank = 1 - activeBankIndex
            if (nextPreset == "custom") {
                computeBandsCoeffs(desiredCustomBands, sampleRateHz, bankCoeffs[incomingBank])
            } else {
                computePresetCoeffs(nextPreset, sampleRateHz, bankCoeffs[incomingBank])
            }
            if (channelBanks.size == 2) {
                for (ch in channelBanks[incomingBank]) ch.reset()
            }
            startMakeupLinear = currentMakeupLinear
            targetMakeupLinear = dbToLinear(presetMakeupGainDb(nextPreset))
            currentPreset = nextPreset
            crossfadeRemainingFrames = crossfadeTotalFrames
        }
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val remaining = inputBuffer.remaining()
        if (remaining == 0) return

        val format = inputAudioFormat
        val channels = format.channelCount.coerceAtLeast(1)
        val sampleRate = format.sampleRate.coerceAtLeast(8000).toDouble()
        val bytesPerSample = when (format.encoding) {
            C.ENCODING_PCM_FLOAT, C.ENCODING_PCM_32BIT -> 4
            C.ENCODING_PCM_24BIT -> 3
            else -> 2
        }
        val bytesPerFrame = channels * bytesPerSample
        if (bytesPerFrame > 0) {
            processedFrames.addAndGet((remaining / bytesPerFrame).toLong())
        }
        syncPendingConfig(sampleRate)

        val out = replaceOutputBuffer(remaining)

        // True Bit-Perfect Passthrough when flat EQ + spatial OFF + leveling OFF + 0dB output gain + vocal removal OFF + no active transitions
        val isBitPerfect = currentPreset == "flat" &&
            !convolver.isActive() &&
            crossfadeRemainingFrames == 0 &&
            targetLevelerWet == 0.0 &&
            currentLevelerWet == 0.0 &&
            targetLiveWidthWet == 0.0 &&
            currentLiveWidthWet == 0.0 &&
            targetVocalWet == 0.0 &&
            currentVocalWet == 0.0 &&
            abs(targetOutputGainLinear - 1.0) < 1e-6 &&
            abs(currentOutputGainLinear - 1.0) < 1e-6 &&
            abs(currentMakeupLinear - 1.0) < 1e-6

        if (isBitPerfect) {
            out.put(inputBuffer)
            out.flip()
            return
        }

        when (format.encoding) {
            C.ENCODING_PCM_FLOAT -> processPcmFloat(inputBuffer, out, channels)
            C.ENCODING_PCM_24BIT -> processPcm24(inputBuffer, out, channels)
            C.ENCODING_PCM_32BIT -> processPcm32(inputBuffer, out, channels)
            else -> processPcm16(inputBuffer, out, channels)
        }
        out.flip()
    }

    private fun processPcm24(input: ByteBuffer, output: ByteBuffer, channels: Int) {
        val frameBytes = channels * 3
        val frameCount = input.remaining() / frameBytes
        val frameBuf = DoubleArray(channels)
        for (f in 0 until frameCount) {
            for (c in 0 until channels) {
                val b0 = input.get().toInt() and 0xFF
                val b1 = input.get().toInt() and 0xFF
                val b2 = input.get().toInt() // Keep sign bit on high byte
                val sample24 = b0 or (b1 shl 8) or (b2 shl 16)
                frameBuf[c] = sample24.toDouble() / 8388608.0
            }
            processFrameInPlace(frameBuf, channels)
            for (c in 0 until channels) {
                val scaled = (frameBuf[c] * 8388607.0).roundToInt().coerceIn(-8388608, 8388607)
                output.put((scaled and 0xFF).toByte())
                output.put(((scaled ushr 8) and 0xFF).toByte())
                output.put(((scaled ushr 16) and 0xFF).toByte())
            }
        }
        while (input.hasRemaining()) {
            output.put(input.get())
        }
    }

    private fun processPcm32(input: ByteBuffer, output: ByteBuffer, channels: Int) {
        val frameBytes = channels * 4
        val frameCount = input.remaining() / frameBytes
        val frameBuf = DoubleArray(channels)
        for (f in 0 until frameCount) {
            for (c in 0 until channels) {
                frameBuf[c] = input.getInt().toDouble() / 2147483648.0
            }
            processFrameInPlace(frameBuf, channels)
            for (c in 0 until channels) {
                val scaled = (frameBuf[c] * 2147483647.0).coerceIn(-2147483648.0, 2147483647.0).roundToInt()
                output.putInt(scaled)
            }
        }
        while (input.hasRemaining()) {
            output.put(input.get())
        }
    }

    private fun processPcmFloat(input: ByteBuffer, output: ByteBuffer, channels: Int) {
        val frameBytes = channels * 4
        val frameCount = input.remaining() / frameBytes
        val frameBuf = DoubleArray(channels)
        for (f in 0 until frameCount) {
            for (c in 0 until channels) {
                frameBuf[c] = input.getFloat().toDouble()
            }
            processFrameInPlace(frameBuf, channels)
            for (c in 0 until channels) {
                output.putFloat(frameBuf[c].toFloat())
            }
        }
        // Copy any trailing partial bytes defensively
        while (input.hasRemaining()) {
            output.put(input.get())
        }
    }

    private fun processPcm16(input: ByteBuffer, output: ByteBuffer, channels: Int) {
        val frameBytes = channels * 2
        val frameCount = input.remaining() / frameBytes
        val frameBuf = DoubleArray(channels)
        for (f in 0 until frameCount) {
            for (c in 0 until channels) {
                frameBuf[c] = input.getShort().toDouble() / 32768.0
            }
            processFrameInPlace(frameBuf, channels)
            for (c in 0 until channels) {
                val scaled = (frameBuf[c] * 32767.0).roundToInt().coerceIn(-32768, 32767)
                output.putShort(scaled.toShort())
            }
        }
        while (input.hasRemaining()) {
            output.put(input.get())
        }
    }

    private fun processFrameInPlace(samples: DoubleArray, channels: Int) {
        val hasBanks = channelBanks.size == 2 && channelBanks[0].size >= channels
        val activeIdx = activeBankIndex
        val incomingIdx = 1 - activeIdx

        // Advance dual-bank crossfade smoothly
        var crossfadeAlpha = 0.0
        val isCrossfading = crossfadeRemainingFrames > 0
        if (isCrossfading) {
            val progress = 1.0 - (crossfadeRemainingFrames.toDouble() / crossfadeTotalFrames.toDouble())
            crossfadeAlpha = 0.5 * (1.0 - cos(PI * progress))
            currentMakeupLinear = startMakeupLinear + (targetMakeupLinear - startMakeupLinear) * crossfadeAlpha
            crossfadeRemainingFrames -= 1
            if (crossfadeRemainingFrames == 0) {
                activeBankIndex = incomingIdx
                currentMakeupLinear = targetMakeupLinear
            }
        } else {
            currentMakeupLinear = targetMakeupLinear
        }

        // Advance volume-leveler wet ramp smoothly (zero click on toggle)
        if (currentLevelerWet < targetLevelerWet) {
            currentLevelerWet = (currentLevelerWet + levelerWetStep).coerceAtMost(targetLevelerWet)
        } else if (currentLevelerWet > targetLevelerWet) {
            currentLevelerWet = (currentLevelerWet - levelerWetStep).coerceAtLeast(targetLevelerWet)
        }

        // Advance vocal-removal wet ramp smoothly (zero pop when toggling karaoke mode)
        if (currentVocalWet < targetVocalWet) {
            currentVocalWet = (currentVocalWet + levelerWetStep).coerceAtMost(targetVocalWet)
        } else if (currentVocalWet > targetVocalWet) {
            currentVocalWet = (currentVocalWet - levelerWetStep).coerceAtLeast(targetVocalWet)
        }

        // Advance Live stereo stage width ramp smoothly
        if (currentLiveWidthWet < targetLiveWidthWet) {
            currentLiveWidthWet = (currentLiveWidthWet + levelerWetStep).coerceAtMost(targetLiveWidthWet)
        } else if (currentLiveWidthWet > targetLiveWidthWet) {
            currentLiveWidthWet = (currentLiveWidthWet - levelerWetStep).coerceAtLeast(targetLiveWidthWet)
        }

        // Advance output loudness gain smoothly (~35ms ramp)
        val outGainStep = 2.0 * levelerWetStep
        if (currentOutputGainLinear < targetOutputGainLinear) {
            currentOutputGainLinear = (currentOutputGainLinear + outGainStep).coerceAtMost(targetOutputGainLinear)
        } else if (currentOutputGainLinear > targetOutputGainLinear) {
            currentOutputGainLinear = (currentOutputGainLinear - outGainStep).coerceAtLeast(targetOutputGainLinear)
        }

        // Stage 1: 10-band 64-bit Double biquad EQ (with dual-bank crossfade when switching)
        if (hasBanks) {
            val activeCoeffs = bankCoeffs[activeIdx]
            val incomingCoeffs = bankCoeffs[incomingIdx]
            val activeCh = channelBanks[activeIdx]
            val incomingCh = channelBanks[incomingIdx]
            val runEq = isCrossfading || currentPreset != "flat"
            for (c in 0 until channels) {
                val x = samples[c]
                val eqOut = if (isCrossfading) {
                    val oldVal = activeCh[c].processSample(x, activeCoeffs)
                    val newVal = incomingCh[c].processSample(x, incomingCoeffs)
                    oldVal * (1.0 - crossfadeAlpha) + newVal * crossfadeAlpha
                } else if (runEq) {
                    activeCh[c].processSample(x, activeCoeffs)
                } else {
                    x
                }
                samples[c] = eqOut * currentMakeupLinear
            }
        } else {
            for (c in 0 until channels) {
                samples[c] *= currentMakeupLinear
            }
        }

        // Gentle M/S stereo width enhancement for "live" preset (skipped while vocal removal already expands side)
        if (channels == 2 && currentLiveWidthWet > 1e-6 && currentVocalWet <= 1e-6) {
            val mid = 0.5 * (samples[0] + samples[1])
            val side = 0.5 * (samples[0] - samples[1]) * (1.0 + 0.22 * currentLiveWidthWet)
            samples[0] = mid + side
            samples[1] = mid - side
        }

        // Stage 1.5: Partitioned FFT spatial convolution (.irs / .wav impulse)
        if (channels == 2 && convolver.isActive()) {
            convolver.processStereoSample(samples[0], samples[1], convolverFramePair)
            samples[0] = convolverFramePair[0]
            samples[1] = convolverFramePair[1]
        }

        // Stage 1.8: Zero-FFT 3-band LR4 Time-Domain Vocal Removal (stereo only)
        if (channels == 2 && currentVocalWet > 1e-6) {
            vocalRemover.processSample(
                inL = samples[0],
                inR = samples[1],
                strength = currentVocalStrength,
                wet = currentVocalWet,
                outPair = vocalFramePair,
            )
            samples[0] = vocalFramePair[0]
            samples[1] = vocalFramePair[1]
        }

        // Stage 2: ITU-R BS.1770-4 K-weighted side-chain measurement + bidirectional AGC
        var dynamicGain = 1.0
        if (currentLevelerWet > 1e-6) {
            val hasKBanks = kWeightBanks.size >= channels
            var kMeanSqSum = 0.0
            for (c in 0 until channels) {
                val postEqSample = samples[c]
                val kSample = if (hasKBanks) {
                    kWeightBanks[c].processSample(postEqSample, kWeightCoeffs)
                } else {
                    postEqSample
                }
                // Front L/R channel weight = 1.0 in ITU-R BS.1770-4
                kMeanSqSum += kSample * kSample
            }

            val instantaneousLufs = meanSqToLufs(kMeanSqSum)
            if (instantaneousLufs > NOISE_ACTIVITY_GATE_LUFS) {
                framesSinceTrackReset++
                val envAlpha = if (kMeanSqSum > kPowerEnvelope) kAttackAlpha else kMomentaryReleaseAlpha
                kPowerEnvelope += envAlpha * (kMeanSqSum - kPowerEnvelope)
            } else {
                // Very gentle decay during near-silence intros/outros so ambient noise is never boosted +11dB
                kPowerEnvelope += (kMomentaryReleaseAlpha * 0.08) * (kMeanSqSum - kPowerEnvelope)
            }

            if (instantaneousLufs > INTEGRATED_GATE_LUFS) {
                integratedKPowerSum += kMeanSqSum
                integratedFrameCount++
            }

            val momentaryLufs = meanSqToLufs(kPowerEnvelope)
            val desiredGain = computeDesiredGainLinear(momentaryLufs, currentTargetLufs)
            val gainAlpha = if (desiredGain < smoothedLevelerGain) {
                gainDownAttackAlpha
            } else if (framesSinceTrackReset <= initialLockFrames && abs(desiredInitialGainDb) < 0.01) {
                gainFastInitialAlpha
            } else {
                gainUpReleaseAlpha
            }
            smoothedLevelerGain += gainAlpha * (desiredGain - smoothedLevelerGain)
            dynamicGain = 1.0 + (smoothedLevelerGain - 1.0) * currentLevelerWet

            telemetryEmitCounter++
            if (telemetryEmitCounter >= telemetryIntervalFrames) {
                telemetryEmitCounter = 0
                lastMeasuredLufs = momentaryLufs
                lastAppliedGainDb = linearToDb(dynamicGain)
                if (integratedFrameCount > 0L) {
                    lastIntegratedLufs = meanSqToLufs(integratedKPowerSum / integratedFrameCount.toDouble())
                }
            }
        }

        // Stage 3: Apply dynamic gain + user output loudness compensation + transparent -0.2 dBFS soft-knee tanh limiter
        val totalStage3Gain = dynamicGain * currentOutputGainLinear
        for (c in 0 until channels) {
            samples[c] = softLimit(samples[c] * totalStage3Gain)
        }
    }

    /**
     * Pure-JVM helper for unit testing DSP curves, soft limiting, passthrough, and zero-pop transitions.
     */
    internal fun processFloatSamplesForTest(
        interleavedSamples: FloatArray,
        sampleRateHz: Int = 48000,
        channels: Int = 2,
    ): FloatArray {
        val format = AudioFormat(sampleRateHz, channels, C.ENCODING_PCM_FLOAT)
        if (inputAudioFormat != format) {
            configure(format)
            flush()
        }
        val inBuf = ByteBuffer.allocateDirect(interleavedSamples.size * 4)
            .order(java.nio.ByteOrder.nativeOrder())
        for (s in interleavedSamples) inBuf.putFloat(s)
        inBuf.flip()
        queueInput(inBuf)
        val outBuf = output
        val out = FloatArray(outBuf.remaining() / 4)
        for (i in out.indices) out[i] = outBuf.getFloat()
        return out
    }

    internal fun processPcm16SamplesForTest(
        interleavedSamples: ShortArray,
        sampleRateHz: Int = 48000,
        channels: Int = 2,
    ): ShortArray {
        val format = AudioFormat(sampleRateHz, channels, C.ENCODING_PCM_16BIT)
        if (inputAudioFormat != format) {
            configure(format)
            flush()
        }
        val inBuf = ByteBuffer.allocateDirect(interleavedSamples.size * 2)
            .order(java.nio.ByteOrder.nativeOrder())
        for (s in interleavedSamples) inBuf.putShort(s)
        inBuf.flip()
        queueInput(inBuf)
        val outBuf = output
        val out = ShortArray(outBuf.remaining() / 2)
        for (i in out.indices) out[i] = outBuf.getShort()
        return out
    }

    companion object {
        private const val CROSSFADE_SECONDS = 0.035 // 35ms click-free dual-bank ramp
        private const val SOFT_LIMIT_KNEE = 0.88    // ~ -1.1 dBFS: transparent 1:1 below knee
        private const val SOFT_LIMIT_CEILING = 0.977 // ~ -0.2 dBFS: loud headroom with zero hard clipping

        const val DEFAULT_TARGET_LUFS = -11.0
        const val MIN_TARGET_LUFS = -24.0
        const val MAX_TARGET_LUFS = -8.0
        const val MIN_OUTPUT_GAIN_DB = 0.0
        const val MAX_OUTPUT_GAIN_DB = 6.0
        const val LEVELER_MIN_GAIN = 0.126           // ~ -18.0 dB attenuation for hot masters (-0..6 LUFS -> night comfort)
        const val LEVELER_MAX_GAIN = 2.37            // ~ +7.5 dB clean lift without cranking quiet intros/noise
        const val MIN_GAIN_DB = -18.0
        const val MAX_GAIN_DB = 7.5
        const val NOISE_FLOOR_LUFS = -58.0
        const val DEFAULT_VOCAL_LOW_CUT_HZ = 100.0
        const val DEFAULT_VOCAL_HIGH_CUT_HZ = 7500.0
        const val DEFAULT_VOCAL_BASS_BOOST_DB = 1.5
        private const val BUTTERWORTH_Q = 0.7071067811865476

        fun sanitizeOutputGainDb(raw: Double): Double {
            if (!raw.isFinite()) return 0.0
            return raw.coerceIn(MIN_OUTPUT_GAIN_DB, MAX_OUTPUT_GAIN_DB)
        }

        fun sanitizeVocalStrength(raw: Double): Double {
            if (!raw.isFinite()) return 1.0
            return raw.coerceIn(0.0, 1.0)
        }

        fun sanitizeVocalLowCutHz(raw: Double): Double {
            if (!raw.isFinite()) return DEFAULT_VOCAL_LOW_CUT_HZ
            return raw.coerceIn(70.0, 400.0)
        }

        fun sanitizeVocalHighCutHz(raw: Double): Double {
            if (!raw.isFinite()) return DEFAULT_VOCAL_HIGH_CUT_HZ
            return raw.coerceIn(2200.0, 10000.0)
        }

        fun sanitizeVocalBassBoostDb(raw: Double): Double {
            if (!raw.isFinite()) return DEFAULT_VOCAL_BASS_BOOST_DB
            return raw.coerceIn(0.0, 6.0)
        }

        internal fun designButterworthLowPass(fc: Double, fs: Double, out: BiquadCoeffs) {
            val w0 = 2.0 * PI * fc.coerceIn(20.0, fs * 0.45) / fs
            val cosW0 = cos(w0)
            val alpha = sin(w0) / (2.0 * BUTTERWORTH_Q)
            val a0 = 1.0 + alpha
            out.b0 = ((1.0 - cosW0) * 0.5) / a0
            out.b1 = (1.0 - cosW0) / a0
            out.b2 = ((1.0 - cosW0) * 0.5) / a0
            out.a1 = (-2.0 * cosW0) / a0
            out.a2 = (1.0 - alpha) / a0
        }

        internal fun designButterworthHighPass(fc: Double, fs: Double, out: BiquadCoeffs) {
            val w0 = 2.0 * PI * fc.coerceIn(20.0, fs * 0.45) / fs
            val cosW0 = cos(w0)
            val alpha = sin(w0) / (2.0 * BUTTERWORTH_Q)
            val a0 = 1.0 + alpha
            out.b0 = ((1.0 + cosW0) * 0.5) / a0
            out.b1 = (-(1.0 + cosW0)) / a0
            out.b2 = ((1.0 + cosW0) * 0.5) / a0
            out.a1 = (-2.0 * cosW0) / a0
            out.a2 = (1.0 - alpha) / a0
        }
        private const val NOISE_ACTIVITY_GATE_LUFS = -44.0
        private const val INTEGRATED_GATE_LUFS = -65.0
        private const val LEVELER_ATTACK_SECONDS = 0.022         // 22ms fast downward protection against blasts
        private const val LEVELER_WINDOW_RELEASE_SECONDS = 0.350 // BS.1770 momentary measurement decay
        private const val LEVELER_RELEASE_SECONDS = 1.250        // 1.25s smooth upward release without pumping

        fun sanitizeTargetLufs(raw: Double): Double {
            if (!raw.isFinite()) return DEFAULT_TARGET_LUFS
            return raw.coerceIn(MIN_TARGET_LUFS, MAX_TARGET_LUFS)
        }

        fun meanSqToLufs(kMeanSqSum: Double): Double {
            if (!kMeanSqSum.isFinite() || kMeanSqSum <= 1e-10) return -70.0
            return (-0.691 + 10.0 * log10(kMeanSqSum)).coerceIn(-70.0, 0.0)
        }

        fun lufsToKMeanSqSum(lufs: Double): Double {
            val clean = lufs.coerceIn(-70.0, 0.0)
            return 10.0.pow((clean + 0.691) / 10.0)
        }

        fun linearToDb(linear: Double): Double {
            if (!linear.isFinite() || linear <= 1e-6) return -120.0
            return 20.0 * log10(linear)
        }

        fun computeDesiredGainLinear(measuredLufs: Double, targetLufs: Double): Double {
            if (!measuredLufs.isFinite() || measuredLufs <= NOISE_FLOOR_LUFS) {
                return 1.0
            }
            val cleanTarget = sanitizeTargetLufs(targetLufs)
            val gainDb = (cleanTarget - measuredLufs).coerceIn(MIN_GAIN_DB, MAX_GAIN_DB)
            return dbToLinear(gainDb).coerceIn(LEVELER_MIN_GAIN, LEVELER_MAX_GAIN)
        }

        /**
         * Exact bilinear-transformed ITU-R BS.1770-4 two-stage K-weighting analysis filters:
         * Stage 1: High-shelf (+4.0 dB @ 1681.97 Hz) modelling acoustic head diffraction.
         * Stage 2: Revised Low-frequency B-weighting (RLB) high-pass (@ 38.135 Hz).
         */
        internal fun computeKWeightingCoeffs(sampleRateHz: Double): Pair<BiquadCoeffs, BiquadCoeffs> {
            val fs = sampleRateHz.coerceIn(8000.0, 192000.0)

            // Stage 1: +3.99984385 dB High Shelf
            val db = 3.999843853973347
            val f0 = 1681.974450955533
            val q = 0.7071752369554196
            val k1 = tan(PI * f0 / fs)
            val vh = 10.0.pow(db / 20.0)
            val vb = vh.pow(0.4996667741545416)
            val a01 = 1.0 + k1 / q + k1 * k1
            val stage1 = BiquadCoeffs(
                b0 = (vh + vb * k1 / q + k1 * k1) / a01,
                b1 = 2.0 * (k1 * k1 - vh) / a01,
                b2 = (vh - vb * k1 / q + k1 * k1) / a01,
                a1 = 2.0 * (k1 * k1 - 1.0) / a01,
                a2 = (1.0 - k1 / q + k1 * k1) / a01,
            )

            // Stage 2: RLB High-pass
            val f0Hp = 38.13547087602444
            val qHp = 0.5003270373238773
            val k2 = tan(PI * f0Hp / fs)
            val a02 = 1.0 + k2 / qHp + k2 * k2
            val stage2 = BiquadCoeffs(
                b0 = 1.0 / a02,
                b1 = -2.0 / a02,
                b2 = 1.0 / a02,
                a1 = 2.0 * (k2 * k2 - 1.0) / a02,
                a2 = (1.0 - k2 / qHp + k2 * k2) / a02,
            )
            return stage1 to stage2
        }

        // 10-band studio ISO centers: LowShelf(31), 8 Peaking bands(62..8k), HighShelf(16k)
        val BAND_FREQS_HZ = doubleArrayOf(
            31.0,
            62.0,
            125.0,
            250.0,
            500.0,
            1000.0,
            2000.0,
            4000.0,
            8000.0,
            16000.0,
        )

        fun sanitizePreset(preset: String): String {
            return when (preset.trim().lowercase()) {
                "pop",
                "rock",
                "classical",
                "jazz",
                "electronic",
                "metal",
                "folk",
                "vocal",
                "bass",
                "night",
                "live",
                "custom",
                -> preset.trim().lowercase()
                else -> "flat"
            }
        }

        /**
         * Returns 10-band dB gains `[31, 62, 125, 250, 500, 1k, 2k, 4k, 8k, 16k]` (in [-12, +12] dB).
         */
        fun presetGainsDb(preset: String): DoubleArray {
            return when (sanitizePreset(preset)) {
                "pop" -> doubleArrayOf(-1.5, 0.5, 2.5, 3.0, 1.5, -1.0, -1.5, 1.5, 3.0, 2.5)
                "rock" -> doubleArrayOf(5.0, 4.0, 1.5, -1.0, -2.5, -1.5, 2.0, 3.5, 4.5, 4.0)
                "classical" -> doubleArrayOf(4.5, 3.5, 2.0, 0.5, -1.0, -0.5, 1.5, 3.0, 4.0, 4.5)
                "jazz" -> doubleArrayOf(3.0, 2.0, 1.0, 2.0, -1.5, -1.0, 1.0, 2.5, 3.5, 2.0)
                "electronic" -> doubleArrayOf(5.5, 4.5, 2.0, 0.0, -2.0, 1.0, 2.5, 4.0, 4.5, 5.0)
                "metal" -> doubleArrayOf(4.0, 5.0, 2.0, -2.0, -3.5, -2.0, 3.0, 4.5, 5.0, 3.5)
                "folk" -> doubleArrayOf(2.0, 1.5, 0.0, 2.5, 3.0, 1.5, 1.0, 2.0, 2.5, 1.5)
                // Legacy 5-band compatibility mappings
                "vocal" -> doubleArrayOf(-3.0, -2.5, -1.5, -0.5, 1.5, 3.6, 4.0, 4.2, 2.0, 1.5)
                "bass" -> doubleArrayOf(6.8, 6.0, 4.5, 2.5, 0.0, -1.5, -0.5, 0.4, 1.0, 1.2)
                "night" -> doubleArrayOf(1.5, 2.0, 1.5, 0.5, -0.5, -1.2, -3.2, -5.5, -9.5, -11.5)
                "live" -> doubleArrayOf(4.0, 3.5, 1.0, -2.0, -2.0, 0.8, 2.0, 3.6, 4.5, 5.0)
                else -> DoubleArray(BAND_FREQS_HZ.size) { 0.0 }
            }
        }

        /**
         * Perceived loudness makeup gain (dB) per preset so switching presets keeps full loudness.
         */
        fun presetMakeupGainDb(preset: String): Double {
            return when (sanitizePreset(preset)) {
                "vocal" -> 0.5
                "night" -> 0.8
                "live" -> 0.3
                else -> 0.0
            }
        }

        fun dbToLinear(db: Double): Double = 10.0.pow(db / 20.0)

        /**
         * C1-continuous transparent soft-knee limiter.
         * Signals within [-0.85, +0.85] pass 1:1 completely unaltered; peaks smoothly saturate
         * below 0.966 (-0.3 dBFS) so digital clipping/crackling is mathematically impossible.
         */
        fun softLimit(x: Double): Double {
            val ax = abs(x)
            if (ax <= SOFT_LIMIT_KNEE) return x
            val headroom = SOFT_LIMIT_CEILING - SOFT_LIMIT_KNEE
            val compressed = SOFT_LIMIT_KNEE + headroom * tanh((ax - SOFT_LIMIT_KNEE) / headroom)
            return if (x >= 0.0) compressed else -compressed
        }

        private fun computePresetCoeffs(preset: String, sampleRate: Double, out: Array<BiquadCoeffs>) {
            computeBandsCoeffs(presetGainsDb(preset), sampleRate, out)
        }

        private fun computeBandsCoeffs(gains: DoubleArray, sampleRate: Double, out: Array<BiquadCoeffs>) {
            for (i in BAND_FREQS_HZ.indices) {
                val gainDb = (if (i < gains.size) gains[i] else 0.0).coerceIn(-12.0, 12.0)
                if (abs(gainDb) < 0.01) {
                    out[i].setIdentity()
                    continue
                }
                val fc = BAND_FREQS_HZ[i].coerceAtMost(sampleRate * 0.44)
                when (i) {
                    0 -> designLowShelf(fc, sampleRate, gainDb, 0.85, out[i])
                    BAND_FREQS_HZ.lastIndex -> designHighShelf(fc, sampleRate, gainDb, 0.85, out[i])
                    else -> designPeaking(fc, sampleRate, gainDb, 1.414, out[i])
                }
            }
        }

        // Robert Bristow-Johnson Audio EQ Cookbook formulas (64-bit Double)
        private fun designPeaking(fc: Double, fs: Double, gainDb: Double, q: Double, out: BiquadCoeffs) {
            val a = 10.0.pow(gainDb / 40.0)
            val w0 = 2.0 * PI * fc / fs
            val cosW0 = cos(w0)
            val alpha = sin(w0) / (2.0 * q)

            val b0 = 1.0 + alpha * a
            val b1 = -2.0 * cosW0
            val b2 = 1.0 - alpha * a
            val a0 = 1.0 + alpha / a
            val a1 = -2.0 * cosW0
            val a2 = 1.0 - alpha / a

            out.b0 = b0 / a0
            out.b1 = b1 / a0
            out.b2 = b2 / a0
            out.a1 = a1 / a0
            out.a2 = a2 / a0
        }

        private fun designLowShelf(fc: Double, fs: Double, gainDb: Double, slope: Double, out: BiquadCoeffs) {
            val a = 10.0.pow(gainDb / 40.0)
            val w0 = 2.0 * PI * fc / fs
            val cosW0 = cos(w0)
            val sinW0 = sin(w0)
            val alpha = sinW0 / 2.0 * sqrt((a + 1.0 / a) * (1.0 / slope - 1.0) + 2.0)
            val twoSqrtAAlpha = 2.0 * sqrt(a) * alpha

            val b0 = a * ((a + 1.0) - (a - 1.0) * cosW0 + twoSqrtAAlpha)
            val b1 = 2.0 * a * ((a - 1.0) - (a + 1.0) * cosW0)
            val b2 = a * ((a + 1.0) - (a - 1.0) * cosW0 - twoSqrtAAlpha)
            val a0 = (a + 1.0) + (a - 1.0) * cosW0 + twoSqrtAAlpha
            val a1 = -2.0 * ((a - 1.0) + (a + 1.0) * cosW0)
            val a2 = (a + 1.0) + (a - 1.0) * cosW0 - twoSqrtAAlpha

            out.b0 = b0 / a0
            out.b1 = b1 / a0
            out.b2 = b2 / a0
            out.a1 = a1 / a0
            out.a2 = a2 / a0
        }

        private fun designHighShelf(fc: Double, fs: Double, gainDb: Double, slope: Double, out: BiquadCoeffs) {
            val a = 10.0.pow(gainDb / 40.0)
            val w0 = 2.0 * PI * fc / fs
            val cosW0 = cos(w0)
            val sinW0 = sin(w0)
            val alpha = sinW0 / 2.0 * sqrt((a + 1.0 / a) * (1.0 / slope - 1.0) + 2.0)
            val twoSqrtAAlpha = 2.0 * sqrt(a) * alpha

            val b0 = a * ((a + 1.0) + (a - 1.0) * cosW0 + twoSqrtAAlpha)
            val b1 = -2.0 * a * ((a - 1.0) + (a + 1.0) * cosW0)
            val b2 = a * ((a + 1.0) + (a - 1.0) * cosW0 - twoSqrtAAlpha)
            val a0 = (a + 1.0) - (a - 1.0) * cosW0 + twoSqrtAAlpha
            val a1 = 2.0 * ((a - 1.0) - (a + 1.0) * cosW0)
            val a2 = (a + 1.0) - (a - 1.0) * cosW0 - twoSqrtAAlpha

            out.b0 = b0 / a0
            out.b1 = b1 / a0
            out.b2 = b2 / a0
            out.a1 = a1 / a0
            out.a2 = a2 / a0
        }
    }
}
