// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Reactive.Linq;
using System.Reactive.Subjects;

using ReactiveUI.Reactive;

using StonyGrey.BlueConnect.Abstractions;

using Zaffre.Services;
using Zaffre.Services.Abstractions;

namespace Zaffre.ViewModels;

/// <summary>The selected device, as the app bar of each of its pages shows it.</summary>
/// <param name="Id">The scanner's id for the device; null when no device is selected.</param>
/// <param name="Name">The name to show; null when no device is selected.</param>
/// <param name="IsRegistered">The app is registered with the device in at least one role.</param>
/// <param name="Model">The model code of the device's latest advertisement; 0 when none has been received.</param>
public sealed record SelectedDeviceState(string? Id, string? Name, bool IsRegistered, int Model = 0);

/// <summary>
/// The device selected in the device list, which every other page works with.
/// One instance is shared by the view models.
///
/// The scanner keeps a registered device under one id, so a registered selection
/// survives address changes and is restored when the app next starts.
/// </summary>
public sealed class SelectedDevice : ReactiveObject
{
    /// <summary>Where the id of the last selected registered device is kept between runs.</summary>
    private const string SelectedKey = "zaffre.selected";

    /// <summary>How recently a device must have advertised to be connected to without waiting for it to advertise again.</summary>
    private static readonly TimeSpan SeenWithin = TimeSpan.FromSeconds(5);

    private readonly IScanner _scanner;
    private readonly INoiseCredentialService _noiseCredentialService;
    private readonly ISessionService _sessions;
    private readonly IDeviceRegistrationStore _registrationStore;
    private readonly BehaviorSubject<(string Id, string Name)?> _selection = new(null);
    private SelectedDeviceState _state = new(null, null, false);

    public SelectedDevice(IScanner scanner, INoiseCredentialService noiseCredentialService, ISessionService sessions, IDeviceRegistrationStore registrationStore)
    {
        _scanner = scanner;
        _noiseCredentialService = noiseCredentialService;
        _sessions = sessions;
        _registrationStore = registrationStore;

        _ = scanner.Start();
        Ready = Restore();

        // The model code comes from the selected device's advertisements. A
        // registered device restored at start has none until it is next received.
        var model = _selection
            .Select(selected => selected is { } s
                ? _scanner
                    .Where(scan => scan.Advertisement.Id == s.Id)
                    .Select(scan => scan.Advertisement.Model)
                    .StartWith(_scanner.Peripherals.FirstOrDefault(a => a.Id == s.Id)?.Model ?? 0)
                : Observable.Return(0))
            .Switch()
            .DistinctUntilChanged();

        _noiseCredentialService
            .CombineLatest(_selection, model, (credentials, selected, model) => (credentials, selected, model))
            .Subscribe(x => Refresh(x.credentials, x.selected, x.model));

        // A session is with the selected device. When another device is
        // selected, or none, the session is closed.
        this.WhenAnyValue(x => x.State)
            .Select(state => state.Id)
            .DistinctUntilChanged()
            .Where(id => _sessions.State.IsOpen && _sessions.State.DeviceId != id)
            .Subscribe(id => { _ = _sessions.Close(); });
    }

    /// <summary>Completes when the stored registrations and the last selection have been loaded.</summary>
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
            throw new InvalidOperationException("No device is selected. Select one in the device list.");
        }

        // A connected device does not advertise. The open session has the
        // advertisement it was opened with.
        if (_sessions.With(selected.Id) is { } open)
        {
            return open.Peripheral.Advertisement;
        }

        // A registered device is found by its id, which the scanner works out
        // from its tokens. An unregistered device that was selected by a name with
        // a serial number is also found by that name, because its id is its
        // address, and the address changes when registration mode starts or ends.
        if (!HeardRecently(a => a.Id == selected.Id) && FindByName(selected) is { } named)
        {
            return named;
        }

        try
        {
            return await _noiseCredentialService.FindDevice(selected.Id, cancellationToken).ConfigureAwait(false);
        }
        catch (BleTransportException) when (!State.IsRegistered)
        {
            if (FindByName(selected) is { } renamed)
            {
                return renamed;
            }

            // An unregistered device has a new id after it changes address, so
            // a selection that has stopped advertising is dropped, and the
            // user selects the device again.
            _selection.OnNext(null);
            throw new BleTransportException($"{selected.Name} is no longer advertising. Select a device in the device list.");
        }
    }

    private bool HeardRecently(Func<IAdvertisement, bool> match)
    {
        var cutoff = DateTimeOffset.Now - SeenWithin;
        return _scanner.Peripherals.Any(a => match(a) && a.Timestamp >= cutoff);
    }

    /// <summary>
    /// The newest advertisement that carries the selected name, for an
    /// unregistered selection whose name has a serial number. The selection moves
    /// to its id.
    /// </summary>
    private IAdvertisement? FindByName((string Id, string Name) selected)
    {
        if (State.IsRegistered || selected.Name == BlueConnectConstants.AnonymousDeviceName)
        {
            return null;
        }

        var cutoff = DateTimeOffset.Now - SeenWithin;
        var found = _scanner.Peripherals
            .Where(a => a.LocalName == selected.Name && a.Timestamp >= cutoff)
            .OrderByDescending(a => a.Timestamp)
            .FirstOrDefault();
        if (found is not null && found.Id != selected.Id)
        {
            _selection.OnNext((found.Id, selected.Name));
        }

        return found;
    }

    private async Task Restore()
    {
        await _noiseCredentialService.InitializeAsync().ConfigureAwait(false);

        var id = await _registrationStore.GetAsync(SelectedKey).ConfigureAwait(false);
        if (_selection.Value is null && _noiseCredentialService.State.Find(id) is { } device)
        {
            Select(device.Id, BlueConnectConstants.DisplayName(device.Name));
        }
    }

    private void Refresh(NoiseCredentials credentials, (string Id, string Name)? selection, int model)
    {
        if (selection is not { } selected)
        {
            State = new SelectedDeviceState(null, null, false);
            return;
        }

        if (credentials.Find(selected.Id) is { } registered)
        {
            if (State.Id != registered.Id || !State.IsRegistered)
            {
                _ = _registrationStore.SetAsync(SelectedKey, registered.Id);
            }

            State = new SelectedDeviceState(registered.Id, BlueConnectConstants.DisplayName(registered.Name), true, model);
            return;
        }

        // Unregistering changes nothing but the registration: the device stays
        // selected, under the name it had.
        State = new SelectedDeviceState(selected.Id, State.Id == selected.Id ? State.Name : selected.Name, false, model);
    }
}
