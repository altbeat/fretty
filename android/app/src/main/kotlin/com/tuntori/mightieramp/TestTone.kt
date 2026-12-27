package com.tuntori.mightieramp

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.os.Build
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * A soft chord, played to the Bluetooth speaker only. The recorder listens for
 * it on the USB cable: if it comes back, music is being recorded.
 */
object TestTone {
    private val notes = intArrayOf(880, 1320, 1760)
    private const val RATE = 48000
    private var track: AudioTrack? = null
    private var focus: Any? = null

    /** Starts it. Empty when all is well, otherwise what is in the way. */
    fun start(app: Context): String {
        stop(app)
        if (Build.VERSION.SDK_INT < 26) return "This needs Android 8 or newer."
        val audio = app.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val speaker = Recorder.bluetoothOutput()
            ?: return "The phone's sound is not going to the amp by Bluetooth."
        val volume = audio.getStreamVolume(AudioManager.STREAM_MUSIC) * 100 /
            max(1, audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC))
        if (volume < 15) return "Turn the phone's music volume up first."
        val sound = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build()
        // the music that is playing pauses, and goes on afterwards
        focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
            .setAudioAttributes(sound).build().also { audio.requestAudioFocus(it) }
        val wave = ShortArray(RATE * 2)
        for (i in 0 until RATE) {
            val v = notes.sumOf { sin(2 * PI * it * i / RATE) } * .08 * 32767
            wave[i * 2] = v.toInt().toShort()
            wave[i * 2 + 1] = wave[i * 2]
        }
        track = AudioTrack.Builder().setAudioAttributes(sound)
            .setAudioFormat(AudioFormat.Builder().setSampleRate(RATE)
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO).build())
            .setTransferMode(AudioTrack.MODE_STATIC)
            .setBufferSizeInBytes(wave.size * 2).build().apply {
                write(wave, 0, wave.size)
                setLoopPoints(0, RATE, -1)
                preferredDevice = speaker
                play()
            }
        return ""
    }

    fun stop(app: Context) {
        track?.let {
            try { it.stop() } catch (e: IllegalStateException) { }
            it.release()
        }
        track = null
        if (Build.VERSION.SDK_INT >= 26) (focus as? AudioFocusRequest)?.let {
            (app.getSystemService(Context.AUDIO_SERVICE) as AudioManager).abandonAudioFocusRequest(it)
        }
        focus = null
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
