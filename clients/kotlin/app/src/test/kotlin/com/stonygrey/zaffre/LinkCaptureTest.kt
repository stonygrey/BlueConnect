// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre

import com.stonygrey.blueconnect.abstractions.BlueConnectOptions
import com.stonygrey.blueconnect.core.IoLog
import com.stonygrey.blueconnect.core.SegmentHeader
import com.stonygrey.zaffre.data.LinkLogSettings
import com.stonygrey.zaffre.domain.LinkCapture
import com.stonygrey.zaffre.domain.LinkCaptureState
import java.time.Instant
import java.time.ZoneId
import java.util.Locale
import kotlin.concurrent.thread
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * [LinkCapture], given lines through a flow as `IoLog.lines` gives them. The
 * scope is unconfined, so the collector has taken a line when `tryEmit`
 * returns. A numbered line is a `message` line whose frame starts with its
 * number in four bytes, so that a test can read from the export which lines
 * were kept.
 */
class LinkCaptureTest {
    private companion object {
        const val MB = 1024 * 1024

        /** The frame length of a numbered line in the capacity tests. Its line is 4,087 bytes of text. */
        const val LONG_FRAME = 2000
    }

    private class MemorySettings(override var enabled: Boolean? = null, override var capacity: Int? = null) : LinkLogSettings

    private val lines = MutableSharedFlow<IoLog.Line>(extraBufferCapacity = Int.MAX_VALUE)
    private val options = MutableStateFlow(BlueConnectOptions())
    private val settings = MemorySettings()
    private val scope = CoroutineScope(Dispatchers.Unconfined)

    @After
    fun cancelScope() = scope.cancel()

    private fun capture() = LinkCapture(lines, options, settings, scope)

    private fun log(text: String, time: Instant = Instant.now()) {
        lines.tryEmit(IoLog.Line(time, text))
    }

    private fun logNumbered(number: Int, frameLength: Int = 4) {
        val frame = ByteArray(frameLength)
        for (i in 0 until 4) frame[i] = (number ushr (8 * i)).toByte()
        log(IoLog.message("write", 0x02, frame))
    }

    private fun exportedLines(capture: LinkCapture): List<String> {
        val text = capture.export().toString(Charsets.UTF_8)
        if (text.isEmpty()) return emptyList()
        assertTrue(text.endsWith("\n"))
        return text.dropLast(1).split('\n')
    }

    /** The numbers of the lines in the export, read from the first eight hex digits of each. */
    private fun exportedNumbers(capture: LinkCapture): List<Int> =
        exportedLines(capture).map { line ->
            val hex = line.substringAfter(" hex=")
            (0 until 4).sumOf { hex.substring(it * 2, it * 2 + 2).toInt(16) shl (8 * it) }
        }

    @Test
    fun theSwitchIsOnAndTheCapacityIs8MBWithNothingStored() {
        val capture = capture()
        assertEquals(LinkCaptureState(true, 8 * MB, 0, 0), capture.state.value)
        assertTrue(options.value.logPlaintext)

        logNumbered(1)
        assertEquals(listOf(1), exportedNumbers(capture))
    }

    @Test
    fun nothingIsKeptWhileTheSwitchIsOff() {
        val capture = capture()
        capture.setEnabled(false)
        assertFalse(options.value.logPlaintext)
        assertEquals(0, lines.subscriptionCount.value)

        logNumbered(1)
        logNumbered(2)
        assertEquals(LinkCaptureState(false, 8 * MB, 0, 0), capture.state.value)
        assertEquals(0, capture.export().size)
    }

    @Test
    fun linesAreKeptInOrderWhileTheSwitchIsOn() {
        val capture = capture()
        for (number in 1..5) logNumbered(number)
        assertEquals(listOf(1, 2, 3, 4, 5), exportedNumbers(capture))
        assertEquals(5, capture.state.value.lines)
        assertEquals(capture.export().size, capture.state.value.used)
    }

    @Test
    fun turningTheSwitchOffKeepsTheLinesAndAddsNoMore() {
        val capture = capture()
        logNumbered(1)
        capture.setEnabled(false)
        logNumbered(2)
        assertEquals(listOf(1), exportedNumbers(capture))
        assertFalse(capture.state.value.isEnabled)
        assertFalse(options.value.logPlaintext)

        capture.setEnabled(true)
        logNumbered(3)
        assertEquals(listOf(1, 3), exportedNumbers(capture))
        assertTrue(options.value.logPlaintext)
        assertEquals(1, lines.subscriptionCount.value)
    }

    @Test
    fun theOldestWholeLinesAreDroppedAtCapacityAndTheTotalNeverExceedsIt() {
        val capture = capture()
        capture.setCapacity(2 * MB)
        val count = 700
        var largest = 0
        for (number in 1..count) {
            logNumbered(number, LONG_FRAME)
            largest = maxOf(largest, capture.state.value.used)
        }
        // Every line is the same length, so the lines kept are the newest
        // ones that fit, and one more would not.
        val text = capture.export()
        val lineLength = text.size / capture.state.value.lines
        val kept = 2 * MB / lineLength
        assertTrue(kept < count)
        assertEquals((count - kept + 1..count).toList(), exportedNumbers(capture))
        assertEquals(kept * lineLength, text.size)
        assertEquals(text.size, capture.state.value.used)
        assertEquals(kept * lineLength, largest)
        assertTrue(largest <= 2 * MB)
    }

    @Test
    fun aSmallerCapacityDropsTheOldestLinesAndALargerOneDropsNone() {
        val capture = capture()
        val count = 700
        for (number in 1..count) logNumbered(number, LONG_FRAME)
        assertEquals(count, capture.state.value.lines)
        val lineLength = capture.state.value.used / count

        capture.setCapacity(2 * MB)
        val kept = 2 * MB / lineLength
        assertEquals(LinkCaptureState(true, 2 * MB, kept * lineLength, kept), capture.state.value)
        assertEquals((count - kept + 1..count).toList(), exportedNumbers(capture))

        capture.setCapacity(32 * MB)
        assertEquals(LinkCaptureState(true, 32 * MB, kept * lineLength, kept), capture.state.value)
    }

    @Test
    fun eachOfTheFiveCapacitiesIsTakenAndAnyOtherIsRefused() {
        val capture = capture()
        assertEquals(listOf(2 * MB, 4 * MB, 8 * MB, 16 * MB, 32 * MB), LinkCapture.CAPACITIES)
        for (capacity in LinkCapture.CAPACITIES) {
            capture.setCapacity(capacity)
            assertEquals(capacity, capture.state.value.capacity)
        }
        assertThrows(IllegalArgumentException::class.java) { capture.setCapacity(MB) }
        assertThrows(IllegalArgumentException::class.java) { capture.setCapacity(6 * MB) }
        assertEquals(32 * MB, capture.state.value.capacity)
    }

    @Test
    fun clearEmptiesIt() {
        val capture = capture()
        logNumbered(1)
        logNumbered(2)
        capture.clear()
        assertEquals(LinkCaptureState(true, 8 * MB, 0, 0), capture.state.value)
        assertEquals(0, capture.export().size)

        logNumbered(3)
        assertEquals(listOf(3), exportedNumbers(capture))
    }

    @Test
    fun eachExportedLineIsTheTimeASpaceTheLineAndALineFeed() {
        val capture = capture()
        val time = Instant.parse("2026-12-01T01:02:11.108123Z")
        val texts = listOf(
            IoLog.plain("write", byteArrayOf(0x08, 0x01)),
            IoLog.message("write", 0x02, byteArrayOf(0x02, 0xAA.toByte(), 0xBB.toByte())),
            IoLog.segment("write", 3, SegmentHeader.START or SegmentHeader.END, byteArrayOf(0x33, 0x02, 0xAA.toByte(), 0xBB.toByte())),
            IoLog.segment("read", 4, SegmentHeader.START, byteArrayOf(0x41, 0x02)),
        )
        for (text in texts) log(text, time)

        val expected = texts.joinToString("") { "${LinkCapture.timeText(time)} $it\n" }
        assertEquals(expected, capture.export().toString(Charsets.UTF_8))
        assertEquals(LinkCaptureState(true, 8 * MB, expected.length, 4), capture.state.value)

        // Four digits of the year to seven decimal places of the second,
        // then the offset from UTC with a sign and a colon.
        val form = Regex("""\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{7}[+-]\d{2}:\d{2}""")
        for (line in exportedLines(capture)) {
            assertTrue(form.matches(line.substringBefore(' ')))
            assertTrue(line.substringAfter(' ').startsWith("_BLE_IO "))
        }
    }

    @Test
    fun theTimeIsLocalWithSevenDecimalPlacesAndTheOffset() {
        val time = Instant.parse("2026-12-01T01:02:11.108123Z")
        assertEquals("2026-11-30T17:02:11.1081230-08:00", LinkCapture.timeText(time, ZoneId.of("America/Los_Angeles")))
        assertEquals("2026-12-01T06:32:11.1081230+05:30", LinkCapture.timeText(time, ZoneId.of("Asia/Kolkata")))
        assertEquals("2026-12-01T01:02:11.1081230+00:00", LinkCapture.timeText(time, ZoneId.of("UTC")))
    }

    @Test
    fun theFileNameIsTheLocalTimeOfTheExport() {
        val time = Instant.parse("2026-12-01T01:02:11.108123Z")
        assertEquals("zaffre-link-20261130-170211.log", LinkCapture.fileName(time, ZoneId.of("America/Los_Angeles")))
    }

    @Test
    fun theUsageLineGivesKilobytesBelow1MBAndMegabytesFromThere() {
        assertEquals("0 KB of 8 MB used, 0 lines", LinkCaptureState(true, 8 * MB, 0, 0).usageText(Locale.US))
        assertEquals("0 KB of 2 MB used, 1 line", LinkCaptureState(true, 2 * MB, 104, 1).usageText(Locale.US))
        assertEquals("500 KB of 8 MB used, 2,500 lines", LinkCaptureState(true, 8 * MB, 500 * 1024, 2500).usageText(Locale.US))
        assertEquals("1.2 MB of 8 MB used, 7,412 lines", LinkCaptureState(true, 8 * MB, 1_258_291, 7412).usageText(Locale.US))
        assertEquals("32.0 MB of 32 MB used, 300,000 lines", LinkCaptureState(false, 32 * MB, 32 * MB, 300_000).usageText(Locale.US))
    }

    @Test
    fun theSwitchAndTheCapacityAreStoredAndReadByTheNextCapture() {
        val first = capture()
        assertNull(settings.enabled)
        assertNull(settings.capacity)
        first.setCapacity(16 * MB)
        first.setEnabled(false)
        assertEquals(false, settings.enabled)
        assertEquals(16 * MB, settings.capacity)

        val nextOptions = MutableStateFlow(BlueConnectOptions(logPlaintext = true))
        val next = LinkCapture(lines, nextOptions, settings, scope)
        assertEquals(LinkCaptureState(false, 16 * MB, 0, 0), next.state.value)
        assertFalse(nextOptions.value.logPlaintext)
        logNumbered(1)
        assertEquals(0, next.state.value.lines)
    }

    @Test
    fun aStoredCapacityThatIsNotOneOfTheFiveIsReadAsTheDefault() {
        settings.capacity = 6 * MB
        assertEquals(8 * MB, capture().state.value.capacity)
    }

    @Test
    fun linesLoggedOnSeveralThreadsAreAllKeptWhole() {
        val capture = capture()
        val threads = 8
        val each = 500
        (0 until threads).map { index -> thread { for (i in 0 until each) logNumbered(index * each + i) } }.forEach { it.join() }
        assertEquals((0 until threads * each).toList(), exportedNumbers(capture).sorted())
        assertEquals(LinkCaptureState(true, 8 * MB, capture.export().size, threads * each), capture.state.value)
    }
}
