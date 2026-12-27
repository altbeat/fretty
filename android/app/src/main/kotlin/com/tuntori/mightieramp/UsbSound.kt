package com.tuntori.mightieramp

/** The small C library that reads the amp's USB port. See native/fretty_usb.c */
object UsbSound {
    init {
        System.loadLibrary("frettyusb")
    }

    @JvmStatic external fun findFormat(raw: ByteArray): IntArray?
    @JvmStatic external fun start(fd: Int, endpoint: Int, packet: Int, frame: Int, bytesPerSecond: Int): Long
    @JvmStatic external fun read(handle: Long, to: ByteArray, waitMs: Int): Int
    @JvmStatic external fun lostBytes(handle: Long): Long
    @JvmStatic external fun stop(handle: Long)
    @JvmStatic external fun giveBack(fd: Int, iface: Int): Int
}
