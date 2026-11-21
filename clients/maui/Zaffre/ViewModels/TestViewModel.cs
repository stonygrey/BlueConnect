// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Reactive;
using System.Reactive.Disposables.Fluent;
using System.Reactive.Linq;

using ReactiveUI.Reactive;

using Zaffre.Services.Abstractions;

namespace Zaffre.ViewModels;

public sealed class TestViewModel : ViewModelBase
{
    private readonly IDiagnosticsService _diagnosticsService;
    private readonly SelectedDevice _selectedDevice;
    private readonly IToasts _toasts;
    private readonly ObservableAsPropertyHelper<ConnectionTestState> _state;
    private readonly ObservableAsPropertyHelper<string> _deviceName;
    private readonly ObservableAsPropertyHelper<bool> _canStart;
    private readonly ObservableAsPropertyHelper<bool> _canStop;

    public TestViewModel(IDiagnosticsService diagnosticsService, SelectedDevice selectedDevice, IToasts toasts)
    {
        _diagnosticsService = diagnosticsService;
        _selectedDevice = selectedDevice;
        _toasts = toasts;

        _state = _diagnosticsService
            .ToProperty(this, x => x.State, _diagnosticsService.State)
            .DisposeWith(Disposables);

        var selectedState = _selectedDevice.WhenAnyValue(x => x.State);

        _deviceName = selectedState
            .Select(s => s.Name ?? string.Empty)
            .ToProperty(this, x => x.DeviceName, _selectedDevice.State.Name ?? string.Empty)
            .DisposeWith(Disposables);

        var isRunning = _diagnosticsService
            .Select(s => s.IsRunning)
            .DistinctUntilChanged();

        var hasDevice = selectedState.Select(s => s.Id is not null);

        _canStart = isRunning
            .CombineLatest(hasDevice, (running, has) => !running && has)
            .ToProperty(this, x => x.CanStart)
            .DisposeWith(Disposables);

        _canStop = isRunning
            .ToProperty(this, x => x.CanStop)
            .DisposeWith(Disposables);

        Start = ReactiveCommand
            .CreateFromTask(StartTest)
            .DisposeWith(Disposables);
        Stop = ReactiveCommand
            .CreateFromTask(ct => _diagnosticsService.StopConnectTest(ct))
            .DisposeWith(Disposables);
    }

    public ConnectionTestState State => _state.Value;

    public string DeviceName => _deviceName.Value;

    public bool CanStart => _canStart.Value;

    public bool CanStop => _canStop.Value;

    public ReactiveCommand<Unit, Unit> Start { get; }

    public ReactiveCommand<Unit, Unit> Stop { get; }

    private async Task StartTest(CancellationToken cancellationToken)
    {
        try
        {
            var device = await _selectedDevice.Find(cancellationToken);
            await _diagnosticsService.StartConnectTest(device, cancellationToken);
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            _toasts.Error(ex.Message);
        }
    }
}
