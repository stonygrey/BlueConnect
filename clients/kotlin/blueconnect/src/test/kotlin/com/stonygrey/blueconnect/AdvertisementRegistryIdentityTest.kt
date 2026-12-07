// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect

import com.stonygrey.blueconnect.abstractions.AdvertisedState
import com.stonygrey.blueconnect.abstractions.BlueConnectConstants
import com.stonygrey.blueconnect.abstractions.ScanEvent
import com.stonygrey.blueconnect.abstractions.ScanEventType
import com.stonygrey.blueconnect.core.AdvertisementRegistry
import com.stonygrey.blueconnect.secure.AdvertisingIdentity
import com.stonygrey.blueconnect.secure.IdentityKey
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AdvertisementRegistryIdentityTest {
    private val deviceId = "DEVICE"
    private val low = 0
    private val high = 1
    private val firstAddress = "AA:AA:AA:AA:AA:01"
    private val secondAddress = "AA:AA:AA:AA:AA:02"
    private val lowKey = ByteArray(32) { (it + 1).toByte() }
    private val highKey = ByteArray(32) { (it + 101).toByte() }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    @After
    fun tearDown() = scope.cancel()

    private fun registry(vararg keys: IdentityKey) =
        AdvertisementRegistry(minDbm = -127, maxDbm = 20, scope = scope).apply { identityKeys = keys.toList() }

    /** The identity tokens a device would advertise: a valid token in each slot a key is given for, and zeros in the other. */
    private fun tokens(low: ByteArray? = null, high: ByteArray? = null, nonce: Int): ByteArray {
        val n = byteArrayOf(nonce.toByte(), 0, 0, 0)
        val empty = ByteArray(BlueConnectConstants.IDENTITY_TOKEN_LENGTH)
        return (low?.let { AdvertisingIdentity.createToken(it, n) } ?: empty) + (high?.let { AdvertisingIdentity.createToken(it, n) } ?: empty)
    }

    /**
     * Does what a platform callback does with one packet from an address,
     * with manufacturer data when [tokens] is given. Returns the id the
     * packet was filed under.
     */
    private fun AdvertisementRegistry.receive(platformId: String, tokens: ByteArray?): String {
        val state = tokens?.let { AdvertisedState(BlueConnectConstants.HIGH_PRIVILEGE_REGISTERED_FLAG, BlueConnectConstants.ADVERTISEMENT_FORMAT_VERSION, it) }
        val id = identify(platformId, state)
        observe(id, platformId, "fake", true, state, -50)
        return id
    }

    /** A recognized device seen at a second address keeps its id and its one cache entry, and the entry then holds the new address. */
    @Test
    fun aRecognizedDeviceKeepsItsEntryAcrossAnAddressChange() = runBlocking {
        val registry = registry(IdentityKey(deviceId, high, highKey))
        val events = ArrayList<ScanEvent>()
        val collector = launch(Dispatchers.Unconfined, CoroutineStart.UNDISPATCHED) { registry.events.collect { events.add(it) } }

        registry.receive(firstAddress, tokens(high = highKey, nonce = 1))
        registry.receive(secondAddress, tokens(high = highKey, nonce = 2))
        collector.cancel()

        val entry = registry.peripherals.single()
        assertEquals(deviceId, entry.id)
        assertEquals(secondAddress, entry.platformId)
        assertEquals(listOf(ScanEventType.ADDED, ScanEventType.UPDATED), events.map { it.type })
    }

    /** A caller that waits at the first address gets the advertisement from the second address, and not one from the first. */
    @Test
    fun heardAtAnotherAddressReturnsTheAdvertisementFromTheNewAddress() = runBlocking {
        val registry = registry(IdentityKey(deviceId, high, highKey))
        registry.receive(firstAddress, tokens(high = highKey, nonce = 1))
        val moved = async(Dispatchers.Unconfined, CoroutineStart.UNDISPATCHED) { registry.heardAtAnotherAddress(deviceId, firstAddress) }

        registry.receive(firstAddress, tokens(high = highKey, nonce = 2))
        registry.receive("AA:AA:AA:AA:AA:03", tokens(high = lowKey, nonce = 3))
        assertFalse(moved.isCompleted)
        registry.receive(secondAddress, tokens(high = highKey, nonce = 4))

        assertEquals(secondAddress, moved.await().platformId)
    }

    /** A device that changed address before the call is reported from the cache. */
    @Test
    fun heardAtAnotherAddressReadsTheCacheFirst() = runBlocking {
        val registry = registry(IdentityKey(deviceId, high, highKey))
        registry.receive(firstAddress, tokens(high = highKey, nonce = 1))
        registry.receive(secondAddress, tokens(high = highKey, nonce = 2))

        assertEquals(secondAddress, registry.heardAtAnotherAddress(deviceId, firstAddress).platformId)
    }

    /** A device that none of the keys recognizes is listed under the id the platform reported, once for each address. */
    @Test
    fun anUnrecognizedDeviceIsKeyedByItsAddress() {
        val registry = registry(IdentityKey(deviceId, high, highKey))

        registry.receive(firstAddress, tokens(high = lowKey, nonce = 1))
        registry.receive(secondAddress, tokens(high = lowKey, nonce = 2))

        assertEquals(listOf(firstAddress, secondAddress), registry.peripherals.map { it.id }.sorted())
    }

    /** A packet without tokens is counted for the device that was recognized at the same address. */
    @Test
    fun aPacketWithoutTokensGoesToTheDeviceRecognizedAtItsAddress() {
        val registry = registry(IdentityKey(deviceId, low, lowKey))
        registry.receive(firstAddress, tokens(low = lowKey, nonce = 1))

        val id = registry.receive(firstAddress, null)

        assertEquals(deviceId, id)
        assertTrue(registry.peripherals.single().identityTokens.isNotEmpty())
    }

    /** When the key is cleared, the device's next advertisement is listed under its address and the entry under the device's id is removed. */
    @Test
    fun clearingTheKeyReturnsTheDeviceToItsAddress() {
        val registry = registry(IdentityKey(deviceId, high, highKey))
        registry.receive(firstAddress, tokens(high = highKey, nonce = 1))

        registry.identityKeys = emptyList()
        registry.receive(firstAddress, tokens(high = highKey, nonce = 1))

        assertEquals(listOf(firstAddress), registry.peripherals.map { it.id })
    }

    /** When a key is set for a device already listed under its address, the device's next advertisement is listed under the device's id and the entry under the address is removed. */
    @Test
    fun settingTheKeyMovesTheDeviceToItsId() {
        val registry = registry()
        registry.receive(firstAddress, tokens(high = highKey, nonce = 1))

        registry.identityKeys = listOf(IdentityKey(deviceId, high, highKey))
        registry.receive(firstAddress, tokens(high = highKey, nonce = 1))

        assertEquals(listOf(deviceId), registry.peripherals.map { it.id })
    }

    @Test
    fun withoutKeysTheIdIsThePlatformId() {
        assertEquals(firstAddress, registry().receive(firstAddress, tokens(high = highKey, nonce = 1)))
    }

    /** `current` returns the advertisement from the device's new address after the device has changed address, which is what a connect attempt reads. */
    @Test
    fun currentFollowsTheDeviceToTheNewAddress() {
        val registry = registry(IdentityKey(deviceId, high, highKey))
        val id = registry.receive(firstAddress, tokens(high = highKey, nonce = 1))

        registry.receive(secondAddress, tokens(high = highKey, nonce = 2))

        assertEquals(secondAddress, registry.current(id)?.platformId)
    }

    /** A device is recognized by the token of either slot, and only when the token is in the slot its key was given for. */
    @Test
    fun aDeviceIsRecognizedByEitherSlot() {
        val registry = registry(IdentityKey(deviceId, low, lowKey), IdentityKey(deviceId, high, highKey))

        val byLow = registry.receive("AA:AA:AA:AA:AA:01", tokens(low = lowKey, nonce = 1))
        val byHigh = registry.receive("AA:AA:AA:AA:AA:02", tokens(high = highKey, nonce = 1))
        val wrongSlot = registry.receive("AA:AA:AA:AA:AA:03", tokens(low = highKey, high = lowKey, nonce = 1))

        assertEquals(deviceId, byLow)
        assertEquals(deviceId, byHigh)
        assertEquals("AA:AA:AA:AA:AA:03", wrongSlot)
    }

    @Test
    fun twoRegisteredDevicesKeepTheirOwnIds() {
        val registry = registry(IdentityKey("FIRST", high, highKey), IdentityKey("SECOND", high, lowKey))

        val first = registry.receive(firstAddress, tokens(high = highKey, nonce = 1))
        val second = registry.receive(secondAddress, tokens(high = lowKey, nonce = 1))

        assertEquals("FIRST", first)
        assertEquals("SECOND", second)
        assertEquals(2, registry.peripherals.size)
    }

    /** `seenSince` returns at once for a device heard after the given time, returns when the device is next heard, and gives up after the timeout. */
    @Test
    fun seenSinceWaitsForTheNextAdvertisement() = runBlocking {
        val registry = registry()
        registry.receive(firstAddress, null)
        val now = System.currentTimeMillis()

        assertTrue(registry.seenSince(firstAddress, now - 1000, 50.milliseconds))
        assertFalse(registry.seenSince(firstAddress, now + 1000, 50.milliseconds))

        val later = async(Dispatchers.Default) { registry.seenSince(firstAddress, now + 10, 5.seconds) }
        delay(100)
        registry.receive(firstAddress, null)
        assertTrue(later.await())
    }
}
