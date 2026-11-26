// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

namespace StonyGrey.BlueConnect.Abstractions;

/// <summary>
/// An optional ability of a peripheral, apart from <see cref="IPeripheral"/>:
/// the platform lets the app request a short connection interval. Android
/// does. On Apple platforms and Windows the device makes the request, so
/// their peripherals do not implement this interface. A caller tests for it:
/// <c>if (peripheral is IThroughputControl control)</c>.
/// </summary>
public interface IThroughputControl
{
    /// <summary>
    /// Requests the shortest connection interval the platform grants, for a
    /// transfer of many messages. The request lasts until the connection
    /// closes.
    /// </summary>
    Task RequestHighThroughput(CancellationToken cancellationToken = default);
}
