// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect.abstractions

/**
 * One AD structure of an advertising data or scan response payload: a length
 * byte, a type byte, and length - 1 bytes of data.
 */
class AdStructure(
    /** The index of the structure's length byte in the payload. */
    val offset: Int,
    /** The AD type, for example 0x01 for flags or 0xFF for manufacturer data. */
    val type: Int,
    val data: ByteArray,
) {
    /** The index after the structure's last byte. */
    val end: Int get() = offset + 2 + data.size

    companion object {
        const val FLAGS = 0x01
        const val INCOMPLETE_UUID128 = 0x06
        const val COMPLETE_UUID128 = 0x07
        const val SHORTENED_LOCAL_NAME = 0x08
        const val COMPLETE_LOCAL_NAME = 0x09
        const val TX_POWER_LEVEL = 0x0A
        const val MANUFACTURER_DATA = 0xFF

        /** The most bytes a legacy advertising PDU carries in its advertising data or its scan response. */
        const val LEGACY_PAYLOAD_LENGTH = 31

        /**
         * Splits [bytes] into AD structures. A length byte of 0 ends the
         * significant part, and the bytes after it are zero padding (Core
         * specification, Vol 3, Part C, section 11). A structure whose length
         * runs past the end of [bytes] is not returned, and
         * [AdRecord.truncatedAt] gives its offset.
         */
        fun parse(bytes: ByteArray): AdRecord {
            val structures = ArrayList<AdStructure>()
            var offset = 0
            while (offset < bytes.size) {
                val length = bytes[offset].toInt() and 0xFF
                if (length == 0) break
                if (offset + 1 + length > bytes.size) return AdRecord(structures, offset, offset)
                structures.add(AdStructure(offset, bytes[offset + 1].toInt() and 0xFF, bytes.copyOfRange(offset + 2, offset + 1 + length)))
                offset += 1 + length
            }
            return AdRecord(structures, offset, null)
        }

        /**
         * Splits a record that holds a legacy advertising data payload followed
         * directly by its scan response, with no mark between the two. Android
         * reports a scan result in this form.
         *
         * The boundary is at offset 0 or at the end of a structure, and each
         * part is at most [LEGACY_PAYLOAD_LENGTH] bytes. When exactly one
         * boundary meets both conditions, the function returns the two parts.
         * It returns null when no boundary or more than one does, and when the
         * record has a truncated structure, because the split is then not
         * determined by the bytes.
         */
        fun splitJoinedRecord(bytes: ByteArray): Pair<ByteArray, ByteArray>? {
            val record = parse(bytes)
            if (record.truncatedAt != null) return null
            val total = record.significantLength
            val candidates = (listOf(0) + record.structures.map { it.end })
                .filter { it <= LEGACY_PAYLOAD_LENGTH && total - it <= LEGACY_PAYLOAD_LENGTH }
            val boundary = candidates.singleOrNull() ?: return null
            return bytes.copyOfRange(0, boundary) to bytes.copyOfRange(boundary, total)
        }

        /**
         * The 128-bit UUID in 16 bytes sent least significant byte first, as
         * AD types 0x06 and 0x07 carry it, in upper-case 8-4-4-4-12 form.
         */
        fun uuid128(littleEndian: ByteArray, offset: Int = 0): String {
            val hex = (15 downTo 0).joinToString("") { "%02X".format(littleEndian[offset + it]) }
            return "${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}"
        }
    }
}

/** The AD structures of one payload, and where the walk over it stopped. */
class AdRecord(
    val structures: List<AdStructure>,
    /** The offset after the last structure returned: the payload's length without its zero padding. */
    val significantLength: Int,
    /** The offset of a structure whose length runs past the end of the payload; null when there is none. */
    val truncatedAt: Int?,
)
