// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

// Written by lib/generate from lib/product.json. Edit lib/product.json and run
// lib/generate instead of editing this file.

/// The values of lib/product.json, which the firmware also has.
public enum ProductConstants {
    /// The product's name, which an app shows for a device.
    public static let deviceName = "Verdigris"
    /// The company id that leads the manufacturer data of the advertisement.
    public static let manufacturerCompanyId: UInt16 = 0xFFFF
    public static let serviceUuid = "2B200001-465F-4625-94D8-37EC5C99BFB3"
    public static let rxCharacteristicUuid = "2B200002-465F-4625-94D8-37EC5C99BFB3"
    public static let txCharacteristicUuid = "2B200003-465F-4625-94D8-37EC5C99BFB3"
    /// The name of each model code that the advertisement can carry.
    public static let models: [Int: String] = [
        1: "nRF52840",
        2: "nRF54L15",
        3: "nRF7002",
    ]
}
