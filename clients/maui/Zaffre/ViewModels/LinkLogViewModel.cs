// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Globalization;
using System.Reactive;
using System.Reactive.Disposables.Fluent;
using System.Reactive.Linq;

using ReactiveUI.Reactive;

using Zaffre.Services.Abstractions;

namespace Zaffre.ViewModels;

/// <summary>
/// The link log card of the device page: the switch and the capacity of
/// <see cref="ILinkCapture"/>, how much it holds, and the Export and Clear
/// buttons.
/// </summary>
public sealed class LinkLogViewModel : ViewModelBase
{
    /// <summary>
    /// How often the card takes a new state while the capture is on. A
    /// firmware update logs thousands of lines, and <see
    /// cref="ILinkCapture"/> publishes a state for each of them.
    /// </summary>
    private static readonly TimeSpan SamplePeriod = TimeSpan.FromMilliseconds(250);

    private readonly ILinkCapture _capture;
    private readonly IFileShareService _fileShareService;
    private readonly IToasts _toasts;
    private readonly ObservableAsPropertyHelper<LinkCaptureState> _state;

    public LinkLogViewModel(ILinkCapture capture, IFileShareService fileShareService, IToasts toasts)
    {
        _capture = capture;
        _fileShareService = fileShareService;
        _toasts = toasts;

        // While the capture is off, its state changes only when a control of
        // the card is used, and each change is taken as it is published.
        // While it is on, the state at the moment it was turned on is taken,
        // and after that the latest state every SamplePeriod. A change of
        // the capacity, or a Clear, is then shown up to that much later.
        _state = capture
            .Select(state => state.IsEnabled)
            .DistinctUntilChanged()
            .Select(enabled => enabled ? capture.Sample(SamplePeriod).StartWith(capture.State) : capture)
            .Switch()
            .ToProperty(this, x => x.State, capture.State)
            .DisposeWith(Disposables);

        var holdsLines = this.WhenAnyValue(x => x.State).Select(state => state.Lines > 0);
        Export = ReactiveCommand.CreateFromTask(Share, holdsLines).DisposeWith(Disposables);
        Clear = ReactiveCommand.Create(_capture.Clear, holdsLines).DisposeWith(Disposables);
    }

    public LinkCaptureState State => _state.Value;

    public IReadOnlyList<int> Capacities => LinkCaptureState.Capacities;

    /// <summary>The line under the caption, for example "1.2 MB of 8 MB used, 7,412 lines".</summary>
    public string Usage => $"{SizeText(State.Used)} of {CapacityText(State.Capacity)} used, {State.Lines:N0} {(State.Lines == 1 ? "line" : "lines")}";

    /// <summary>Shares the lines as a file named for the time, for example <c>zaffre-link-20261201-141503.log</c>.</summary>
    public ReactiveCommand<Unit, Unit> Export { get; }

    public ReactiveCommand<Unit, Unit> Clear { get; }

    /// <summary>A capacity as the Size list shows it, for example "8 MB".</summary>
    public static string CapacityText(int capacity) => $"{capacity / LinkCaptureState.Megabyte} MB";

    public void SetEnabled(bool enabled) => _capture.SetEnabled(enabled);

    public void SetCapacity(int capacity) => _capture.SetCapacity(capacity);

    /// <summary>A byte count in kilobytes below 1 MB, and in megabytes with one decimal place from there.</summary>
    private static string SizeText(int bytes) => bytes < LinkCaptureState.Megabyte
        ? $"{bytes / 1024.0:N0} KB"
        : $"{bytes / (double)LinkCaptureState.Megabyte:N1} MB";

    private async Task Share(CancellationToken cancellationToken)
    {
        try
        {
            var name = $"zaffre-link-{DateTimeOffset.Now.ToString("yyyyMMdd-HHmmss", CultureInfo.InvariantCulture)}.log";
            await _fileShareService.Share(name, _capture.Export(), cancellationToken);
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            _toasts.Error(ex.Message);
        }
    }
}
