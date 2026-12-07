// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Collections.Immutable;

namespace Zaffre.Signal;

/// <summary>The signal strength of a device's latest advertisement at one moment.</summary>
public readonly record struct RssiReading(DateTimeOffset At, int Dbm);

/// <summary>
/// The signal strength of each scanned device over the last
/// <see cref="Window"/>, which the device list page draws as a graph. An
/// instance does not change. <see cref="Add"/> returns the next one.
/// </summary>
public sealed class RssiHistory
{
    /// <summary>How far back the history goes. The graph is watched while a phone or a board is moved, and a minute shows that movement.</summary>
    public static readonly TimeSpan Window = TimeSpan.FromSeconds(60);

    /// <summary>
    /// The time between readings. A device advertises about ten times a
    /// second at the default interval of 100 ms, and the graph has room for
    /// one point a second.
    /// </summary>
    public static readonly TimeSpan Period = TimeSpan.FromSeconds(1);

    public static RssiHistory Empty { get; } = new(ImmutableDictionary<string, ImmutableList<RssiReading>>.Empty, DateTimeOffset.MinValue);

    private RssiHistory(ImmutableDictionary<string, ImmutableList<RssiReading>> devices, DateTimeOffset taken)
    {
        Devices = devices;
        Taken = taken;
    }

    /// <summary>The readings of each device by its scanner id, oldest first. A device with no reading in the window is not listed.</summary>
    public ImmutableDictionary<string, ImmutableList<RssiReading>> Devices { get; }

    /// <summary>When the latest readings were taken.</summary>
    public DateTimeOffset Taken { get; }

    /// <summary>
    /// The history at <paramref name="now"/>. Less than <see cref="Period"/>
    /// after the last readings, it is this instance. Otherwise each device
    /// that was heard since the last readings gets one reading, and every
    /// reading older than <see cref="Window"/> is dropped. A device that was
    /// not heard gets none, so its line stops where its advertisements did.
    /// </summary>
    public RssiHistory Add(DateTimeOffset now, IEnumerable<(string Id, int Dbm, DateTimeOffset Heard)> devices)
    {
        if (now - Taken < Period)
        {
            return this;
        }

        var cutoff = now - Window;
        var next = ImmutableDictionary.CreateBuilder<string, ImmutableList<RssiReading>>();
        foreach (var (id, readings) in Devices)
        {
            var kept = readings.RemoveAll(reading => reading.At < cutoff);
            if (kept.Count > 0)
            {
                next[id] = kept;
            }
        }

        foreach (var (id, dbm, heard) in devices)
        {
            if (heard > Taken)
            {
                next[id] = next.GetValueOrDefault(id, []).Add(new RssiReading(now, dbm));
            }
        }

        return new RssiHistory(next.ToImmutable(), now);
    }
}

/// <summary>
/// Which devices have a coloured line in the graph, and which of the
/// <see cref="Slots"/> colours each has. A device keeps its colour until it
/// is toggled off or its colour is taken, so the lines are not repainted
/// when another device is toggled.
/// </summary>
public sealed class RssiColours
{
    /// <summary>
    /// How many colours there are. The app's style sheet defines them as
    /// <c>--vg-series-1</c> to <c>--vg-series-8</c>, eight hues that stay
    /// distinct from their neighbours under the common colour vision
    /// deficiencies.
    /// </summary>
    public const int Slots = 8;

    public static RssiColours Empty { get; } = new([]);

    // Device id and slot, in the order the devices were coloured.
    private readonly ImmutableList<(string Id, int Slot)> _coloured;

    private RssiColours(ImmutableList<(string Id, int Slot)> coloured) => _coloured = coloured;

    /// <summary>The device's slot, from 0, or null when its line is grey.</summary>
    public int? SlotOf(string id)
    {
        foreach (var (coloured, slot) in _coloured)
        {
            if (coloured == id)
            {
                return slot;
            }
        }

        return null;
    }

    /// <summary>
    /// Removes the device's colour, or gives it the lowest slot that is
    /// free. When every slot is taken, the device that was coloured first
    /// loses its colour and this device gets that slot.
    /// </summary>
    public RssiColours Toggle(string id)
    {
        if (SlotOf(id) is not null)
        {
            return new RssiColours(_coloured.RemoveAll(entry => entry.Id == id));
        }

        if (_coloured.Count == Slots)
        {
            return new RssiColours(_coloured.RemoveAt(0).Add((id, _coloured[0].Slot)));
        }

        var free = Enumerable.Range(0, Slots).First(slot => _coloured.All(entry => entry.Slot != slot));
        return new RssiColours(_coloured.Add((id, free)));
    }
}
