// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using StonyGrey.BlueConnect.Abstractions;

using Zaffre.Services.Abstractions;

namespace Zaffre.Protocol;

/// <summary>
/// The meaning this application gives to the model code of an advertisement
/// (<see cref="IAdvertisement.Model"/>): the kit's name. The codes are the
/// values of <c>CONFIG_BLUECONNECT_MODEL</c> in <c>firmware/noise/boards</c>, and
/// the names are in <c>models</c> in lib/product.json.
/// </summary>
public static class DeviceModels
{
    /// <summary>The kit's name, or an empty string for a code the table does not list.</summary>
    public static string Name(int model) => ProductConstants.Models.GetValueOrDefault(model, string.Empty);

    /// <summary>
    /// The name a device list shows: the product's name, the kit's name when
    /// the table lists the model, and the serial number when the device
    /// advertises it, with a colon and a space between them, as in
    /// "<name>: nRF7002: 1234". A name that does not begin with the
    /// product's name is returned as it is. A device that has a slot pinned
    /// advertises its serial number only in registration mode, so
    /// <paramref name="recorded"/>, the name in the app's record of the
    /// device, gives the serial number at other times.
    /// </summary>
    public static string Title(string name, int model, string? recorded = null)
    {
        const string product = BlueConnectConstants.AnonymousDeviceName;
        if (name == product && !string.IsNullOrEmpty(recorded))
        {
            name = recorded;
        }

        if (name != product && !name.StartsWith(product + " ", StringComparison.Ordinal))
        {
            return name;
        }

        var serialNumber = name[product.Length..].Trim();
        string?[] parts = [product, ProductConstants.Models.GetValueOrDefault(model), serialNumber];
        return string.Join(": ", parts.Where(part => !string.IsNullOrEmpty(part)));
    }

    /// <summary>
    /// The button that confirms a registration in the role: "the first button" for
    /// low and "the second button" for high. The kits label their buttons
    /// differently (the nRF54L15 DK numbers them from 0), so the application
    /// names a button by its position.
    /// </summary>
    public static string ConfirmButton(RegistrationRole role)
        => role == RegistrationRole.High ? "the second button" : "the first button";
}
