// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Reactive.Linq;

using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Secure;
using StonyGrey.BlueConnect.Link;
using StonyGrey.Shared.Services;

using Zaffre.Services.Abstractions;

namespace Zaffre.Services;

public sealed class SessionService : ObservableService<SessionState>, ISessionService
{
    private readonly IScanner _scanner;
    private readonly BlueConnectOptions _options;
    private readonly ILogger<SessionService> _logger;
    private ISecurePeripheral? _session;
    private IDisposable? _watch;

    public SessionService(IScanner scanner, IOptions<BlueConnectOptions> options, ILogger<SessionService> logger)
        : base(new SessionState())
    {
        _scanner = scanner;
        _options = options.Value;
        _logger = logger;
    }

    public async Task Open(IAdvertisement advertisement, RegistrationRole role, LinkSecurity security, CancellationToken cancellationToken = default)
    {
        ThrowIfDisposed();
        await Gate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            if (_session is not null)
            {
                throw new InvalidOperationException("A session is already open. Disconnect first.");
            }

            var session = _scanner.CreateSecurePeripheral(advertisement, _options, _logger, security);
            try
            {
                await session.Peripheral.Connect(cancellationToken).ConfigureAwait(false);
                await session.Establish(cancellationToken).ConfigureAwait(false);
            }
            catch
            {
                await session.DisposeAsync().ConfigureAwait(false);
                throw;
            }

            _session = session;
            Publish(new SessionState(advertisement.Id, role));

            // The connection also closes without a call to Close, as it does
            // when the device resets. The peripheral reports that on its own
            // thread, so the session is released on another one.
            _watch = session.Peripheral
                .Where(state => state.ConnectionState == ConnectionState.Disconnected)
                .Take(1)
                .Subscribe(_ => Task.Run(() => Release(session)));
        }
        finally
        {
            Gate.Release();
        }
    }

    public Task Close(CancellationToken cancellationToken = default) => Release(null, cancellationToken);

    public ISecurePeripheral? With(string deviceId) => State.DeviceId == deviceId ? _session : null;

    protected override async ValueTask DisposeAsyncCore()
    {
        await Release(null).ConfigureAwait(false);
        await base.DisposeAsyncCore().ConfigureAwait(false);
    }

    /// <summary>
    /// Closes the open session. With <paramref name="only"/> set, it closes the
    /// session only when it is that one, so that the report of an old
    /// connection closing does not close a newer session.
    /// </summary>
    private async Task Release(ISecurePeripheral? only, CancellationToken cancellationToken = default)
    {
        if (IsDisposed)
        {
            return;
        }

        await Gate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            if (_session is not { } session || (only is not null && !ReferenceEquals(only, session)))
            {
                if (only is null && State.Lost)
                {
                    Publish(new SessionState());
                }

                return;
            }

            _watch?.Dispose();
            _watch = null;
            _session = null;
            Publish(new SessionState(Lost: only is not null));
            await session.DisposeAsync().ConfigureAwait(false);
        }
        finally
        {
            Gate.Release();
        }
    }
}
