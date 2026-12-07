// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Reactive;
using System.Reactive.Disposables.Fluent;
using System.Reactive.Linq;

using ReactiveUI.Reactive;

using Zaffre.Services.Abstractions;

namespace Zaffre.ViewModels;

public sealed class UpdateViewModel : ViewModelBase
{
    private readonly IFirmwareUpdateService _firmwareUpdateService;
    private readonly IFilePickService _filePickService;
    private readonly SelectedDevice _selectedDevice;
    private readonly IToasts _toasts;
    private readonly ObservableAsPropertyHelper<FirmwareUpdateState> _state;
    private readonly ObservableAsPropertyHelper<bool> _isRegisteredHigh;
    private readonly ObservableAsPropertyHelper<bool> _canRun;

    public UpdateViewModel(
        IFirmwareUpdateService firmwareUpdateService,
        IFilePickService filePickService,
        INoiseCredentialService noiseCredentialService,
        SelectedDevice selectedDevice,
        IToasts toasts)
    {
        _firmwareUpdateService = firmwareUpdateService;
        _filePickService = filePickService;
        _selectedDevice = selectedDevice;
        _toasts = toasts;

        _state = _firmwareUpdateService
            .ToProperty(this, x => x.State, _firmwareUpdateService.State)
            .DisposeWith(Disposables);

        // The device serves the update commands on a high privilege session only.
        var registeredHigh = noiseCredentialService
            .CombineLatest(_selectedDevice.WhenAnyValue(x => x.State), (credentials, selected) => credentials.For(selected.Id, RegistrationRole.High).IsRegistered)
            .DistinctUntilChanged();

        _isRegisteredHigh = registeredHigh
            .ToProperty(this, x => x.IsRegisteredHigh)
            .DisposeWith(Disposables);

        _canRun = registeredHigh
            .CombineLatest(_firmwareUpdateService.Select(s => s.IsRunning), (registered, running) => registered && !running)
            .ToProperty(this, x => x.CanRun)
            .DisposeWith(Disposables);

        ChooseImage = ReactiveCommand.CreateFromTask(Choose).DisposeWith(Disposables);
        ReadVersion = ReactiveCommand.CreateFromTask(Read).DisposeWith(Disposables);
        Start = ReactiveCommand.CreateFromTask(Update).DisposeWith(Disposables);
        Cancel = ReactiveCommand.Create(_firmwareUpdateService.Cancel).DisposeWith(Disposables);
    }

    public FirmwareUpdateState State => _state.Value;

    public bool IsRegisteredHigh => _isRegisteredHigh.Value;

    public bool CanRun => _canRun.Value;

    public ReactiveCommand<Unit, Unit> ChooseImage { get; }

    public ReactiveCommand<Unit, Unit> ReadVersion { get; }

    public ReactiveCommand<Unit, Unit> Start { get; }

    public ReactiveCommand<Unit, Unit> Cancel { get; }

    private async Task Choose(CancellationToken cancellationToken)
    {
        try
        {
            if (await _filePickService.Pick(cancellationToken) is { } file)
            {
                _firmwareUpdateService.ChooseImage(file.Name, file.Data);
            }
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            _toasts.Error(ex.Message);
        }
    }

    private async Task Read(CancellationToken cancellationToken)
    {
        try
        {
            if (_selectedDevice.State.Id is { } id)
            {
                await _firmwareUpdateService.ReadVersion(id, cancellationToken);
            }
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            _toasts.Error(ex.Message);
        }
    }

    private async Task Update(CancellationToken cancellationToken)
    {
        if (_selectedDevice.State.Id is { } id)
        {
            await _firmwareUpdateService.Update(id, cancellationToken);

            // The update card keeps the failure as its status. It is also
            // shown as a toast, as every failure of the device is.
            if (_firmwareUpdateService.State is { Failure: not null, Status: var failed })
            {
                _toasts.Error(failed);
            }
        }
    }
}
