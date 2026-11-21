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
    /** Bit 0 or 1 of the status byte: at least one tier is pinned. */
    val isSecured: Boolean,
    /**
     * The two identity tokens, low slot then high. Empty unless the format
     * version is [BlueConnectConstants.ADVERTISEMENT_FORMAT_VERSION].
     */
    val identityTokens: ByteArray,
) {
    companion object {
        /** Parses the bytes that follow the company id. Returns null when there is no status byte. */
        fun parse(payload: ByteArray): AdvertisedState? {
            if (payload.isEmpty()) return null
            val tokensLength = 2 * BlueConnectConstants.IDENTITY_TOKEN_LENGTH
            val hasTokens = payload.size >= 2 + tokensLength &&
                (payload[1].toInt() and 0xFF) == BlueConnectConstants.ADVERTISEMENT_FORMAT_VERSION
            return AdvertisedState(
                (payload[0].toInt() and BlueConnectConstants.SECURED_STATUS_MASK) != 0,
                if (hasTokens) payload.copyOfRange(2, 2 + tokensLength) else ByteArray(0),
            )
        }
    }
}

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
)
