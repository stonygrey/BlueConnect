// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.domain

import com.stonygrey.blueconnect.abstractions.BlueConnectConstants
import com.stonygrey.blueconnect.abstractions.ProductConstants
import com.stonygrey.zaffre.data.Tier

/**
 * The meaning this app gives to the model code of an advertisement
 * (`Advertisement.model`): the kit's name. The codes are the values of
 * `CONFIG_BLUECONNECT_MODEL` in `firmware/noise/boards`, and the names are in
 * `models` in lib/product.json.
 */
object DeviceModels {
    /** The kit's name, or null for a code the table does not list. */
    fun name(model: Int): String? = ProductConstants.MODELS[model]

    /**
     * The name a device list shows: the product's name, the kit's name when
     * the table lists the model, and the serial number when the device
     * advertises it, with a colon and a space between them, as in
     * "<name>: nRF7002: 1234". A name that does not begin with the product's
     * name is returned as it is. A device that has a slot pinned advertises its
     * serial number only in registration mode, so [recorded], the name in the app's
     * record of the device, gives the serial number at other times.
     */
    fun title(advertised: String, model: Int, recorded: String? = null): String {
        val product = BlueConnectConstants.ANONYMOUS_DEVICE_NAME
        val name = if (advertised == product) recorded ?: advertised else advertised
        if (name != product && !name.startsWith("$product ")) return name
        val serialNumber = name.removePrefix(product).trim()
        return listOfNotNull(product, ProductConstants.MODELS[model], serialNumber.ifEmpty { null }).joinToString(": ")
    }

    /**
     * The button that confirms a registration in the tier: "the first button" for
     * low and "the second button" for high. The kits label their buttons
     * differently (the nRF54L15 DK numbers them from 0), so the app names a
     * button by its position.
     */
    fun confirmButton(tier: Tier): String = if (tier == Tier.LOW) "the first button" else "the second button"
}
