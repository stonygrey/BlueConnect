// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect

import com.stonygrey.blueconnect.abstractions.AdvertisedState
import com.stonygrey.blueconnect.abstractions.BlueConnectConstants
import com.stonygrey.blueconnect.abstractions.PacketDetails
import com.stonygrey.blueconnect.core.AdvertisementRegistry
import com.stonygrey.blueconnect.secure.AdvertisingIdentity
import com.stonygrey.blueconnect.secure.IdentityKey
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class AdvertisementRegistryTrackingTest {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private var now = 1_000_000L
    private val registry = AdvertisementRegistry(minDbm = -127, maxDbm = 20, scope = scope, clock = { now })
    private val highKey = ByteArray(32) { (it + 101).toByte() }

    @After
    fun tearDown() = scope.cancel()

    private fun receive(at: Long, platformId: String = "AA:01", state: AdvertisedState? = null, packet: PacketDetails? = null): String {
        now = at
        val id = registry.identify(platformId, state)
        registry.observe(id, platformId, "fake", true, state, -50, packet)
        return id
    }

    @Test
    fun countsPacketsAndTakesTheMedianGap() {
        for (at in listOf(0L, 100, 210, 300, 1300)) receive(1_000_000 + at)

        val entry = registry.peripherals.single()
        assertEquals(5, entry.packetCount)
        assertEquals(1_000_000, entry.firstSeenMillis)
        // The gaps are 100, 110, 90, and 1000. 1000 is not shorter than 1.5
        // times 90, so the interval is the median of 90, 100, and 110.
        assertEquals(100L, entry.intervalMillis)
    }

    @Test
    fun leavesOutTheGapsOfMissedAdvertisingEvents() {
        // A device that advertises every 105 ms, received at 1, 2, 2, 3, 1,
        // and 2 intervals apart. The median of all six gaps would be 210.
        var at = 1_000_000L
        receive(at)
        for (gap in listOf(105L, 210, 210, 315, 105, 210)) {
            at += gap
            receive(at)
        }

        assertEquals(105L, registry.peripherals.single().intervalMillis)
    }

    @Test
    fun oneShortGapDoesNotSetTheInterval() {
        // The base gap is the second of the nine sorted gaps, 105 ms, so the
        // 40 ms gap is not the base and the interval stays at 105 ms.
        var at = 1_000_000L
        receive(at)
        for (gap in listOf(40L, 105, 210, 105, 105, 210, 105, 105, 105)) {
            at += gap
            receive(at)
        }

        assertEquals(105L, registry.peripherals.single().intervalMillis)
    }

    @Test
    fun countsAPacketLessThan20MillisecondsAfterTheEventStartAsPartOfTheEvent() {
        // Each event is reported twice, as an advertisement and then a scan
        // response 2 ms later.
        for (at in listOf(0L, 2, 100, 102, 205, 207)) receive(1_000_000 + at)

        val entry = registry.peripherals.single()
        assertEquals(6, entry.packetCount)
        assertEquals((100L + 105) / 2, entry.intervalMillis)
    }

    @Test
    fun hasNoIntervalAfterOnePacket() {
        receive(1_000_000)

        assertNull(registry.peripherals.single().intervalMillis)
    }

    @Test
    fun anAddressChangeRestartsTheAddressAge() {
        val key = IdentityKey("DEVICE", 1, highKey)
        registry.identityKeys = listOf(key)
        receive(1_000_000, "AA:01", state(nonce = 1))
        receive(1_000_100, "AA:01", state(nonce = 1))
        receive(1_005_000, "AA:02", state(nonce = 2))
        receive(1_005_100, "AA:02", state(nonce = 2))

        val entry = registry.peripherals.single()
        assertEquals("DEVICE", entry.id)
        assertEquals(1_005_000, entry.addressSinceMillis)
        assertEquals(1_000_000, entry.firstSeenMillis)
        assertEquals(2, entry.addressesSeen)
        assertEquals(4, entry.packetCount)
    }

    @Test
    fun flagsTheSlotWhoseTokenMatches() {
        registry.identityKeys = listOf(IdentityKey("DEVICE", 1, highKey))
        receive(1_000_000, state = state(nonce = 1))

        val entry = registry.peripherals.single()
        assertTrue(entry.highTokenMatches)
        assertFalse(entry.lowTokenMatches)
        assertEquals(0x22, entry.status)
        assertEquals(1, entry.formatVersion)
    }

    @Test
    fun keepsThePacketDetailsOfTheLastPacketThatHadThem() {
        val details = PacketDetails(isLegacy = true, primaryPhy = 1)
        receive(1_000_000, packet = details)
        receive(1_000_100)

        assertSame(details, registry.peripherals.single().packet)
    }

    /** Manufacturer data with model 1 and the high slot pinned, and a valid high-slot token for [highKey]. */
    private fun state(nonce: Int): AdvertisedState {
        val n = byteArrayOf(nonce.toByte(), 0, 0, 0)
        val tokens = ByteArray(BlueConnectConstants.IDENTITY_TOKEN_LENGTH) + AdvertisingIdentity.createToken(highKey, n)
        return AdvertisedState(0x22, BlueConnectConstants.ADVERTISEMENT_FORMAT_VERSION, tokens)
    }
}
