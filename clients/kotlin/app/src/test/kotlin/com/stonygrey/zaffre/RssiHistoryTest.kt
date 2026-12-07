// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre

import com.stonygrey.zaffre.domain.RssiColours
import com.stonygrey.zaffre.domain.RssiHistory
import com.stonygrey.zaffre.domain.RssiHistory.Heard
import com.stonygrey.zaffre.domain.RssiReading
import com.stonygrey.zaffre.domain.RssiScale
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test

/** [RssiHistory], [RssiScale], and [RssiColours]. Times are seconds after 21:00:00 UTC on 2026-12-01. */
class RssiHistoryTest {
    private val start = Instant.parse("2026-12-01T21:00:00Z").toEpochMilli()

    private fun at(seconds: Double): Long = start + (seconds * 1000).toLong()

    @Test
    fun aReadingIsTakenForEachDeviceOnceASecond() {
        val history = RssiHistory.EMPTY
            .add(at(0.0), listOf(Heard("a", -56, at(-0.1)), Heard("b", -71, at(-0.2))))
            .add(at(0.5), listOf(Heard("a", -40, at(0.4))))
            .add(at(1.0), listOf(Heard("a", -58, at(0.9)), Heard("b", -70, at(0.8))))

        assertEquals(listOf(RssiReading(at(0.0), -56), RssiReading(at(1.0), -58)), history.devices["a"])
        assertEquals(listOf(RssiReading(at(0.0), -71), RssiReading(at(1.0), -70)), history.devices["b"])
        assertEquals(at(1.0), history.takenMillis)
    }

    @Test
    fun aCallWithinASecondOfTheLastReadingsReturnsTheSameHistory() {
        val history = RssiHistory.EMPTY.add(at(0.0), listOf(Heard("a", -56, at(0.0))))

        assertSame(history, history.add(at(0.9), listOf(Heard("a", -40, at(0.8)))))
    }

    @Test
    fun aDeviceThatHasNotAdvertisedSinceTheLastReadingsGetsNoReading() {
        val history = RssiHistory.EMPTY
            .add(at(0.0), listOf(Heard("a", -56, at(-0.1))))
            .add(at(1.0), listOf(Heard("a", -56, at(-0.1))))

        assertEquals(1, history.devices.getValue("a").size)
    }

    @Test
    fun aReadingOlderThanTheWindowIsDroppedAndADeviceWithNoneLeftIsNotListed() {
        val history = RssiHistory.EMPTY
            .add(at(0.0), listOf(Heard("a", -56, at(0.0)), Heard("b", -71, at(0.0))))
            .add(at(30.0), listOf(Heard("a", -57, at(30.0))))
            .add(at(60.5), listOf(Heard("a", -58, at(60.0))))

        assertEquals(listOf(RssiReading(at(30.0), -57), RssiReading(at(60.5), -58)), history.devices["a"])
        assertFalse(history.devices.containsKey("b"))
    }

    @Test
    fun theScaleIsFromMinus100ToMinus30AndAReadingOutsideItIsDrawnAtItsEdge() {
        assertEquals(0f, RssiScale.level(-100))
        assertEquals(0.5f, RssiScale.level(-65))
        assertEquals(1f, RssiScale.level(-30))
        assertEquals(0f, RssiScale.level(-120))
        assertEquals(1f, RssiScale.level(-20))
    }

    @Test
    fun aReadingIsAcrossTheGraphByItsAgeInTheWindow() {
        assertEquals(1f, RssiScale.position(at(60.0), at(60.0)))
        assertEquals(0.5f, RssiScale.position(at(30.0), at(60.0)))
        assertEquals(0f, RssiScale.position(at(0.0), at(60.0)))
        assertEquals(0f, RssiScale.position(at(-5.0), at(60.0)))
    }

    @Test
    fun aDeviceGetsTheLowestFreeColourAndKeepsItWhileOthersAreToggled() {
        var colours = RssiColours.EMPTY.toggle("a").toggle("b").toggle("c")
        assertEquals(listOf(0, 1, 2), listOf(colours.slotOf("a"), colours.slotOf("b"), colours.slotOf("c")))

        colours = colours.toggle("a")
        assertNull(colours.slotOf("a"))
        assertEquals(1, colours.slotOf("b"))

        colours = colours.toggle("d")
        assertEquals(0, colours.slotOf("d"))
        assertEquals(2, colours.slotOf("c"))
    }

    @Test
    fun aNinthDeviceTakesTheColourOfTheDeviceThatWasColouredFirst() {
        var colours = RssiColours.EMPTY
        for (id in listOf("a", "b", "c", "d", "e", "f", "g", "h")) colours = colours.toggle(id)

        colours = colours.toggle("i")

        assertNull(colours.slotOf("a"))
        assertEquals(0, colours.slotOf("i"))
        assertEquals(1, colours.slotOf("b"))
        assertEquals(7, colours.slotOf("h"))
    }
}
