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
    }

    fun close() {
        val h = handle
        if (h == 0L) {
            if (state != State.OFF) change(State.OFF)
            return
        }
        handle = 0
        main.removeCallbacks(ticker)
        UsbSound.loopClose(h) // ends a measurement too
        worker?.join(3000)
        worker = null
        Recorder.closeMusic()
        change(State.OFF)
    }
}
