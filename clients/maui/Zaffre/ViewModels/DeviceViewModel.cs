// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Reactive;
using System.Reactive.Disposables.Fluent;
using System.Reactive.Linq;

using ReactiveUI.Reactive;

using StonyGrey.BlueConnect.Abstractions;

using Zaffre.Services.Abstractions;

namespace Zaffre.ViewModels;

/// <summary>
/// The selected device's page: its name, the tiers the app is registered with it
/// in, and the session with it.
/// </summary>
public sealed class DeviceViewModel : ViewModelBase
{
    private readonly ObservableAsPropertyHelper<string?> _name;
    private readonly ObservableAsPropertyHelper<bool> _isRegisteredHigh;
    private readonly ObservableAsPropertyHelper<bool> _isRegisteredLow;
    private readonly ObservableAsPropertyHelper<SessionState> _session;
    private readonly SelectedDevice _selectedDevice;
    private readonly INoiseCredentialService _noiseCredentialService;
    private readonly ICommandService _commandService;
    private readonly IToasts _toasts;

    public DeviceViewModel(
        SelectedDevice selectedDevice,
        INoiseCredentialService noiseCredentialService,
        IFirmwareUpdateService firmwareUpdateService,
        ISessionService sessionService,
        ICommandService commandService,
        IToasts toasts)
    {
        _selectedDevice = selectedDevice;
        _noiseCredentialService = noiseCredentialService;
        _commandService = commandService;
        _toasts = toasts;

        var selected = selectedDevice.WhenAnyValue(x => x.State);

        _name = selected
            .Select(s => s.Name)
            .ToProperty(this, x => x.Name, selectedDevice.State.Name)
            .DisposeWith(Disposables);

        _isRegisteredHigh = noiseCredentialService
            .CombineLatest(selected, (credentials, s) => credentials.For(s.Id, RegistrationRole.High).IsRegistered)
            .ToProperty(this, x => x.IsRegisteredHigh)
            .DisposeWith(Disposables);

        _isRegisteredLow = noiseCredentialService
            .CombineLatest(selected, (credentials, s) => credentials.For(s.Id, RegistrationRole.Low).IsRegistered)
            .ToProperty(this, x => x.IsRegisteredLow)
            .DisposeWith(Disposables);

        _session = sessionService
            .ToProperty(this, x => x.Session, sessionService.State)
            .DisposeWith(Disposables);

        // A session that ends because the connection closed is reported, as
        // a failed command is. The device restarts during a firmware update,
        // and the update card reports that, so no toast is shown then.
        sessionService
            .Select(s => s.Lost)
            .DistinctUntilChanged()
            .Where(lost => lost && !firmwareUpdateService.State.IsRunning)
            .Subscribe(_ => _toasts.Error("The connection to the device was lost."))
            .DisposeWith(Disposables);

        // IsConnected, CanConnect and ConnectionText are worked out from the
        // session, the selection and the registrations.
        this.WhenAnyValue(x => x.Session, x => x.Name, x => x.IsRegisteredHigh, x => x.IsRegisteredLow)
            .Subscribe(_ =>
            {
                this.RaisePropertyChanged(nameof(IsConnected));
                this.RaisePropertyChanged(nameof(CanConnect));
                this.RaisePropertyChanged(nameof(ConnectionText));
            })
            .DisposeWith(Disposables);

        ConnectCommand = ReactiveCommand.CreateFromTask(Connect, this.WhenAnyValue(x => x.CanConnect)).DisposeWith(Disposables);
        DisconnectCommand = ReactiveCommand.CreateFromTask(Disconnect, this.WhenAnyValue(x => x.IsConnected)).DisposeWith(Disposables);
    }

    /// <summary>The selected device's name, or null when no device is selected.</summary>
    public string? Name => _name.Value;

    public bool IsRegisteredHigh => _isRegisteredHigh.Value;

    public bool IsRegisteredLow => _isRegisteredLow.Value;

    /// <summary>The open session, which may be with another device or with none.</summary>
    public SessionState Session => _session.Value;

    /// <summary>A session is open with the selected device.</summary>
    public bool IsConnected => Session.IsOpen && Session.DeviceId == _selectedDevice.State.Id;

    /// <summary>The app is registered with the selected device, and no session is open with it.</summary>
    public bool CanConnect => !IsConnected && (IsRegisteredHigh || IsRegisteredLow);

    /// <summary>The line beside the Connect button.</summary>
    public string ConnectionText => IsConnected
        ? $"Connected, {(Session.Role == RegistrationRole.High ? "high" : "low")} privilege. Commands use this session."
        : "Not connected. Each command connects for itself.";

    /// <summary>
    /// Opens a session with the selected device and keeps it open, in the high
    /// tier when the app is registered in it and in the low tier otherwise.
    /// </summary>
    public ReactiveCommand<Unit, Unit> ConnectCommand { get; }

    public ReactiveCommand<Unit, Unit> DisconnectCommand { get; }

    private async Task Connect()
    {
        try
        {
            var advertisement = await _selectedDevice.Find();
            await _commandService.Connect(advertisement, IsRegisteredHigh ? RegistrationRole.High : RegistrationRole.Low);
        }
        catch (Exception ex) when (ex is BlueConnectException or TimeoutException or InvalidOperationException)
        {
            _toasts.Error(ex.Message);
        }
    }

    private Task Disconnect() => _commandService.Disconnect();
}
