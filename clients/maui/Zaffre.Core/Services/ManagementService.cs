// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.McuMgr;

using Zaffre.Management;
using Zaffre.Services.Abstractions;

namespace Zaffre.Services;

public sealed class ManagementService(
    IScanner scanner,
    INoiseCredentialService noiseCredentialService,
    ISessionService sessions,
    IOptions<BlueConnectOptions> options,
    ILogger<ManagementService> logger) : IManagementService
{
    public async Task<Report> Run(string deviceId, DeviceCommand command, Arguments arguments, CancellationToken cancellationToken = default)
    {
        // With no session held open, the transport opens one when the
        // command sends its first frame, and closes it when it is disposed.
        await using var transport = new NoiseMcuMgrTransport(deviceId, scanner, noiseCredentialService, sessions, options.Value, logger);
        return await command.Run(new McuMgrClient(transport), arguments, cancellationToken).ConfigureAwait(false);
    }

    public async Task<IReadOnlyList<int>?> ReadGroups(string deviceId, CancellationToken cancellationToken = default)
    {
        await using var transport = new NoiseMcuMgrTransport(deviceId, scanner, noiseCredentialService, sessions, options.Value, logger);
        try
        {
            return await new McuMgrClient(transport).Enumeration.List(cancellationToken).ConfigureAwait(false);
        }
        catch (McuMgrException ex) when (ex.Group is null && ex.Code == ErrorText.NotSupported)
        {
            return null;
        }
    }
}
