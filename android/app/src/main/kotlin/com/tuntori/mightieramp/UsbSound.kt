package com.tuntori.mightieramp

/** The small C library that reads the amp's USB port. See native/fretty_usb.c */
object UsbSound {
    init {
        System.loadLibrary("frettyusb")
    }

    /** The best way to get sound from the device, or with [out] to it. */
    @JvmStatic external fun findFormat(raw: ByteArray, out: Boolean): IntArray?
    @JvmStatic external fun start(fd: Int, endpoint: Int, packet: Int, frame: Int, bytesPerSecond: Int): Long
    @JvmStatic external fun read(handle: Long, to: ByteArray, waitMs: Int): Int
    @JvmStatic external fun lostBytes(handle: Long): Long
    @JvmStatic external fun stop(handle: Long)
    @JvmStatic external fun musicStart(
        handle: Long, endpoint: Int, packet: Int, channels: Int, sampleBytes: Int,
        interval: Int, inInterval: Int, rate: Int
    ): Boolean
    @JvmStatic external fun musicWrite(handle: Long, sound: ShortArray, frames: Int, gain: Float)
    @JvmStatic external fun musicStop(handle: Long)
    @JvmStatic external fun giveBack(fd: Int, iface: Int): Int
}
