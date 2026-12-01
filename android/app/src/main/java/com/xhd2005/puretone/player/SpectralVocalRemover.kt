package com.xhd2005.puretone.player

import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sqrt

/**
 * Real-time Overlap-Add STFT Spectral Vocal Remover (N = 2048, hop = 512, 75% Hann OLA).
 *
 * Replaces fixed time-domain L-R cancellation to eliminate underwater warbling ("电颤音"),
 * stereo vocal reverb tail amplification, and muffled low-vocal rumble:
 * 1. Adaptive per-bin L/R pan tracking alpha(k) catches slightly off-center lead vocals.
 * 2. Phase-coherence soft Wiener mask with 3-bin spectral smoothing and frame-to-frame
 *    temporal smoothing prevents isolated FFT bin pulsing (musical noise / warble).
 * 3. Controlled Side-channel damping inside core vocal formants (280..4500 Hz) tames stereo
 *    vocal plate/hall reverb instead of boosting Side +14%.
 * 4. Sub-bass cutoff defaults to 100 Hz so low male fundamentals (100..220 Hz) do not leak,
 *    while broadband percussion transient detection keeps drums punchy and clarity air crisp.
 */
internal class SpectralVocalRemover {

    private val fftSize = FFT_SIZE
    private val hopSize = HOP_SIZE
    private val halfBins = FFT_SIZE / 2 + 1
    private val fft = MixedRadixFft(fftSize)
    private val window = MixedRadixFft.periodicHannWindow(fftSize)

    private val inRingL = DoubleArray(fftSize)
    private val inRingR = DoubleArray(fftSize)
    private val outRingL = DoubleArray(fftSize)
    private val outRingR = DoubleArray(fftSize)
    private val outWinNorm = DoubleArray(fftSize)

    private val reL = DoubleArray(fftSize)
    private val imL = DoubleArray(fftSize)
    private val reR = DoubleArray(fftSize)
    private val imR = DoubleArray(fftSize)

    private val pwrSmoothL = DoubleArray(halfBins)
    private val pwrSmoothR = DoubleArray(halfBins)
    private val prevCoherence = DoubleArray(halfBins)
    private val smoothCoherence = DoubleArray(halfBins)
    private val rawCenterMask = DoubleArray(halfBins)
    private val smoothCenterMask = DoubleArray(halfBins)

    private var writePos = 0
    private var readPos = 0
    private var hopCounter = 0

    private var sampleRateHz = 44100.0
    private var lowCutHz = PureToneDspAudioProcessor.DEFAULT_VOCAL_LOW_CUT_HZ
    private var highCutHz = PureToneDspAudioProcessor.DEFAULT_VOCAL_HIGH_CUT_HZ
    private var bassLinear = 1.0
    private var panAlpha = 0.25
    private var prevBroadbandEnergy = 0.0

    fun configure(
        sampleRateHz: Double,
        lowCutHz: Double,
        highCutHz: Double,
        bassBoostDb: Double,
    ) {
        this.sampleRateHz = sampleRateHz.coerceIn(8000.0, 192000.0)
        this.lowCutHz = PureToneDspAudioProcessor.sanitizeVocalLowCutHz(lowCutHz)
            .coerceAtMost(this.sampleRateHz * 0.25)
        this.highCutHz = PureToneDspAudioProcessor.sanitizeVocalHighCutHz(highCutHz)
            .coerceAtMost(this.sampleRateHz * 0.46)
        this.bassLinear = 10.0.pow(
            PureToneDspAudioProcessor.sanitizeVocalBassBoostDb(bassBoostDb) / 20.0,
        )
        // ~60 ms time constant across hops
        val hopsPerSec = this.sampleRateHz / hopSize.toDouble()
        panAlpha = (1.0 - exp(-1.0 / (0.060 * hopsPerSec))).coerceIn(0.05, 0.5)
    }

    fun reset() {
        inRingL.fill(0.0)
        inRingR.fill(0.0)
        outRingL.fill(0.0)
        outRingR.fill(0.0)
        outWinNorm.fill(0.0)
        pwrSmoothL.fill(0.0)
        pwrSmoothR.fill(0.0)
        prevCoherence.fill(0.0)
        smoothCoherence.fill(0.0)
        rawCenterMask.fill(1.0)
        smoothCenterMask.fill(1.0)
        writePos = 0
        readPos = 0
        hopCounter = 0
        prevBroadbandEnergy = 0.0
    }

    /**
     * Processes one stereo sample frame in-place via continuous ring-buffered 75% OLA STFT.
     * Note: [outPair] receives dry/wet crossfaded stereo samples when 0 < wet < 1.
     */
    fun processSample(
        inL: Double,
        inR: Double,
        strength: Double,
        wet: Double,
        outPair: DoubleArray,
    ) {
        inRingL[writePos] = inL
        inRingR[writePos] = inR

        val idx = readPos
        val norm = outWinNorm[idx]
        val specL = if (norm > 1e-6) outRingL[idx] / norm else 0.0
        val specR = if (norm > 1e-6) outRingR[idx] / norm else 0.0
        outRingL[idx] = 0.0
        outRingR[idx] = 0.0
        outWinNorm[idx] = 0.0

        val nextWrite = (writePos + 1) % fftSize
        writePos = nextWrite
        readPos = (idx + 1) % fftSize

        hopCounter++
        if (hopCounter >= hopSize) {
            hopCounter = 0
            processFrame(strength.coerceIn(0.0, 1.0))
        }

        val clampedWet = wet.coerceIn(0.0, 1.0)
        outPair[0] = inL * (1.0 - clampedWet) + specL * clampedWet
        outPair[1] = inR * (1.0 - clampedWet) + specR * clampedWet
    }

    private fun processFrame(strength: Double) {
        // 1. Copy windowed frame from input ring ending at writePos
        for (i in 0 until fftSize) {
            val rIdx = (writePos + i) % fftSize
            val w = window[i]
            reL[i] = inRingL[rIdx] * w
            imL[i] = 0.0
            reR[i] = inRingR[rIdx] * w
            imR[i] = 0.0
        }

        fft.forward(reL, imL)
        fft.forward(reR, imR)

        val binHz = sampleRateHz / fftSize.toDouble()
        var drumTransientEnergy = 0.0

        // 2. First pass: accumulate broadband energy & instantaneous phase coherence
        for (k in 0 until halfBins) {
            val lr = reL[k]
            val li = imL[k]
            val rr = reR[k]
            val ri = imR[k]
            val pL = lr * lr + li * li
            val pR = rr * rr + ri * ri

            pwrSmoothL[k] += panAlpha * (pL - pwrSmoothL[k])
            pwrSmoothR[k] += panAlpha * (pR - pwrSmoothR[k])

            val freq = k * binHz
            if (freq < 220.0 || freq > 4800.0) {
                drumTransientEnergy += pL + pR
            }

            val crossRe = lr * rr + li * ri
            val denom = pL + pR + 1e-12
            val coh = ((2.0 * crossRe) / denom).coerceIn(0.0, 1.0)
            // Soft temporal smoothing eliminates frame-to-frame warbling
            val smoothed = 0.45 * coh + 0.55 * prevCoherence[k]
            prevCoherence[k] = smoothed
            smoothCoherence[k] = smoothed
        }

        val fluxRatio = if (prevBroadbandEnergy > 1e-9) {
            drumTransientEnergy / (prevBroadbandEnergy + 1e-12)
        } else {
            1.0
        }
        prevBroadbandEnergy += 0.25 * (drumTransientEnergy - prevBroadbandEnergy)
        // Protect snare/kick transients by easing mid attenuation slightly on sharp percussive hits
        val transientGuard = if (fluxRatio > 2.2) {
            (1.0 - min(0.32, (fluxRatio - 2.2) * 0.10))
        } else {
            1.0
        }

        // 3. 3-bin spectral smoothing on coherence mask before spectral subtraction
        for (k in 0 until halfBins) {
            val left = smoothCoherence[max(0, k - 1)]
            val cur = smoothCoherence[k]
            val right = smoothCoherence[min(halfBins - 1, k + 1)]
            val cohSmoothed = 0.25 * left + 0.50 * cur + 0.25 * right

            val freq = k * binHz
            val bandWeight = when {
                freq < lowCutHz -> 0.0
                freq < lowCutHz + 60.0 -> (freq - lowCutHz) / 60.0
                freq <= highCutHz -> 1.0
                freq < highCutHz + 900.0 -> 1.0 - (freq - highCutHz) / 900.0
                else -> 0.0
            }

            // Calibrated steep soft-knee coherence mask: leaves wide stereo intact (C <= 0.16)
            // while deeply attenuating real-mix lead vocals (C >= 0.68) with zero warble.
            val cohEff = ((cohSmoothed - 0.16) / 0.52).coerceIn(0.0, 1.0)
            val sup = cohEff * strength * bandWeight * transientGuard
            rawCenterMask[k] = (1.0 - sup).coerceIn(0.015, 1.0)
            // Temporal smoothing across frames for warble-free decay
            smoothCenterMask[k] = 0.58 * smoothCenterMask[k] + 0.42 * rawCenterMask[k]
        }

        // Gentle accompaniment loudness & air makeup so track matches original level (+1.6 dB when active)
        val bodyMakeup = 1.0 + 0.20 * strength

        // 4. Modify bins 0..N/2 and enforce conjugate symmetry on k in 1..N/2-1
        for (k in 0 until halfBins) {
            val freq = k * binHz
            val lr = reL[k]
            val li = imL[k]
            val rr = reR[k]
            val ri = imR[k]

            val outBinLRe: Double
            val outBinLIm: Double
            val outBinRRe: Double
            val outBinRIm: Double

            if (freq < lowCutHz) {
                // Keep sub-bass & kick fundamental cleanly centered with controlled bass protection
                outBinLRe = lr * bassLinear
                outBinLIm = li * bassLinear
                outBinRRe = rr * bassLinear
                outBinRIm = ri * bassLinear
            } else {
                // Adaptive L/R panning balance alpha catches slightly off-center lead vocal
                val pSumL = pwrSmoothL[k] + 1e-12
                val pSumR = pwrSmoothR[k] + 1e-12
                val alpha = sqrt(pSumL / pSumR).coerceIn(0.72, 1.40)
                val invAlpha = 1.0 / alpha

                // Residual side (vocal-cancelled stereo difference) vs adaptive pan-balanced center
                val midRe = 0.5 * (lr * invAlpha + rr)
                val midIm = 0.5 * (li * invAlpha + ri)
                val sideRe = 0.5 * (lr - rr * alpha)
                val sideIm = 0.5 * (li - ri * alpha)

                val centerGain = smoothCenterMask[k]

                // De-cloud stereo vocal plate reverb inside formant band (280..4500 Hz) without boosting Side
                val cohVal = smoothCoherence[k]
                val sideDamp = if (freq in 280.0..4500.0 && cohVal > 0.30) {
                    (1.0 - 0.34 * strength * (cohVal - 0.30) / 0.70).coerceIn(0.65, 1.0)
                } else {
                    1.0
                }

                // Soft air shelf above 6.5 kHz restores cymbal & string sparkle
                val airMakeup = if (freq > 6500.0) {
                    bodyMakeup * (1.0 + 0.16 * strength * min(1.0, (freq - 6500.0) / 4000.0))
                } else {
                    bodyMakeup
                }

                outBinLRe = (midRe * centerGain * alpha + sideRe * sideDamp) * airMakeup
                outBinLIm = (midIm * centerGain * alpha + sideIm * sideDamp) * airMakeup
                outBinRRe = (midRe * centerGain - sideRe * sideDamp * invAlpha) * airMakeup
                outBinRIm = (midIm * centerGain - sideIm * sideDamp * invAlpha) * airMakeup
            }

            reL[k] = outBinLRe
            imL[k] = outBinLIm
            reR[k] = outBinRRe
            imR[k] = outBinRIm

            if (k in 1 until (fftSize / 2)) {
                val conjIdx = fftSize - k
                reL[conjIdx] = outBinLRe
                imL[conjIdx] = -outBinLIm
                reR[conjIdx] = outBinRRe
                imR[conjIdx] = -outBinRIm
            }
        }
        // Nyquist bin stays real
        imL[0] = 0.0
        imR[0] = 0.0
        imL[fftSize / 2] = 0.0
        imR[fftSize / 2] = 0.0

        fft.inverse(reL, imL)
        fft.inverse(reR, imR)

        // 5. Overlap-Add into output ring buffer using Hann synthesis window
        for (i in 0 until fftSize) {
            val oIdx = (readPos + i) % fftSize
            val w = window[i]
            outRingL[oIdx] += reL[i] * w
            outRingR[oIdx] += reR[i] * w
            outWinNorm[oIdx] += w * w
        }
    }

    companion object {
        const val FFT_SIZE = 2048
        const val HOP_SIZE = 512
    }
}
