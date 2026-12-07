// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre

import com.stonygrey.blueconnect.abstractions.AddressType
import com.stonygrey.blueconnect.abstractions.Advertisement
import com.stonygrey.blueconnect.abstractions.PacketDetails
import com.stonygrey.blueconnect.abstractions.ProductConstants
import com.stonygrey.blueconnect.abstractions.Rssi
import com.stonygrey.zaffre.domain.AdvertisementBreakout
import com.stonygrey.zaffre.domain.ByteRole
import com.stonygrey.zaffre.domain.Field
import com.stonygrey.zaffre.domain.StructureView
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** [AdvertisementBreakout], over the advertisement of a kit with model code 1 and the high slot pinned, in registration mode, whose high-slot token matches. */
class AdvertisementBreakoutTest {
    private val now = 1_000_134_000L

    // ProductConstants.MANUFACTURER_COMPANY_ID in the two bytes that lead
    // manufacturer data, least significant byte first.
    private val companyId = byteArrayOf(
        ProductConstants.MANUFACTURER_COMPANY_ID.toByte(),
        (ProductConstants.MANUFACTURER_COMPANY_ID ushr 8).toByte(),
    )

    // ProductConstants.SERVICE_UUID in the 16 bytes of AD type 0x07, least
    // significant byte first.
    private val serviceUuid = hex(ProductConstants.SERVICE_UUID.replace("-", "")).reversedArray()

    private val advertisingData = hex("02010615FF") + companyId + hex("22019C4E07D251A83FE60B77C15D28E4901A")
    private val scanResponse = hex("1107") + serviceUuid + hex("050937303330")

    // The text for model code 1, which the status byte 0x22 carries: the code,
    // then its name when ProductConstants.MODELS lists the code.
    private val model = listOfNotNull("1", ProductConstants.MODELS[1]).joinToString(", ")

    private fun advertisement(
        packet: PacketDetails? = PacketDetails(advertisingData, scanResponse, isLegacy = true, primaryPhy = 1, reportsTxPower = true, addressType = AddressType.RANDOM),
        address: String = "5C:3A:91:E2:0B:47",
        lowTokenMatches: Boolean = false,
        highTokenMatches: Boolean = true,
    ) =
        Advertisement(
            "AEFFF50F7461F6BC", address, "${ProductConstants.DEVICE_NAME} 7030", true, true, ByteArray(16), Rssi(-56, -71, -49), now - 100, 1,
            status = 0x22, formatVersion = 1, lowTokenMatches = lowTokenMatches, highTokenMatches = highTokenMatches, packetCount = 1284, firstSeenMillis = 1_000_000_000L,
            addressSinceMillis = 1_000_000_000L, addressesSeen = 4, intervalMillis = 105, packet = packet,
        )

    @Test
    fun summarizesTheSelectedRow() {
        assertEquals(
            listOf(
                Field("Address", "5C:3A:91:E2:0B:47", monospace = true),
                Field("Address type", "Resolvable private"),
                Field("Address age", "2 min 14 s"),
                Field("Recognized by", "High"),
                Field("Model", model),
                Field("Slots pinned", "High"),
                Field("Registration mode", "On"),
                Field("Packet", "ADV_IND, connectable, LE 1M"),
                Field("Interval", "105 ms"),
                Field("RSSI", "-56 dBm (-71 to -49)"),
            ),
            AdvertisementBreakout.summary(advertisement(), now),
        )
    }

    @Test
    fun listsReceptionAndIdentity() {
        val reception = AdvertisementBreakout.reception(advertisement(), now).associate { it.label to it.value }
        assertEquals("1,284 in 2 min 14 s", reception["Packets"])
        assertEquals("0.1 s", reception["Last packet"])
        assertEquals("ADV_IND, legacy", reception["PDU type"])
        assertEquals("None", reception["TX power"])
        assertEquals("-56 dBm (-71 to -49)", reception["RSSI"])
        assertEquals("105 ms", reception["Interval"])

        val identity = AdvertisementBreakout.identity(advertisement(), now).associate { it.label to it.value }
        assertEquals("Resolvable private", identity["Address type"])
        assertEquals("2 min 14 s", identity["Address age"])
        assertEquals("4", identity["Addresses seen"])
    }

    @Test
    fun decodesTheAddressTypeOnlyAfterARandomReport() {
        fun type(address: String, reported: AddressType?) = AdvertisementBreakout.addressType(
            advertisement(PacketDetails(advertisingData, isLegacy = true, addressType = reported), address),
        )

        assertEquals("Resolvable private", type("5C:3A:91:E2:0B:47", AddressType.RANDOM))
        assertEquals("Non-resolvable private", type("1C:3A:91:E2:0B:47", AddressType.RANDOM))
        assertEquals("Static random", type("DC:3A:91:E2:0B:47", AddressType.RANDOM))
        assertEquals("Reserved", type("9C:3A:91:E2:0B:47", AddressType.RANDOM))
        assertEquals("Public", type("DC:3A:91:E2:0B:47", AddressType.PUBLIC))
        assertNull(type("DC:3A:91:E2:0B:47", null))
        assertNull(AdvertisementBreakout.addressType(advertisement(packet = null)))

        val labels = AdvertisementBreakout.summary(advertisement(PacketDetails(advertisingData, isLegacy = true)), now).map { it.label }
        assertTrue("Address type" !in labels)
        assertTrue("Address type" !in AdvertisementBreakout.identity(advertisement(packet = null), now).map { it.label })
    }

    @Test
    fun namesTheSlotsInOneWord() {
        assertEquals("High, low", AdvertisementBreakout.slots(0x03))
        assertEquals("Low", AdvertisementBreakout.slots(0x01))
        assertEquals("None", AdvertisementBreakout.slots(0x00))
        assertEquals("None", AdvertisementBreakout.recognizedBy(advertisement(highTokenMatches = false)))
        assertEquals("High, low", AdvertisementBreakout.recognizedBy(advertisement(lowTokenMatches = true)))
    }

    @Test
    fun leavesOutWhatThePlatformDoesNotReport() {
        val labels = AdvertisementBreakout.reception(advertisement(packet = null), now).map { it.label }

        assertEquals(listOf("RSSI", "Interval", "Packets", "Last packet", "Connectable"), labels)
        assertTrue(AdvertisementBreakout.payloads(advertisement(packet = null)).isEmpty())
    }

    @Test
    fun coloursEachByteByItsField() {
        val (ad, sr) = AdvertisementBreakout.payloads(advertisement())

        assertEquals("25 of 31 bytes", ad.size)
        assertEquals(31, ad.cells)
        assertEquals(listOf(ByteRole.HEADER, ByteRole.HEADER, ByteRole.FLAGS, ByteRole.HEADER, ByteRole.HEADER, ByteRole.COMPANY, ByteRole.COMPANY, ByteRole.STATUS, ByteRole.VERSION), ad.roles.take(9))
        assertEquals(ByteRole.HIGH_TOKEN, ad.roles[24])
        assertEquals(ByteRole.UNUSED, ad.roles[25])
        assertEquals(
            listOf("0–1, 3–4", "2", "5–6", "7", "8", "9–16", "17–24", "25–30"),
            ad.legend.map { it.offsets },
        )
        assertEquals(
            listOf("Length and type", "Flags", "Company id", "Status", "Format version", "Low token", "High token", "Unused"),
            ad.legend.map { it.label },
        )
        assertEquals("Local name", sr.legend.single { it.role == ByteRole.NAME }.label)
        assertEquals("24 of 31 bytes", sr.size)
    }

    @Test
    fun decodesTheManufacturerData() {
        val manufacturer = AdvertisementBreakout.payloads(advertisement())[0].structures[1] as StructureView.Manufacturer

        assertEquals("type 0xFF, bytes 3–24", manufacturer.position)
        assertEquals("0x%04X".format(ProductConstants.MANUFACTURER_COMPANY_ID), manufacturer.companyId)
        assertEquals("bytes 5–6", manufacturer.companyRange)
        assertEquals("byte 7", manufacturer.statusRange)
        assertEquals("Model $model", manufacturer.statusBits[0].value)
        assertEquals("High pinned", manufacturer.statusBits[2].value)
        assertEquals("No match", manufacturer.tokens[0].result)
        assertEquals("9C 4E 07 D2", manufacturer.tokens[0].nonce)
        assertEquals("Match", manufacturer.tokens[1].result)
        assertEquals("bytes 17–24", manufacturer.tokens[1].range)
        assertNull(manufacturer.other)
    }

    @Test
    fun decodesTheFlagsAndTheScanResponse() {
        val (ad, sr) = AdvertisementBreakout.payloads(advertisement())
        val flags = ad.structures[0] as StructureView.Flags
        assertEquals(listOf("Bit 1: LE General Discoverable", "Bit 2: BR/EDR not supported"), flags.bits)
        assertEquals("type 0x01, bytes 0–2", flags.position)

        val uuids = sr.structures[0] as StructureView.Uuids
        assertEquals(listOf(ProductConstants.SERVICE_UUID), uuids.uuids)
        assertEquals("type 0x09, bytes 18–23", sr.structures[1].position)
    }

    @Test
    fun showsAJoinedRecordAsOnePayload() {
        val joined = AdvertisementBreakout.payloads(advertisement(PacketDetails(joinedRecord = advertisingData, isLegacy = true))).single()

        assertEquals("Advertising data and scan response", joined.title)
        assertEquals("25 bytes", joined.size)
        assertEquals(25, joined.cells)
    }

    @Test
    fun writesTheHex() {
        val text = AdvertisementBreakout.hex(AdvertisementBreakout.payloads(advertisement()))

        assertTrue(text.startsWith("Advertising data (25 bytes): 02 01 06 15 FF ${spaced(companyId)} 22 01"))
        assertTrue(text.contains("\nScan response (24 bytes): 11 07 ${spaced(serviceUuid)} 05 09"))
    }

    private fun hex(text: String): ByteArray = text.chunked(2).map { it.toInt(16).toByte() }.toByteArray()

    /** The bytes as two upper-case hex digits each, with a space between bytes. */
    private fun spaced(bytes: ByteArray): String = bytes.joinToString(" ") { "%02X".format(it) }
}
