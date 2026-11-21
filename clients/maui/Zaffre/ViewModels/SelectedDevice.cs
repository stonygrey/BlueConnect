// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Reactive.Linq;
using System.Reactive.Subjects;

using ReactiveUI.Reactive;

using StonyGrey.BlueConnect.Abstractions;

using Zaffre.Services;
using Zaffre.Services.Abstractions;

namespace Zaffre.ViewModels;

/// <summary>The selected device, as the header on every tab shows it.</summary>
/// <param name="Id">The scanner's id for the device; null when no device is selected.</param>
/// <param name="Name">The name to show; null when no device is selected.</param>
/// <param name="IsPaired">The app is paired with the device in at least one role.</param>
public sealed record SelectedDeviceState(string? Id, string? Name, bool IsPaired);

/// <summary>
/// The device selected on the Devices tab, which every other tab works with.
/// One instance is shared by the view models.
///
/// The scanner keeps a paired device under one id, so a paired selection
/// survives address changes and is restored when the app next starts.
/// </summary>
public sealed class SelectedDevice : ReactiveObject
{
    /// <summary>Where the id of the last selected paired device is kept between runs.</summary>
    private const string SelectedKey = "zaffre.selected";

    private readonly INoiseCredentialService _noiseCredentialService;
    private readonly BehaviorSubject<(string Id, string Name)?> _selection = new(null);
    private SelectedDeviceState _state = new(null, null, false);

    public SelectedDevice(IScanner scanner, INoiseCredentialService noiseCredentialService)
    {
        _noiseCredentialService = noiseCredentialService;

        _ = scanner.Start();
        Ready = Restore();

        _noiseCredentialService
            .CombineLatest(_selection, (credentials, selected) => (credentials, selected))
            .Subscribe(x => Refresh(x.credentials, x.selected));
    }

    /// <summary>Completes when the stored pairings and the last selection have been loaded.</summary>
    public Task Ready { get; }

    public SelectedDeviceState State
    {
        get => _state;
        private set => this.RaiseAndSetIfChanged(ref _state, value);
    }

    /// <summary>Selects a device by the id the scanner lists it under.</summary>
    public void Select(string id, string name) => _selection.OnNext((id, name));

    /// <summary>
    /// Returns the selected device's latest advertisement, to connect to.
    /// Throws when nothing is selected, or when the device is not
    /// advertising.
    /// </summary>
    public async Task<IAdvertisement> Find(CancellationToken cancellationToken = default)
    {
        if (_selection.Value is not { } selected)
        {
            throw new InvalidOperationException("No device is selected. Select one on the Devices tab.");
        }

        try
        {
            return await _noiseCredentialService.FindDevice(selected.Id, cancellationToken).ConfigureAwait(false);
        }
        catch (BleTransportException) when (!State.IsPaired)
        {
            // An unpaired device has a new id after it changes address, so
            // a selection that has stopped advertising is dropped, and the
            // user selects the device again.
            _selection.OnNext(null);
            throw new BleTransportException($"{selected.Name} is no longer advertising. Select a device on the Devices tab.");
        }
    }

    private async Task Restore()
    {
        await _noiseCredentialService.InitializeAsync().ConfigureAwait(false);

        var id = await PairingStore.GetAsync(SelectedKey).ConfigureAwait(false);
        if (_selection.Value is null && _noiseCredentialService.State.Find(id) is { } device)
        {
            Select(device.Id, BlueConnectConstants.DisplayName(device.Name));
        }
    }

    private void Refresh(NoiseCredentials credentials, (string Id, string Name)? selection)
    {
        if (selection is not { } selected)
        {
            State = new SelectedDeviceState(null, null, false);
            return;
        }

        if (credentials.Find(selected.Id) is { } paired)
        {
            if (State.Id != paired.Id || !State.IsPaired)
            {
                _ = PairingStore.SetAsync(SelectedKey, paired.Id);
            }

            State = new SelectedDeviceState(paired.Id, BlueConnectConstants.DisplayName(paired.Name), true);
            return;
        }

        // Unpairing changes nothing but the pairing: the device stays
        // selected, under the name it had.
        State = new SelectedDeviceState(selected.Id, State.Id == selected.Id ? State.Name : selected.Name, false);
    }
}
