// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect

/// The meaning this app gives to the model code of an advertisement
/// (`Advertisement.model`): the kit's name. The codes are the values of
/// `CONFIG_BLUECONNECT_MODEL` in `firmware/noise/boards`, and the names are in
/// `models` in lib/product.json.
enum DeviceModels {
    /// The kit's name, or nil for a code the table does not list.
    static func name(_ model: Int) -> String? {
        ProductConstants.models[model]
    }

    /// The name a device list shows: the product's name, the kit's name when
    /// the table lists the model, and the serial number when the device
    /// advertises it, with a colon and a space between them, as in
    /// "<name>: nRF7002: 1234". A name that does not begin with the
    /// product's name is returned as it is. A device that has a slot pinned
    /// advertises its serial number only in registration mode, so `recorded`, the
    /// name in the app's record of the device, gives the serial number at
    /// other times.
    static func title(name advertised: String, model: Int, recorded: String? = nil) -> String {
        let product = BlueConnectConstants.anonymousDeviceName
        let name = advertised == product ? recorded ?? advertised : advertised
        guard name == product || name.hasPrefix(product + " ") else { return name }
        let serialNumber = name.dropFirst(product.count).trimmingCharacters(in: .whitespaces)
        return [product, ProductConstants.models[model] ?? "", serialNumber].filter { !$0.isEmpty }.joined(separator: ": ")
    }

    /// The button that confirms a registration in the tier: "the first button" for
    /// low and "the second button" for high. The kits label their buttons
    /// differently (the nRF54L15 DK numbers them from 0), so the app names a
    /// button by its position.
    static func confirmButton(_ tier: Tier) -> String {
        tier == .low ? "the first button" : "the second button"
    }
}
