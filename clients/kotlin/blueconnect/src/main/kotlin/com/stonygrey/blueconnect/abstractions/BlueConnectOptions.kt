// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.blueconnect.abstractions

import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds

/** Values shared with the firmware. */
object BlueConnectConstants {
    val SCANNER_EXPIRATION: Duration = 60.seconds
    const val LINK_SERVICE_UUID = ProductConstants.SERVICE_UUID
    const val LINK_RX_CHARACTERISTIC_UUID = ProductConstants.RX_CHARACTERISTIC_UUID
    const val LINK_TX_CHARACTERISTIC_UUID = ProductConstants.TX_CHARACTERISTIC_UUID
    const val MANUFACTURER_COMPANY_ID = ProductConstants.MANUFACTURER_COMPANY_ID
    const val LOW_PRIVILEGE_REGISTERED_FLAG = 0x01
    const val HIGH_PRIVILEGE_REGISTERED_FLAG = 0x02
    const val SECURED_STATUS_MASK = LOW_PRIVILEGE_REGISTERED_FLAG or HIGH_PRIVILEGE_REGISTERED_FLAG

    /**
     * The model code is bits 7 to 5 of the status byte: the byte shifted
     * right by this count. Bits 4 to 2 are reserved.
     */
    const val MODEL_STATUS_SHIFT = 5

    /**
     * The format version of the manufacturer data, the byte after the status
     * byte. Version 1 is followed by two identity tokens, low slot then high.
     */
    const val ADVERTISEMENT_FORMAT_VERSION = 0x01
    const val IDENTITY_TOKEN_NONCE_LENGTH = 4
    const val IDENTITY_TOKEN_TAG_LENGTH = 4

    /** One identity token: a nonce followed by a truncated MAC. */
    const val IDENTITY_TOKEN_LENGTH = IDENTITY_TOKEN_NONCE_LENGTH + IDENTITY_TOKEN_TAG_LENGTH

    /**
     * Shown for a device that advertises no name. The firmware advertises
     * its serial number only while it is in registration mode.
     */
    const val ANONYMOUS_DEVICE_NAME = ProductConstants.DEVICE_NAME

    /**
     * The name shown for a device: "<name> NNNN" when it advertises its
     * serial number NNNN as its local name, and "<name>" when it
     * advertises none. The firmware sends only the digits, to save
     * advertising bytes.
     */
    fun displayName(advertisedName: String?): String =
        when {
            advertisedName.isNullOrEmpty() -> ANONYMOUS_DEVICE_NAME
            advertisedName.startsWith(ANONYMOUS_DEVICE_NAME) -> advertisedName
            else -> "$ANONYMOUS_DEVICE_NAME $advertisedName"
        }
}

/**
 * Connection and command policy. The app uses the defaults as they stand;
 * there is no configuration file.
 */
data class BlueConnectOptions(
    val connectTimeout: Duration = 15.seconds,
    val commandTimeout: Duration = 10.seconds,
    /** The whole retry window. Zero retries until cancelled. */
    val connectRetryTimeout: Duration = 30.seconds,
    val retryOnlyWhileAdvertising: Boolean = true,
    val minCycleDelay: Duration = 1.seconds,
    val maxCycleDelay: Duration = 5.seconds,
    val serviceUuid: String = BlueConnectConstants.LINK_SERVICE_UUID,
    val rxCharacteristicUuid: String = BlueConnectConstants.LINK_RX_CHARACTERISTIC_UUID,
    val txCharacteristicUuid: String = BlueConnectConstants.LINK_TX_CHARACTERISTIC_UUID,
    val manufacturerCompanyId: Int = BlueConnectConstants.MANUFACTURER_COMPANY_ID,
    /**
     * When true, a link logs each request and response as plaintext, in a
     * `_BLE_IO plain` line beside the `message` line that holds the same bytes
     * encrypted. It is true by default but may be disabled if necessary. A log
     * then holds everything the commands carried, so a product whose commands
     * carry secrets sets it to false. `SecurePeripheral` reads the value when
     * it is constructed, so a session keeps the setting it was created with.
     */
    val logPlaintext: Boolean = true,
)
