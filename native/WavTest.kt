package com.tuntori.mightieramp

import java.io.File
import java.util.Random
import kotlin.math.PI
import kotlin.math.exp
import kotlin.math.log10
import kotlin.math.pow
import kotlin.math.sin

/**
 * Sends a plucked string through the recorder's real code in every format an
 * amp may use, reads the file back, and measures what was lost on the way.
 */
fun main() {
    var bad = 0
    // sample bytes, the bits the amp claims, and whether the spare low bits carry anything
    for ((bytes, claimed, full) in listOf(
        Triple(2, 16, true), Triple(3, 24, true), Triple(4, 24, false),
        Triple(4, 24, true), Triple(4, 32, true)))
        for (channels in listOf(1, 2, 4)) for (level in listOf(.9, .3, .02)) {
            val rnd = Random(5)
            val n = 48000 * 2
            val wave = DoubleArray(n) { i ->
                val t = (i % 24000) / 48000.0
                val s = (1..6).sumOf { h -> sin(2 * PI * 146.83 * h * t) / h } * exp(-3 * t) / 2.2
                level * s + rnd.nextGaussian() * 1e-6
            }
            val file = File.createTempFile("wav", ".wav")
            val convert = SampleConverter(channels, bytes)
            val writer = WavWriter(file, convert.bits, 48000)
            val out = ByteArray(16384 * 3)
            var peak = 0
            var at = 0
            while (at < n) {
                val frames = minOf(480, n - at)
                val raw = ByteArray(frames * channels * bytes)
                for (i in 0 until frames) {
                    val v32 = (wave[at + i] * Int.MAX_VALUE).toLong().toInt()
                    for (c in 0 until channels) for (b in 0 until bytes) {
                        val byte = v32 shr (8 * (4 - bytes + b))
                        raw[(i * channels + c) * bytes + b] =
                            if (!full && b == 0) 0 else byte.toByte()
                    }
                }
                val length = convert.convert(raw, raw.size, out)
                peak = maxOf(peak, convert.peak)
                writer.write(out, length)
                at += frames
            }
            writer.finish(48000)
            val d = file.readBytes()
            file.delete()
            var signal = 0.0
            var error = 0.0
            for (i in 0 until n) for (side in 0..1) {
                val size = convert.bits / 8
                val p = 44 + (i * 2 + side) * size
                val got = if (size == 2) ((d[p + 1].toInt() shl 8) or (d[p].toInt() and 255)) / 32768.0
                else ((d[p + 2].toInt() shl 16) or ((d[p + 1].toInt() and 255) shl 8) or
                    (d[p].toInt() and 255)) / 8388608.0
                signal += wave[i].pow(2)
                error += (got - wave[i]).pow(2)
            }
            val clean = 10 * log10(signal / error)
            val top = wave.maxOf { kotlin.math.abs(it) }
            val ok = clean > (if (convert.bits == 24) 85 else 45) && kotlin.math.abs(peak / 32768.0 - top) < .01
            if (!ok) bad++
            println("%s %d bytes, claims %d, full %-5s, %d ch, level %.2f: %.0f dB clean, loudest %.2f of %.2f"
                .format(if (ok) "ok " else "BAD", bytes, claimed, full, channels, level, clean, peak / 32768.0, top))
        }
    if (bad > 0) {
        println("$bad failed")
        kotlin.system.exitProcess(1)
    }
}
