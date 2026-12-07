// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.domain

import com.stonygrey.blueconnect.abstractions.AdStructure
import com.stonygrey.blueconnect.abstractions.AddressType
import com.stonygrey.blueconnect.abstractions.AdvertisedState
import com.stonygrey.blueconnect.abstractions.Advertisement
import com.stonygrey.blueconnect.abstractions.BlueConnectConstants
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/** One row of a label and value list. */
data class Field(val label: String, val value: String, val monospace: Boolean = false)

/** What a byte of a payload is, which sets its colour in the byte grid. */
enum class ByteRole { HEADER, FLAGS, COMPANY, STATUS, VERSION, LOW_TOKEN, HIGH_TOKEN, UUID, NAME, OTHER, UNUSED }

/** One line of the legend under a byte grid: the role's colour, the offsets of its bytes, and what they are. */
data class LegendEntry(val role: ByteRole, val offsets: String, val label: String)

/** One of the identity tokens of the manufacturer data. [result] is "Match" when its tag matches a registration held by this app, else "No match". */
data class TokenView(val title: String, val range: String, val nonce: String, val tag: String, val result: String, val matches: Boolean)

/** One AD structure as the decoded page shows it: a title, its type and offsets, and a body that depends on the type. */
sealed interface StructureView {
    val title: String

    /** "type 0x01, bytes 0–2". */
    val position: String

    data class Flags(override val title: String, override val position: String, val value: String, val bits: List<String>) : StructureView

    data class Manufacturer(
        override val title: String,
        override val position: String,
        val companyId: String,
        val companyRange: String,
        /** The status byte and its offset, null when the data has no status byte or is not this product's. */
        val status: Int?,
        val statusRange: String?,
        val statusBits: List<Field>,
        val version: String?,
        val versionRange: String?,
        val tokens: List<TokenView>,
        /** The bytes after the company id in hex, for manufacturer data that is not in this product's layout. */
        val other: String?,
    ) : StructureView

    data class Uuids(override val title: String, override val position: String, val uuids: List<String>) : StructureView

    data class Text(override val title: String, override val position: String, val text: String) : StructureView
}

/** One payload of the advertisement: the advertising data, the scan response, or the two as one record. */
data class Payload(
    val title: String,
    /** "25 of 31 bytes", or "43 bytes" for a record with no limit of its own. */
    val size: String,
    val bytes: ByteArray,
    /** The number of cells the byte grid draws: 31 for a payload with that limit, else the length. */
    val cells: Int,
    val roles: List<ByteRole>,
    val legend: List<LegendEntry>,
    val structures: List<StructureView>,
)

/**
 * Builds the text of the advertisement pages from an [Advertisement]: the
 * summary of the selected row in the device list, the Reception and
 * Identity lists and the decoded payloads of the decoded page, and the byte
 * grids of the Raw page. It does no drawing. A value that the platform does
 * not report gives no row.
 */
object AdvertisementBreakout {
    private const val LEGACY = AdStructure.LEGACY_PAYLOAD_LENGTH

    /** The rows of the selected row in the device list. */
    fun summary(advertisement: Advertisement, now: Long): List<Field> {
        val packet = advertisement.packet
        return listOfNotNull(
            Field("Address", advertisement.platformId, monospace = true),
            addressType(advertisement)?.let { Field("Address type", it) },
            Field("Address age", duration(now - advertisement.addressSinceMillis)),
            Field("Recognized by", recognizedBy(advertisement)),
            Field("Model", model(advertisement.model)),
            Field("Slots pinned", slots(advertisement.status)),
            Field("Registration mode", registrationMode(advertisement)),
            listOfNotNull(pduType(advertisement), if (advertisement.isConnectable) "connectable" else "not connectable", phy(packet?.primaryPhy, packet?.secondaryPhy))
                .joinToString(", ").let { Field("Packet", it) },
            advertisement.intervalMillis?.let { Field("Interval", "$it ms") },
            Field("RSSI", rssi(advertisement)),
        )
    }

    /** The Reception list of the decoded page. */
    fun reception(advertisement: Advertisement, now: Long): List<Field> {
        val packet = advertisement.packet
        return listOfNotNull(
            Field("RSSI", rssi(advertisement)),
            advertisement.intervalMillis?.let { Field("Interval", "$it ms") },
            Field("Packets", "${SoakChart.number(advertisement.packetCount)} in ${duration(now - advertisement.firstSeenMillis)}"),
            Field("Last packet", String.format(Locale.ROOT, "%.1f s", (now - advertisement.timestampMillis).coerceAtLeast(0) / 1000.0)),
            pduType(advertisement)?.let { Field("PDU type", if (packet?.isLegacy == true) "$it, legacy" else it) },
            Field("Connectable", if (advertisement.isConnectable) "Yes" else "No"),
            phy(packet?.primaryPhy, packet?.secondaryPhy)?.let { Field("PHY", it) },
            txPower(advertisement)?.let { Field("TX power", it) },
        )
    }

    /** The Identity list of the decoded page. */
    fun identity(advertisement: Advertisement, now: Long): List<Field> {
        return listOfNotNull(
            Field("Device id", advertisement.id, monospace = true),
            Field("Recognized by", recognizedBy(advertisement)),
            Field("Address", advertisement.platformId, monospace = true),
            addressType(advertisement)?.let { Field("Address type", it) },
            Field("Address age", duration(now - advertisement.addressSinceMillis)),
            Field("Addresses seen", "${advertisement.addressesSeen}"),
        )
    }

    /** The payloads the platform reported, in the order received; empty when it reported no bytes. */
    fun payloads(advertisement: Advertisement): List<Payload> {
        val packet = advertisement.packet ?: return emptyList()
        return listOfNotNull(
            packet.advertisingData?.let { payload("Advertising data", it, LEGACY, advertisement) },
            packet.scanResponse?.let { payload("Scan response", it, LEGACY, advertisement) },
            packet.joinedRecord?.let { payload("Advertising data and scan response", it, null, advertisement) },
        )
    }

    /** The payloads in hex, one line each, for Copy as hex and Share. */
    fun hex(payloads: List<Payload>): String =
        payloads.joinToString("\n") { "${it.title} (${it.bytes.size} bytes): ${it.bytes.joinToString(" ") { b -> "%02X".format(b) }}" }

    private val fileNameFormat = DateTimeFormatter.ofPattern("yyyyMMdd-HHmmss", Locale.ROOT)

    /** The name of the shared file: "zaffre-advertisement-20261202-141500.txt". */
    fun fileName(time: Instant, zone: ZoneId = ZoneId.systemDefault()): String =
        "zaffre-advertisement-${fileNameFormat.format(time.atZone(zone))}.txt"

    /** "45 s", "2 min 14 s", or "1 h 5 min". */
    fun duration(milliseconds: Long): String {
        val seconds = milliseconds.coerceAtLeast(0) / 1000
        return when {
            seconds < 60 -> "$seconds s"
            seconds < 3600 -> "${seconds / 60} min ${seconds % 60} s"
            else -> "${seconds / 3600} h ${seconds % 3600 / 60} min"
        }
    }

    /** The slots whose token tag matches a registration held by this app. */
    fun recognizedBy(advertisement: Advertisement): String = slotList(advertisement.highTokenMatches, advertisement.lowTokenMatches)

    fun model(code: Int): String = DeviceModels.name(code)?.let { "$code, $it" } ?: "$code"

    /** The slots that the status byte reports as pinned. */
    fun slots(status: Int): String = slotList(
        high = status and BlueConnectConstants.HIGH_PRIVILEGE_REGISTERED_FLAG != 0,
        low = status and BlueConnectConstants.LOW_PRIVILEGE_REGISTERED_FLAG != 0,
    )

    /** "High", "Low", "High, low", or "None". */
    private fun slotList(high: Boolean, low: Boolean): String = when {
        high && low -> "High, low"
        high -> "High"
        low -> "Low"
        else -> "None"
    }

    /** "-56 dBm (-71 to -49)": the latest RSSI, then the lowest and highest. */
    private fun rssi(advertisement: Advertisement): String =
        advertisement.rssi.let { "${it.valueDbm} dBm (${it.minDbm} to ${it.maxDbm})" }

    /** "On" when the device advertises a local name other than the anonymous name, which it does in registration mode only. */
    private fun registrationMode(advertisement: Advertisement): String =
        if (advertisement.localName == BlueConnectConstants.ANONYMOUS_DEVICE_NAME) "Off" else "On"

    /**
     * The PDU type the platform reported or, for a legacy packet, the one its
     * flags imply. A connectable legacy packet with advertising data is
     * ADV_IND, because ADV_DIRECT_IND carries none.
     */
    fun pduType(advertisement: Advertisement): String? {
        val packet = advertisement.packet ?: return null
        packet.pduType?.let { return it }
        return when (packet.isLegacy) {
            true -> when {
                advertisement.isConnectable -> "ADV_IND"
                packet.scanResponse != null -> "ADV_SCAN_IND"
                else -> "ADV_NONCONN_IND"
            }
            false -> "Extended advertising"
            null -> null
        }
    }

    fun phy(primary: Int?, secondary: Int?): String? {
        fun name(phy: Int) = when (phy) {
            1 -> "LE 1M"
            2 -> "LE 2M"
            3 -> "LE Coded"
            else -> "PHY $phy"
        }
        primary ?: return null
        return if (secondary == null) name(primary) else "${name(primary)}, secondary ${name(secondary)}"
    }

    private fun txPower(advertisement: Advertisement): String? {
        val packet = advertisement.packet
        packet?.txPowerDbm?.let { return "$it dBm" }
        val field = payloads(advertisement).flatMap { AdStructure.parse(it.bytes).structures }.firstOrNull { it.type == AdStructure.TX_POWER_LEVEL }
        field?.data?.firstOrNull()?.let { return "${it.toInt()} dBm" }
        return if (packet?.reportsTxPower == true) "None" else null
    }

    /**
     * The address type, or null when the platform does not report it. For an
     * address the platform reports as random, the top two bits of its most
     * significant byte give the kind of random address: 00 non-resolvable
     * private, 01 resolvable private, 11 static random, and 10 reserved. The
     * bits of a public address carry no type, so they are decoded only after
     * the random report. Android writes the most significant byte first.
     */
    fun addressType(advertisement: Advertisement): String? = when (advertisement.packet?.addressType) {
        AddressType.PUBLIC -> "Public"
        AddressType.RANDOM -> when (advertisement.platformId.take(2).toIntOrNull(16)?.shr(6)) {
            0 -> "Non-resolvable private"
            1 -> "Resolvable private"
            2 -> "Reserved"
            3 -> "Static random"
            else -> "Random"
        }
        null -> null
    }

    private fun payload(title: String, bytes: ByteArray, limit: Int?, advertisement: Advertisement): Payload {
        val record = AdStructure.parse(bytes)
        val roles = MutableList(limit?.coerceAtLeast(bytes.size) ?: bytes.size) { if (it < bytes.size) ByteRole.OTHER else ByteRole.UNUSED }
        val otherLabels = ArrayList<Pair<IntRange, String>>()
        for (structure in record.structures) {
            roles[structure.offset] = ByteRole.HEADER
            roles[structure.offset + 1] = ByteRole.HEADER
            val start = structure.offset + 2
            fun mark(from: Int, count: Int, role: ByteRole) {
                for (i in from until (from + count).coerceAtMost(structure.end)) roles[i] = role
            }
            when (structure.type) {
                AdStructure.FLAGS -> mark(start, structure.data.size, ByteRole.FLAGS)
                AdStructure.MANUFACTURER_DATA -> {
                    mark(start, 2, ByteRole.COMPANY)
                    if (isProductLayout(structure)) {
                        mark(start + 2, 1, ByteRole.STATUS)
                        mark(start + 3, 1, ByteRole.VERSION)
                        mark(start + 4, 8, ByteRole.LOW_TOKEN)
                        mark(start + 12, 8, ByteRole.HIGH_TOKEN)
                    } else if (structure.data.size > 2) {
                        otherLabels.add((start + 2 until structure.end) to "Manufacturer data")
                    }
                }
                AdStructure.INCOMPLETE_UUID128, AdStructure.COMPLETE_UUID128 -> mark(start, structure.data.size, ByteRole.UUID)
                AdStructure.SHORTENED_LOCAL_NAME, AdStructure.COMPLETE_LOCAL_NAME -> mark(start, structure.data.size, ByteRole.NAME)
                else -> if (structure.data.isNotEmpty()) otherLabels.add((start until structure.end) to typeName(structure.type))
            }
        }
        val legend = ArrayList<LegendEntry>()
        for (role in ByteRole.entries) {
            if (role == ByteRole.OTHER) {
                otherLabels.forEach { (range, label) -> legend.add(LegendEntry(role, ranges(range.toList()), label)) }
                continue
            }
            val offsets = roles.indices.filter { roles[it] == role }
            if (offsets.isEmpty()) continue
            val label = when (role) {
                ByteRole.HEADER -> "Length and type"
                ByteRole.FLAGS -> "Flags"
                ByteRole.COMPANY -> "Company id"
                ByteRole.STATUS -> "Status"
                ByteRole.VERSION -> "Format version"
                ByteRole.LOW_TOKEN -> "Low token"
                ByteRole.HIGH_TOKEN -> "High token"
                ByteRole.UUID -> "Service UUID"
                ByteRole.NAME -> "Local name"
                ByteRole.OTHER -> ""
                ByteRole.UNUSED -> "Unused"
            }
            legend.add(LegendEntry(role, ranges(offsets), label))
        }
        val size = if (limit != null) "${bytes.size} of $limit bytes" else "${bytes.size} bytes"
        return Payload(title, size, bytes, roles.size, roles, legend, record.structures.map { structure(it, advertisement) })
    }

    /** True for manufacturer data in this product's layout: the company id, status, format version 1, and two tokens. */
    private fun isProductLayout(structure: AdStructure): Boolean {
        val data = structure.data
        return companyId(data) == BlueConnectConstants.MANUFACTURER_COMPANY_ID &&
            data.size == 4 + 2 * BlueConnectConstants.IDENTITY_TOKEN_LENGTH &&
            (data[3].toInt() and 0xFF) == BlueConnectConstants.ADVERTISEMENT_FORMAT_VERSION
    }

    private fun companyId(data: ByteArray): Int? =
        if (data.size < 2) null else (data[0].toInt() and 0xFF) or ((data[1].toInt() and 0xFF) shl 8)

    private fun structure(structure: AdStructure, advertisement: Advertisement): StructureView {
        val position = "type 0x%02X, %s".format(structure.type, range(structure.offset, structure.end - 1))
        val data = structure.data
        return when (structure.type) {
            AdStructure.FLAGS -> {
                val value = data.firstOrNull()?.toInt()?.and(0xFF) ?: 0
                val names = listOf("LE Limited Discoverable", "LE General Discoverable", "BR/EDR not supported", "LE and BR/EDR controller", "LE and BR/EDR host")
                val bits = (0..7).filter { value and (1 shl it) != 0 }.map { "Bit $it: ${names.getOrElse(it) { "Reserved" }}" }
                StructureView.Flags("Flags", position, "0x%02X".format(value), bits)
            }
            AdStructure.MANUFACTURER_DATA -> manufacturer(structure, position, advertisement)
            AdStructure.INCOMPLETE_UUID128, AdStructure.COMPLETE_UUID128 -> {
                val uuids = (0 until data.size / 16).map { AdStructure.uuid128(data, it * 16) }
                StructureView.Uuids(if (structure.type == AdStructure.COMPLETE_UUID128) "128-bit service UUIDs" else "128-bit service UUIDs, incomplete", position, uuids)
            }
            AdStructure.SHORTENED_LOCAL_NAME, AdStructure.COMPLETE_LOCAL_NAME ->
                StructureView.Text(
                    if (structure.type == AdStructure.COMPLETE_LOCAL_NAME) "Complete local name" else "Shortened local name",
                    position, String(data, Charsets.US_ASCII),
                )
            AdStructure.TX_POWER_LEVEL -> StructureView.Text("TX power level", position, data.firstOrNull()?.let { "${it.toInt()} dBm" } ?: "")
            else -> StructureView.Text(typeName(structure.type), position, hexOf(data))
        }
    }

    private fun manufacturer(structure: AdStructure, position: String, advertisement: Advertisement): StructureView.Manufacturer {
        val data = structure.data
        val start = structure.offset + 2
        val company = companyId(data)
        val companyText = company?.let { "0x%04X".format(it) } ?: hexOf(data)
        val companyRange = range(start, start + 1)
        if (!isProductLayout(structure)) {
            return StructureView.Manufacturer(
                "Manufacturer data", position, companyText, companyRange, null, null, emptyList(), null, null, emptyList(),
                if (data.size > 2) hexOf(data.copyOfRange(2, data.size)) else null,
            )
        }
        val state = AdvertisedState.parse(data.copyOfRange(2, data.size))!!
        val bits = listOf(
            Field("Bits 7–5", "Model ${model(state.model)}"),
            Field("Bits 4–2", "Reserved, ${state.reserved}"),
            Field("Bit 1", if (state.highPinned) "High pinned" else "High empty"),
            Field("Bit 0", if (state.lowPinned) "Low pinned" else "Low empty"),
        )
        val length = BlueConnectConstants.IDENTITY_TOKEN_LENGTH
        val nonceLength = BlueConnectConstants.IDENTITY_TOKEN_NONCE_LENGTH
        val tokens = listOf(0, 1).map { slot ->
            val token = state.identityTokens.copyOfRange(slot * length, (slot + 1) * length)
            val matches = if (slot == 0) advertisement.lowTokenMatches else advertisement.highTokenMatches
            val tokenStart = start + 4 + slot * length
            TokenView(
                title = if (slot == 0) "Low-slot token" else "High-slot token",
                range = range(tokenStart, tokenStart + length - 1),
                nonce = hexOf(token.copyOfRange(0, nonceLength)),
                tag = hexOf(token.copyOfRange(nonceLength, length)),
                result = if (matches) "Match" else "No match",
                matches = matches,
            )
        }
        return StructureView.Manufacturer(
            "Manufacturer data", position, companyText, companyRange,
            state.status, range(start + 2, start + 2), bits,
            state.formatVersion.toString(), range(start + 3, start + 3), tokens, null,
        )
    }

    private fun typeName(type: Int): String = when (type) {
        AdStructure.TX_POWER_LEVEL -> "TX power level"
        else -> "Type 0x%02X".format(type)
    }

    private fun hexOf(bytes: ByteArray): String = bytes.joinToString(" ") { "%02X".format(it) }

    /** "bytes 3–24", or "byte 7" for one byte. */
    private fun range(first: Int, last: Int): String = if (first == last) "byte $first" else "bytes $first–$last"

    /** Offsets as runs: "0–1, 3–4". */
    private fun ranges(offsets: List<Int>): String {
        val runs = ArrayList<String>()
        var i = 0
        while (i < offsets.size) {
            var j = i
            while (j + 1 < offsets.size && offsets[j + 1] == offsets[j] + 1) j++
            runs.add(if (i == j) "${offsets[i]}" else "${offsets[i]}–${offsets[j]}")
            i = j + 1
        }
        return runs.joinToString(", ")
    }
}
