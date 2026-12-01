package com.xhd2005.puretone.player

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/**
 * Pure-Kotlin self-sorting Stockham mixed-radix FFT / IFFT supporting arbitrary
 * sizes factorizable into {4, 2, 3, 5} (such as 2048, 4096, 5120, 6144, 7680, 8192).
 *
 * Shared by both real-time [SpectralVocalRemover] and offline ONNX [OnnxVocalSeparator]
 * so zero extra native JNI C++ compilation is required.
 */
internal class MixedRadixFft(val size: Int) {

    private val radices: IntArray
    private val workRe = DoubleArray(size)
    private val workIm = DoubleArray(size)

    // Precomputed twiddle tables per stage: twRe[stage][k], twImForward[stage][k]
    // Length for stage with mNext = m * r is m * (r - 1).
    private val stageM: IntArray
    private val stageOuter: IntArray
    private val stageTwCos: Array<DoubleArray>
    private val stageTwSinNeg: Array<DoubleArray>

    init {
        require(size > 0) { "FFT size must be positive: $size" }
        val factors = mutableListOf<Int>()
        var rem = size
        while (rem % 4 == 0) {
            factors.add(4)
            rem /= 4
        }
        while (rem % 2 == 0) {
            factors.add(2)
            rem /= 2
        }
        while (rem % 3 == 0) {
            factors.add(3)
            rem /= 3
        }
        while (rem % 5 == 0) {
            factors.add(5)
            rem /= 5
        }
        require(rem == 1) { "FFT size $size must factorize into {2, 3, 4, 5}" }
        radices = factors.toIntArray()

        val count = radices.size
        stageM = IntArray(count)
        stageOuter = IntArray(count)
        stageTwCos = Array(count) { DoubleArray(0) }
        stageTwSinNeg = Array(count) { DoubleArray(0) }

        var m = 1
        for (s in 0 until count) {
            val r = radices[s]
            val mNext = m * r
            val outer = size / mNext
            stageM[s] = m
            stageOuter[s] = outer
            val cosArr = DoubleArray(m * (r - 1))
            val sinArr = DoubleArray(m * (r - 1))
            for (j in 0 until m) {
                for (p in 1 until r) {
                    val angle = 2.0 * PI * (p * j).toDouble() / mNext.toDouble()
                    val idx = j * (r - 1) + (p - 1)
                    cosArr[idx] = cos(angle)
                    sinArr[idx] = -sin(angle)
                }
            }
            stageTwCos[s] = cosArr
            stageTwSinNeg[s] = sinArr
            m = mNext
        }
    }

    /**
     * Computes forward DFT in-place:
     * X[k] = sum_{n=0..N-1} x[n] * exp(-i * 2*pi * n * k / N).
     */
    fun forward(real: DoubleArray, imag: DoubleArray) {
        transform(real, imag, inverse = false)
    }

    /**
     * Computes normalized inverse DFT in-place:
     * x[n] = (1/N) * sum_{k=0..N-1} X[k] * exp(+i * 2*pi * n * k / N).
     */
    fun inverse(real: DoubleArray, imag: DoubleArray) {
        transform(real, imag, inverse = true)
        val invN = 1.0 / size.toDouble()
        for (i in 0 until size) {
            real[i] *= invN
            imag[i] *= invN
        }
    }

    private fun transform(real: DoubleArray, imag: DoubleArray, inverse: Boolean) {
        if (radices.isEmpty()) return
        val sinSign = if (inverse) -1.0 else 1.0
        var srcRe = real
        var srcIm = imag
        var dstRe = workRe
        var dstIm = workIm

        for (s in radices.indices) {
            val r = radices[s]
            val m = stageM[s]
            val outer = stageOuter[s]
            val mNext = m * r
            val cosArr = stageTwCos[s]
            val sinArr = stageTwSinNeg[s]

            when (r) {
                2 -> stageRadix2(srcRe, srcIm, dstRe, dstIm, m, outer, mNext, cosArr, sinArr, sinSign)
                4 -> stageRadix4(srcRe, srcIm, dstRe, dstIm, m, outer, mNext, cosArr, sinArr, sinSign)
                3 -> stageRadix3(srcRe, srcIm, dstRe, dstIm, m, outer, mNext, cosArr, sinArr, sinSign)
                5 -> stageRadix5(srcRe, srcIm, dstRe, dstIm, m, outer, mNext, cosArr, sinArr, sinSign)
            }

            val tmpRe = srcRe
            val tmpIm = srcIm
            srcRe = dstRe
            srcIm = dstIm
            dstRe = tmpRe
            dstIm = tmpIm
        }

        if (srcRe !== real) {
            System.arraycopy(srcRe, 0, real, 0, size)
            System.arraycopy(srcIm, 0, imag, 0, size)
        }
    }

    private fun stageRadix2(
        inRe: DoubleArray,
        inIm: DoubleArray,
        outRe: DoubleArray,
        outIm: DoubleArray,
        m: Int,
        outer: Int,
        mNext: Int,
        cosArr: DoubleArray,
        sinArr: DoubleArray,
        sinSign: Double,
    ) {
        for (q in 0 until outer) {
            val outBase = mNext * q
            for (j in 0 until m) {
                val i0 = j + m * q
                val i1 = j + m * (q + outer)
                val x0Re = inRe[i0]
                val x0Im = inIm[i0]

                val twR = cosArr[j]
                val twI = sinSign * sinArr[j]
                val raw1Re = inRe[i1]
                val raw1Im = inIm[i1]
                val t1Re = raw1Re * twR - raw1Im * twI
                val t1Im = raw1Re * twI + raw1Im * twR

                outRe[outBase + j] = x0Re + t1Re
                outIm[outBase + j] = x0Im + t1Im
                outRe[outBase + j + m] = x0Re - t1Re
                outIm[outBase + j + m] = x0Im - t1Im
            }
        }
    }

    private fun stageRadix4(
        inRe: DoubleArray,
        inIm: DoubleArray,
        outRe: DoubleArray,
        outIm: DoubleArray,
        m: Int,
        outer: Int,
        mNext: Int,
        cosArr: DoubleArray,
        sinArr: DoubleArray,
        sinSign: Double,
    ) {
        val outer2 = outer * 2
        val outer3 = outer * 3
        val m2 = m * 2
        val m3 = m * 3
        // W_4^(+1) = (-i) for forward, (+i) for inverse
        for (q in 0 until outer) {
            val outBase = mNext * q
            for (j in 0 until m) {
                val idx0 = j + m * q
                val idx1 = j + m * (q + outer)
                val idx2 = j + m * (q + outer2)
                val idx3 = j + m * (q + outer3)

                val twBase = j * 3
                val t0Re = inRe[idx0]
                val t0Im = inIm[idx0]

                val c1 = cosArr[twBase]
                val s1 = sinSign * sinArr[twBase]
                val r1 = inRe[idx1]
                val im1 = inIm[idx1]
                val t1Re = r1 * c1 - im1 * s1
                val t1Im = r1 * s1 + im1 * c1

                val c2 = cosArr[twBase + 1]
                val s2 = sinSign * sinArr[twBase + 1]
                val r2 = inRe[idx2]
                val im2 = inIm[idx2]
                val t2Re = r2 * c2 - im2 * s2
                val t2Im = r2 * s2 + im2 * c2

                val c3 = cosArr[twBase + 2]
                val s3 = sinSign * sinArr[twBase + 2]
                val r3 = inRe[idx3]
                val im3 = inIm[idx3]
                val t3Re = r3 * c3 - im3 * s3
                val t3Im = r3 * s3 + im3 * c3

                val a0Re = t0Re + t2Re
                val a0Im = t0Im + t2Im
                val a1Re = t0Re - t2Re
                val a1Im = t0Im - t2Im
                val b0Re = t1Re + t3Re
                val b0Im = t1Im + t3Im
                val b1Re = t1Re - t3Re
                val b1Im = t1Im - t3Im

                // For forward: -i * b1 = (b1Im, -b1Re); for inverse: +i * b1 = (-b1Im, b1Re)
                val rotB1Re = sinSign * b1Im
                val rotB1Im = -sinSign * b1Re

                outRe[outBase + j] = a0Re + b0Re
                outIm[outBase + j] = a0Im + b0Im
                outRe[outBase + j + m] = a1Re + rotB1Re
                outIm[outBase + j + m] = a1Im + rotB1Im
                outRe[outBase + j + m2] = a0Re - b0Re
                outIm[outBase + j + m2] = a0Im - b0Im
                outRe[outBase + j + m3] = a1Re - rotB1Re
                outIm[outBase + j + m3] = a1Im - rotB1Im
            }
        }
    }

    private fun stageRadix3(
        inRe: DoubleArray,
        inIm: DoubleArray,
        outRe: DoubleArray,
        outIm: DoubleArray,
        m: Int,
        outer: Int,
        mNext: Int,
        cosArr: DoubleArray,
        sinArr: DoubleArray,
        sinSign: Double,
    ) {
        val outer2 = outer * 2
        val m2 = m * 2
        val halfCos = -0.5 // cos(2*pi/3)
        val sinVal = -SIN_2PI_3 * sinSign // -sin(2*pi/3) for forward, +sin(2*pi/3) for inverse

        for (q in 0 until outer) {
            val outBase = mNext * q
            for (j in 0 until m) {
                val twBase = j * 2
                val t0Re = inRe[j + m * q]
                val t0Im = inIm[j + m * q]

                val c1 = cosArr[twBase]
                val s1 = sinSign * sinArr[twBase]
                val r1 = inRe[j + m * (q + outer)]
                val im1 = inIm[j + m * (q + outer)]
                val t1Re = r1 * c1 - im1 * s1
                val t1Im = r1 * s1 + im1 * c1

                val c2 = cosArr[twBase + 1]
                val s2 = sinSign * sinArr[twBase + 1]
                val r2 = inRe[j + m * (q + outer2)]
                val im2 = inIm[j + m * (q + outer2)]
                val t2Re = r2 * c2 - im2 * s2
                val t2Im = r2 * s2 + im2 * c2

                val sumRe = t1Re + t2Re
                val sumIm = t1Im + t2Im
                val difRe = t1Re - t2Re
                val difIm = t1Im - t2Im

                val midRe = t0Re + halfCos * sumRe
                val midIm = t0Im + halfCos * sumIm
                // + i * sinVal * dif = (-sinVal * difIm, sinVal * difRe)
                val rotRe = -sinVal * difIm
                val rotIm = sinVal * difRe

                outRe[outBase + j] = t0Re + sumRe
                outIm[outBase + j] = t0Im + sumIm
                outRe[outBase + j + m] = midRe + rotRe
                outIm[outBase + j + m] = midIm + rotIm
                outRe[outBase + j + m2] = midRe - rotRe
                outIm[outBase + j + m2] = midIm - rotIm
            }
        }
    }

    private fun stageRadix5(
        inRe: DoubleArray,
        inIm: DoubleArray,
        outRe: DoubleArray,
        outIm: DoubleArray,
        m: Int,
        outer: Int,
        mNext: Int,
        cosArr: DoubleArray,
        sinArr: DoubleArray,
        sinSign: Double,
    ) {
        val outer2 = outer * 2
        val outer3 = outer * 3
        val outer4 = outer * 4
        val m2 = m * 2
        val m3 = m * 3
        val m4 = m * 4
        val s1w = -SIN_2PI_5 * sinSign
        val s2w = -SIN_4PI_5 * sinSign

        for (q in 0 until outer) {
            val outBase = mNext * q
            for (j in 0 until m) {
                val twBase = j * 4
                val t0Re = inRe[j + m * q]
                val t0Im = inIm[j + m * q]

                val c1 = cosArr[twBase]
                val s1 = sinSign * sinArr[twBase]
                val r1 = inRe[j + m * (q + outer)]
                val i1 = inIm[j + m * (q + outer)]
                val t1Re = r1 * c1 - i1 * s1
                val t1Im = r1 * s1 + i1 * c1

                val c2 = cosArr[twBase + 1]
                val s2 = sinSign * sinArr[twBase + 1]
                val r2 = inRe[j + m * (q + outer2)]
                val i2 = inIm[j + m * (q + outer2)]
                val t2Re = r2 * c2 - i2 * s2
                val t2Im = r2 * s2 + i2 * c2

                val c3 = cosArr[twBase + 2]
                val s3 = sinSign * sinArr[twBase + 2]
                val r3 = inRe[j + m * (q + outer3)]
                val i3 = inIm[j + m * (q + outer3)]
                val t3Re = r3 * c3 - i3 * s3
                val t3Im = r3 * s3 + i3 * c3

                val c4 = cosArr[twBase + 3]
                val s4 = sinSign * sinArr[twBase + 3]
                val r4 = inRe[j + m * (q + outer4)]
                val i4 = inIm[j + m * (q + outer4)]
                val t4Re = r4 * c4 - i4 * s4
                val t4Im = r4 * s4 + i4 * c4

                val a1Re = t1Re + t4Re
                val a1Im = t1Im + t4Im
                val a2Re = t2Re + t3Re
                val a2Im = t2Im + t3Im
                val b1Re = t1Re - t4Re
                val b1Im = t1Im - t4Im
                val b2Re = t2Re - t3Re
                val b2Im = t2Im - t3Im

                outRe[outBase + j] = t0Re + a1Re + a2Re
                outIm[outBase + j] = t0Im + a1Im + a2Im

                val rA1 = t0Re + COS_2PI_5 * a1Re + COS_4PI_5 * a2Re
                val iA1 = t0Im + COS_2PI_5 * a1Im + COS_4PI_5 * a2Im
                val rB1 = -(s1w * b1Im + s2w * b2Im)
                val iB1 = s1w * b1Re + s2w * b2Re

                outRe[outBase + j + m] = rA1 + rB1
                outIm[outBase + j + m] = iA1 + iB1
                outRe[outBase + j + m4] = rA1 - rB1
                outIm[outBase + j + m4] = iA1 - iB1

                val rA2 = t0Re + COS_4PI_5 * a1Re + COS_2PI_5 * a2Re
                val iA2 = t0Im + COS_4PI_5 * a1Im + COS_2PI_5 * a2Im
                val rB2 = -(s2w * b1Im - s1w * b2Im)
                val iB2 = s2w * b1Re - s1w * b2Re

                outRe[outBase + j + m2] = rA2 + rB2
                outIm[outBase + j + m2] = iA2 + iB2
                outRe[outBase + j + m3] = rA2 - rB2
                outIm[outBase + j + m3] = iA2 - iB2
            }
        }
    }

    companion object {
        private val SIN_2PI_3 = kotlin.math.sqrt(3.0) / 2.0
        private val COS_2PI_5 = cos(2.0 * PI / 5.0)
        private val COS_4PI_5 = cos(4.0 * PI / 5.0)
        private val SIN_2PI_5 = sin(2.0 * PI / 5.0)
        private val SIN_4PI_5 = sin(4.0 * PI / 5.0)

        /**
         * Periodic Hann window for exact Constant-Overlap-Add (COLA) reconstruction.
         */
        fun periodicHannWindow(length: Int): DoubleArray {
            val w = DoubleArray(length)
            val denom = length.toDouble()
            for (i in 0 until length) {
                w[i] = 0.5 * (1.0 - cos(2.0 * PI * i.toDouble() / denom))
            }
            return w
        }
    }
}
