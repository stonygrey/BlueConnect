// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

// Written by lib/generate from lib/product.json. Edit lib/product.json and run
// lib/generate instead of editing this file.

package com.stonygrey.blueconnect.abstractions

/** The values of lib/product.json, which the firmware also has. */
object ProductConstants {
    /** The product's name, which an app shows for a device. */
    const val DEVICE_NAME = "Verdigris"

    /** The company id that leads the manufacturer data of the advertisement. */
    const val MANUFACTURER_COMPANY_ID = 0xFFFF
    const val SERVICE_UUID = "2B200001-465F-4625-94D8-37EC5C99BFB3"
    const val RX_CHARACTERISTIC_UUID = "2B200002-465F-4625-94D8-37EC5C99BFB3"
    const val TX_CHARACTERISTIC_UUID = "2B200003-465F-4625-94D8-37EC5C99BFB3"

    /** The name of each model code that the advertisement can carry. */
    val MODELS: Map<Int, String> = mapOf(
        1 to "nRF52840",
        2 to "nRF54L15",
        3 to "nRF7002",
    )
}
