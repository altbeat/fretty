package com.tuntori.mightieramp

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * The metronome outside the looper. One bar is made ready and repeats by
 * itself, so its pace can't waver. It sounds wherever the phone plays music:
 * from the amp when that is the phone's Bluetooth speaker.
 */
object Metronome {
    private const val RATE = 48000
    private var track: AudioTrack? = null

    /** The same soft wooden tock as in native/fretty_loop.h. */
    fun tock(i: Int, high: Boolean): Double {
        val t = i.toDouble() / RATE
        if (t > .32) return 0.0
        val rise = if (t < .003) .5 - .5 * cos(PI * t / .003) else 1.0
        val turn = 2 * PI * (if (high) 587.33 else 440.0) * (t + .0004 * (1 - exp(-t / .008)))
        val v = sin(turn) * exp(-t / .055) + .22 * sin(2 * turn) * exp(-t / .022) +
            .05 * sin(2.76 * turn) * exp(-t / .009)
        return v * rise * if (high) .34 else .24
    }

    fun bar(bpm: Double, beats: Int, level: Double): ShortArray {
        val beat = RATE * 60.0 / bpm
        val out = ShortArray((beat * beats).roundToInt())
        val sum = DoubleArray(out.size)
        for (b in 0 until beats) {
            val at = (b * beat).roundToInt()
            for (i in 0 until RATE / 3) sum[(at + i) % out.size] += tock(i, b == 0)
        }
        for (i in out.indices) out[i] = (sum[i] * level * 2 * 32767).coerceIn(-32767.0, 32767.0).toInt().toShort()
        return out
    }

    fun start(bpm: Double, beats: Int, level: Double) {
        stop()
        val pcm = bar(bpm, beats, level)
        val t = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build()
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(RATE)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .build()
            )
            .setTransferMode(AudioTrack.MODE_STATIC)
            .setBufferSizeInBytes(pcm.size * 2)
            .build()
        if (t.write(pcm, 0, pcm.size) != pcm.size) {
            t.release()
            return
        }
        t.setLoopPoints(0, pcm.size, -1)
        t.play()
        track = t
    }

    fun stop() {
        val t = track ?: return
        track = null
        try { t.pause() } catch (e: IllegalStateException) { }
        t.release()
    }
}
