// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Reactive.Linq;

using Zaffre.Services.Abstractions;

namespace Zaffre.Services;

/// <summary>
/// Stores the two values in Preferences. <see cref="ILinkCapture"/> is in
/// Zaffre.Core, which has no reference to MAUI, so the store is here.
/// </summary>
public sealed class LinkLogSettings(ILinkCapture capture) : ILinkLogSettings, IDisposable
{
    private const string EnabledKey = "zaffre.linklog.enabled";
    private const string CapacityKey = "zaffre.linklog.capacity";

    private IDisposable? _changes;

    public void Restore()
    {
        // A build with other choices of capacity may have stored a value
        // that SetCapacity refuses. The capacity then stays at its default.
        var capacity = Preferences.Default.Get(CapacityKey, capture.State.Capacity);
        if (LinkCaptureState.Capacities.Contains(capacity))
        {
            capture.SetCapacity(capacity);
        }

        capture.SetEnabled(Preferences.Default.Get(EnabledKey, capture.State.IsEnabled));

        // The state also changes with every line that is kept. Only a change
        // of the switch or of the capacity is written, and the first value is
        // the one that was just read.
        _changes = capture
            .Select(state => (state.IsEnabled, state.Capacity))
            .DistinctUntilChanged()
            .Skip(1)
            .Subscribe(changed =>
            {
                Preferences.Default.Set(EnabledKey, changed.IsEnabled);
                Preferences.Default.Set(CapacityKey, changed.Capacity);
            });
    }

    public void Dispose() => _changes?.Dispose();
}
