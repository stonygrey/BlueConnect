// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.domain

import com.stonygrey.blueconnect.abstractions.BlueConnectOptions
import com.stonygrey.blueconnect.core.IoLog
import com.stonygrey.zaffre.data.LinkLogSettings
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/**
 * The switch and the size of [LinkCapture], and how much it holds. [capacity]
 * and [used] are byte counts of the text that [LinkCapture.export] returns,
 * and [lines] is the number of lines in it.
 */
data class LinkCaptureState(val isEnabled: Boolean, val capacity: Int, val used: Int, val lines: Int) {
    /**
     * The line under the caption of the card, for example "1.2 MB of 8 MB
     * used, 7,412 lines". The amount held is in kilobytes below 1 MB, and in
     * megabytes with one decimal place from there.
     */
    fun usageText(locale: Locale = Locale.getDefault()): String {
        val held =
            if (used < LinkCapture.MEGABYTE) String.format(locale, "%,.0f KB", used / 1024.0)
            else String.format(locale, "%,.1f MB", used / LinkCapture.MEGABYTE.toDouble())
        return "$held of ${LinkCapture.capacityText(capacity)} used, ${String.format(locale, "%,d", lines)} ${if (lines == 1) "line" else "lines"}"
    }
}

/**
 * The link log: the most recent `_BLE_IO` lines of [lines], kept in memory
 * while the switch is on. The lines are those of every session, with any
 * device. Each line is kept as the text of one line of a log file: the time,
 * a space, the line, and a line feed. `zaffre trace` reads a file of such
 * lines.
 *
 * The capacity is a byte count of that text, so the text that [export]
 * returns is never longer than the capacity. A line that would take the
 * total over the capacity is added after the oldest lines are dropped, whole,
 * until it fits.
 *
 * It writes no file, and what it holds is gone when the app ends. The switch
 * and the capacity are read from [settings] when it is constructed and
 * stored there when they change. With nothing stored, the switch is on and
 * the capacity is [DEFAULT_CAPACITY].
 *
 * While the switch is on, the value of [options] has `logPlaintext` set, so
 * that the lines include each request and response as plaintext, and while
 * it is off the flag is clear. `DeviceSession`, `CommandRunner`, `SoakLoop`,
 * and `McuMgrSessions` read the value when they create a session, so a
 * session that is open when the switch changes keeps the setting it was
 * created with.
 */
class LinkCapture(
    private val lines: Flow<IoLog.Line>,
    private val options: MutableStateFlow<BlueConnectOptions>,
    private val settings: LinkLogSettings,
    private val scope: CoroutineScope,
) {
    companion object {
        const val MEGABYTE = 1 shl 20
        const val DEFAULT_CAPACITY = 8 * MEGABYTE

        /** The capacities that [setCapacity] takes: 2, 4, 8, 16 and 32 MB. */
        val CAPACITIES: List<Int> = listOf(2, 4, 8, 16, 32).map { it * MEGABYTE }

        private val timeFormat = DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ss.SSSSSSSxxx", Locale.ROOT)
        private val fileNameFormat = DateTimeFormatter.ofPattern("'zaffre-link-'yyyyMMdd-HHmmss'.log'", Locale.ROOT)

        /** A capacity as the Size list shows it, for example "8 MB". */
        fun capacityText(capacity: Int): String = "${capacity / MEGABYTE} MB"

        /**
         * The time in front of a line of the file, in the one form that
         * `zaffre trace` reads: local time with seven decimal places of a
         * second and the offset from UTC, for example
         * `2026-11-30T17:02:11.1081230-08:00`.
         */
        fun timeText(time: Instant, zone: ZoneId = ZoneId.systemDefault()): String = timeFormat.format(time.atZone(zone))

        /** The name of an exported file, from the local time of the export, for example `zaffre-link-20261201-141503.log`. */
        fun fileName(time: Instant, zone: ZoneId = ZoneId.systemDefault()): String = fileNameFormat.format(time.atZone(zone))
    }

    /**
     * Taken for every read and write of the fields below. The collector of
     * [lines] runs on the threads of [scope], and the other methods are
     * called from the user interface. The state is published with the lock
     * taken, so that the states are published in the order of the changes.
     */
    private val lock = Any()

    /** One array for each line, oldest first. */
    private val kept = ArrayDeque<ByteArray>()
    private var used = 0
    private var enabled = false

    // A build with other choices of capacity may have stored a value that is
    // not one of CAPACITIES. The capacity is then the default.
    private var capacity = settings.capacity?.takeIf { it in CAPACITIES } ?: DEFAULT_CAPACITY

    /** The collector of [lines], which is null while the switch is off. */
    private var collector: Job? = null
    private val _state = MutableStateFlow(LinkCaptureState(false, capacity, 0, 0))
    val state: StateFlow<LinkCaptureState> = _state.asStateFlow()

    init {
        synchronized(lock) {
            apply(settings.enabled ?: true)
            publish()
        }
    }

    /** Turns the log on or off. Turning it off keeps the lines it holds. */
    fun setEnabled(enabled: Boolean) {
        synchronized(lock) {
            if (enabled == this.enabled) return
            settings.enabled = enabled
            apply(enabled)
            publish()
        }
    }

    /**
     * Sets the capacity to one of [CAPACITIES], and throws
     * [IllegalArgumentException] for any other value. A capacity below what
     * is held drops the oldest lines until the rest fits.
     */
    fun setCapacity(capacity: Int) {
        require(capacity in CAPACITIES) { "The capacity is 2, 4, 8, 16 or 32 MB." }
        synchronized(lock) {
            settings.capacity = capacity
            this.capacity = capacity
            dropUntil(capacity)
            publish()
        }
    }

    /** Drops every line. */
    fun clear() {
        synchronized(lock) {
            kept.clear()
            used = 0
            publish()
        }
    }

    /** Returns the text of every line held, oldest first. */
    fun export(): ByteArray {
        synchronized(lock) {
            val text = ByteArray(used)
            var at = 0
            for (line in kept) {
                line.copyInto(text, at)
                at += line.size
            }
            return text
        }
    }

    private fun take(line: IoLog.Line) {
        val text = "${timeText(line.time)} ${line.text}\n".toByteArray(Charsets.UTF_8)
        synchronized(lock) {
            // A line that the collector was given before the switch was
            // turned off can arrive after it, and is not kept. A line longer
            // than the capacity is not kept either, because the export would
            // then be longer than the capacity.
            if (!enabled || text.size > capacity) return
            dropUntil(capacity - text.size)
            kept.addLast(text)
            used += text.size
            publish()
        }
    }

    /** Sets the plaintext flag, and starts the collector of [lines] or cancels it. */
    private fun apply(enabled: Boolean) {
        this.enabled = enabled
        options.update { it.copy(logPlaintext = enabled) }
        collector?.cancel()
        // Undispatched, so that the collector is subscribed when this
        // function returns, and holds the lines of a session that starts
        // before the coroutine is next resumed.
        collector = if (enabled) scope.launch(start = CoroutineStart.UNDISPATCHED) { lines.collect { take(it) } } else null
    }

    /** Drops the oldest lines until no more than [limit] bytes are held. */
    private fun dropUntil(limit: Int) {
        while (used > limit) used -= kept.removeFirst().size
    }

    private fun publish() {
        _state.value = LinkCaptureState(enabled, capacity, used, kept.size)
    }
}
