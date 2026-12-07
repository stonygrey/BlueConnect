// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Globalization;
using System.Reactive;
using System.Reactive.Disposables.Fluent;
using System.Reactive.Linq;
using System.Text;

using ReactiveUI.Reactive;

using Zaffre.Services.Abstractions;
using Zaffre.Soak;

namespace Zaffre.ViewModels;

/// <summary>
/// The soak page: the Start and Stop buttons, the totals of
/// <see cref="IDiagnosticsService"/>, the graph of its samples, and the two
/// files the page shares.
/// </summary>
public sealed class TestViewModel : ViewModelBase
{
    private readonly IDiagnosticsService _diagnosticsService;
    private readonly SelectedDevice _selectedDevice;
    private readonly IFileShareService _fileShareService;
    private readonly IToasts _toasts;
    private readonly ObservableAsPropertyHelper<ConnectionTestState> _state;
    private readonly ObservableAsPropertyHelper<SoakChartImage> _chart;
    private SoakView _view;
    private int? _selected;
    private readonly ObservableAsPropertyHelper<string> _deviceName;
    private readonly ObservableAsPropertyHelper<bool> _canStart;
    private readonly ObservableAsPropertyHelper<bool> _canStop;

    public TestViewModel(IDiagnosticsService diagnosticsService, SelectedDevice selectedDevice, IFileShareService fileShareService, IToasts toasts)
    {
        _diagnosticsService = diagnosticsService;
        _selectedDevice = selectedDevice;
        _fileShareService = fileShareService;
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

        // The service publishes a state every second for the elapsed time,
        // and the list of samples is a new object only when a cycle has
        // finished. The graph is drawn again for a new list, a change of
        // view, or a tap, and not for the clock.
        var samples = _diagnosticsService
            .Select(s => s.Samples)
            .DistinctUntilChanged();

        _chart = samples
            .CombineLatest(this.WhenAnyValue(x => x.View, x => x.Selected), (list, choice) => SoakSvg.Page(list, choice.Item1, choice.Item2))
            .ToProperty(this, x => x.Chart, SoakSvg.Page(_diagnosticsService.State.Samples, _view))
            .DisposeWith(Disposables);

        // A new run starts with an empty list, and the column that was
        // selected in the last run is not a column of this one.
        samples
            .Where(list => list.Count == 0)
            .Subscribe(_ => Selected = null)
            .DisposeWith(Disposables);

        var hasSamples = this.WhenAnyValue(x => x.State).Select(s => s.Samples.Count > 0);
        ShareData = ReactiveCommand
            .CreateFromTask(ct => Share("csv", () => Encoding.UTF8.GetBytes(SoakCsv.Write(State.Samples)), ct), hasSamples)
            .DisposeWith(Disposables);
        ShareImage = ReactiveCommand
            .CreateFromTask(ct => Share("svg", () => Encoding.UTF8.GetBytes(SoakSvg.File(DeviceName, State, View)), ct), hasSamples)
            .DisposeWith(Disposables);
    }

    public ConnectionTestState State => _state.Value;

    public string DeviceName => _deviceName.Value;

    public bool CanStart => _canStart.Value;

    public bool CanStop => _canStop.Value;

    public ReactiveCommand<Unit, Unit> Start { get; }

    public ReactiveCommand<Unit, Unit> Stop { get; }

    /// <summary>Which of the two graphs the page shows. <see cref="ShareImage"/> shares the same one.</summary>
    public SoakView View
    {
        get => _view;
        set => this.RaiseAndSetIfChanged(ref _view, value);
    }

    /// <summary>The column of the graph that the user tapped, or null.</summary>
    public int? Selected
    {
        get => _selected;
        private set => this.RaiseAndSetIfChanged(ref _selected, value);
    }

    /// <summary>The graph of <see cref="View"/>, drawn from the samples of the run.</summary>
    public SoakChartImage Chart => _chart.Value;

    /// <summary>Shares the samples as a file named for the start of the run, for example <c>zaffre-soak-20261201-210241.csv</c>.</summary>
    public ReactiveCommand<Unit, Unit> ShareData { get; }

    /// <summary>Shares the graph of <see cref="View"/> as an SVG file with the same name and the extension <c>.svg</c>.</summary>
    public ReactiveCommand<Unit, Unit> ShareImage { get; }

    /// <summary>Selects a column of the graph. A tap on the selected column clears the selection.</summary>
    public void Select(int column) => Selected = Selected == column ? null : column;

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

    private async Task Share(string extension, Func<byte[]> content, CancellationToken cancellationToken)
    {
        try
        {
            var name = $"zaffre-soak-{State.StartTime.ToString("yyyyMMdd-HHmmss", CultureInfo.InvariantCulture)}.{extension}";
            await _fileShareService.Share(name, content(), cancellationToken);
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            _toasts.Error(ex.Message);
        }
    }
}
