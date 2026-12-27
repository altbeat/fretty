package com.tuntori.mightieramp

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/** A soft chord, to check once that the amp records what it is sent. */
object TestTone {
    private val notes = intArrayOf(880, 1320, 1760)

    /** Fills [to] with stereo frames, beginning at frame [from] of [total]. */
    fun fill(to: ShortArray, from: Int, total: Int, rate: Int) {
        for (i in 0 until to.size / 2) {
            val at = from + i
            val edge = min(1.0, min(at, max(0, total - at)) / (rate * .05))
            val v = notes.sumOf { sin(2 * PI * it * at / rate) } * .1 * edge * 32767
            to[i * 2] = v.toInt().toShort()
            to[i * 2 + 1] = to[i * 2]
        }
    }

    /** The quietest of the three notes in [samples], in dB below full scale. */
    fun strength(samples: FloatArray, rate: Int): Double = notes.minOf { note ->
        val w = 2 * PI * note / rate
        val k = 2 * cos(w)
        var a = 0.0
        var b = 0.0
        val n = samples.size
        for (i in 0 until n) {
            val window = .5 - .5 * cos(2 * PI * i / (n - 1))
            val c = samples[i] * window + k * a - b
            b = a
            a = c
        }
        val size = sqrt(max(0.0, a * a + b * b - k * a * b)) * 4 / n
        20 * log10(max(size, 1e-7))
    }
}
