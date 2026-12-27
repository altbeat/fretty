package com.tuntori.mightieramp

import java.io.File
import java.io.RandomAccessFile
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** A stereo WAV file that is playable even if the phone dies half way. */
class WavWriter(val file: File, private val bits: Int, private var rate: Int) {
    private val out = RandomAccessFile(file, "rw")
    private val pending = ByteArray(1 shl 16)
    private var filled = 0
    private var written = 0L
    private var lastHeader = 0L
    val frame = bits / 8 * 2

    val bytes: Long get() = written + filled

    init {
        out.setLength(0)
        out.write(header(bits, rate, 0))
    }

    fun write(data: ByteArray, length: Int) {
        var at = 0
        while (at < length) {
            val n = min(length - at, pending.size - filled)
            System.arraycopy(data, at, pending, filled, n)
            filled += n
            at += n
            if (filled == pending.size) flush()
        }
        if (written - lastHeader > rate.toLong() * frame * 2) {
            lastHeader = written
            writeHeader()
        }
    }

    private fun flush() {
        if (filled == 0) return
        out.write(pending, 0, filled)
        written += filled
        filled = 0
    }

    private fun writeHeader() {
        out.seek(0)
        out.write(header(bits, rate, written))
        out.seek(HEADER + written)
    }

    fun finish(realRate: Int) {
        try {
            rate = realRate
            flush()
            writeHeader()
        } finally {
            out.close()
        }
    }

    companion object {
        const val HEADER = 44L

        fun header(bits: Int, rate: Int, data: Long): ByteArray {
            val frame = bits / 8 * 2
            val size = min(data, 0xFFFFFFFFL - 36)
            val b = java.nio.ByteBuffer.allocate(44).order(java.nio.ByteOrder.LITTLE_ENDIAN)
            b.put("RIFF".toByteArray()).putInt((size + 36).toInt()).put("WAVEfmt ".toByteArray())
            b.putInt(16).putShort(1).putShort(2).putInt(rate).putInt(rate * frame)
            b.putShort(frame.toShort()).putShort(bits.toShort())
            b.put("data".toByteArray()).putInt(size.toInt())
            return b.array()
        }

        /** Makes the header match the file after a crash. False if nothing is in it. */
        fun repair(file: File): Boolean {
            RandomAccessFile(file, "rw").use { f ->
                val data = f.length() - HEADER
                if (data < 1000) return false
                val head = ByteArray(44)
                f.readFully(head)
                val b = java.nio.ByteBuffer.wrap(head).order(java.nio.ByteOrder.LITTLE_ENDIAN)
                val rate = b.getInt(24)
                val bits = b.getShort(34).toInt()
                if (rate !in 8000..192000 || bits !in listOf(16, 24)) return false
                f.seek(0)
                f.write(header(bits, rate, data - data % (bits / 8 * 2)))
            }
            return true
        }

        /** Length in milliseconds, from the first 44 bytes. */
        fun duration(head: ByteArray, fileSize: Long): Long {
            val perSecond = java.nio.ByteBuffer.wrap(head)
                .order(java.nio.ByteOrder.LITTLE_ENDIAN).getInt(28)
            return if (perSecond <= 0) 0 else (fileSize - HEADER) * 1000 / perSecond
        }
    }
}

/** Turns whatever the amp sends into 16 or 24 bit stereo, and measures it. */
class SampleConverter(private val channels: Int, private val sampleBytes: Int) {
    val bits = if (sampleBytes == 2) 16 else 24
    private val outBytes = bits / 8
    var peak = 0
        private set

    fun convert(data: ByteArray, length: Int, out: ByteArray): Int {
        val frame = channels * sampleBytes
        var at = 0
        var to = 0
        var top = 0
        while (at + frame <= length) {
            for (side in 0..1) {
                val s = at + min(side, channels - 1) * sampleBytes
                // the loudest bytes sit at the end of each sample
                for (k in 0 until outBytes) out[to++] = data[s + sampleBytes - outBytes + k]
                val high = (data[s + sampleBytes - 1].toInt() shl 8) or
                    (data[s + sampleBytes - 2].toInt() and 255)
                top = max(top, abs(high))
            }
            at += frame
        }
        peak = top
        return to
    }
}
