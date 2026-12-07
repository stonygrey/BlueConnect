// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre

import com.stonygrey.blueconnect.abstractions.ProductConstants
import com.stonygrey.zaffre.domain.SoakAxis
import com.stonygrey.zaffre.domain.SoakChart
import com.stonygrey.zaffre.domain.SoakColumn
import com.stonygrey.zaffre.domain.SoakCsv
import com.stonygrey.zaffre.domain.SoakResult
import com.stonygrey.zaffre.domain.SoakSample
import com.stonygrey.zaffre.domain.SoakView
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * [SoakChart] and [SoakCsv], on runs built by [run]. Cycle 1 of every run
 * starts at 21:02:41 on 2026-12-01 in [zone], where local time is 8 hours
 * behind UTC on that day, and each later cycle starts 4 seconds after the
 * one before it.
 */
class SoakChartTest {
    private val zone = ZoneId.of("America/Los_Angeles")
    private val start: Instant = LocalDateTime.of(2026, 12, 1, 21, 2, 41).atZone(zone).toInstant()

    /** A sample for each argument: a connect time in milliseconds, or null for a cycle whose connection failed. */
    private fun run(vararg milliseconds: Double?): List<SoakSample> =
        milliseconds.mapIndexed { index, time ->
            SoakSample(index + 1, start.plusSeconds(4L * index), time, if (time == null) SoakResult.CONNECTION_FAILED else SoakResult.PASSED)
        }

    /** The run with the result of the cycle at [index] replaced by a failed command. */
    private fun List<SoakSample>.withCommandFailureAt(index: Int): List<SoakSample> =
        mapIndexed { at, sample -> if (at == index) sample.copy(result = SoakResult.COMMAND_FAILED) else sample }

    @Test
    fun aShortRunHasOneColumnForEachCycle() {
        val columns = SoakChart.columns(run(700.0, null, 820.0), limit = 10)

        assertEquals(3, columns.size)
        assertEquals(SoakColumn(1, 1, start, 700.0, 0, 0), columns[0])
        assertEquals(SoakColumn(2, 2, start.plusSeconds(4), null, 1, 0), columns[1])
        assertEquals(3, columns[2].firstCycle)
    }

    @Test
    fun aLongRunIsMergedAndAColumnKeepsItsSlowestCycleAndItsFailures() {
        val samples = run(700.0, 900.0, null, 650.0, 610.0, 1640.0).withCommandFailureAt(4)

        val columns = SoakChart.columns(samples, limit = 3)

        assertEquals(
            listOf(
                SoakColumn(1, 2, start, 900.0, 0, 0),
                SoakColumn(3, 4, start.plusSeconds(8), 650.0, 1, 0),
                SoakColumn(5, 6, start.plusSeconds(16), 1640.0, 0, 1),
            ),
            columns,
        )
    }

    @Test
    fun aColumnOfCyclesThatAllFailedToConnectHasNoConnectTime() {
        val columns = SoakChart.columns(run(null, null, 700.0, 710.0), limit = 2)

        assertNull(columns[0].connectMs)
        assertEquals(2, columns[0].connectionFailures)
    }

    @Test
    fun aRunThatDoesNotDivideEvenlyHasEverySampleInAColumnAndNoColumnEmpty() {
        val samples = run(*Array<Double?>(300) { 600.0 + it })

        val columns = SoakChart.columns(samples, limit = 136)

        assertEquals(136, columns.size)
        assertEquals(1, columns.first().firstCycle)
        assertEquals(300, columns.last().lastCycle)
        assertTrue(columns.zipWithNext().all { (a, b) -> b.firstCycle == a.lastCycle + 1 })
        assertEquals(135, SoakChart.columnOf(299, 300, 136))
    }

    @Test
    fun theStepIsTheFirstOf50_100_250_500ThatReachesTheLargestValueInFourSteps() {
        val cases = listOf(0.0 to 50, 200.0 to 50, 201.0 to 100, 756.0 to 250, 1640.0 to 500, 2001.0 to 1000, 30000.0 to 10000)
        for ((longest, step) in cases) assertEquals("longest $longest", step, SoakChart.step(longest, smallest = 50))
    }

    @Test
    fun theTimeAxisHasFiveGridlinesOrFewerAndTheLongestTimeInItsTopThird() {
        val cases = listOf(
            0.0 to SoakAxis(10, 1),
            80.0 to SoakAxis(20, 4),
            3561.0 to SoakAxis(1000, 4),
            4141.0 to SoakAxis(1000, 5),
            5001.0 to SoakAxis(2000, 3),
            30000.0 to SoakAxis(10000, 3),
        )
        for ((longest, axis) in cases) assertEquals("longest $longest", axis, SoakChart.axis(longest, smallest = 10))
    }

    @Test
    fun theCountAxisHasFiveGridlinesOrFewerAndItsTopIs18Of140OrMoreAboveTheTallestBar() {
        val cases = listOf(
            0 to SoakAxis(1, 1),
            1 to SoakAxis(1, 2),
            4 to SoakAxis(1, 5),
            9 to SoakAxis(5, 3),
            95 to SoakAxis(50, 3),
            143 to SoakAxis(50, 4),
            150 to SoakAxis(50, 4),
            1200 to SoakAxis(500, 3),
        )
        for ((tallest, axis) in cases) {
            assertEquals("tallest $tallest", axis, SoakChart.countAxis(tallest, plotHeight = 140f, countRoom = 18f))
            assertTrue("tallest $tallest", tallest * 140f / axis.top <= 140f - 18f)
        }
    }

    @Test
    fun theCountIsCentredOnItsBarAndAtTheEdgeOfThePlotWhereItIsWiderThanTheRoomThere() {
        // The plot is from 52 to 324.
        fun middle(barMiddle: Float, width: Float) = SoakChart.countMiddle(barMiddle, width, plotLeft = 52f, plotRight = 324f)

        assertEquals(120f, middle(120f, 22f))
        assertEquals(68f, middle(64f, 32f))
        assertEquals(308f, middle(312f, 32f))
    }

    @Test
    fun theCountStepIsTheFirstOf1_2_5_10ThatReachesTheTallestBarInFourSteps() {
        val cases = listOf(4 to 1, 5 to 2, 37 to 10, 41 to 20)
        for ((tallest, step) in cases) assertEquals("tallest $tallest", step, SoakChart.step(tallest.toDouble(), smallest = 1))
    }

    @Test
    fun theHistogramCountsEachConnectTimeIntoItsBand() {
        val histogram = SoakChart.histogram(run(601.0, 650.0, 699.9, 700.0, 812.0, null, 1640.0))

        assertEquals(600, histogram.lowerBound)
        assertEquals(100, histogram.bandWidth)
        assertEquals(listOf(3, 1, 1, 0, 0, 0, 0, 0, 0, 0, 1), histogram.counts)
    }

    @Test
    fun theHistogramHasNarrowBandsForTimesThatAreCloseTogether() {
        val histogram = SoakChart.histogram(run(601.0, 615.0, 688.0))

        assertEquals(600, histogram.lowerBound)
        assertEquals(10, histogram.bandWidth)
        assertEquals(9, histogram.counts.size)
    }

    @Test
    fun theHistogramOfARunWithNoConnectTimeIsEmpty() {
        assertTrue(SoakChart.histogram(run(null, null)).counts.isEmpty())
        assertTrue(SoakChart.histogram(emptyList()).counts.isEmpty())
    }

    @Test
    fun theCsvHasALineForEachCycleAndAnEmptyConnectTimeForAFailedConnection() {
        val samples = run(700.04, null, 812.46).withCommandFailureAt(2)

        val lines = SoakCsv.write(samples, zone).split('\n')

        assertEquals(
            listOf(
                "cycle,started,connect_ms,result",
                "1,2026-12-01T21:02:41.000-08:00,700.0,passed",
                "2,2026-12-01T21:02:45.000-08:00,,connection_failed",
                "3,2026-12-01T21:02:49.000-08:00,812.5,command_failed",
                "",
            ),
            lines,
        )
    }

    @Test
    fun theCsvHasTheMillisecondsOfTheStartTimeAndAnOffsetOfZeroAsDigits() {
        val sample = SoakSample(47, Instant.parse("2026-12-02T05:06:08.412Z"), 1640.2, SoakResult.PASSED)

        assertEquals("${SoakCsv.HEADER}\n47,2026-12-01T21:06:08.412-08:00,1640.2,passed\n", SoakCsv.write(listOf(sample), zone))
        assertEquals("${SoakCsv.HEADER}\n47,2026-12-02T05:06:08.412+00:00,1640.2,passed\n", SoakCsv.write(listOf(sample), ZoneId.of("UTC")))
    }

    @Test
    fun theSummaryCountsTheCyclesAndTheFailuresAndGivesTheRangeOfConnectTimes() {
        val samples = run(500.0, 1000.0, null, 2000.0)

        assertEquals("4 cycles, connect time 500 to 2,000 ms, 1 connection failure, 0 command failures", SoakChart.summary(samples))
        assertEquals("1 cycle, connect time 812 to 812 ms, 0 connection failures, 1 command failure", SoakChart.summary(run(812.4).withCommandFailureAt(0)))
        assertEquals("2 cycles, no connect time, 2 connection failures, 0 command failures", SoakChart.summary(run(null, null)))
        assertEquals("0 cycles, no connect time, 0 connection failures, 0 command failures", SoakChart.summary(emptyList()))
    }

    @Test
    fun theSelectedCycleIsDescribedInTwoLines() {
        val columns = SoakChart.columns(run(500.0, null, 812.0, 3561.0).withCommandFailureAt(2), limit = 10)

        assertEquals("Cycle 1 at 21:02:41" to "500 ms", SoakChart.callout(columns[0], zone))
        assertEquals("Cycle 2 at 21:02:45" to "connection failed", SoakChart.callout(columns[1], zone))
        assertEquals("Cycle 3 at 21:02:49" to "812 ms, command failed", SoakChart.callout(columns[2], zone))
        assertEquals("Cycle 4 at 21:02:53" to "3,561 ms", SoakChart.callout(columns[3], zone))
    }

    @Test
    fun aMergedGraphSaysSoInItsCaptionAndDescribesAColumnAsARangeOfCycles() {
        val samples = run(*Array<Double?>(300) { 600.0 + it }).withCommandFailureAt(299)

        val columns = SoakChart.columns(samples, limit = 136)

        assertEquals("Milliseconds, each point the slowest of up to 3 cycles", SoakChart.caption(SoakView.OVER_THE_RUN, samples, 136))
        assertEquals("Cycles 299 to 300" to "slowest 899 ms, 1 failed", SoakChart.callout(columns[135], zone))
        assertEquals("Cycles 1 to 3" to "slowest 602 ms", SoakChart.callout(columns[0], zone))
        assertEquals("Milliseconds, for each cycle of the run", SoakChart.caption(SoakView.OVER_THE_RUN, samples, 300))
    }

    @Test
    fun aMergedColumnOfALongRunHasACommaInItsCycleNumbers() {
        val column = SoakColumn(1201, 1208, start, 3561.0, 1, 1)

        assertEquals("Cycles 1,201 to 1,208" to "slowest 3,561 ms, 2 failed", SoakChart.callout(column, zone))
    }

    @Test
    fun theDistributionGraphNamesItsBandAndTheCyclesItLeavesOut() {
        val samples = run(601.0, 650.0, 700.0, null)

        assertEquals("Number of cycles in each 10 ms band", SoakChart.caption(SoakView.DISTRIBUTION, samples, 136))
        assertEquals("3 of 4 cycles. A cycle that failed before it connected has no connect time.", SoakChart.note(SoakView.DISTRIBUTION, samples))
        assertNull(SoakChart.note(SoakView.OVER_THE_RUN, samples))
        assertNull(SoakChart.note(SoakView.DISTRIBUTION, run(601.0, 650.0)))
        assertEquals("Number of cycles in each band of connect time", SoakChart.caption(SoakView.DISTRIBUTION, run(null), 136))
    }

    @Test
    fun theCalloutIsAtTheBottomOfThePlotWhenTheSelectedPointIsUnderItAtTheTop() {
        // A plot 140 high from 16, a box 38 high and 2 inside the plot's
        // edge, and 8 between the box and a point under it. The box at the
        // top covers the rows from 18 to 56.
        fun top(pointY: Float?) = SoakChart.calloutTop(pointY, plotTop = 16f, plotBottom = 156f, boxHeight = 38f, gap = 2f, clearance = 8f)

        assertEquals(18f, top(138.5f))
        assertEquals(116f, top(16f))
        assertEquals(116f, top(63.9f))
        assertEquals(18f, top(64f))
        assertEquals(18f, top(null))
    }

    @Test
    fun theSharedImageHasTheRunInItsFourHeaderLines() {
        val samples = run(500.0, null, 812.0)

        assertEquals(
            listOf(
                "Soak test: connect time",
                "<name>: nRF52840: 7030, started 2026-12-01 21:02:41",
                "3 cycles, connect time 500 to 812 ms, 1 connection failure, 0 command failures",
                "Milliseconds, for each cycle of the run",
            ),
            SoakChart.imageHeader("<name>: nRF52840: 7030", start, samples, SoakView.OVER_THE_RUN, 300, zone),
        )
        assertEquals(
            "Number of cycles in each 50 ms band. 2 of 3 cycles. A cycle that failed before it connected has no connect time.",
            SoakChart.imageHeader("${ProductConstants.DEVICE_NAME}", start, samples, SoakView.DISTRIBUTION, 300, zone)[3],
        )
    }

    @Test
    fun aSharedFileIsNamedForTheLocalTimeTheRunStartedAt() {
        assertEquals("zaffre-soak-20261201-210241.csv", SoakChart.fileName(start, "csv", zone))
        assertEquals("zaffre-soak-20261201-210241.png", SoakChart.fileName(start, "png", zone))
    }
}
