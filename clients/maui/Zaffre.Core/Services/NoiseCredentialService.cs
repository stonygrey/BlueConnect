// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Diagnostics.CodeAnalysis;
using System.Text.Json;
using System.Text.Json.Serialization;

using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Secure;
using StonyGrey.BlueConnect.Link;

using StonyGrey.Shared.Services;

using Zaffre.Services.Abstractions;

namespace Zaffre.Services;

/// <summary>One role's registration with a device, as stored.</summary>
internal sealed class StoredRegistration
{
    /// <summary>How the credential was obtained, in <see cref="CredentialOriginStorage"/> form.</summary>
    public string Origin { get; set; } = string.Empty;

    /// <summary>
    /// A private key that is this app's identity with this one device, in
    /// base64. Set only for a provisioned credential, where the QR carried
    /// the key. Null means the app's own identity for the role.
    /// </summary>
    public string? Identity { get; set; }
}

/// <summary>A registered device, as stored.</summary>
internal sealed class StoredDevice
{
    /// <summary>The scanner's id for the device (<see cref="AdvertisingIdentity.DeviceId"/>).</summary>
    public string Id { get; set; } = string.Empty;

    /// <summary>The device's public key, in base64. It is the pin for both roles.</summary>
    public string Key { get; set; } = string.Empty;

    public string? Name { get; set; }

    public StoredRegistration? Low { get; set; }

    public StoredRegistration? High { get; set; }

    public StoredRegistration? For(RegistrationRole role) => role == RegistrationRole.High ? High : Low;

    public void Set(RegistrationRole role, StoredRegistration? registration)
    {
        if (role == RegistrationRole.High)
        {
            High = registration;
        }
        else
        {
            Low = registration;
        }
    }
}

[JsonSerializable(typeof(List<StoredDevice>))]
internal sealed partial class StoredDeviceContext : JsonSerializerContext
{
}

public sealed class NoiseCredentialService : ObservableService<NoiseCredentials>, INoiseCredentialService
{
    private readonly IScanner _scanner;
    private readonly ISessionService _sessions;
    private readonly IDeviceRegistrationStore _registrationStore;
    private readonly DataFolder _dataFolder;
    private readonly BlueConnectOptions _options;
    private readonly ILogger<NoiseCredentialService> _logger;
    private readonly Dictionary<RegistrationRole, LinkIdentity> _identities = [];
    private readonly object _initLock = new();
    private Task? _initialized;

    /// <summary>The registered devices. Replaced as a whole, so readers need no lock.</summary>
    private volatile IReadOnlyList<StoredDevice> _devices = [];

    /// <summary>
    /// How recently a device must have advertised to be connected to
    /// without waiting for it to advertise again.
    /// </summary>
    private static readonly TimeSpan SeenWithin = TimeSpan.FromSeconds(5);

    private const int FindTimeoutSeconds = 5;

    /// <summary>All registrations, as one JSON document.</summary>
    private const string DevicesKey = "zaffre.registrations";

    public NoiseCredentialService(IScanner scanner, ISessionService sessions, IDeviceRegistrationStore registrationStore, DataFolder dataFolder, IOptions<BlueConnectOptions> options, ILogger<NoiseCredentialService> logger)
        : base(new NoiseCredentials([]))
    {
        _scanner = scanner;
        _sessions = sessions;
        _registrationStore = registrationStore;
        _dataFolder = dataFolder;
        _options = options.Value;
        _logger = logger;
    }

    private static string IdentityKey(RegistrationRole role) => $"zaffre.link.identity.{RoleKey(role)}";

    private static string CertKey(RegistrationRole role) => $"zaffre.link.cert.{RoleKey(role)}";

    private static string RoleKey(RegistrationRole role) => role == RegistrationRole.High ? "high" : "low";

    private static Tier TierOf(RegistrationRole role) => role == RegistrationRole.High ? Tier.High : Tier.Low;

    /// <summary>Loads the identities and the registrations. Runs once, however many callers ask.</summary>
    public override Task InitializeAsync(CancellationToken cancellationToken = default)
    {
        lock (_initLock)
        {
            return _initialized ??= Initialize();
        }
    }

    private async Task Initialize()
    {
        foreach (var role in new[] { RegistrationRole.Low, RegistrationRole.High })
        {
            var identity = await GetIdentity(role).ConfigureAwait(false);
            ExportPublicKeyFile(role, identity);
            await TryImportCertFile(role, identity).ConfigureAwait(false);
            var cert = await LoadCert(role).ConfigureAwait(false);
            _logger.Here().LogInformation(
                "ZAFFRE-NOISE-PUB: {Role} {Key} cert={Cert}.",
                role, Convert.ToHexString(identity.StaticPublicKey),
                cert is null ? "none" : $"{cert.Length}B");
        }

        var stored = await _registrationStore.GetAsync(DevicesKey).ConfigureAwait(false);
        if (stored is not null)
        {
            try
            {
                _devices = JsonSerializer.Deserialize(stored, StoredDeviceContext.Default.ListStoredDevice) ?? [];
            }
            catch (JsonException ex)
            {
                _logger.Here().LogWarning(ex, "The stored registrations could not be read and are ignored.");
            }
        }

        await PublishState().ConfigureAwait(false);
    }

    public async Task<StonyGrey.BlueConnect.Secure.LinkSecurity> GetLinkSecurity(string deviceId, RegistrationRole role, CancellationToken cancellationToken = default)
    {
        await InitializeAsync(cancellationToken).ConfigureAwait(false);

        var device = _devices.FirstOrDefault(d => d.Id == deviceId);
        if (device?.For(role) is not { } registration)
        {
            return new StonyGrey.BlueConnect.Secure.LinkSecurity(
                await GetIdentity(role).ConfigureAwait(false),
                PinnedPeerKey: null,
                await LoadCert(role).ConfigureAwait(false));
        }

        // An endorsement is bound to the app's own identity, so it is not
        // sent with a provisioned one.
        return new StonyGrey.BlueConnect.Secure.LinkSecurity(
            await IdentityFor(registration, role).ConfigureAwait(false),
            Convert.FromBase64String(device.Key),
            registration.Identity is null ? await LoadCert(role).ConfigureAwait(false) : null);
    }

    public async Task<byte[]> GetStaticPublicKey(RegistrationRole role, CancellationToken cancellationToken = default)
    {
        var identity = await GetIdentity(role).ConfigureAwait(false);
        return identity.StaticPublicKey;
    }

    public async Task InstallEndorsement(RegistrationRole role, byte[] blob)
    {
        ThrowIfDisposed();
        ArgumentNullException.ThrowIfNull(blob);

        var identity = await GetIdentity(role).ConfigureAwait(false);
        if (!ClientEndorsement.IsCertBlob(blob) ||
            !blob.AsSpan(1, ClientEndorsement.SubjectLength).SequenceEqual(identity.StaticPublicKey))
        {
            throw new ArgumentException("Endorsement is not a v1 blob for this role's Noise static.");
        }

        await _registrationStore.SetAsync(CertKey(role), Convert.ToBase64String(blob)).ConfigureAwait(false);
        _logger.Here().LogInformation("Installed endorsement for {Role} ({Len} B).", role, blob.Length);
    }

    public async Task<string> Register(IAdvertisement advertisement, RegistrationRole role, Action? waitingForButton = null, CancellationToken cancellationToken = default)
    {
        ThrowIfDisposed();
        await InitializeAsync(cancellationToken).ConfigureAwait(false);

        // This opens a session of its own, and the device accepts one central,
        // so a session held open is closed first.
        await _sessions.Close(cancellationToken).ConfigureAwait(false);

        await Gate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            // Accept-any security: trust here is established by the button
            // press on the device, not by a pre-known key.
            var security = new StonyGrey.BlueConnect.Secure.LinkSecurity(
                await GetIdentity(role).ConfigureAwait(false),
                PinnedPeerKey: null,
                await LoadCert(role).ConfigureAwait(false));

            await using var peripheral = _scanner.CreateSecurePeripheral(advertisement, _options, _logger, security);
            await peripheral.Peripheral.Connect(cancellationToken).ConfigureAwait(false);
            waitingForButton?.Invoke();
            var deviceKey = await peripheral.Register(
                role == RegistrationRole.High
                    ? StonyGrey.BlueConnect.Link.Protocol.Privilege.High
                    : StonyGrey.BlueConnect.Link.Protocol.Privilege.Low,
                cancellationToken).ConfigureAwait(false);

            // The device is known by the name it advertised. A device that
            // advertised none keeps the name the app already has for it.
            var deviceName = advertisement.LocalName == BlueConnectConstants.AnonymousDeviceName ? null : advertisement.LocalName;

            var id = await Store(deviceKey, deviceName, role, new StoredRegistration
            {
                Origin = CredentialOriginStorage.Format(CredentialOrigin.Registered),
            }).ConfigureAwait(false);
            _logger.Here().LogInformation("Registered ({Role}) with '{Device}' ({Id}).", role, deviceName, id);
            return id;
        }
        finally
        {
            Gate.Release();
        }
    }

    public async Task RememberDeviceName(string deviceId, string name)
    {
        ThrowIfDisposed();

        await Gate.WaitAsync().ConfigureAwait(false);
        try
        {
            if (_devices.FirstOrDefault(d => d.Id == deviceId) is not { } device || !HasSerialNumber(name) || device.Name == name)
            {
                return;
            }

            device.Name = name;
            _devices = [.. _devices.Where(d => d.Id == deviceId || d.Name != name)];
            await Save().ConfigureAwait(false);
        }
        finally
        {
            Gate.Release();
        }
    }

    public async Task<IAdvertisement> FindDevice(string deviceId, CancellationToken cancellationToken = default)
    {
        ThrowIfDisposed();
        await InitializeAsync(cancellationToken).ConfigureAwait(false);
        await _scanner.Start(cancellationToken).ConfigureAwait(false);

        var cutoff = DateTimeOffset.Now - SeenWithin;
        if (_scanner.Peripherals.FirstOrDefault(a => a.Id == deviceId && a.Timestamp >= cutoff) is { } seen)
        {
            return seen;
        }

        try
        {
            return await _scanner
                .ScanForDevice(a => a.Id == deviceId, FindTimeoutSeconds, skipCache: true, cancellationToken)
                .ConfigureAwait(false);
        }
        catch (TimeoutException ex)
        {
            throw _devices.FirstOrDefault(d => d.Id == deviceId) is { } registered
                ? new DeviceNotAdvertisingException(BlueConnectConstants.DisplayName(registered.Name), ex)
                : new BleTransportException("The device is no longer advertising.", ex);
        }
    }

    public async Task<bool> Unregister(string deviceId, RegistrationRole role, CancellationToken cancellationToken = default)
    {
        ThrowIfDisposed();
        await InitializeAsync(cancellationToken).ConfigureAwait(false);

        // This opens a session of its own, and the device accepts one central,
        // so a session held open is closed first.
        await _sessions.Close(cancellationToken).ConfigureAwait(false);

        await Gate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            if (_devices.FirstOrDefault(d => d.Id == deviceId) is not { } device || device.For(role) is not { } registration)
            {
                throw new InvalidOperationException("Not registered.");
            }

            var reached = false;
            try
            {
                var security = await GetLinkSecurity(deviceId, role, cancellationToken).ConfigureAwait(false);
                var advertisement = await FindDevice(deviceId, cancellationToken).ConfigureAwait(false);
                await using var peripheral = _scanner.CreateSecurePeripheral(advertisement, _options, _logger, security);
                await peripheral.Peripheral.Connect(cancellationToken).ConfigureAwait(false);
                await peripheral.Unregister(cancellationToken).ConfigureAwait(false);
                reached = true;
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                // Still clear the local registration; the device can be cleared with its
                // button (hold the second button for 5 s) or lib/device clear.
                _logger.Here().LogWarning(ex, "Device-side unregister ({Role}) failed; clearing the local registration anyway.", role);
            }

            // A provisioned credential carries its own private key, which is
            // stored in the registration. Removing the registration discards the key, and
            // the app loses the tier until the QR is scanned again.
            if (registration.Identity is not null)
            {
                _logger.Here().LogInformation(
                    "Discarded the provisioned {Role} identity; the device keeps its locked slot until cleared over USB.", role);
            }

            device.Set(role, null);
            if (device.Low is null && device.High is null)
            {
                _devices = [.. _devices.Where(d => d.Id != deviceId)];
            }

            await Save().ConfigureAwait(false);
            return reached;
        }
        finally
        {
            Gate.Release();
        }
    }

    public async Task<string> Enroll(IAdvertisement advertisement, NoiseEnrollmentPayload payload, CancellationToken cancellationToken = default)
    {
        ThrowIfDisposed();
        await InitializeAsync(cancellationToken).ConfigureAwait(false);

        // This opens a session of its own, and the device accepts one central,
        // so a session held open is closed first.
        await _sessions.Close(cancellationToken).ConfigureAwait(false);

        await Gate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            const RegistrationRole role = RegistrationRole.Low;
            var identity = await GetIdentity(role).ConfigureAwait(false);

            // The enrollment key is the session's identity for this one call;
            // the device's key from the card is the pin, so the session runs
            // IK and the device is authenticated before Enroll is sent.
            var enrollment = new StonyGrey.BlueConnect.Secure.LinkSecurity(new LinkIdentity(payload.EnrollmentPrivateKey), PinnedPeerKey: payload.DevicePublicKey);

            await using var peripheral = _scanner.CreateSecurePeripheral(advertisement, _options, _logger, enrollment);
            await peripheral.Peripheral.Connect(cancellationToken).ConfigureAwait(false);
            await peripheral.Enroll(identity.StaticPublicKey, cancellationToken).ConfigureAwait(false);

            var name = payload.DeviceName is { Length: > 0 } ? payload.DeviceName : advertisement.LocalName;
            var id = await Store(payload.DevicePublicKey, name, role, new StoredRegistration
            {
                Origin = CredentialOriginStorage.Format(CredentialOrigin.Enrolled),
            }).ConfigureAwait(false);
            _logger.Here().LogInformation("Enrolled (Low) with '{Device}' ({Id}).", name, id);
            return id;
        }
        finally
        {
            Gate.Release();
        }
    }

    public async Task<string> StorePayload(RegistrationRole role, NoiseQrPayload payload)
    {
        ThrowIfDisposed();
        await InitializeAsync().ConfigureAwait(false);

        await Gate.WaitAsync().ConfigureAwait(false);
        try
        {
            var identity = new LinkIdentity(payload.AppPrivateKey);
            var id = await Store(payload.DevicePublicKey, payload.DeviceName is { Length: > 0 } ? payload.DeviceName : null, role, new StoredRegistration
            {
                Origin = CredentialOriginStorage.Format(CredentialOrigin.Provisioned),
                Identity = Convert.ToBase64String(identity.StaticPrivateKey),
            }).ConfigureAwait(false);
            _logger.Here().LogInformation(
                "Installed a provisioned {Role} credential for {Id} (app key {Key}).",
                role, id, Convert.ToHexString(identity.StaticPublicKey));
            return id;
        }
        finally
        {
            Gate.Release();
        }
    }

    /// <summary>
    /// Records a role's registration with the device that has this public key,
    /// adding the device if the app was not registered with it. A null name
    /// keeps the name the device already has. Returns the device's id.
    /// </summary>
    /// <summary>
    /// True when a name holds a serial number: it is not empty and it is not
    /// <see cref="BlueConnectConstants.AnonymousDeviceName"/>. A device that
    /// has a slot pinned advertises its serial number only in registration mode,
    /// so the scanner gives it the anonymous name at other times. <see
    /// cref="Store"/> and <see cref="RememberDeviceName"/> keep the stored
    /// name when they are given a name with no serial number, so that registration
    /// in a second tier or enrolling does not replace "<name> 7030" with
    /// "<name>".
    /// </summary>
    private static bool HasSerialNumber([NotNullWhen(true)] string? name)
        => !string.IsNullOrEmpty(name) && name != BlueConnectConstants.AnonymousDeviceName;

    private async Task<string> Store(byte[] deviceKey, string? name, RegistrationRole role, StoredRegistration registration)
    {
        var id = AdvertisingIdentity.DeviceId(deviceKey);
        var device = _devices.FirstOrDefault(d => d.Id == id);
        if (device is null)
        {
            device = new StoredDevice { Id = id, Key = Convert.ToBase64String(deviceKey) };
            _devices = [.. _devices, device];
        }

        device.Name = HasSerialNumber(name) ? name : device.Name;
        device.Set(role, registration);

        // A serial number belongs to one device for its whole life, and a
        // factory wipe gives the device a new key and so a new id. A record
        // of another id with this name is the device before a wipe, which no
        // device answers to, so it is removed.
        if (HasSerialNumber(device.Name))
        {
            _devices = [.. _devices.Where(d => d.Id == id || d.Name != device.Name)];
        }

        await Save().ConfigureAwait(false);
        return id;
    }

    private async Task Save()
    {
        await _registrationStore
            .SetAsync(DevicesKey, JsonSerializer.Serialize(_devices.ToList(), StoredDeviceContext.Default.ListStoredDevice))
            .ConfigureAwait(false);
        await PublishState().ConfigureAwait(false);
    }

    private async Task PublishState()
    {
        // The scanner is given the token keys before the publish, so that it
        // lists each registered device under its id by the time subscribers look.
        // The keys are worked out from the stored registrations and are not stored.
        var keys = new List<IdentityKey>();
        foreach (var device in _devices)
        {
            var pin = Convert.FromBase64String(device.Key);
            foreach (var role in new[] { RegistrationRole.Low, RegistrationRole.High })
            {
                if (device.For(role) is { } registration &&
                    AdvertisingIdentity.DeriveKey(await IdentityFor(registration, role).ConfigureAwait(false), pin) is { } key)
                {
                    keys.Add(AdvertisingIdentity.ScannerKey(pin, TierOf(role), key));
                }
            }
        }

        _scanner.IdentityKeys = keys;

        Publish(new NoiseCredentials([.. _devices.Select(d => new RegisteredDevice(d.Id, d.Name, StateOf(d.Low), StateOf(d.High)))]));
    }

    private static NoiseCredentialState StateOf(StoredRegistration? registration)
        => registration is null
            ? NoiseCredentialState.Unregistered
            : new NoiseCredentialState(true, CredentialOriginStorage.Parse(registration.Origin));

    /// <summary>The identity this app uses with a device in a role: the provisioned one if the registration has it.</summary>
    private async Task<LinkIdentity> IdentityFor(StoredRegistration registration, RegistrationRole role)
        => registration.Identity is { } provisioned
            ? new LinkIdentity(Convert.FromBase64String(provisioned))
            : await GetIdentity(role).ConfigureAwait(false);

    private async Task<byte[]?> LoadCert(RegistrationRole role)
    {
        var stored = await _registrationStore.GetAsync(CertKey(role)).ConfigureAwait(false);
        if (stored is null)
        {
            return null;
        }

        try
        {
            var blob = Convert.FromBase64String(stored);
            return ClientEndorsement.IsCertBlob(blob) ? blob : null;
        }
        catch (FormatException)
        {
            return null;
        }
    }

    private void ExportPublicKeyFile(RegistrationRole role, LinkIdentity identity)
    {
        try
        {
            var path = Path.Combine(_dataFolder.Path, $"noise-{RoleKey(role)}-pub.hex");
            File.WriteAllText(path, Convert.ToHexString(identity.StaticPublicKey) + Environment.NewLine);
        }
        catch (Exception ex)
        {
            _logger.Here().LogDebug(ex, "Could not export {Role} Noise public key file.", role);
        }
    }

    private async Task TryImportCertFile(RegistrationRole role, LinkIdentity identity)
    {
        var path = Path.Combine(_dataFolder.Path, $"noise-{RoleKey(role)}.cert");
        if (!File.Exists(path))
        {
            return;
        }

        try
        {
            var blob = ReadCertFile(path);
            if (blob is null ||
                !ClientEndorsement.IsCertBlob(blob) ||
                !blob.AsSpan(1, ClientEndorsement.SubjectLength).SequenceEqual(identity.StaticPublicKey))
            {
                _logger.Here().LogWarning("Ignoring endorsement file {Path}: not a v1 blob for this identity.", path);
                return;
            }

            await _registrationStore.SetAsync(CertKey(role), Convert.ToBase64String(blob)).ConfigureAwait(false);
            _logger.Here().LogInformation("Imported endorsement for {Role} from {Path}.", role, path);
        }
        catch (Exception ex)
        {
            _logger.Here().LogWarning(ex, "Failed to import endorsement from {Path}.", path);
        }
    }

    private static byte[]? ReadCertFile(string path)
    {
        var bytes = File.ReadAllBytes(path);
        if (bytes.Length == ClientEndorsement.BlobLength)
        {
            return bytes;
        }

        var text = File.ReadAllText(path).Trim();
        if (text.Length == ClientEndorsement.BlobLength * 2)
        {
            try
            {
                return Convert.FromHexString(text);
            }
            catch (FormatException)
            {
                return null;
            }
        }

        return null;
    }

    private async Task<LinkIdentity> GetIdentity(RegistrationRole role)
    {
        if (_identities.TryGetValue(role, out var cached))
        {
            return cached;
        }

        var stored = await _registrationStore.GetAsync(IdentityKey(role)).ConfigureAwait(false);
        if (stored is not null)
        {
            var restored = new LinkIdentity(Convert.FromBase64String(stored));
            _identities[role] = restored;
            return restored;
        }

        var identity = LinkIdentity.Generate();
        await _registrationStore.SetAsync(IdentityKey(role), Convert.ToBase64String(identity.StaticPrivateKey)).ConfigureAwait(false);
        _identities[role] = identity;
        _logger.Here().LogInformation("Generated {Role} app link identity {Key}.", role, Convert.ToHexString(identity.StaticPublicKey));
        return identity;
    }
}
