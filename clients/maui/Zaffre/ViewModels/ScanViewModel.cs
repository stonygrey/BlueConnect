// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Reactive.Disposables.Fluent;
using System.Reactive.Linq;

using ReactiveUI.Reactive;

using StonyGrey.BlueConnect.Abstractions;

using Zaffre.Services.Abstractions;

namespace Zaffre.ViewModels;

/// <summary>One row of the Devices tab.</summary>
/// <param name="Id">The scanner's id for the device.</param>
/// <param name="Name">The name the device is advertising.</param>
/// <param name="Advertisement">The device's latest advertisement.</param>
/// <param name="PairedAs">The roles this app is paired in with the device, as a label; null when it is not paired.</param>
public sealed record DeviceRow(string Id, string Name, IAdvertisement Advertisement, string? PairedAs);

public sealed class ScanViewModel : ViewModelBase
{
    private readonly IScanner _scanner;
    private readonly SelectedDevice _selectedDevice;
    private readonly INoiseCredentialService _noiseCredentialService;
    private IReadOnlyList<DeviceRow> _devices = [];

    /// <summary>
    /// How long after its last advertisement a device stays in the list. A
    /// device the app is not paired with gets a new id after each address
    /// change, which leaves a row for the old address. Five seconds clears that
    /// row. The scanner's own cache keeps entries for 60 seconds, for
    /// connecting.
    /// </summary>
    private static readonly TimeSpan ListedFor = TimeSpan.FromSeconds(5);

    public ScanViewModel(IScanner scanner, SelectedDevice selectedDevice, INoiseCredentialService noiseCredentialService)
    {
        _scanner = scanner;
        _selectedDevice = selectedDevice;
        _noiseCredentialService = noiseCredentialService;

        // Loads the stored pairings, so that paired devices are marked in the list.
        _ = _noiseCredentialService.InitializeAsync();

        // The list is refreshed on a timer as well as on scan events, so
        // that a device that has stopped advertising drops out of it.
        _scanner
            .Select(_ => 0L)
            .Merge(_noiseCredentialService.Select(_ => 0L))
            .Merge(Observable.Interval(TimeSpan.FromSeconds(1)))
            .Sample(TimeSpan.FromMilliseconds(500))
            .Subscribe(_ => Refresh())
            .DisposeWith(Disposables);
        Refresh();

        // Not awaited: the device list populates through the subscription
        // above once the central powers on and scanning begins.
        _ = _scanner.Start();
    }

    public IReadOnlyList<DeviceRow> Devices
    {
        get => _devices;
        private set => this.RaiseAndSetIfChanged(ref _devices, value);
    }

    public bool IsScanning => _scanner.IsScanning;

    public void Select(DeviceRow device) => _selectedDevice.Select(device.Id, device.Name);

    public bool IsSelected(DeviceRow device) => _selectedDevice.State.Id == device.Id;

    private void Refresh()
    {
        var credentials = _noiseCredentialService.State;
        var cutoff = DateTimeOffset.Now - ListedFor;

        // Devices that show a serial number come first, in order of name. The
        // rest follow in order of device id. Neither order changes from moment
        // to moment, so the rows stay in place.
        IReadOnlyList<DeviceRow> devices = [.. _scanner.Peripherals
            .Where(a => a.Timestamp >= cutoff)
            .OrderBy(a => a.LocalName == BlueConnectConstants.AnonymousDeviceName)
            .ThenBy(a => a.LocalName == BlueConnectConstants.AnonymousDeviceName ? a.Id : a.LocalName, StringComparer.Ordinal)
            .Select(a => new DeviceRow(a.Id, a.LocalName, a, credentials.Find(a.Id) is { } paired ? PairedAs(paired) : null))];
        Devices = devices;
    }

    private static string PairedAs(PairedDevice device)
        => (device.Low.IsPaired, device.High.IsPaired) switch
        {
            (true, true) => "paired: low + high",
            (true, false) => "paired: low",
            _ => "paired: high",
        };
}
