// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect

import com.stonygrey.blueconnect.abstractions.AdStructure
import com.stonygrey.blueconnect.abstractions.AdvertisedState
import com.stonygrey.blueconnect.abstractions.ProductConstants
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AdStructureTest {
    // ProductConstants.MANUFACTURER_COMPANY_ID in the two bytes that lead
    // manufacturer data, least significant byte first.
    private val companyId = byteArrayOf(
        ProductConstants.MANUFACTURER_COMPANY_ID.toByte(),
        (ProductConstants.MANUFACTURER_COMPANY_ID ushr 8).toByte(),
    )

    // ProductConstants.SERVICE_UUID in the 16 bytes of AD type 0x07, least
    // significant byte first.
    private val serviceUuid = hex(ProductConstants.SERVICE_UUID.replace("-", "")).reversedArray()

    // The advertisement of an nRF52840 DK with the high slot pinned, and its
    // scan response outside and inside registration mode. The status byte and
    // the tokens are as a Pixel received them.
    private val advertisingData = hex("02010615FF") + companyId + hex("22019C4E07D251A83FE60B77C15D28E4901A")
    private val scanResponse = hex("1107") + serviceUuid
    private val registrationResponse = scanResponse + hex("050937303330")

    @Test
    fun parsesTheAdvertisingData() {
        val record = AdStructure.parse(advertisingData)

        assertEquals(25, record.significantLength)
        assertNull(record.truncatedAt)
        assertEquals(listOf(0 to 0x01, 3 to 0xFF), record.structures.map { it.offset to it.type })
        assertArrayEquals(byteArrayOf(0x06), record.structures[0].data)
        assertEquals(20, record.structures[1].data.size)
        assertEquals(25, record.structures[1].end)
    }

    @Test
    fun parsesTheScanResponseInAndOutOfRegistrationMode() {
        val plain = AdStructure.parse(scanResponse)
        val registration = AdStructure.parse(registrationResponse)

        assertEquals(18, plain.significantLength)
        assertEquals(listOf(0x07), plain.structures.map { it.type })
        assertEquals(24, registration.significantLength)
        assertEquals(listOf(0 to 0x07, 18 to 0x09), registration.structures.map { it.offset to it.type })
        assertEquals("7030", String(registration.structures[1].data, Charsets.US_ASCII))
        assertEquals(ProductConstants.SERVICE_UUID, AdStructure.uuid128(registration.structures[0].data))
    }

    @Test
    fun stopsAtZeroPadding() {
        val record = AdStructure.parse(advertisingData + ByteArray(6))

        assertEquals(25, record.significantLength)
        assertEquals(2, record.structures.size)
        assertNull(record.truncatedAt)
    }

    @Test
    fun reportsAStructureThatRunsPastTheEnd() {
        val record = AdStructure.parse(advertisingData.copyOfRange(0, 20))

        assertEquals(1, record.structures.size)
        assertEquals(3, record.truncatedAt)
        assertEquals(3, record.significantLength)
    }

    @Test
    fun parsesAnEmptyPayload() {
        val record = AdStructure.parse(ByteArray(0))

        assertTrue(record.structures.isEmpty())
        assertEquals(0, record.significantLength)
        assertNull(record.truncatedAt)
    }

    @Test
    fun splitsAJoinedRecordAfterTheAdvertisingData() {
        // Android reports 62 bytes: the two payloads, then zero padding.
        val joined = advertisingData + scanResponse + ByteArray(62 - 43)
        val (ad, sr) = AdStructure.splitJoinedRecord(joined)!!
        assertArrayEquals(advertisingData, ad)
        assertArrayEquals(scanResponse, sr)

        val (registrationAd, registrationSr) = AdStructure.splitJoinedRecord(advertisingData + registrationResponse)!!
        assertArrayEquals(advertisingData, registrationAd)
        assertArrayEquals(registrationResponse, registrationSr)
    }

    @Test
    fun doesNotSplitARecordWithMoreThanOnePossibleBoundary() {
        // Without a scan response, offsets 0, 3, and 25 each leave two parts
        // of at most 31 bytes.
        assertNull(AdStructure.splitJoinedRecord(advertisingData))
    }

    @Test
    fun doesNotSplitATruncatedRecord() {
        assertNull(AdStructure.splitJoinedRecord(advertisingData + scanResponse.copyOfRange(0, 10)))
    }

    @Test
    fun decodesTheStatusByte() {
        fun status(byte: Int) = AdvertisedState.parse(byteArrayOf(byte.toByte(), 0x01) + ByteArray(16))!!

        val high = status(0x22)
        assertEquals(1, high.model)
        assertEquals(0, high.reserved)
        assertTrue(high.highPinned)
        assertFalse(high.lowPinned)
        assertEquals(1, high.formatVersion)

        val both = status(0x63)
        assertEquals(3, both.model)
        assertTrue(both.lowPinned && both.highPinned)

        val reserved = status(0x1C)
        assertEquals(7, reserved.reserved)
        assertEquals(0, reserved.model)
        assertFalse(reserved.isSecured)

        val none = status(0x00)
        assertEquals(0, none.model)
        assertFalse(none.lowPinned || none.highPinned)
    }

    @Test
    fun readsTheManufacturerDataOfTheAdvertisement() {
        val data = AdStructure.parse(advertisingData).structures[1].data
        val state = AdvertisedState.parse(data.copyOfRange(2, data.size))!!

        assertEquals(ProductConstants.MANUFACTURER_COMPANY_ID, (data[0].toInt() and 0xFF) or ((data[1].toInt() and 0xFF) shl 8))
        assertEquals(0x22, state.status)
        assertArrayEquals(hex("9C4E07D251A83FE60B77C15D28E4901A"), state.identityTokens)
    }

    private fun hex(text: String): ByteArray = text.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
}
