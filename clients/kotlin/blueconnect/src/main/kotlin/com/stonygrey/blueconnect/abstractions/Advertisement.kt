// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect.abstractions

/** The current RSSI sample and the extremes seen so far, in dBm. */
data class Rssi(val valueDbm: Int, val minDbm: Int, val maxDbm: Int) {
    constructor(dbm: Int) : this(dbm, dbm, dbm)
}

/**
 * The manufacturer data of one advertisement, after the company id: a status
 * byte, a format version, and the identity tokens.
 */
class AdvertisedState(
    /**
     * The status byte. Bit 0 is set when the low slot is pinned and bit 1 when
     * the high slot is. Bits 7 to 5 are the model code, and bits 4 to 2 are
     * reserved and sent as 0.
     */
    val status: Int,
    /** The format version, the byte after the status byte; null when the manufacturer data ends after the status byte. */
    val formatVersion: Int?,
    /**
     * The two identity tokens, low slot then high. Empty unless the format
     * version is [BlueConnectConstants.ADVERTISEMENT_FORMAT_VERSION].
     */
    val identityTokens: ByteArray,
) {
    /** Bit 0 or 1 of the status byte: at least one tier is pinned. */
    val isSecured: Boolean get() = (status and BlueConnectConstants.SECURED_STATUS_MASK) != 0

    /** Bit 0 of the status byte. */
    val lowPinned: Boolean get() = (status and BlueConnectConstants.LOW_PRIVILEGE_REGISTERED_FLAG) != 0

    /** Bit 1 of the status byte. */
    val highPinned: Boolean get() = (status and BlueConnectConstants.HIGH_PRIVILEGE_REGISTERED_FLAG) != 0

    /** Bits 7 to 5 of the status byte: the model code, 0 to 7. 0 means that the device states no model. */
    val model: Int get() = (status and 0xFF) shr BlueConnectConstants.MODEL_STATUS_SHIFT

    /** Bits 4 to 2 of the status byte, which the firmware sends as 0. */
    val reserved: Int get() = (status shr 2) and 0x07

    companion object {
        /** Parses the bytes that follow the company id. Returns null when there is no status byte. */
        fun parse(payload: ByteArray): AdvertisedState? {
            if (payload.isEmpty()) return null
            val tokensLength = 2 * BlueConnectConstants.IDENTITY_TOKEN_LENGTH
            val version = if (payload.size >= 2) payload[1].toInt() and 0xFF else null
            val hasTokens = payload.size >= 2 + tokensLength && version == BlueConnectConstants.ADVERTISEMENT_FORMAT_VERSION
            return AdvertisedState(
                payload[0].toInt() and 0xFF,
                version,
                if (hasTokens) payload.copyOfRange(2, 2 + tokensLength) else ByteArray(0),
            )
        }
    }
}

/** The address type a platform reports for an advertiser. */
enum class AddressType { PUBLIC, RANDOM }

/**
 * What a backend reports about one packet beyond the fields that the scanner
 * parses. Each value is null when the platform does not report it.
 */
class PacketDetails(
    /** The advertising data as received, when the platform keeps it apart from the scan response. */
    val advertisingData: ByteArray? = null,
    /** The scan response as received, when the platform keeps it apart from the advertising data. */
    val scanResponse: ByteArray? = null,
    /** The advertising data followed by the scan response, when the platform reports the two as one record and the split is not determined. */
    val joinedRecord: ByteArray? = null,
    /** True for a legacy advertising PDU, false for an extended one. */
    val isLegacy: Boolean? = null,
    /** The primary PHY: 1 for LE 1M, 2 for LE 2M, 3 for LE Coded. */
    val primaryPhy: Int? = null,
    /** The secondary PHY of an extended advertisement, numbered as [primaryPhy]. */
    val secondaryPhy: Int? = null,
    /** The transmit power the controller reported for the packet, in dBm. */
    val txPowerDbm: Int? = null,
    /** True when the platform reports transmit power, so that a null [txPowerDbm] means the device did not send it. */
    val reportsTxPower: Boolean = false,
    val addressType: AddressType? = null,
    /** The advertising PDU type, for example ADV_IND, where the platform reports it. */
    val pduType: String? = null,
)

/**
 * One scanned device as last seen. A value snapshot: the scanner publishes a
 * new one on every packet.
 */
class Advertisement(
    /**
     * Identifies the device. For a device that the scanner recognizes by one
     * of its [BleScanner.identityKeys], the id stays the same when the device
     * changes address. For any other device it is [platformId], which changes
     * with the address.
     */
    val id: String,
    /**
     * The id the platform reported for the last advertisement: the MAC
     * address on Android. The firmware advertises from a private address
     * that changes, and this id changes with it.
     */
    val platformId: String,
    val localName: String,
    val isConnectable: Boolean,
    /** Bit 0 or 1 of the status byte: at least one tier is pinned. */
    val isSecured: Boolean,
    /** The advertised identity tokens, low slot then high; empty when the advertisement carries none. */
    val identityTokens: ByteArray,
    val rssi: Rssi,
    val timestampMillis: Long,
    /**
     * The model code the device advertises, 0 to 7. 0 means that the device
     * states no model. The firmware build sets the code, and the application
     * gives each code its meaning. Every unit of a model sends the same code.
     */
    val model: Int = 0,
    /** The status byte of the last packet with the manufacturer data, 0 before one has been received. */
    val status: Int = 0,
    /** The format version of the last packet with the manufacturer data. */
    val formatVersion: Int? = null,
    /** True when one of the scanner's identity keys for [id] verifies the low-slot token. */
    val lowTokenMatches: Boolean = false,
    /** True when one of the scanner's identity keys for [id] verifies the high-slot token. */
    val highTokenMatches: Boolean = false,
    /** The packets the scanner has merged into this entry since the entry was created. */
    val packetCount: Int = 1,
    /** When the entry's first packet was received, in epoch milliseconds. */
    val firstSeenMillis: Long = timestampMillis,
    /** When the first packet from [platformId] was received, in epoch milliseconds. */
    val addressSinceMillis: Long = timestampMillis,
    /** The number of different platform ids the entry has been seen at since it was created. */
    val addressesSeen: Int = 1,
    /**
     * The advertising interval, in milliseconds: the median of the entry's
     * last gaps between advertising events that are shorter than 1.5 times
     * the gap one eighth of the way up the sorted gaps. Null until a second
     * advertising event.
     */
    val intervalMillis: Long? = null,
    /** What the backend reported about the last packet beyond the parsed fields; null when it reported nothing. */
    val packet: PacketDetails? = null,
)
