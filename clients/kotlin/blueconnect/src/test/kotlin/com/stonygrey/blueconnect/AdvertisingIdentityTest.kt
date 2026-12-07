// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect

import com.stonygrey.blueconnect.abstractions.AdvertisedState
import com.stonygrey.blueconnect.abstractions.BlueConnectConstants
import com.stonygrey.blueconnect.secure.AdvertisingIdentity
import com.stonygrey.blueconnect.secure.IdentityKey
import com.stonygrey.blueconnect.secure.LinkIdentity
import kotlin.random.Random
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AdvertisingIdentityTest {
    private val nonce = byteArrayOf(0x10, 0x20, 0x30, 0x40)
    private val tokenLength = BlueConnectConstants.IDENTITY_TOKEN_LENGTH

    private fun hex(bytes: ByteArray) = bytes.joinToString("") { "%02X".format(it) }

    private fun bytes(hex: String) = hex.chunked(2).map { it.toInt(16).toByte() }.toByteArray()

    private fun registrationKey(): ByteArray = AdvertisingIdentity.deriveKey(LinkIdentity.generate(), LinkIdentity.generate().publicKey)!!

    /** The client and the device derive the same key from opposite halves of the registration. */
    @Test
    fun deriveKeyFromEitherSideIsTheSameKey() {
        val client = LinkIdentity.generate()
        val device = LinkIdentity.generate()
        val clientKey = AdvertisingIdentity.deriveKey(client, device.publicKey)
        val deviceKey = AdvertisingIdentity.deriveKey(device, client.publicKey)
        assertNotNull(clientKey)
        assertArrayEquals(clientKey, deviceKey)
    }

    /**
     * A fixed vector from the RFC 7748 section 6.1 key pairs. The firmware
     * computes the same bytes in C. A change to the HKDF inputs or to the
     * token layout fails this test.
     */
    @Test
    fun deriveKeyAndTokenMatchTheFixedVector() {
        val alice = LinkIdentity(bytes("77076D0A7318A57D3C16C17251B26645DF4C2F87EBC0992AB177FBA51DB92C2A"))
        val bobPublic = bytes("DE9EDB7D7B7DC1B4D35B61C2ECE435373F8343C85B78674DADFC7E146F882B4F")
        val key = AdvertisingIdentity.deriveKey(alice, bobPublic)!!
        val token = AdvertisingIdentity.createToken(key, nonce)
        assertEquals("3DE8821907D628A2449FF0D9A476D55F2C2D68EB92610E60A1260AB72953589C", hex(key))
        assertEquals("1020304023EB49BE", hex(token))
    }

    @Test
    fun deriveKeyRefusesAnAllZeroPeerKey() {
        assertNull(AdvertisingIdentity.deriveKey(LinkIdentity.generate(), ByteArray(32)))
    }

    /** A token is recognized in its own slot only. */
    @Test
    fun aTokenInTheLowSlotMatchesLowAndNotHigh() {
        val key = registrationKey()
        val tokens = AdvertisingIdentity.createToken(key, nonce) + Random.nextBytes(tokenLength)
        assertTrue(IdentityKey("", 0, key).matches(tokens))
        assertFalse(IdentityKey("", 1, key).matches(tokens))
    }

    @Test
    fun aTokenFromAnotherRegistrationDoesNotMatch() {
        val device = LinkIdentity.generate()
        val key = AdvertisingIdentity.deriveKey(LinkIdentity.generate(), device.publicKey)!!
        val otherKey = AdvertisingIdentity.deriveKey(LinkIdentity.generate(), device.publicKey)!!
        val tokens = ByteArray(tokenLength) + AdvertisingIdentity.createToken(key, nonce)
        assertFalse(IdentityKey("", 1, otherKey).matches(tokens))
    }

    @Test
    fun anAdvertisementWithoutTokensMatchesNothing() {
        assertFalse(IdentityKey("", 0, registrationKey()).matches(ByteArray(0)))
    }

    @Test
    fun parseOfAVersionOnePayloadYieldsTheStatusAndBothTokens() {
        val payload = ByteArray(2 + 2 * tokenLength) { it.toByte() }
        payload[0] = BlueConnectConstants.HIGH_PRIVILEGE_REGISTERED_FLAG.toByte()
        payload[1] = BlueConnectConstants.ADVERTISEMENT_FORMAT_VERSION.toByte()
        val state = AdvertisedState.parse(payload)!!
        assertTrue(state.isSecured)
        assertArrayEquals(payload.copyOfRange(2, payload.size), state.identityTokens)
    }

    /** The status byte of a firmware without tokens still parses. */
    @Test
    fun parseOfAStatusByteAloneYieldsTheStatusAndNoTokens() {
        val state = AdvertisedState.parse(byteArrayOf(0))!!
        assertFalse(state.isSecured)
        assertEquals(0, state.identityTokens.size)
        assertNull(AdvertisedState.parse(ByteArray(0)))
    }

    private fun parseStatus(status: Int) =
        AdvertisedState.parse(byteArrayOf(status.toByte(), BlueConnectConstants.ADVERTISEMENT_FORMAT_VERSION.toByte()))!!

    /**
     * The model code is bits 7 to 5 of the status byte, and the registration state
     * is bits 0 and 1. Each is read without regard to the other.
     */
    @Test
    fun parseReadsTheModelCodeWithEachSlotState() {
        val cases = listOf(
            Triple(0x00, 0, false), Triple(0x01, 0, true), Triple(0x02, 0, true), Triple(0x03, 0, true),
            Triple(0x20, 1, false), Triple(0x41, 2, true), Triple(0x62, 3, true), Triple(0xE3, 7, true),
        )
        for ((status, model, secured) in cases) {
            val state = parseStatus(status)
            assertEquals("status $status", model, state.model)
            assertEquals("status $status", secured, state.isSecured)
        }
    }

    /** Bits 4 to 2 of the status byte are reserved. They change neither the model code nor the registration state. */
    @Test
    fun parseIgnoresTheReservedStatusBits() {
        val cases = listOf(Triple(0x1C, 0, false), Triple(0x5D, 2, true), Triple(0x7C, 3, false))
        for ((status, model, secured) in cases) {
            val state = parseStatus(status)
            assertEquals("status $status", model, state.model)
            assertEquals("status $status", secured, state.isSecured)
        }
    }

    /** The device id depends only on the device's public key, so every tier derives the same one. */
    @Test
    fun theDeviceIdComesFromTheDevicePublicKey() {
        val key = LinkIdentity.generate().publicKey
        val id = AdvertisingIdentity.deviceId(key)
        assertEquals(16, id.length)
        assertEquals(id, AdvertisingIdentity.deviceId(key))
        assertNotEquals(id, AdvertisingIdentity.deviceId(LinkIdentity.generate().publicKey))
    }
}
