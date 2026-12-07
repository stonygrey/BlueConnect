// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Globalization;
using System.Reactive;
using System.Reactive.Disposables.Fluent;
using System.Reactive.Linq;
using System.Reactive.Subjects;

using Microsoft.Extensions.Logging;

using ReactiveUI.Reactive;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Secure;

using Zaffre.Protocol;
using Zaffre.Services.Abstractions;

namespace Zaffre.ViewModels;

/// <summary>
/// Commands issued under one registration role. The Low and High pages share this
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
    private readonly ObservableAsPropertyHelper<bool> _isRegistered;
    private readonly ObservableAsPropertyHelper<CredentialOrigin> _credentialOrigin;
    private readonly ObservableAsPropertyHelper<string> _registrationStatus;
    private readonly ObservableAsPropertyHelper<string> _deviceName;

    private string _provisionInput = string.Empty;
    private readonly IToasts _toasts;
    private readonly IQrScanService _qrScanService;
    private string _intervalInput = "100";
    private string _registerResult = string.Empty;
    private string _registerPrompt = string.Empty;
    private bool _isBusy;

    /// <summary>How long the device waits for its button after a Register request.</summary>
    private const int RegistrationWindowSeconds = 30;

    protected PrivilegedCommandsViewModel(
        RegistrationRole role,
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

        // Loads persisted registration state into the service's stream.
        _ = _noiseCredentialService.InitializeAsync();

        var loopIdle = diagnosticsService
            .Select(s => !s.IsRunning)
            .DistinctUntilChanged();

        var selectedState = _selectedDevice.WhenAnyValue(x => x.State);

        // This page's registration with the selected device.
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

        _isRegistered = roleState
            .Select(p => p.IsRegistered)
            .ToProperty(this, x => x.IsRegistered)
            .DisposeWith(Disposables);

        _credentialOrigin = roleState
            .Select(p => p.Origin)
            .ToProperty(this, x => x.CredentialOrigin)
            .DisposeWith(Disposables);

        _registrationStatus = roleState
            .Select(p => p.IsRegistered
                ? "Sessions with this device are encrypted and authenticated."
                : $"Not registered ({RoleName(role)}). Register to run this page's commands")
            .ToProperty(this, x => x.RegistrationStatus)
            .DisposeWith(Disposables);

        // The status line is the single source of truth for registration state; the
        // transient line below it must never contradict it.
        roleState
            .Select(p => p.IsRegistered)
            .DistinctUntilChanged()
            .Skip(1)
            .Subscribe(_ => RegisterResult = string.Empty)
            .DisposeWith(Disposables);

        GetTemperatureCommand = ReactiveCommand.CreateFromTask(RunGetTemperature, canRun).DisposeWith(Disposables);
        GetAdvertisingIntervalCommand = ReactiveCommand.CreateFromTask(RunGetAdvertisingInterval, canRun).DisposeWith(Disposables);
        SetAdvertisingIntervalCommand = ReactiveCommand.CreateFromTask(RunSetAdvertisingInterval, canRun).DisposeWith(Disposables);
        RegisterCommand = ReactiveCommand.CreateFromTask(RunRegister, canRun).DisposeWith(Disposables);
        ScanProvisionedCommand = ReactiveCommand.CreateFromTask(RunScanProvisioned, canRun).DisposeWith(Disposables);
        SaveProvisionedCommand = ReactiveCommand.CreateFromTask(RunSaveProvisioned, canRun).DisposeWith(Disposables);
        UnregisterCommand = ReactiveCommand.CreateFromTask(RunUnregister, canRun).DisposeWith(Disposables);
    }

    public RegistrationRole Role { get; }

    /// <summary>True on the high-privilege page: the write commands are shown.</summary>
    public bool ShowWriteCommands => Role == RegistrationRole.High;

    public string RoleTitle => Role == RegistrationRole.High ? "High privilege" : "Low privilege";

    /// <summary>
    /// The button that confirms this page's registration, by its position. See
    /// <see cref="DeviceModels.ConfirmButton"/>.
    /// </summary>
    public string ConfirmButton => DeviceModels.ConfirmButton(Role);

    /// <summary>The sentence under the Register button, which names the device and the confirming button.</summary>
    public string RegisterHint => $"Registers with {DeviceName}. {char.ToUpperInvariant(ConfirmButton[0])}{ConfirmButton[1..]} on the device confirms.";

    public bool CanRun => _canRun.Value;

    public bool IsBusy { get => _isBusy; private set => this.RaiseAndSetIfChanged(ref _isBusy, value); }

    public bool IsRegistered => _isRegistered.Value;

    /// <summary>How the role's credential was obtained; meaningful only while <see cref="IsRegistered"/>.</summary>
    public CredentialOrigin CredentialOrigin => _credentialOrigin.Value;

    public string DeviceName => _deviceName.Value;

    public string RegistrationStatus => _registrationStatus.Value;

    public string RegisterResult { get => _registerResult; private set => this.RaiseAndSetIfChanged(ref _registerResult, value); }

    /// <summary>
    /// What the user has to do on the device to finish a registration. Set only
    /// while the device is waiting for its button.
    /// </summary>
    public string RegisterPrompt { get => _registerPrompt; private set => this.RaiseAndSetIfChanged(ref _registerPrompt, value); }

    /// <summary>Pasted SGNK1 payload for the USB-provisioned Noise credential path.</summary>
    public string ProvisionInput { get => _provisionInput; set => this.RaiseAndSetIfChanged(ref _provisionInput, value); }

    public bool CanScan => _qrScanService.IsSupported;

    /// <summary>Transient text every command's result line shows while the command runs.</summary>
    public const string WorkingText = "Working…";

    /// <summary>
    /// The advertising interval in milliseconds that the next Write sends. A
    /// Read or a Write replaces it with the interval the device returned.
    /// </summary>
    public string IntervalInput { get => _intervalInput; set => this.RaiseAndSetIfChanged(ref _intervalInput, value); }

    public ReactiveCommand<Unit, Unit> GetTemperatureCommand { get; }

    public ReactiveCommand<Unit, Unit> GetAdvertisingIntervalCommand { get; }

    public ReactiveCommand<Unit, Unit> SetAdvertisingIntervalCommand { get; }

    public ReactiveCommand<Unit, Unit> RegisterCommand { get; }

    public ReactiveCommand<Unit, Unit> ScanProvisionedCommand { get; }

    public ReactiveCommand<Unit, Unit> SaveProvisionedCommand { get; }

    public ReactiveCommand<Unit, Unit> UnregisterCommand { get; }

    private static string RoleName(RegistrationRole role) => role == RegistrationRole.High ? "high" : "low";

    private Task RunGetTemperature() => RunToasting(
        async ad => Temperature(await _commandService.GetTemperature(ad, Role)));

    private Task RunGetAdvertisingInterval() => RunToasting(
        async ad =>
        {
            var interval = await _commandService.GetAdvertisingInterval(ad, Role);
            IntervalInput = interval.ToString(CultureInfo.InvariantCulture);
            return $"Advertising interval {interval} ms";
        });

    private Task RunSetAdvertisingInterval()
    {
        // The device holds the limits and refuses a value outside them. Only
        // text that is not a whole number is refused here, because it cannot
        // be sent.
        if (!uint.TryParse(IntervalInput.Trim(), NumberStyles.None, CultureInfo.InvariantCulture, out var intervalMs))
        {
            _toasts.Error("The advertising interval must be a whole number of milliseconds.");
            return Task.CompletedTask;
        }

        return RunToasting(
            async ad =>
            {
                var interval = await _commandService.SetAdvertisingInterval(ad, Role, intervalMs);
                IntervalInput = interval.ToString(CultureInfo.InvariantCulture);
                return $"Advertising interval is now {interval} ms";
            });
    }

    /// <summary>The text shown for a temperature: two decimal places, which the sensor's step of 0.25 °C needs.</summary>
    public static string Temperature(double celsius) => string.Create(CultureInfo.InvariantCulture, $"Temperature {celsius:F2} °C");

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

    private Task RunRegister() => Run(
        async ad =>
        {
            IDisposable? countdown = null;
            try
            {
                // The scanner lists the device under a new id once it is
                // registered, and the selection moves to that id.
                var id = await _noiseCredentialService.Register(ad, Role, () => countdown = StartRegisterPrompt());
                _selectedDevice.Select(id, ad.LocalName);
                // Success needs no extra line: the status above now says it.
                return string.Empty;
            }
            catch (StonyGrey.BlueConnect.Link.CommandException ex)
                when (ex.Status == StonyGrey.BlueConnect.Link.Protocol.Status.Unauthenticated)
            {
                // The device says why in its own words: the button was not
                // pressed in time, or the other tier's button was pressed.
                var reason = string.IsNullOrEmpty(ex.Detail)
                    ? "Registration was not confirmed on the device"
                    : char.ToUpperInvariant(ex.Detail[0]) + ex.Detail[1..].TrimEnd('.');
                return $"{reason}. Select Register to try again, and press {ConfirmButton} on the device.";
            }
            finally
            {
                countdown?.Dispose();
                RegisterPrompt = string.Empty;
            }
        },
        r => RegisterResult = r);

    /// <summary>
    /// Shows the prompt to press the button, counting down the time the
    /// device waits for it.
    /// </summary>
    private IDisposable StartRegisterPrompt()
    {
        var until = DateTimeOffset.Now + TimeSpan.FromSeconds(RegistrationWindowSeconds);
        return Observable
            .Interval(TimeSpan.FromMilliseconds(500))
            .StartWith(0L)
            .Subscribe(_ =>
            {
                var left = Math.Max(0, (int)Math.Ceiling((until - DateTimeOffset.Now).TotalSeconds));
                RegisterPrompt = $"Press {ConfirmButton} on the device now ({left} s)";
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
            if (Role != RegistrationRole.Low)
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

        var tier = Role == RegistrationRole.High ? Tier.High : Tier.Low;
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

    private Task RunUnregister() => RunCore(
        async () =>
        {
            // The service finds the device itself, and clears the local
            // registration even when the device is not there to be told.
            // Unregister is complete once the app's side is cleared, so a device
            // that was not reached gets a warning and not an error.
            if (!await _noiseCredentialService.Unregister(_selectedDevice.State.Id ?? string.Empty, Role))
            {
                _toasts.Warning("Unregistered. Device not reached.");
            }

            // Success needs no extra line: the status above now says it.
            return string.Empty;
        },
        r => RegisterResult = r);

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
            _logger.Here().LogWarning(ex, "Command failed ({Role}).", Role);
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
        : base(RegistrationRole.Low, commandService, diagnosticsService, noiseCredentialService, selectedDevice, toasts, qrScanService, logger)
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
        : base(RegistrationRole.High, commandService, diagnosticsService, noiseCredentialService, selectedDevice, toasts, qrScanService, logger)
    {
    }
}

