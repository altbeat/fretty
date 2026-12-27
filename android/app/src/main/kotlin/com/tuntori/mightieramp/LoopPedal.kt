package com.tuntori.mightieramp

import android.os.Handler
import android.os.Looper
import android.os.SystemClock

/**
 * The looper pedal. The guitar comes in by USB and the loop goes back to the
 * amp by USB; the sound itself is handled in native/fretty_usb.c. All functions
 * are called on the main thread.
 */
object LoopPedal {
    enum class State { OFF, MEASURING, MEASURED, CHECKING, READY, FAILED }

    private const val SECONDS = 180

    private val main = Handler(Looper.getMainLooper())
    private var handle = 0L
    private var worker: Thread? = null

    var state = State.OFF
        private set
    var problem = ""
        private set

    /** Where the loop stands, many times a second. */
    var onLoop: ((IntArray) -> Unit)? = null

    /** The layers: id, on, level, undone, bass, then [STEPS] heights, for each. */
    var onLayers: ((FloatArray) -> Unit)? = null
    const val STEPS = 90
    private var layers = FloatArray(0)
    private var ticks = 0
    private var wishes = doubleArrayOf(1.0, 1.0, 0.0, 90.0, 4.0, 0.0, 1.0, 1.0, 0.0, 0.0)

    val on get() = handle != 0L

    private fun change(s: State, why: String = "") {
        state = s
        problem = why
        Recorder.tell()
    }

    /** With the amp on Loopback: how long sound takes there and back. */
    fun open() {
        if (state == State.MEASURING || state == State.CHECKING) return
        if (on) close()
        val h = Recorder.openLoop(SECONDS)
        if (h == 0L) return change(State.FAILED, "The amp takes no sound by USB")
        handle = h
        UsbSound.loopSet(h, wishes)
        change(State.MEASURING)
        work(h) {
            var found = 0f
            var tries = 0
            while (found == 0f && tries++ < 3 && handle == h) found = UsbSound.loopProbe(h, true)
            found != 0f
        }
    }

    /** With the amp back on its normal setting: whether it returns the loop. */
    fun check() {
        if (state != State.MEASURED) return
        change(State.CHECKING)
        work(handle) {
            UsbSound.loopProbe(it, false)
            true
        }
    }

    private fun work(h: Long, job: (Long) -> Boolean) {
        worker = Thread({
            val ok = job(h)
            main.post {
                if (handle != h) return@post
                worker = null
                if (!ok) {
                    close()
                    change(State.FAILED, "The test sound did not come back from the amp")
                } else if (state == State.MEASURING) {
                    change(State.MEASURED)
                } else {
                    again()
                    change(State.READY)
                    main.post(ticker)
                }
            }
        }, "fretty-loop").also { it.start() }
    }

    private val ticker = object : Runnable {
        override fun run() {
            val h = handle
            if (h == 0L || state != State.READY) return
            onLoop?.invoke(UsbSound.loopInfo(h))
            if (ticks++ % 4 == 0) look()
            main.postDelayed(this, 50)
        }
    }

    /** [touchedAt] is Android's own time of the touch, so a slow screen doesn't matter. */
    fun tap(touchedAt: Long) {
        if (state != State.READY) return
        val age = (SystemClock.uptimeMillis() - touchedAt).coerceIn(0, 200)
        UsbSound.loopTap(handle, age.toDouble())
        now()
    }

    fun stop() = then { UsbSound.loopStop(it) }
    fun undo() = then { UsbSound.loopUndo(it) }
    fun clear() = then { UsbSound.loopClear(it) }
    fun volume(v: Float) = then { UsbSound.loopVolume(it, v) }

    private fun then(what: (Long) -> Unit) {
        if (state != State.READY) return
        what(handle)
        now()
    }

    private fun now() {
        onLoop?.invoke(UsbSound.loopInfo(handle))
        look()
    }

    private fun look() {
        val v = UsbSound.loopLayers(handle, STEPS) ?: return
        if (v.contentEquals(layers)) return
        layers = v
        onLayers?.invoke(v)
    }

    /** A new screen has not seen the layers yet. */
    fun again() {
        layers = floatArrayOf(-1f)
    }

    fun set(v: DoubleArray) {
        wishes = v
        if (on) UsbSound.loopSet(handle, v)
    }

    fun layer(id: Int, on: Boolean, level: Float) = then { UsbSound.loopLayer(it, id, on, level) }
    fun remove(id: Int) = then { UsbSound.loopRemove(it, id) }

    /** Off the main thread, since a long layer takes a moment. */
    fun bass(id: Int, on: Boolean) {
        val h = handle
        if (state != State.READY || worker != null) return
        worker = Thread({
            // a layer that just ended still rings for a second
            var tries = 0
            while (handle == h && !UsbSound.loopBass(h, id, on) && tries++ < 20) Thread.sleep(80)
            main.post {
                worker = null
                if (handle == h && state == State.READY) now()
            }
        }, "fretty-bass").also { it.start() }
    }

    fun curve(id: Int): FloatArray =
        if (state == State.READY) UsbSound.loopCurve(handle, id, 72) ?: FloatArray(0) else FloatArray(0)

    fun close() {
        val h = handle
        if (h == 0L) {
            if (state != State.OFF) change(State.OFF)
            return
        }
        handle = 0
        main.removeCallbacks(ticker)
        UsbSound.loopClose(h) // ends a measurement and a bass too
        worker?.join(5000)
        worker = null
        Recorder.closeMusic()
        change(State.OFF)
    }
}
