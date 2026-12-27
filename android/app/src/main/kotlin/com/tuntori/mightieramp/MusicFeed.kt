package com.tuntori.mightieramp

import android.annotation.SuppressLint
import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioPlaybackCaptureConfiguration
import android.media.AudioRecord
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionConfig
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import kotlin.math.abs

/**
 * Takes the music other apps play and sends it to the amp by USB. The amp plays
 * it with the guitar, and what comes back by USB is both together.
 *
 * This is the only place that opens an AudioRecord, and it can only ever hear
 * other apps' music: a playback capture has no connection to a microphone.
 */
object MusicFeed {
    enum class State { OFF, ASKING, CHECKING, ON, FAILED }

    private const val TAG = "FrettyMusic"
    private const val KEPT_VOLUME = "keptVolume"
    private const val PROVEN = "musicProven"

    private lateinit var app: Context
    private val main = Handler(Looper.getMainLooper())
    private var projection: MediaProjection? = null
    private var consent: Intent? = null
    private var record: AudioRecord? = null
    private var worker: Thread? = null

    @Volatile private var running = false
    @Volatile var gain = .5f

    var state = State.OFF
        private set
    var problem = ""
        private set

    /** Music has come in during the last seconds. */
    var heard = false
        private set

    val on get() = state == State.CHECKING || state == State.ON
    /** Holds the way to the amp right now. */
    val busy get() = record != null
    val possible get() = Build.VERSION.SDK_INT >= 29

    private val audio get() = app.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val kept get() = app.getSharedPreferences("fretty-music", Context.MODE_PRIVATE)

    fun attach(context: Context) {
        app = context.applicationContext
        restoreVolume() // in case the phone was cut off while it was down
        val f = IntentFilter("android.media.VOLUME_CHANGED_ACTION")
        if (Build.VERSION.SDK_INT >= 33) app.registerReceiver(volume, f, Context.RECEIVER_EXPORTED)
        else app.registerReceiver(volume, f)
    }

    private fun change(s: State, why: String = "") {
        state = s
        problem = why
        Recorder.tell()
    }

    private val manager
        get() = app.getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager

    /** Android's own question, whether Fretty may receive other apps' sound. */
    @SuppressLint("NewApi")
    fun ask(activity: Activity, code: Int) {
        if (!possible || on) return
        if (!Recorder.armed) return change(State.FAILED, "Plug in the amp first")
        change(State.ASKING)
        try {
            // the whole phone, so that any music app counts
            val question = if (Build.VERSION.SDK_INT >= 34)
                manager.createScreenCaptureIntent(MediaProjectionConfig.createConfigForDefaultDisplay())
            else manager.createScreenCaptureIntent()
            @Suppress("DEPRECATION")
            activity.startActivityForResult(question, code)
        } catch (e: Exception) {
            change(State.FAILED, "This phone does not offer it")
        }
    }

    fun answered(result: Int, data: Intent?) {
        if (result != Activity.RESULT_OK || data == null || !Recorder.armed) return change(State.OFF)
        consent = data
        // Android wants the service to say what it does before it hands this out
        if (!RecorderService.withMusic()) change(State.FAILED, "Android did not allow it. Try again.")
    }

    /** From the service, once it runs as one that receives other apps' sound. */
    @SuppressLint("NewApi", "MissingPermission")
    fun begin() {
        val data = consent ?: return
        consent = null
        try {
            val p = manager.getMediaProjection(Activity.RESULT_OK, data)
                ?: throw IllegalStateException("not allowed")
            projection = p
            p.registerCallback(object : MediaProjection.Callback() {
                override fun onStop() {
                    if (projection === p) finish(State.FAILED, "Android ended the music. Add it again.")
                }
            }, main)
            val rate = Recorder.rate
            val r = AudioRecord.Builder()
                .setAudioPlaybackCaptureConfig(AudioPlaybackCaptureConfiguration.Builder(p)
                    .addMatchingUsage(AudioAttributes.USAGE_MEDIA)
                    .addMatchingUsage(AudioAttributes.USAGE_GAME)
                    .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN).build())
                .setAudioFormat(AudioFormat.Builder().setSampleRate(rate)
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setChannelMask(AudioFormat.CHANNEL_IN_STEREO).build())
                .setBufferSizeInBytes(rate / 5 * 4).build()
            record = r
            if (r.state != AudioRecord.STATE_INITIALIZED) throw IllegalStateException("not ready")
            if (!Recorder.openMusic()) throw IllegalStateException("the amp takes no music by USB")
            r.startRecording()
            lowerVolume()
            val check = !kept.getBoolean(PROVEN, false)
            change(if (check) State.CHECKING else State.ON)
            run(r, rate, check)
            if (check) main.postDelayed({ checkLoop(r) }, 700)
        } catch (e: Throwable) {
            Log.w(TAG, "begin", e)
            finish(State.FAILED, "Could not start: ${e.message ?: e.javaClass.simpleName}")
        }
    }

    private fun checkLoop(r: AudioRecord) {
        if (record !== r || state != State.CHECKING) return
        Recorder.listen(700) { strength ->
            if (record !== r || state != State.CHECKING) return@listen
            // the chord goes out at -20 dB, so it should come back near that
            if (strength != null && strength > -60) {
                kept.edit().putBoolean(PROVEN, true).apply()
                change(State.ON)
            } else {
                change(State.ON, "The amp may not record the music " +
                    "(${strength?.toInt()?.let { "$it dB" } ?: "nothing came back"})")
            }
        }
    }

    private fun run(r: AudioRecord, rate: Int, check: Boolean) {
        running = true
        heard = false
        worker = Thread({
            android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_URGENT_AUDIO)
            val part = ShortArray(rate / 100 * 2)
            val chord = if (check) rate * 17 / 10 else 0
            var frames = 0L
            var last = 0L
            var told = false
            while (running) {
                val n = r.read(part, 0, part.size)
                if (n < 0) {
                    main.post { if (record === r) finish(State.FAILED, "The music stopped ($n)") }
                    break
                }
                if (n == 0) continue
                val now = SystemClock.elapsedRealtime()
                if (frames < chord) {
                    TestTone.fill(part, frames.toInt(), chord, rate)
                    Recorder.writeMusic(part, n / 2, 1f)
                } else {
                    for (i in 0 until n) if (abs(part[i].toInt()) > 60) {
                        last = now
                        break
                    }
                    Recorder.writeMusic(part, n / 2, gain)
                }
                frames += n / 2
                val sounding = last != 0L && now - last < 4000
                if (sounding != told) {
                    told = sounding
                    main.post {
                        if (record === r) {
                            heard = sounding
                            Recorder.tell()
                        }
                    }
                }
            }
        }, "fretty-music").also { it.start() }
    }

    fun stop() {
        if (projection == null && record == null && state != State.ASKING) return
        finish(State.OFF)
    }

    private fun finish(s: State, why: String = "") {
        running = false
        val r = record
        val p = projection
        record = null
        projection = null
        try { r?.stop() } catch (e: IllegalStateException) { }
        worker?.join(1000)
        worker = null
        r?.release()
        Recorder.closeMusic()
        try { p?.stop() } catch (e: Exception) { }
        heard = false
        restoreVolume()
        change(s, why)
        RecorderService.withoutMusic()
    }

    // The amp gets the music by USB, so the phone's own way of playing it, by
    // Bluetooth or its speaker, has to be silent or it is heard twice.
    private fun lowerVolume() {
        val now = audio.getStreamVolume(AudioManager.STREAM_MUSIC)
        if (now > 0) kept.edit().putInt(KEPT_VOLUME, now).apply()
        setVolume(0)
    }

    private fun restoreVolume() {
        val was = kept.getInt(KEPT_VOLUME, -1)
        if (was < 0) return
        kept.edit().remove(KEPT_VOLUME).apply()
        setVolume(was)
    }

    private fun setVolume(v: Int) {
        try {
            audio.setStreamVolume(AudioManager.STREAM_MUSIC, v, 0)
        } catch (e: SecurityException) {
            Log.w(TAG, "volume", e)
        }
    }

    private val volume = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (on && record != null && audio.getStreamVolume(AudioManager.STREAM_MUSIC) > 0) setVolume(0)
        }
    }
}
