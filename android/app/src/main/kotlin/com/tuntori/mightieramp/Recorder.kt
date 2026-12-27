package com.tuntori.mightieramp

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbDeviceConnection
import android.hardware.usb.UsbManager
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.abs

/**
 * Records what the amp sends over USB.
 *
 * It holds the amp's USB port itself, so nothing here goes through Android's
 * microphone system: the app does not even ask for the microphone permission.
 * All functions are called on the main thread.
 */
object Recorder {
    enum class State { OFF, NO_AMP, ASKING, DENIED, READY, RECORDING, FAILED }

    private const val TAG = "FrettyRecorder"
    private const val PERMISSION = "com.altbeat.fretty.USB_PERMISSION"
    private const val IDLE_LIMIT = 45 * 60 * 1000L

    private lateinit var app: Context
    private val main = Handler(Looper.getMainLooper())
    private var attached = false

    var state = State.OFF
        private set
    var problem = ""
        private set
    var details = ""
        private set
    /** What the latest recording measured, to tell a silent file from silent playback. */
    var last = ""
        private set
    var label = "Guitar"
    var saved = 0 // counts finished recordings, so that the list knows to refresh
        private set

    var onState: (() -> Unit)? = null
    var onLevel: ((level: Double, ms: Long) -> Unit)? = null
    var onNotify: (() -> Unit)? = null

    private var device: UsbDevice? = null
    private var connection: UsbDeviceConnection? = null
    private var claimed = listOf<Int>()
    private var handle = 0L
    private var reader: Thread? = null
    private var wake: PowerManager.WakeLock? = null

    @Volatile private var reading = false
    @Volatile private var writer: WavWriter? = null
    private val writerLock = Object()
    private var filePeak = 0 // under writerLock
    private var nominalRate = 48000
    private var inInterval = 1
    private var playback: IntArray? = null
    private var inChannels = 2
    private var inBytes = 3
    private var musicOpen = false

    val rate get() = nominalRate
    private var bits = 24
    @Volatile private var framesSeen = 0L
    @Volatile private var firstFrameAt = 0L

    val armed get() = state == State.READY || state == State.RECORDING

    /** When the recording began, on the elapsedRealtime clock. */
    var startedAt = 0L
        private set

    fun attach(context: Context) {
        if (attached) return
        attached = true
        app = context.applicationContext
        val filter = IntentFilter().apply {
            addAction(UsbManager.ACTION_USB_DEVICE_ATTACHED)
            addAction(UsbManager.ACTION_USB_DEVICE_DETACHED)
            addAction(PERMISSION)
        }
        if (Build.VERSION.SDK_INT >= 33) {
            app.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            app.registerReceiver(receiver, filter)
        }
        if (Build.VERSION.SDK_INT >= 23) {
            audio.registerAudioDeviceCallback(object : AudioDeviceCallback() {
                override fun onAudioDevicesAdded(d: Array<out AudioDeviceInfo>?) = tell()
                override fun onAudioDevicesRemoved(d: Array<out AudioDeviceInfo>?) = tell()
            }, main)
        }
        MusicFeed.attach(app)
        Recordings.rescue(app) { recordingSaved() }
    }

    private val usb get() = app.getSystemService(Context.USB_SERVICE) as UsbManager
    private val audio get() = app.getSystemService(Context.AUDIO_SERVICE) as AudioManager

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            @Suppress("DEPRECATION")
            val d = intent.getParcelableExtra<UsbDevice>(UsbManager.EXTRA_DEVICE)
            when (intent.action) {
                UsbManager.ACTION_USB_DEVICE_ATTACHED ->
                    if (state == State.NO_AMP || state == State.FAILED || state == State.DENIED) {
                        // the phone needs a moment to look at the new device
                        main.postDelayed({ if (!armed && state != State.OFF) arm() }, 600)
                    }
                UsbManager.ACTION_USB_DEVICE_DETACHED ->
                    if (d != null && d.deviceName == device?.deviceName) unplugged()
                PERMISSION ->
                    if (state == State.ASKING) {
                        val found = findAmp()
                        if (found != null && usb.hasPermission(found)) open(found)
                        else change(State.DENIED)
                    }
            }
        }
    }

    private fun isBluetooth(d: AudioDeviceInfo) =
        d.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP || d.type == 26 // LE headset

    // ------------------------------------------------------------- music out

    /** Opens the way for music to the amp. False when it takes none. */
    fun openMusic(): Boolean {
        if (musicOpen) return true // the looper and phone music share it
        val p = playback ?: return false
        val c = connection ?: return false
        val d = device ?: return false
        if (handle == 0L || p[0] !in claimed) return false
        val stream = (0 until d.interfaceCount).map { d.getInterface(it) }
            .firstOrNull { it.id == p[0] && it.alternateSetting == p[1] } ?: return false
        if (p[9] == 2 && p[11] != 0) clock2(c, p[11], p[10], nominalRate)
        if (!c.setInterface(stream)) return false
        if (p[9] == 1 && p[12] != 0) clock1(c, p[2], nominalRate)
        musicOpen = UsbSound.musicStart(handle, p[2], p[3], p[5], p[6], p[4], inInterval, nominalRate)
        return musicOpen
    }

    /** Gives the looper its place in the sound, or 0 when there is none. */
    fun openLoop(seconds: Int): Long {
        if (!armed || !UsbSound.loopOpen(handle, inChannels, inBytes, nominalRate, seconds)) return 0
        if (openMusic()) return handle
        UsbSound.loopClose(handle)
        return 0
    }

    fun writeMusic(sound: ShortArray, frames: Int, gain: Float) {
        val h = handle
        if (h != 0L) UsbSound.musicWrite(h, sound, frames, gain)
    }

    fun closeMusic() {
        if (MusicFeed.busy || LoopPedal.on) return
        musicOpen = false
        if (handle != 0L) UsbSound.musicStop(handle)
        val p = playback ?: return
        val d = device ?: return
        (0 until d.interfaceCount).map { d.getInterface(it) }
            .firstOrNull { it.id == p[0] && it.alternateSetting == 0 }
            ?.let { connection?.setInterface(it) }
    }

    // ------------------------------------------------------------- listening

    private class Listening(val samples: FloatArray, val answer: (Double?) -> Unit) {
        var filled = 0
        var answered = false
    }

    @Volatile private var listening: Listening? = null

    /** How strongly the test chord comes in over USB during the next [ms]. */
    fun listen(ms: Int, answer: (Double?) -> Unit) {
        if (state != State.READY) {
            answer(null)
            return
        }
        val l = Listening(FloatArray(nominalRate * ms / 1000), answer)
        listening = l
        main.postDelayed({ hand(l, null) }, ms + 2500L)
    }

    private fun hand(l: Listening, strength: Double?) {
        if (l.answered) return
        l.answered = true
        if (listening === l) listening = null
        l.answer(strength)
    }

    // on the reader thread
    private fun feed(l: Listening, sound: ByteArray, length: Int, bits: Int) {
        val size = bits / 8
        val frame = size * 2
        var at = 0
        while (at + frame <= length && l.filled < l.samples.size) {
            var sum = 0f
            for (side in 0..1) {
                val top = at + side * size + size - 1
                val v = (sound[top].toInt() shl 8) or (sound[top - 1].toInt() and 255)
                val fine = if (size == 3) (sound[top - 2].toInt() and 255) / 256f else 0f
                sum += (v + fine) / 32768f
            }
            l.samples[l.filled++] = sum / 2
            at += frame
        }
        if (l.filled == l.samples.size) {
            listening = null
            val strength = TestTone.strength(l.samples, nominalRate)
            main.post { hand(l, strength) }
        }
    }

    /** A place where a recording can really be heard while the cable is in. */
    fun audibleOutput(): AudioDeviceInfo? {
        if (Build.VERSION.SDK_INT < 23) return null
        val outputs = audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
        return outputs.firstOrNull { isBluetooth(it) }
            ?: outputs.firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }
    }

    fun tell() {
        onState?.invoke()
    }

    private fun change(s: State, why: String = "") {
        state = s
        problem = why
        onNotify?.invoke()
        tell()
    }

    private fun findAmp(): UsbDevice? {
        val sound = usb.deviceList.values.filter { d ->
            (0 until d.interfaceCount).any {
                val i = d.getInterface(it)
                i.interfaceClass == UsbConstants.USB_CLASS_AUDIO && i.interfaceSubclass == 2
            }
        }
        return sound.firstOrNull {
            val name = "${it.manufacturerName} ${it.productName}".lowercase(Locale.ROOT)
            name.contains("nux") || name.contains("mighty") || name.contains("cherub")
        } ?: sound.firstOrNull()
    }

    /** Take hold of the amp, so that recording can start at any moment. */
    fun arm() {
        if (armed || state == State.ASKING) return
        val found = findAmp()
        if (found == null) {
            change(State.NO_AMP)
            return
        }
        if (usb.hasPermission(found)) {
            open(found)
            return
        }
        change(State.ASKING)
        val flags = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
        usb.requestPermission(found, PendingIntent.getBroadcast(
            app, 0, Intent(PERMISSION).setPackage(app.packageName), flags))
    }

    private fun open(d: UsbDevice) {
        try {
            val c = usb.openDevice(d) ?: throw IllegalStateException("could not open")
            connection = c
            device = d
            val f = UsbSound.findFormat(c.rawDescriptors, false)
                ?: throw IllegalStateException("no recording format")
            val iface = f[0]; val alt = f[1]; val endpoint = f[2]; val packet = f[3]
            val channels = f[5]; val sampleBytes = f[6]; val uac = f[9]
            var rate = f[8]
            details = "${d.productName ?: "USB audio"} " +
                "(%04x:%04x) class %d, %d ch, %d bit in %d, packet %d".format(
                    d.vendorId, d.productId, uac, channels, f[7], sampleBytes * 8, packet)

            val all = (0 until d.interfaceCount).map { d.getInterface(it) }
            val sound = all.filter {
                it.interfaceClass == UsbConstants.USB_CLASS_AUDIO &&
                    it.interfaceSubclass in 1..2
            }
            val got = mutableListOf<Int>()
            for (id in sound.map { it.id }.distinct()) {
                if (c.claimInterface(sound.first { it.id == id }, true)) got += id
            }
            claimed = got
            if (iface !in got) throw IllegalStateException("could not claim the port")

            if (uac == 2 && f[11] != 0) rate = clock2(c, f[11], f[10], rate)
            val stream = sound.first { it.id == iface && it.alternateSetting == alt }
            if (!c.setInterface(stream)) throw IllegalStateException("could not start the stream")
            if (uac == 1 && f[12] != 0) rate = clock1(c, endpoint, rate)

            nominalRate = rate
            inInterval = f[4]
            inChannels = channels
            inBytes = sampleBytes
            playback = UsbSound.findFormat(c.rawDescriptors, true)
            val frame = channels * sampleBytes
            framesSeen = 0
            firstFrameAt = 0
            handle = UsbSound.start(c.fileDescriptor, endpoint, packet, frame, rate * frame)
            if (handle == 0L) throw IllegalStateException("no memory")
            details += ", $rate Hz, " +
                (playback?.let { "plays ${it[5]} ch ${it[7]} bit" } ?: "plays nothing")
            startReading(SampleConverter(channels, sampleBytes), frame)

            wake = (app.getSystemService(Context.POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "fretty:recorder")
                .apply { setReferenceCounted(false); acquire(12 * 60 * 60 * 1000L) }
            change(State.READY)
            RecorderService.start(app)
            waitIdle()
        } catch (e: Throwable) {
            Log.w(TAG, "open failed", e)
            release(gone = false)
            change(State.FAILED, e.message ?: "unknown")
        }
    }

    private fun int4(b: ByteArray) =
        java.nio.ByteBuffer.wrap(b).order(java.nio.ByteOrder.LITTLE_ENDIAN).int

    private fun clock2(c: UsbDeviceConnection, clock: Int, control: Int, wish: Int): Int {
        val at = (clock shl 8) or control
        fun ask(): Int {
            val b = ByteArray(4)
            return if (c.controlTransfer(0xA1, 1, 0x100, at, b, 4, 500) == 4) int4(b) else 0
        }
        val now = ask()
        if (now == wish) return now
        val b = java.nio.ByteBuffer.allocate(4)
            .order(java.nio.ByteOrder.LITTLE_ENDIAN).putInt(wish).array()
        c.controlTransfer(0x21, 1, 0x100, at, b, 4, 500)
        val after = ask()
        return if (after in 8000..192000) after else if (now in 8000..192000) now else wish
    }

    private fun clock1(c: UsbDeviceConnection, endpoint: Int, wish: Int): Int {
        val b = byteArrayOf(wish.toByte(), (wish shr 8).toByte(), (wish shr 16).toByte())
        c.controlTransfer(0x22, 0x01, 0x100, endpoint, b, 3, 500)
        val r = ByteArray(4)
        val n = c.controlTransfer(0xA2, 0x81, 0x100, endpoint, r, 3, 500)
        val now = if (n == 3) int4(r) else 0
        return if (now in 8000..192000) now else wish
    }

    /** The speed the sound really arrives at, in case the amp says otherwise. */
    private fun realRate(): Int {
        val ms = SystemClock.elapsedRealtime() - firstFrameAt
        if (firstFrameAt == 0L || ms < 4000 || lost() > 0) return nominalRate
        val measured = framesSeen * 1000.0 / ms
        if (abs(measured / nominalRate - 1) < .03) return nominalRate
        return listOf(16000, 32000, 44100, 48000, 88200, 96000)
            .minByOrNull { abs(it - measured) }!!
    }

    private fun startReading(convert: SampleConverter, frame: Int) {
        bits = convert.bits
        reading = true
        val h = handle
        reader = Thread({
            android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_URGENT_AUDIO)
            val raw = ByteArray(16384 - 16384 % frame)
            val out = ByteArray(raw.size * 3)
            var silentMs = 0
            var peak = 0
            var told = 0L
            while (reading) {
                val n = UsbSound.read(h, raw, 250)
                if (n < 0) {
                    main.post { if (h == handle) unplugged() }
                    break
                }
                if (n == 0) {
                    silentMs += 250
                    if (silentMs >= 3000) {
                        main.post { if (h == handle) streamDied() }
                        break
                    }
                    continue
                }
                silentMs = 0
                if (firstFrameAt == 0L) firstFrameAt = SystemClock.elapsedRealtime()
                else framesSeen += n / frame
                val length = convert.convert(raw, n, out)
                listening?.let { feed(it, out, length, convert.bits) }
                if (convert.peak > peak) peak = convert.peak
                var ms = 0L
                synchronized(writerLock) {
                    writer?.let { w ->
                        try {
                            w.write(out, length)
                            if (convert.peak > filePeak) filePeak = convert.peak
                            ms = w.bytes / w.frame * 1000 / nominalRate
                        } catch (e: java.io.IOException) {
                            main.post { stop("The phone's storage is full") }
                        }
                    }
                }
                val now = SystemClock.elapsedRealtime()
                if (now - told >= 60) {
                    told = now
                    val level = peak / 32768.0
                    peak = 0
                    main.post { onLevel?.invoke(level, ms) }
                }
            }
        }, "fretty-usb").also { it.start() }
    }

    fun record() {
        if (state != State.READY) return
        Recordings.stopPlaying()
        try {
            val stamp = SimpleDateFormat("yyyy-MM-dd HH-mm-ss", Locale.US).format(Date())
            val name = label.replace(Regex("[^\\p{L}\\p{N} ._-]"), "").trim().take(60)
            val file = File(Recordings.workFolder(app), "${name.ifEmpty { "Guitar" }} $stamp.wav")
            val w = WavWriter(file, bits, nominalRate)
            synchronized(writerLock) {
                filePeak = 0
                writer = w
            }
            startedAt = SystemClock.elapsedRealtime()
            change(State.RECORDING)
        } catch (e: java.io.IOException) {
            change(State.READY, "The phone's storage is full")
        }
    }

    fun stop(why: String = "") {
        if (state != State.RECORDING) return
        finishFile()
        change(State.READY, why.ifEmpty { if (filePeak < 100) "That recording is silent" else "" })
        waitIdle()
    }

    private fun finishFile() {
        val w: WavWriter?
        synchronized(writerLock) {
            w = writer
            writer = null
        }
        if (w == null) return
        try {
            w.finish(realRate())
        } catch (e: java.io.IOException) {
            Log.w(TAG, "finish", e)
        }
        val loudest = filePeak * 100 / 32768
        last = "Last recording: ${w.bytes / w.frame / nominalRate} s, loudest $loudest%"
        Recordings.publish(app, w.file) { recordingSaved() }
    }

    private fun recordingSaved() {
        main.post {
            saved++
            tell()
        }
    }

    private fun unplugged() {
        if (connection == null) return
        val was = state == State.RECORDING
        finishFile()
        release(gone = true)
        change(State.NO_AMP, if (was) "The USB cable came out. The recording is saved." else "")
        RecorderService.stop(app)
    }

    private fun streamDied() {
        finishFile()
        release(gone = false)
        change(State.FAILED, "the amp sent no sound")
        RecorderService.stop(app)
    }

    /** Let go of the amp, and give its port back to Android. */
    fun close() {
        if (state == State.RECORDING) finishFile()
        release(gone = false)
        change(State.OFF)
        RecorderService.stop(app)
    }

    private fun release(gone: Boolean) {
        LoopPedal.close()
        MusicFeed.stop()
        musicOpen = false
        main.removeCallbacks(idle)
        reading = false
        reader?.join(1500)
        reader = null
        if (handle != 0L) UsbSound.stop(handle)
        handle = 0
        connection?.let { c ->
            if (!gone) {
                val d = device
                for (id in claimed) {
                    if (d != null) {
                        (0 until d.interfaceCount).map { d.getInterface(it) }
                            .firstOrNull { it.id == id && it.alternateSetting == 0 }
                            ?.let { c.setInterface(it); c.releaseInterface(it) }
                    }
                }
                for (id in claimed) UsbSound.giveBack(c.fileDescriptor, id)
            }
            c.close()
        }
        connection = null
        device = null
        claimed = listOf()
        wake?.let { if (it.isHeld) it.release() }
        wake = null
    }

    // don't keep the phone awake all night for a cable that was forgotten
    private val idle: Runnable = Runnable {
        if (state != State.READY) return@Runnable
        if (MusicFeed.on || LoopPedal.on) waitIdle() else close()
    }

    private fun waitIdle() {
        main.removeCallbacks(idle)
        main.postDelayed(idle, IDLE_LIMIT)
    }

    fun lost(): Long = if (handle != 0L) UsbSound.lostBytes(handle) else 0
}
