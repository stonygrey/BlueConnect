// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Reactive;
using System.Reactive.Disposables.Fluent;
using System.Reactive.Linq;
using System.Reactive.Subjects;
using System.Text;

using Microsoft.Extensions.Logging;

using ReactiveUI.Reactive;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Secure;

using Zaffre.Services.Abstractions;

namespace Zaffre.ViewModels;

/// <summary>
/// Commands issued under one pairing role. The Low and High pages share this
/// view model. The device decides what each role may do, and a refused command
/// shows the device's PERMISSION_DENIED answer.
/// </summary>
public abstract class PrivilegedCommandsViewModel : ViewModelBase
{
    private readonly ICommandService _commandService;
    private readonly INoiseCredentialService _noiseCredentialService;
    private readonly SelectedDevice _selectedDevice;
    private readonly ILogger _logger;
    private readonly ObservableAsPropertyHelper<bool> _canRun;
    private readonly ObservableAsPropertyHelper<bool> _isPaired;
    private readonly ObservableAsPropertyHelper<CredentialOrigin> _credentialOrigin;
    private readonly ObservableAsPropertyHelper<string> _pairingStatus;
    private readonly ObservableAsPropertyHelper<string> _deviceName;

    private string _echoInput = "Hello, Verdigris!";
    private string _provisionInput = string.Empty;
    private readonly IToasts _toasts;
    private readonly IQrScanService _qrScanService;
    private bool? _ledOn;
    private string _serialInput = RandomSerial();
    private string _pairResult = string.Empty;
    private string _pairPrompt = string.Empty;
    private bool _isBusy;

    /// <summary>How long the device waits for its button after a Pair request.</summary>
    private const int PairWindowSeconds = 30;

    protected PrivilegedCommandsViewModel(
        PairingRole role,
        ICommandService commandService,
        IDiagnosticsService diagnosticsService,
        INoiseCredentialService noiseCredentialService,
        SelectedDevice selectedDevice,
        IToasts toasts,
        IQrScanService qrScanService,
        ILogger logger)
    {
        Role = role;
        _commandService = commandService;
        _toasts = toasts;
        _qrScanService = qrScanService;
        _noiseCredentialService = noiseCredentialService;
        _selectedDevice = selectedDevice;
        _logger = logger;

        // Loads persisted pairing state into the service's stream.
        _ = _noiseCredentialService.InitializeAsync();

        var loopIdle = diagnosticsService
            .Select(s => !s.IsRunning)
            .DistinctUntilChanged();

        var selectedState = _selectedDevice.WhenAnyValue(x => x.State);

        // This page's pairing with the selected device.
        var roleState = _noiseCredentialService
            .CombineLatest(selectedState, (credentials, selected) => credentials.For(selected.Id, role));

        // The buttons are disabled only when no device is selected.
        var hasDevice = selectedState.Select(s => s.Id is not null);

        // One operation at a time: while any command is in flight, every
        // button is disabled so the UI state is never ambiguous.
        var notBusy = this.WhenAnyValue(x => x.IsBusy).Select(busy => !busy);

        var canRun = loopIdle.CombineLatest(hasDevice, notBusy, (idle, has, free) => idle && has && free);

        _canRun = canRun
            .ToProperty(this, x => x.CanRun)
            .DisposeWith(Disposables);

        _deviceName = selectedState
            .Select(s => s.Name ?? string.Empty)
            .ToProperty(this, x => x.DeviceName, _selectedDevice.State.Name ?? string.Empty)
            .DisposeWith(Disposables);

        _isPaired = roleState
            .Select(p => p.IsPaired)
            .ToProperty(this, x => x.IsPaired)
            .DisposeWith(Disposables);

        _credentialOrigin = roleState
            .Select(p => p.Origin)
            .ToProperty(this, x => x.CredentialOrigin)
            .DisposeWith(Disposables);

        _pairingStatus = roleState
            .Select(p => p.IsPaired
                ? "Sessions with this device are encrypted and authenticated."
                : $"Not paired ({RoleName(role)}). Pair to run this page's commands")
            .ToProperty(this, x => x.PairingStatus)
            .DisposeWith(Disposables);

        // The status line is the single source of truth for pairing state; the
        // transient line below it must never contradict it.
        roleState
            .Select(p => p.IsPaired)
            .DistinctUntilChanged()
            .Skip(1)
            .Subscribe(_ => PairResult = string.Empty)
            .DisposeWith(Disposables);

        EchoCommand = ReactiveCommand.CreateFromTask(RunEcho, canRun).DisposeWith(Disposables);
        GetLedCommand = ReactiveCommand.CreateFromTask(RunGetLed, canRun).DisposeWith(Disposables);
        SetLedCommand = ReactiveCommand.CreateFromTask<bool>(RunSetLed, canRun).DisposeWith(Disposables);
        GetSerialNumberCommand = ReactiveCommand.CreateFromTask(RunGetSerialNumber, canRun).DisposeWith(Disposables);
        SetSerialNumberCommand = ReactiveCommand.CreateFromTask(RunSetSerialNumber, canRun).DisposeWith(Disposables);
        PairCommand = ReactiveCommand.CreateFromTask(RunPair, canRun).DisposeWith(Disposables);
        ScanProvisionedCommand = ReactiveCommand.CreateFromTask(RunScanProvisioned, canRun).DisposeWith(Disposables);
        SaveProvisionedCommand = ReactiveCommand.CreateFromTask(RunSaveProvisioned, canRun).DisposeWith(Disposables);
        UnpairCommand = ReactiveCommand.CreateFromTask(RunUnpair, canRun).DisposeWith(Disposables);
    }

    public PairingRole Role { get; }

    /// <summary>True on the high-privilege page: the write commands are shown.</summary>
    public bool ShowWriteCommands => Role == PairingRole.High;

    public string RoleTitle => Role == PairingRole.High ? "High privilege" : "Low privilege";

    /// <summary>Which DK button confirms this page's pairing ceremony.</summary>
    public string ConfirmButton => Role == PairingRole.High ? "Button 3" : "Button 2";

    public bool CanRun => _canRun.Value;

    public bool IsBusy { get => _isBusy; private set => this.RaiseAndSetIfChanged(ref _isBusy, value); }

    public bool IsPaired => _isPaired.Value;

    /// <summary>How the role's credential was obtained; meaningful only while <see cref="IsPaired"/>.</summary>
    public CredentialOrigin CredentialOrigin => _credentialOrigin.Value;

    public string DeviceName => _deviceName.Value;

    public string PairingStatus => _pairingStatus.Value;

    public string PairResult { get => _pairResult; private set => this.RaiseAndSetIfChanged(ref _pairResult, value); }

    /// <summary>
    /// What the user has to do on the device to finish a pairing. Set only
    /// while the device is waiting for its button.
    /// </summary>
    public string PairPrompt { get => _pairPrompt; private set => this.RaiseAndSetIfChanged(ref _pairPrompt, value); }

    public string EchoInput { get => _echoInput; set => this.RaiseAndSetIfChanged(ref _echoInput, value); }

    /// <summary>Pasted SGNK1 payload for the USB-provisioned Noise credential path.</summary>
    public string ProvisionInput { get => _provisionInput; set => this.RaiseAndSetIfChanged(ref _provisionInput, value); }

    public bool CanScan => _qrScanService.IsSupported;

    /// <summary>Transient text every command's result line shows while the command runs.</summary>
    public const string WorkingText = "Working…";

    /// <summary>Last known state of the board's LED 1; null until read or set this session.</summary>
    public bool? LedOn { get => _ledOn; private set => this.RaiseAndSetIfChanged(ref _ledOn, value); }

    /// <summary>
    /// The serial number the next Write sends. Seeded with a random non-zero
    /// value at startup and again after every successful write.
    /// </summary>
    public string SerialInput { get => _serialInput; set => this.RaiseAndSetIfChanged(ref _serialInput, value); }


    public ReactiveCommand<Unit, Unit> EchoCommand { get; }

    public ReactiveCommand<Unit, Unit> GetLedCommand { get; }

    public ReactiveCommand<bool, Unit> SetLedCommand { get; }

    public ReactiveCommand<Unit, Unit> GetSerialNumberCommand { get; }

    public ReactiveCommand<Unit, Unit> SetSerialNumberCommand { get; }

    public ReactiveCommand<Unit, Unit> PairCommand { get; }

    public ReactiveCommand<Unit, Unit> ScanProvisionedCommand { get; }

    public ReactiveCommand<Unit, Unit> SaveProvisionedCommand { get; }

    public ReactiveCommand<Unit, Unit> UnpairCommand { get; }

    private static string RoleName(PairingRole role) => role == PairingRole.High ? "high" : "low";

    private Task RunEcho() => RunToasting(
        async ad =>
        {
            var echoed = await _commandService.Echo(ad, Role, Encoding.UTF8.GetBytes(EchoInput));
            return Encoding.UTF8.GetString(echoed);
        });

    // The LED card carries no text: the indicator itself shows the outcome.
    private Task RunGetLed() => Run(
        async ad =>
        {
            LedOn = await _commandService.GetLed(ad, Role);
            return string.Empty;
        },
        _ => { });

    private Task RunSetLed(bool on) => Run(
        async ad =>
        {
            LedOn = await _commandService.SetLed(ad, Role, on);
            return string.Empty;
        },
        _ => { });

    private Task RunGetSerialNumber() => RunToasting(
        async ad =>
        {
            var name = await _commandService.GetSerialNumber(ad, Role);
            await _noiseCredentialService.RememberDeviceName(ad.Id, BlueConnectConstants.DisplayName(name));
            return $"Serial number {name}";
        });

    private Task RunSetSerialNumber()
    {
        if (!ushort.TryParse(SerialInput.Trim(), out var serialNumber) || serialNumber == 0)
        {
            _toasts.Error("Serial number must be a whole number from 1 to 65535.");
            return Task.CompletedTask;
        }

        return RunToasting(
            async ad =>
            {
                var name = await _commandService.SetSerialNumber(ad, Role, serialNumber);
                await _noiseCredentialService.RememberDeviceName(ad.Id, BlueConnectConstants.DisplayName(name));
                // The write stuck; offer a fresh value for the next one.
                SerialInput = RandomSerial();
                return $"Serial number is now {name}";
            });
    }

    /// <summary>Run a command whose response is shown as a toast.</summary>
    private Task RunToasting(Func<IAdvertisement, Task<string>> command) => Run(
        command,
        r =>
        {
            if (r.Length > 0 && r != WorkingText)
            {
                _toasts.Info(r);
            }
        });

    private static string RandomSerial() => Random.Shared.Next(1, ushort.MaxValue + 1).ToString();

    private Task RunPair() => Run(
        async ad =>
        {
            IDisposable? countdown = null;
            try
            {
                // The scanner lists the device under a new id once it is
                // paired, and the selection moves to that id.
                var id = await _noiseCredentialService.Pair(ad, Role, () => countdown = StartPairPrompt());
                _selectedDevice.Select(id, ad.LocalName);
                // Success needs no extra line: the status above now says it.
                return string.Empty;
            }
            catch (StonyGrey.BlueConnect.Verdigris.VerdigrisException ex)
                when (ex.Status == StonyGrey.BlueConnect.Verdigris.Protocol.Status.Unauthenticated)
            {
                // The device says why in its own words: the button was not
                // pressed in time, or the other tier's button was pressed.
                var reason = string.IsNullOrEmpty(ex.Detail)
                    ? "Pairing was not confirmed on the device"
                    : char.ToUpperInvariant(ex.Detail[0]) + ex.Detail[1..].TrimEnd('.');
                return $"{reason}. Select Pair to try again, and press {ConfirmButton} on the device.";
            }
            finally
            {
                countdown?.Dispose();
                PairPrompt = string.Empty;
            }
        },
        r => PairResult = r);

    /// <summary>
    /// Shows the prompt to press the button, counting down the time the
    /// device waits for it.
    /// </summary>
    private IDisposable StartPairPrompt()
    {
        var until = DateTimeOffset.Now + TimeSpan.FromSeconds(PairWindowSeconds);
        return Observable
            .Interval(TimeSpan.FromMilliseconds(500))
            .StartWith(0L)
            .Subscribe(_ =>
            {
                var left = Math.Max(0, (int)Math.Ceiling((until - DateTimeOffset.Now).TotalSeconds));
                PairPrompt = $"Press {ConfirmButton} on the device now ({left} s)";
            });
    }

    private Task RunScanProvisioned() => RunCredential(async () =>
    {
        var text = await _qrScanService.ScanAsync();
        if (text is null)
        {
            // Cancelled. Nothing to report.
            return;
        }

        await StoreProvisionedPayload(text);
    });

    private Task RunSaveProvisioned() => RunCredential(async () =>
    {
        var input = ProvisionInput.Trim();
        if (input.Length == 0)
        {
            _toasts.Error("Paste the SGNK1 payload first.");
            return;
        }

        if (await StoreProvisionedPayload(input))
        {
            ProvisionInput = string.Empty;
        }
    });

    private async Task<bool> StoreProvisionedPayload(string text)
    {
        if (NoiseEnrollmentPayload.TryParse(text, out var enrollment))
        {
            if (Role != PairingRole.Low)
            {
                _toasts.Warning("An enrollment QR enrolls the low tier — scan it on the low card.");
                return false;
            }

            var device = await _selectedDevice.Find();
            _selectedDevice.Select(await _noiseCredentialService.Enroll(device, enrollment!), device.LocalName);
            return true;
        }

        if (!NoiseQrPayload.TryParse(text, out var payload))
        {
            _toasts.Error("That is not a BlueConnect Noise credential (SGNK1) or enrollment (SGNE1) payload.");
            return false;
        }

        var tier = Role == PairingRole.High ? Tier.High : Tier.Low;
        if (payload!.Tier != tier)
        {
            var name = payload.Tier == Tier.High ? "high" : "low";
            _toasts.Warning($"That QR is the {name} Noise credential — scan it on the {name} card.");
            return false;
        }

        // The credential names its device, which becomes the selected one.
        _selectedDevice.Select(await _noiseCredentialService.StorePayload(Role, payload), payload.DeviceName ?? string.Empty);
        return true;
    }

    private async Task RunCredential(Func<Task> action)
    {
        IsBusy = true;
        try
        {
            await action();
        }
        catch (Exception ex)
        {
            _logger.Here().LogWarning(ex, "Provisioned-credential action failed for {Role}.", Role);
            _toasts.Error(ex.Message);
        }
        finally
        {
            IsBusy = false;
        }
    }

    private Task RunUnpair() => RunCore(
        async () =>
        {
            // The service finds the device itself, and clears the local
            // pairing even when the device is not there to be told.
            await _noiseCredentialService.Unpair(_selectedDevice.State.Id ?? string.Empty, Role);
            // Success needs no extra line: the status above now says it.
            return string.Empty;
        },
        r => PairResult = r);

    private Task Run(Func<IAdvertisement, Task<string>> command, Action<string> setResult)
        => RunCore(async () => await command(await _selectedDevice.Find()), setResult);

    private async Task RunCore(Func<Task<string>> command, Action<string> setResult)
    {
        IsBusy = true;
        try
        {
            setResult(WorkingText);
            setResult(await command());
        }
        catch (Exception ex)
        {
            _logger.Here().LogWarning(ex, "Verdigris command failed ({Role}).", Role);
            setResult(string.Empty);
            _toasts.Error(ex.Message);
        }
        finally
        {
            IsBusy = false;
        }
    }
}

public sealed class LowPrivilegeCommandsViewModel : PrivilegedCommandsViewModel
{
    public LowPrivilegeCommandsViewModel(
        ICommandService commandService,
        IDiagnosticsService diagnosticsService,
        INoiseCredentialService noiseCredentialService,
        SelectedDevice selectedDevice,
        IToasts toasts,
        IQrScanService qrScanService,
        ILogger<LowPrivilegeCommandsViewModel> logger)
        : base(PairingRole.Low, commandService, diagnosticsService, noiseCredentialService, selectedDevice, toasts, qrScanService, logger)
    {
    }
}

public sealed class HighPrivilegeCommandsViewModel : PrivilegedCommandsViewModel
{
    public HighPrivilegeCommandsViewModel(
        ICommandService commandService,
        IDiagnosticsService diagnosticsService,
        INoiseCredentialService noiseCredentialService,
        SelectedDevice selectedDevice,
        IToasts toasts,
        IQrScanService qrScanService,
        ILogger<HighPrivilegeCommandsViewModel> logger)
        : base(PairingRole.High, commandService, diagnosticsService, noiseCredentialService, selectedDevice, toasts, qrScanService, logger)
    {
    }
}

