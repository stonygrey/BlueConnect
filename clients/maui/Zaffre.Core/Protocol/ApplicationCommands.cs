// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using Google.Protobuf;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Link;

namespace Zaffre.Protocol;

/// <summary>
/// The application commands of <c>proto/application.proto</c>. Each method
/// encodes a <see cref="Request"/>, sends it with <see
/// cref="ISecurePeripheral.Send"/>, and decodes the <see cref="Response"/>.
/// The device answers a command it rejects with a status, which <see
/// cref="ISecurePeripheral.Send"/> throws as a <see
/// cref="CommandException"/>.
/// </summary>
public static class ApplicationCommands
{
    /// <summary>Reads the chip's temperature sensor, in degrees Celsius. Either tier may run it.</summary>
    public static async Task<double> GetTemperature(this ISecurePeripheral peripheral, CancellationToken cancellationToken = default)
    {
        var request = new Request { GetTemperature = new GetTemperatureRequest() };
        var response = await peripheral.Invoke(request, Response.ResultOneofCase.Temperature, cancellationToken).ConfigureAwait(false);
        return response.Temperature.Celsius;
    }

    /// <summary>Reads the time between two of the device's advertisements, in milliseconds. High privilege.</summary>
    public static async Task<uint> GetAdvertisingInterval(this ISecurePeripheral peripheral, CancellationToken cancellationToken = default)
    {
        var request = new Request { GetAdvertisingInterval = new GetAdvertisingIntervalRequest() };
        var response = await peripheral.Invoke(request, Response.ResultOneofCase.AdvertisingInterval, cancellationToken).ConfigureAwait(false);
        return response.AdvertisingInterval.IntervalMs;
    }

    /// <summary>
    /// Sets the time between two of the device's advertisements, from 20 to
    /// 2000 ms, and returns the interval the device stored. The device uses
    /// it the next time it advertises. High privilege.
    /// </summary>
    public static async Task<uint> SetAdvertisingInterval(this ISecurePeripheral peripheral, uint intervalMs, CancellationToken cancellationToken = default)
    {
        var request = new Request { SetAdvertisingInterval = new SetAdvertisingIntervalRequest { IntervalMs = intervalMs } };
        var response = await peripheral.Invoke(request, Response.ResultOneofCase.AdvertisingInterval, cancellationToken).ConfigureAwait(false);
        return response.AdvertisingInterval.IntervalMs;
    }

    /// <summary>
    /// Sends <paramref name="request"/> and decodes the response. The decoder
    /// skips fields 1 to 3, which <see cref="ISecurePeripheral.Send"/> has
    /// already read.
    /// </summary>
    public static async Task<Response> Invoke(this ISecurePeripheral peripheral, Request request, CancellationToken cancellationToken = default)
    {
        var raw = await peripheral.Send(request.ToByteArray(), cancellationToken).ConfigureAwait(false);
        try
        {
            return Response.Parser.ParseFrom(raw);
        }
        catch (InvalidProtocolBufferException ex)
        {
            throw new BleTransportException("The device's response is not an application Response.", ex);
        }
    }

    private static async Task<Response> Invoke(this ISecurePeripheral peripheral, Request request, Response.ResultOneofCase expected, CancellationToken cancellationToken)
    {
        var response = await peripheral.Invoke(request, cancellationToken).ConfigureAwait(false);
        if (response.ResultCase != expected)
        {
            throw new BleTransportException($"The device's response carried {response.ResultCase} where {expected} was expected.");
        }

        return response;
    }
}
