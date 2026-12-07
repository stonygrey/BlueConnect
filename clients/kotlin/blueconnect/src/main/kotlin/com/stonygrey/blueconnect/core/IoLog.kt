// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect.core

import java.time.Instant
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.asSharedFlow

/**
 * The device I/O log lines, in the exact format `zaffre trace` parses. This
 * module has no Logcat, so the app installs a [Sink] that forwards to
 * `android.util.Log`; the default sink drops everything, which is what the
 * JVM tests need.
 *
 * [lines] emits each `_BLE_IO` line as it is logged, with its time, and none
 * of the other lines that go to the sink.
 */
object IoLog {
    const val PREFIX = "_BLE_IO"
    const val TAG = "BlueConnect"

    interface Sink {
        fun info(tag: String, line: String)
        fun warn(tag: String, line: String)
        fun debug(tag: String, line: String)
    }

    @Volatile
    var sink: Sink = object : Sink {
        override fun info(tag: String, line: String) {}
        override fun warn(tag: String, line: String) {}
        override fun debug(tag: String, line: String) {}
    }

    /** One `_BLE_IO` line, from the prefix to the end of the hex, and the time at which it was logged. */
    data class Line(val time: Instant, val text: String)

    private val emitted = MutableSharedFlow<Line>(extraBufferCapacity = Int.MAX_VALUE)

    /**
     * Every `_BLE_IO` line that is logged while a collector is subscribed, by
     * any link in the process, in the order in which the lines were logged.
     * The flow has no replay, and its buffer has no limit, so a line is
     * dropped only when there is no collector.
     */
    val lines: SharedFlow<Line> = emitted.asSharedFlow()

    /**
     * Writes one `_BLE_IO` line to the sink and emits it to [lines]. The time
     * is taken with the lock held, because a read and a write are logged on
     * different threads, and the lines are then emitted in the order of
     * their times.
     */
    internal fun io(line: String) {
        sink.info(TAG, line)
        synchronized(emitted) { emitted.tryEmit(Line(Instant.now(), line)) }
    }

    fun info(line: String) = sink.info(TAG, line)

    fun warn(line: String) = sink.warn(TAG, line)

    fun debug(line: String) = sink.debug(TAG, line)

    fun message(direction: String, type: Int, bytes: ByteArray): String =
        "$PREFIX message $direction type=${"%02x".format(type and 0xFF)} len=${bytes.size} hex=${hex(bytes)}"

    fun segment(direction: String, seq: Int, flags: Int, bytes: ByteArray): String =
        "$PREFIX segment $direction seq=$seq flags=${formatFlags(flags)} len=${bytes.size} hex=${hex(bytes)}"

    /**
     * A request or a response as it is before sealing or after opening: the
     * encoded `Link.Request` or `Link.Response`, with any fields of the
     * application behind it. `SecureLink` logs this line only when
     * `BlueConnectOptions.logPlaintext` is set.
     */
    fun plain(direction: String, bytes: ByteArray): String = "$PREFIX plain $direction len=${bytes.size} hex=${hex(bytes)}"

    fun formatFlags(flags: Int): String {
        val parts = ArrayList<String>(3)
        if (flags and SegmentHeader.START != 0) parts.add("start")
        if (flags and SegmentHeader.END != 0) parts.add("end")
        if (flags and SegmentHeader.ABORT != 0) parts.add("abort")
        return if (parts.isEmpty()) "none" else parts.joinToString("+")
    }

    private val digits = "0123456789ABCDEF".toCharArray()

    /** Uppercase hex with no separators, as `Convert.ToHexString` produces. */
    fun hex(bytes: ByteArray): String {
        val out = CharArray(bytes.size * 2)
        for ((i, b) in bytes.withIndex()) {
            val v = b.toInt() and 0xFF
            out[i * 2] = digits[v ushr 4]
            out[i * 2 + 1] = digits[v and 0x0F]
        }
        return String(out)
    }
}
