// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Reactive.Disposables.Fluent;
using System.Reactive.Linq;

using ReactiveUI.Reactive;

using StonyGrey.BlueConnect.Abstractions;

using Zaffre.Protocol;
using Zaffre.Services.Abstractions;
using Zaffre.Signal;

namespace Zaffre.ViewModels;

/// <summary>One row of the device list.</summary>
/// <param name="Id">The scanner's id for the device.</param>
/// <param name="Name">The name the device is advertising.</param>
/// <param name="Title">The name the row shows: <paramref name="Name"/>, with the kit's name added when the device advertises no name of its own.</param>
/// <param name="Kit">The kit's name, from the advertised model code. Empty when the code is not one the app lists.</param>
/// <param name="Advertisement">The device's latest advertisement.</param>
/// <param name="RegisteredLow">True when the advertisement's low-slot token verifies under one of this app's token keys.</param>
/// <param name="RegisteredHigh">The same for the high slot.</param>
public sealed record DeviceRow(string Id, string Name, string Title, string Kit, IAdvertisement Advertisement, bool RegisteredLow, bool RegisteredHigh);

public sealed class ScanViewModel : ViewModelBase
{
    private readonly IScanner _scanner;
    private readonly SelectedDevice _selectedDevice;
    private readonly INoiseCredentialService _noiseCredentialService;
    private IReadOnlyList<DeviceRow> _devices = [];
    private RssiHistory _history = RssiHistory.Empty;
    private RssiColours _colours = RssiColours.Empty;
    private string _rssiGraph = RssiSvg.Page([], DateTimeOffset.Now);

    /// <summary>
    /// How long after its last advertisement a device stays in the list. A
    /// device the app is not registered with gets a new id after each address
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

        // Loads the stored registrations, which gives the scanner its token keys.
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

    /// <summary>
    /// The signal strength graph of the device list page, as an <c>svg</c>
    /// element. It has a line for each device that <see cref="Refresh"/>
    /// listed in the last minute.
    /// </summary>
    public string RssiGraph
    {
        get => _rssiGraph;
        private set => this.RaiseAndSetIfChanged(ref _rssiGraph, value);
    }

    /// <summary>Which devices have a coloured line in <see cref="RssiGraph"/>. A row's marker shows its device's colour.</summary>
    public RssiColours Colours
    {
        get => _colours;
        private set => this.RaiseAndSetIfChanged(ref _colours, value);
    }

    /// <summary>Gives the device's line a colour, or makes it grey again.</summary>
    public void ToggleColour(DeviceRow device)
    {
        Colours = Colours.Toggle(device.Id);
        Draw();
    }

    public bool IsScanning => _scanner.IsScanning;

    public void Select(DeviceRow device) => _selectedDevice.Select(device.Id, device.Name);

    public bool IsSelected(DeviceRow device) => _selectedDevice.State.Id == device.Id;

    private void Refresh()
    {
        var keys = _scanner.IdentityKeys;
        var now = DateTimeOffset.Now;
        var cutoff = now - ListedFor;

        // Devices that show a serial number come first, in order of name. The
        // rest follow in order of device id. Neither order changes from moment
        // to moment, so the rows stay in place.
        IReadOnlyList<DeviceRow> devices = [.. _scanner.Peripherals
            .Where(a => a.Timestamp >= cutoff)
            .OrderBy(a => a.LocalName == BlueConnectConstants.AnonymousDeviceName)
            .ThenBy(a => a.LocalName == BlueConnectConstants.AnonymousDeviceName ? a.Id : a.LocalName, StringComparer.Ordinal)
            .Select(a => new DeviceRow(
                a.Id, a.LocalName, DeviceModels.Title(a.LocalName, a.Model, _noiseCredentialService.State.Find(a.Id)?.Name), DeviceModels.Name(a.Model), a,
                Verifies(keys, a, LowSlot), Verifies(keys, a, HighSlot)))];
        Devices = devices;

        // Add returns the same history until a second has passed, so the
        // graph is drawn once a second and not on every refresh.
        var history = _history.Add(now, devices.Select(d => (d.Id, d.Advertisement.Rssi.ValueDbm, d.Advertisement.Timestamp)));
        if (!ReferenceEquals(history, _history))
        {
            _history = history;
            Draw();
        }
    }

    /// <summary>
    /// Draws <see cref="RssiGraph"/> from the history, in order of device
    /// id so that the lines are stacked the same way each time.
    /// </summary>
    private void Draw()
    {
        var history = _history;
        RssiGraph = RssiSvg.Page(
            [.. history.Devices
                .OrderBy(d => d.Key, StringComparer.Ordinal)
                .Select(d => new RssiSeries(Colours.SlotOf(d.Key), d.Value))],
            history.Taken);
    }

    private const int LowSlot = 0;
    private const int HighSlot = 1;

    /// <summary>
    /// True when the device's advertised token for the slot verifies under this
    /// app's token key for that device and slot. Only a device that has this
    /// app's key pinned in the slot can produce the token. The registration stored
    /// in the app is not consulted, so a slot that was cleared or taken by
    /// another client is not marked.
    /// </summary>
    private static bool Verifies(IReadOnlyList<IdentityKey> keys, IAdvertisement advertisement, int slot)
        => keys.Any(k => k.DeviceId == advertisement.Id && k.Slot == slot && k.Matches(advertisement.IdentityTokens.Span));
}
