// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Link;

using Zaffre.Protocol;
using Zaffre.Services.Abstractions;

namespace Zaffre.Services;

public sealed class CommandService : ICommandService
{
    private readonly IScanner _scanner;
    private readonly INoiseCredentialService _noiseCredentialService;
    private readonly ISessionService _sessions;
    private readonly BlueConnectOptions _options;
    private readonly ILogger<CommandService> _logger;
    private readonly SemaphoreSlim _gate = new(1, 1);
    private bool _disposed;

    public CommandService(IScanner scanner, INoiseCredentialService noiseCredentialService, ISessionService sessions, IOptions<BlueConnectOptions> options, ILogger<CommandService> logger)
    {
        _scanner = scanner;
        _noiseCredentialService = noiseCredentialService;
        _sessions = sessions;
        _options = options.Value;
        _logger = logger;
    }

    public Task InitializeAsync(CancellationToken cancellationToken = default) => Task.CompletedTask;

    public async Task Connect(IAdvertisement advertisement, RegistrationRole role, CancellationToken cancellationToken = default)
    {
        var security = await _noiseCredentialService.GetLinkSecurity(advertisement.Id, role, cancellationToken).ConfigureAwait(false);
        await _sessions.Open(advertisement, role, security, cancellationToken).ConfigureAwait(false);
    }

    public Task Disconnect(CancellationToken cancellationToken = default) => _sessions.Close(cancellationToken);

    public Task<double> GetTemperature(IAdvertisement advertisement, RegistrationRole role, CancellationToken cancellationToken = default)
        => Run(advertisement, role, v => v.GetTemperature(cancellationToken), cancellationToken);

    public Task<uint> GetAdvertisingInterval(IAdvertisement advertisement, RegistrationRole role, CancellationToken cancellationToken = default)
        => Run(advertisement, role, v => v.GetAdvertisingInterval(cancellationToken), cancellationToken);

    public Task<uint> SetAdvertisingInterval(IAdvertisement advertisement, RegistrationRole role, uint intervalMs, CancellationToken cancellationToken = default)
        => Run(advertisement, role, v => v.SetAdvertisingInterval(intervalMs, cancellationToken), cancellationToken);

    private static string Name(RegistrationRole? role) => role == RegistrationRole.High ? "high" : "low";

    public ValueTask DisposeAsync()
    {
        Dispose();
        return ValueTask.CompletedTask;
    }

    public void Dispose()
    {
        if (_disposed)
        {
            return;
        }

        _disposed = true;
        _gate.Dispose();
    }

    public async Task<T> Run<T>(IAdvertisement advertisement, RegistrationRole role, Func<ISecurePeripheral, Task<T>> action, CancellationToken cancellationToken = default)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);

        await _gate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            if (_sessions.With(advertisement.Id) is { } open)
            {
                if (_sessions.State.Role != role)
                {
                    throw new InvalidOperationException(
                        $"The open session is {Name(_sessions.State.Role)} privilege. Disconnect to run a {Name(role)} privilege command.");
                }

                return await action(open).ConfigureAwait(false);
            }

            // No pre-flight state checks: the device answers immediately and
            // authoritatively (UNAUTHENTICATED / PERMISSION_DENIED), so the
            // error the user sees is the device's own verdict.
            var security = await _noiseCredentialService.GetLinkSecurity(advertisement.Id, role, cancellationToken).ConfigureAwait(false);
            await using var peripheral = _scanner.CreateSecurePeripheral(advertisement, _options, _logger, security);
            await peripheral.Peripheral.Connect(cancellationToken).ConfigureAwait(false);
            return await action(peripheral).ConfigureAwait(false);
        }
        finally
        {
            _gate.Release();
        }
    }
}
