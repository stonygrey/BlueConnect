// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using StonyGrey.BlueConnect.Abstractions;

namespace StonyGrey.BlueConnect.Secure;

/// <summary>
/// A link security failure: a failed handshake, a pin mismatch, or a frame that
/// failed authentication. The bytes arrived but could not be trusted, unlike a
/// <see cref="BleTransportException"/>, where the radio link failed.
/// </summary>
public class LinkSecurityException : BlueConnectException
{
    public LinkSecurityException(string message)
        : base(message)
    {
    }

    public LinkSecurityException(string message, Exception innerException)
        : base(message, innerException)
    {
    }
}
