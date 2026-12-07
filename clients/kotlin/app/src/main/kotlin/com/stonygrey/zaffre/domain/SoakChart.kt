// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.domain

import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.ceil

/** The two graphs of the Soak test page. */
enum class SoakView {
    /** Connect time against the cycle number, with the failed cycles marked under it. */
    OVER_THE_RUN,

    /** How many cycles had a connect time in each band of milliseconds. */
    DISTRIBUTION,
}

/**
 * One point of the graph of connect time against the cycle number. It is one
 * cycle while the run has no more cycles than the graph has columns. In a
 * longer run it is several cycles in a row, [started] is the start of the
 * first of them, and [connectMs] is the longest of theirs.
 */
data class SoakColumn(
    val firstCycle: Int,
    val lastCycle: Int,
    val started: Instant,
    val connectMs: Double?,
    val connectionFailures: Int,
    val commandFailures: Int,
)

/**
 * The connect times of a run counted into bands of [bandWidth] milliseconds.
 * The first band starts at [lowerBound]. [counts] is empty when no cycle of
 * the run has a connect time.
 */
data class SoakHistogram(val lowerBound: Int, val bandWidth: Int, val counts: List<Int>)

/** The gridlines of a vertical axis: [step] between them, and [divisions] of them above zero. */
data class SoakAxis(val step: Int, val divisions: Int) {
    val top: Int get() = step * divisions
}

/**
 * The arithmetic and the text of the two graphs of the Soak test page. It
 * has no state and draws nothing. `SoakDrawing` draws from what it returns.
 */
object SoakChart {
    private val clockFormat = DateTimeFormatter.ofPattern("HH:mm:ss", Locale.ROOT)
    private val startFormat = DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss", Locale.ROOT)
    private val fileNameFormat = DateTimeFormatter.ofPattern("yyyyMMdd-HHmmss", Locale.ROOT)

    /**
     * The samples as at most [limit] columns, in cycle order. A run of more
     * cycles than that is divided into [limit] groups of neighbouring
     * cycles. A column keeps the longest connect time of its group, because
     * a slow connection is what the graph is read for, and it keeps the
     * count of each kind of failure.
     */
    fun columns(samples: List<SoakSample>, limit: Int): List<SoakColumn> {
        require(limit >= 1) { "The limit is 1 or more." }
        val columns = ArrayList<SoakColumn>(minOf(samples.size, limit))
        samples.forEachIndexed { index, sample ->
            val connectionFailures = if (sample.result == SoakResult.CONNECTION_FAILED) 1 else 0
            val commandFailures = if (sample.result == SoakResult.COMMAND_FAILED) 1 else 0
            if (columnOf(index, samples.size, limit) == columns.size) {
                columns += SoakColumn(sample.cycle, sample.cycle, sample.started, sample.connectMs, connectionFailures, commandFailures)
            } else {
                val current = columns.last()
                columns[columns.lastIndex] = current.copy(
                    lastCycle = sample.cycle,
                    connectMs = listOfNotNull(current.connectMs, sample.connectMs).maxOrNull(),
                    connectionFailures = current.connectionFailures + connectionFailures,
                    commandFailures = current.commandFailures + commandFailures,
                )
            }
        }
        return columns
    }

    /** The column that has the sample at [index] of [count] samples. */
    fun columnOf(index: Int, count: Int, limit: Int): Int =
        if (count <= limit) index else (index.toLong() * limit / count).toInt()

    /**
     * The gridlines of a vertical axis that reaches [largest]: the distance
     * between them from [step], and how many of them are above zero, which
     * is [most] or fewer. The count varies so that the largest value is in
     * the top third of the axis or higher. An axis has one gridline above
     * zero when [largest] is 0.
     */
    fun axis(largest: Double, smallest: Int, most: Int = 5): SoakAxis {
        val step = step(largest, smallest, most)
        return SoakAxis(step, maxOf(1, ceil(largest / step).toInt()))
    }

    /**
     * The gridlines of the histogram's count axis, from [axis]. The count of
     * the tallest bar is printed above that bar and is [countRoom] high on a
     * plot [plotHeight] high. The axis is the one for a bar that much taller
     * than [tallest], so the count is under the top gridline.
     */
    fun countAxis(tallest: Int, plotHeight: Float, countRoom: Float): SoakAxis =
        axis(tallest.toDouble() * plotHeight / (plotHeight - countRoom), smallest = 1)

    /**
     * The distance between the gridlines of an axis that reaches [largest]
     * with [divisions] of them above zero or fewer. It is the first value of
     * [smallest] times 1, 2, 5, 10, 20, 50 and so on that is large enough.
     */
    fun step(largest: Double, smallest: Int, divisions: Int = 4): Int {
        var step = smallest
        var doublings = 0
        while (step.toLong() * divisions < largest) {
            // From a value that starts with 2, the next is 5, which is 2.5 times it.
            step = if (doublings % 3 == 1) step * 5 / 2 else step * 2
            doublings++
        }
        return step
    }

    /**
     * The connect times in at most [limit] bands. The band width is the
     * smallest of 10, 20, 50, 100 ms and so on that covers the shortest and
     * the longest time in that many bands. A time on the boundary of two
     * bands is counted in the upper one.
     */
    fun histogram(samples: List<SoakSample>, limit: Int = 12): SoakHistogram {
        require(limit >= 1) { "The limit is 1 or more." }
        val times = samples.mapNotNull { it.connectMs }
        if (times.isEmpty()) return SoakHistogram(0, 0, emptyList())
        val shortest = times.min()
        val longest = times.max()
        var width = 10
        var doublings = 0
        while (band(longest, width) - band(shortest, width) + 1 > limit) {
            width = if (doublings % 3 == 1) width * 5 / 2 else width * 2
            doublings++
        }
        val first = band(shortest, width)
        val counts = IntArray(band(longest, width) - first + 1)
        for (time in times) counts[band(time, width) - first]++
        return SoakHistogram(first * width, width, counts.toList())
    }

    private fun band(milliseconds: Double, width: Int): Int = (milliseconds / width).toInt()

    /**
     * The run in one sentence, for example "80 cycles, connect time 601 to
     * 1,640 ms, 2 connection failures, 1 command failure". It is the
     * accessible name of the page's graph and a line of the shared image.
     */
    fun summary(samples: List<SoakSample>): String {
        val connectionFailures = samples.count { it.result == SoakResult.CONNECTION_FAILED }
        val commandFailures = samples.count { it.result == SoakResult.COMMAND_FAILED }
        val times = samples.mapNotNull { it.connectMs }
        val range = if (times.isEmpty()) "no connect time" else "connect time ${number(times.min())} to ${number(times.max())} ms"
        return "${count(samples.size, "cycle")}, $range, ${count(connectionFailures, "connection failure")}, ${count(commandFailures, "command failure")}"
    }

    /**
     * The line under the title of the graph, which says what is drawn. For a
     * run of more cycles than [limit], the graph of [SoakView.OVER_THE_RUN]
     * has merged columns, and the caption gives the largest number of cycles
     * in one column.
     */
    fun caption(view: SoakView, samples: List<SoakSample>, limit: Int): String =
        when (view) {
            SoakView.OVER_THE_RUN ->
                if (samples.size <= limit) "Milliseconds, for each cycle of the run"
                else "Milliseconds, each point the slowest of up to ${(samples.size + limit - 1) / limit} cycles"
            SoakView.DISTRIBUTION -> {
                val histogram = histogram(samples)
                if (histogram.counts.isEmpty()) "Number of cycles in each band of connect time"
                else "Number of cycles in each ${histogram.bandWidth} ms band"
            }
        }

    /**
     * The line under the graph of [SoakView.DISTRIBUTION] when some cycles
     * have no connect time and so are in no band, for example "37 of 40
     * cycles. A cycle that failed before it connected has no connect time."
     * It is null when every cycle is counted, and for the other view.
     */
    fun note(view: SoakView, samples: List<SoakSample>): String? {
        if (view != SoakView.DISTRIBUTION) return null
        val counted = samples.count { it.connectMs != null }
        if (counted == samples.size) return null
        return "${number(counted)} of ${count(samples.size, "cycle")}. A cycle that failed before it connected has no connect time."
    }

    /**
     * The two lines of the box beside a selected column. The first is the
     * cycle and its start time, "Cycle 6 at 21:06:40", or the range of
     * cycles of a merged column, "Cycles 1,201 to 1,208". The second is the
     * connect time and the failures: "3,561 ms, command failed" for one
     * cycle, and "slowest 3,561 ms, 2 failed" for a merged column.
     */
    fun callout(column: SoakColumn, zone: ZoneId = ZoneId.systemDefault()): Pair<String, String> {
        val single = column.firstCycle == column.lastCycle
        val first =
            if (single) "Cycle ${number(column.firstCycle)} at ${clockFormat.format(column.started.atZone(zone))}"
            else "Cycles ${number(column.firstCycle)} to ${number(column.lastCycle)}"
        val parts = mutableListOf<String>()
        column.connectMs?.let { parts += "${if (single) "" else "slowest "}${number(it)} ms" }
        val failures = column.connectionFailures + column.commandFailures
        if (single) {
            if (column.connectionFailures > 0) parts += "connection failed"
            if (column.commandFailures > 0) parts += "command failed"
        } else if (failures > 0) {
            parts += "$failures failed"
        }
        return first to parts.joinToString(", ")
    }

    /**
     * The top edge of the box beside a selected column, whose point is at
     * [pointY]. The box is [gap] under [plotTop]. When the point is in the
     * rows that the box covers there, or within [clearance] under them, the
     * box is [gap] above [plotBottom], so that it does not cover the point.
     * A column with no connect time has no point, and [pointY] is null.
     */
    fun calloutTop(pointY: Float?, plotTop: Float, plotBottom: Float, boxHeight: Float, gap: Float, clearance: Float): Float =
        if (pointY != null && pointY < plotTop + gap + boxHeight + clearance) plotBottom - boxHeight - gap else plotTop + gap

    /**
     * The middle of the count above the histogram's tallest bar. The count
     * is [width] wide with its background, and it is centred on
     * [barMiddle]. Where that would put part of it outside the plot, which
     * is from [plotLeft] to [plotRight], it is at the plot's edge.
     */
    fun countMiddle(barMiddle: Float, width: Float, plotLeft: Float, plotRight: Float): Float =
        maxOf(plotLeft + width / 2, minOf(barMiddle, plotRight - width / 2))

    /**
     * The four lines above the graph in the shared image: a title, [device]
     * with the start of the run, [summary], and [caption] with [note] after
     * it when there is one. [device] is the name the Soak test page shows.
     */
    fun imageHeader(device: String, started: Instant, samples: List<SoakSample>, view: SoakView, limit: Int, zone: ZoneId = ZoneId.systemDefault()): List<String> {
        val caption = caption(view, samples, limit)
        return listOf(
            "Soak test: connect time",
            "$device, started ${startFormat.format(started.atZone(zone))}",
            summary(samples),
            note(view, samples)?.let { "$caption. $it" } ?: caption,
        )
    }

    /** The name of a shared file, from the local time the run started at, for example `zaffre-soak-20261201-210241.csv`. */
    fun fileName(started: Instant, extension: String, zone: ZoneId = ZoneId.systemDefault()): String =
        "zaffre-soak-${fileNameFormat.format(started.atZone(zone))}.$extension"

    /** A whole number with a comma between its thousands, whatever the phone's region: "1,640". */
    fun number(value: Int): String = String.format(Locale.ROOT, "%,d", value)

    /** A time in milliseconds, rounded to a whole number, as [number] writes it. */
    fun number(milliseconds: Double): String = String.format(Locale.ROOT, "%,.0f", milliseconds)

    private fun count(count: Int, noun: String): String = "${number(count)} $noun${if (count == 1) "" else "s"}"
}

/** The samples of a soak run as a CSV file, which the Soak test page shares. */
object SoakCsv {
    /** The first line of the file. */
    const val HEADER = "cycle,started,connect_ms,result"

    private val startFormat = DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ss.SSSxxx", Locale.ROOT)

    /**
     * One line for each sample after [HEADER], for example
     * `47,2026-12-01T21:06:08.412-08:00,1640.2,passed`. The start time is
     * local time in [zone] with its offset from UTC. `connect_ms` is empty
     * for a cycle that failed before its connection was made. The result is
     * `passed`, `connection_failed`, or `command_failed`. Every line ends
     * with a line feed. Numbers and dates are written with `Locale.ROOT`, so
     * the file does not depend on the phone's region.
     */
    fun write(samples: List<SoakSample>, zone: ZoneId = ZoneId.systemDefault()): String {
        val text = StringBuilder(HEADER).append('\n')
        for (sample in samples) {
            text.append(sample.cycle).append(',')
                .append(startFormat.format(sample.started.atZone(zone))).append(',')
                .append(sample.connectMs?.let { String.format(Locale.ROOT, "%.1f", it) } ?: "").append(',')
                .append(resultText(sample.result)).append('\n')
        }
        return text.toString()
    }

    private fun resultText(result: SoakResult): String =
        when (result) {
            SoakResult.PASSED -> "passed"
            SoakResult.CONNECTION_FAILED -> "connection_failed"
            SoakResult.COMMAND_FAILED -> "command_failed"
        }
}
