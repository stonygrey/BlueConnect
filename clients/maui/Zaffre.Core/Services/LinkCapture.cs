// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Text;

using Microsoft.Extensions.Options;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Link;
using StonyGrey.Shared.Services;

using Zaffre.Services.Abstractions;
using Zaffre.Trace;

namespace Zaffre.Services;

public sealed class LinkCapture : ObservableService<LinkCaptureState>, ILinkCapture
{
    private readonly LinkLog _log;
    private readonly BlueConnectOptions _options;

    /// <summary>
    /// One array for each line, oldest first. The memory in use is the byte
    /// count of the text and an array header for each line.
    /// </summary>
    private readonly Queue<byte[]> _lines = new();

    /// <summary>
    /// Taken for every read and write of the fields below. <see
    /// cref="LinkLog"/> publishes on the threads of the link, and the other
    /// methods are called from the user interface. The state is published
    /// with the lock taken, so that the states are published in the order of
    /// the changes.
    /// </summary>
    private readonly Lock _gate = new();

    /// <summary>The subscription to <see cref="LinkLog"/>, which is null while the switch is off.</summary>
    private IDisposable? _subscription;
    private bool _enabled;
    private int _capacity = LinkCaptureState.DefaultCapacity;
    private int _used;

    /// <summary>
    /// <paramref name="options"/> holds one <see cref="BlueConnectOptions"/>
    /// object, and each service that creates a session (e.g. <see
    /// cref="SessionService"/> and <see cref="CommandService"/>) passes that
    /// object to <see cref="ScannerExtensions.CreateSecurePeripheral"/>. <see
    /// cref="SetEnabled"/> sets <see cref="BlueConnectOptions.LogPlaintext"/>
    /// on it, which is how the flag reaches the next session.
    ///
    /// The capture is on from here, so a program that creates it before it
    /// opens a session has the plaintext of its first session.
    /// </summary>
    public LinkCapture(LinkLog log, IOptions<BlueConnectOptions> options)
        : base(new LinkCaptureState(true, LinkCaptureState.DefaultCapacity, 0, 0))
    {
        _log = log;
        _options = options.Value;
        Apply(enabled: true);
    }

    public void SetEnabled(bool enabled)
    {
        lock (_gate)
        {
            ThrowIfDisposed();
            if (enabled == _enabled)
            {
                return;
            }

            Apply(enabled);
            Publish();
        }
    }

    public void SetCapacity(int capacity)
    {
        if (!LinkCaptureState.Capacities.Contains(capacity))
        {
            throw new ArgumentOutOfRangeException(nameof(capacity), capacity, "The capacity is 2, 4, 8, 16 or 32 MB.");
        }

        lock (_gate)
        {
            ThrowIfDisposed();
            _capacity = capacity;
            DropUntil(capacity);
            Publish();
        }
    }

    public void Clear()
    {
        lock (_gate)
        {
            ThrowIfDisposed();
            _lines.Clear();
            _used = 0;
            Publish();
        }
    }

    public byte[] Export()
    {
        lock (_gate)
        {
            var text = new byte[_used];
            var at = 0;
            foreach (var line in _lines)
            {
                line.CopyTo(text, at);
                at += line.Length;
            }

            return text;
        }
    }

    protected override void DisposeCore()
    {
        lock (_gate)
        {
            _enabled = false;
            _subscription?.Dispose();
            _subscription = null;
        }
    }

    private void Take(IoLine line)
    {
        var text = Encoding.UTF8.GetBytes($"{line.Time?.ToString(IoLine.TimeFormat)} {line.Text}\n");
        lock (_gate)
        {
            // A line that LinkLog was publishing on another thread when the
            // switch was turned off arrives after it, and is not kept. A
            // line longer than the capacity is not kept either, because the
            // export would then be longer than the capacity.
            if (IsDisposed || !_enabled || text.Length > _capacity)
            {
                return;
            }

            DropUntil(_capacity - text.Length);
            _lines.Enqueue(text);
            _used += text.Length;
            Publish();
        }
    }

    /// <summary>Sets the plaintext flag, and subscribes to <see cref="LinkLog"/> or ends the subscription.</summary>
    private void Apply(bool enabled)
    {
        _enabled = enabled;
        _options.LogPlaintext = enabled;
        if (enabled)
        {
            // LinkLog parses a line only while it has a subscriber.
            _subscription = _log.Subscribe(Take);
        }
        else
        {
            _subscription?.Dispose();
            _subscription = null;
        }
    }

    /// <summary>Drops the oldest lines until no more than <paramref name="limit"/> bytes are held.</summary>
    private void DropUntil(int limit)
    {
        while (_used > limit)
        {
            _used -= _lines.Dequeue().Length;
        }
    }

    private void Publish() => Publish(new LinkCaptureState(_enabled, _capacity, _used, _lines.Count));
}
