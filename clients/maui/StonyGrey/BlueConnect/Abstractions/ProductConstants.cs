// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

// Written by lib/generate from lib/product.json. Edit lib/product.json and run
// lib/generate instead of editing this file.

namespace StonyGrey.BlueConnect.Abstractions;

/// <summary>The values of lib/product.json, which the firmware also has.</summary>
public static class ProductConstants
{
    /// <summary>The product's name, which an app shows for a device.</summary>
    public const string DeviceName = "Verdigris";

    /// <summary>The company id that leads the manufacturer data of the advertisement.</summary>
    public const ushort ManufacturerCompanyId = 0xFFFF;

    public const string ServiceUuid = "2B200001-465F-4625-94D8-37EC5C99BFB3";

    public const string RxCharacteristicUuid = "2B200002-465F-4625-94D8-37EC5C99BFB3";

    public const string TxCharacteristicUuid = "2B200003-465F-4625-94D8-37EC5C99BFB3";

    /// <summary>The name of each model code that the advertisement can carry.</summary>
    public static readonly IReadOnlyDictionary<int, string> Models = new Dictionary<int, string>
    {
        [1] = "nRF52840",
        [2] = "nRF54L15",
        [3] = "nRF7002",
    };
}
