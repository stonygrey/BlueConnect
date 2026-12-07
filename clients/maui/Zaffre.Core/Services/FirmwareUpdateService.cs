// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Reactive.Linq;
using System.Reactive.Threading.Tasks;

using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.McuMgr;
using StonyGrey.Shared.Services;

using Zaffre.Services.Abstractions;

namespace Zaffre.Services;

public sealed class FirmwareUpdateService : ObservableService<FirmwareUpdateState>, IFirmwareUpdateService
{
    private readonly IScanner _scanner;
    private readonly INoiseCredentialService _noiseCredentialService;
    private readonly ISessionService _sessions;
    private readonly BlueConnectOptions _options;
    private readonly ILogger<FirmwareUpdateService> _logger;
    private McuMgrImage? _image;
    private CancellationTokenSource? _running;

    public FirmwareUpdateService(IScanner scanner, INoiseCredentialService noiseCredentialService, ISessionService sessions, IOptions<BlueConnectOptions> options, ILogger<FirmwareUpdateService> logger)
        : base(new FirmwareUpdateState())
    {
        _scanner = scanner;
        _noiseCredentialService = noiseCredentialService;
        _sessions = sessions;
        _options = options.Value;
        _logger = logger;
    }

    public void ChooseImage(string name, byte[] data)
    {
        try
        {
            _image = McuMgrImage.Parse(data);
            Publish(State with { ImageName = name, ImageVersion = _image.Version, ImageLength = data.Length, Status = string.Empty });
        }
        catch (FormatException)
        {
            _image = null;
            Publish(State with { ImageName = null, ImageVersion = null, ImageLength = 0, Status = $"{name} is not a signed firmware image." });
        }
    }

    public async Task ReadVersion(string deviceId, CancellationToken cancellationToken = default)
    {
        await Gate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            await using var transport = CreateTransport(deviceId);
            var slots = await new McuMgrClient(transport).Image.List(cancellationToken).ConfigureAwait(false);
            Publish(State with { DeviceVersion = slots.FirstOrDefault(s => s.Active)?.Version });
        }
        finally
        {
            Gate.Release();
        }
    }

    public async Task Update(string deviceId, CancellationToken cancellationToken = default)
    {
        if (_image is not { } image)
        {
            return;
        }

        await Gate.WaitAsync(cancellationToken).ConfigureAwait(false);
        using var running = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        _running = running;
        try
        {
            Publish(State with { IsRunning = true, Progress = null, Status = "Starting", Failure = null });
            await using var transport = CreateTransport(deviceId);
            try
            {
                await new FirmwareUpdater(transport)
                    .Update(image)
                    .Do(Report)
                    .DefaultIfEmpty()
                    .ToTask(running.Token)
                    .ConfigureAwait(false);
                Publish(State with { DeviceVersion = image.Version, Status = $"Updated to {image.Version}" });
            }
            catch (OperationCanceledException)
            {
                Publish(State with { Status = "Canceled" });
            }
            catch (FirmwareNotInstalledException ex)
            {
                Publish(State with { DeviceVersion = ex.RunningVersion, Status = $"Failed: {ex.Message}", Failure = ex });
            }
            catch (Exception ex)
            {
                _logger.Here().LogWarning(ex, "Firmware update failed.");
                Publish(State with { Status = $"Failed: {ex.Message}", Failure = ex });
            }
        }
        finally
        {
            _running = null;
            Publish(State with { IsRunning = false, Progress = null });
            Gate.Release();
        }
    }

    public void Cancel() => _running?.Cancel();

    private void Report(FirmwareUpdateProgress progress)
    {
        var fraction = progress.ImageLength == 0 ? 0 : (double)progress.BytesSent / progress.ImageLength;
        Publish(progress.Step switch
        {
            FirmwareUpdateStep.Checking => State with { Progress = null, Status = "Checking the device" },
            FirmwareUpdateStep.Uploading => State with { Progress = fraction, Status = $"Uploading {(int)(fraction * 100)}%" },
            FirmwareUpdateStep.Testing => State with { Progress = null, Status = "Marking the image for a trial start" },
            FirmwareUpdateStep.Resetting => State with { Progress = null, Status = "Restarting" },
            _ => State with { Progress = null, Status = "Confirming" },
        });
    }

    private NoiseMcuMgrTransport CreateTransport(string deviceId)
        => new(deviceId, _scanner, _noiseCredentialService, _sessions, _options, _logger);
}
