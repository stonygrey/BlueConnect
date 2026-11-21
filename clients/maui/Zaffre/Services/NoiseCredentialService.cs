// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Text.Json;
using System.Text.Json.Serialization;

using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Secure;
using StonyGrey.BlueConnect.Verdigris;

using StonyGrey.Shared.Services;

using Zaffre.Services.Abstractions;

namespace Zaffre.Services;

/// <summary>One role's pairing with a device, as stored.</summary>
internal sealed class StoredPairing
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

/// <summary>A paired device, as stored.</summary>
internal sealed class StoredDevice
{
    /// <summary>The scanner's id for the device (<see cref="AdvertisingIdentity.DeviceId"/>).</summary>
    public string Id { get; set; } = string.Empty;

    /// <summary>The device's public key, in base64. It is the pin for both roles.</summary>
    public string Key { get; set; } = string.Empty;

    public string? Name { get; set; }

    public StoredPairing? Low { get; set; }

    public StoredPairing? High { get; set; }

    public StoredPairing? For(PairingRole role) => role == PairingRole.High ? High : Low;

    public void Set(PairingRole role, StoredPairing? pairing)
    {
        if (role == PairingRole.High)
        {
            High = pairing;
        }
        else
        {
            Low = pairing;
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
    private readonly BlueConnectOptions _options;
    private readonly ILogger<NoiseCredentialService> _logger;
    private readonly Dictionary<PairingRole, LinkIdentity> _identities = [];
    private readonly object _initLock = new();
    private Task? _initialized;

    /// <summary>The paired devices. Replaced as a whole, so readers need no lock.</summary>
    private volatile IReadOnlyList<StoredDevice> _devices = [];

    /// <summary>
    /// How recently a device must have advertised to be connected to
    /// without waiting for it to advertise again.
    /// </summary>
    private static readonly TimeSpan SeenWithin = TimeSpan.FromSeconds(5);

    private const int FindTimeoutSeconds = 5;

    /// <summary>All pairings, as one JSON document.</summary>
    private const string DevicesKey = "zaffre.pairings";

    public NoiseCredentialService(IScanner scanner, IOptions<BlueConnectOptions> options, ILogger<NoiseCredentialService> logger)
        : base(new NoiseCredentials([]))
    {
        _scanner = scanner;
        _options = options.Value;
        _logger = logger;
    }

    private static string IdentityKey(PairingRole role) => $"zaffre.link.identity.{RoleKey(role)}";

    private static string CertKey(PairingRole role) => $"zaffre.link.cert.{RoleKey(role)}";

    private static string RoleKey(PairingRole role) => role == PairingRole.High ? "high" : "low";

    private static Tier TierOf(PairingRole role) => role == PairingRole.High ? Tier.High : Tier.Low;

    /// <summary>Loads the identities and the pairings. Runs once, however many callers ask.</summary>
    public override Task InitializeAsync(CancellationToken cancellationToken = default)
    {
        lock (_initLock)
        {
            return _initialized ??= Initialize();
        }
    }

    private async Task Initialize()
    {
        foreach (var role in new[] { PairingRole.Low, PairingRole.High })
        {
            var identity = await GetIdentity(role).ConfigureAwait(false);
            ExportPublicKeyFile(role, identity);
            await TryImportCertFile(role, identity).ConfigureAwait(false);
            var cert = await LoadCert(role).ConfigureAwait(false);
            _logger.Here().LogInformation(
                "ZAFFRE-NOISE-PUB: {Role} {Key} cert={Cert}.",
                role, Convert.ToHexString(identity.StaticPublicKey),
                cert is null ? "none" : $"{cert.Length}B");

            // Pairings were once stored per role, one device for the whole
            // app. Those records are not carried over.
            PairingStore.Remove($"zaffre.pair.device.key.{RoleKey(role)}");
            PairingStore.Remove($"zaffre.pair.device.name.{RoleKey(role)}");
            PairingStore.Remove($"zaffre.pair.origin.{RoleKey(role)}");
        }

        var stored = await PairingStore.GetAsync(DevicesKey).ConfigureAwait(false);
        if (stored is not null)
        {
            try
            {
                _devices = JsonSerializer.Deserialize(stored, StoredDeviceContext.Default.ListStoredDevice) ?? [];
            }
            catch (JsonException ex)
            {
                _logger.Here().LogWarning(ex, "The stored pairings could not be read and are ignored.");
            }
        }

        await PublishState().ConfigureAwait(false);
    }

    public async Task<StonyGrey.BlueConnect.Secure.LinkSecurity> GetLinkSecurity(string deviceId, PairingRole role, CancellationToken cancellationToken = default)
    {
        await InitializeAsync(cancellationToken).ConfigureAwait(false);

        var device = _devices.FirstOrDefault(d => d.Id == deviceId);
        if (device?.For(role) is not { } pairing)
        {
            return new StonyGrey.BlueConnect.Secure.LinkSecurity(
                await GetIdentity(role).ConfigureAwait(false),
                PinnedPeerKey: null,
                await LoadCert(role).ConfigureAwait(false));
        }

        // An endorsement is bound to the app's own identity, so it is not
        // sent with a provisioned one.
        return new StonyGrey.BlueConnect.Secure.LinkSecurity(
            await IdentityFor(pairing, role).ConfigureAwait(false),
            Convert.FromBase64String(device.Key),
            pairing.Identity is null ? await LoadCert(role).ConfigureAwait(false) : null);
    }

    public async Task<byte[]> GetStaticPublicKey(PairingRole role, CancellationToken cancellationToken = default)
    {
        var identity = await GetIdentity(role).ConfigureAwait(false);
        return identity.StaticPublicKey;
    }

    public async Task InstallEndorsement(PairingRole role, byte[] blob)
    {
        ThrowIfDisposed();
        ArgumentNullException.ThrowIfNull(blob);

        var identity = await GetIdentity(role).ConfigureAwait(false);
        if (!ClientEndorsement.IsCertBlob(blob) ||
            !blob.AsSpan(1, ClientEndorsement.SubjectLength).SequenceEqual(identity.StaticPublicKey))
        {
            throw new ArgumentException("Endorsement is not a v1 blob for this role's Noise static.");
        }

        await PairingStore.SetAsync(CertKey(role), Convert.ToBase64String(blob)).ConfigureAwait(false);
        _logger.Here().LogInformation("Installed endorsement for {Role} ({Len} B).", role, blob.Length);
    }

    public async Task<string> Pair(IAdvertisement advertisement, PairingRole role, Action? waitingForButton = null, CancellationToken cancellationToken = default)
    {
        ThrowIfDisposed();
        await InitializeAsync(cancellationToken).ConfigureAwait(false);

        await Gate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            // Accept-any security: trust here is established by the button
            // press on the device, not by a pre-known key.
            var security = new StonyGrey.BlueConnect.Secure.LinkSecurity(
                await GetIdentity(role).ConfigureAwait(false),
                PinnedPeerKey: null,
                await LoadCert(role).ConfigureAwait(false));

            await using var verdigris = _scanner.CreateVerdigrisPeripheral(advertisement, _options, _logger, security);
            await verdigris.Peripheral.Connect(cancellationToken).ConfigureAwait(false);
            waitingForButton?.Invoke();
            var deviceKey = await verdigris.Pair(
                role == PairingRole.High
                    ? StonyGrey.BlueConnect.Verdigris.Protocol.Privilege.High
                    : StonyGrey.BlueConnect.Verdigris.Protocol.Privilege.Low,
                cancellationToken).ConfigureAwait(false);

            // The device is known by the name it advertised. A device that
            // advertised none keeps the name the app already has for it.
            var deviceName = advertisement.LocalName == BlueConnectConstants.AnonymousDeviceName ? null : advertisement.LocalName;

            await verdigris.Peripheral.Disconnect(cancellationToken).ConfigureAwait(false);

            var id = await Store(deviceKey, deviceName, role, new StoredPairing
            {
                Origin = CredentialOriginStorage.Format(CredentialOrigin.Paired),
            }).ConfigureAwait(false);
            _logger.Here().LogInformation("Paired ({Role}) with '{Device}' ({Id}).", role, deviceName, id);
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
            if (_devices.FirstOrDefault(d => d.Id == deviceId) is not { } device || device.Name == name)
            {
                return;
            }

            device.Name = name;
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
            throw new BleTransportException(
                _devices.FirstOrDefault(d => d.Id == deviceId) is { } paired
                    ? $"{BlueConnectConstants.DisplayName(paired.Name)} is not advertising to this app. It may be out of range, or it may have been reset. To pair again, unpair on the Noise tab first."
                    : "The device is no longer advertising.",
                ex);
        }
    }

    public async Task Unpair(string deviceId, PairingRole role, CancellationToken cancellationToken = default)
    {
        ThrowIfDisposed();
        await InitializeAsync(cancellationToken).ConfigureAwait(false);

        await Gate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            if (_devices.FirstOrDefault(d => d.Id == deviceId) is not { } device || device.For(role) is not { } pairing)
            {
                throw new InvalidOperationException("Not paired.");
            }

            try
            {
                var security = await GetLinkSecurity(deviceId, role, cancellationToken).ConfigureAwait(false);
                var advertisement = await FindDevice(deviceId, cancellationToken).ConfigureAwait(false);
                await using var verdigris = _scanner.CreateVerdigrisPeripheral(advertisement, _options, _logger, security);
                await verdigris.Peripheral.Connect(cancellationToken).ConfigureAwait(false);
                await verdigris.Unpair(cancellationToken).ConfigureAwait(false);
                await verdigris.Peripheral.Disconnect(cancellationToken).ConfigureAwait(false);
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                // Still clear the local pairing; the device can be cleared with its
                // button (hold Button 3 for 5 s) or lib/device clear.
                _logger.Here().LogWarning(ex, "Device-side unpair ({Role}) failed; clearing the local pairing anyway.", role);
            }

            // A provisioned credential carries its own private key, which is
            // stored in the pairing. Removing the pairing discards the key, and
            // the app loses the tier until the QR is scanned again.
            if (pairing.Identity is not null)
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

        await Gate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            const PairingRole role = PairingRole.Low;
            var identity = await GetIdentity(role).ConfigureAwait(false);

            // The enrollment key is the session's identity for this one call;
            // the device's key from the card is the pin, so the session runs
            // IK and the device is authenticated before Enroll is sent.
            var enrollment = new StonyGrey.BlueConnect.Secure.LinkSecurity(new LinkIdentity(payload.EnrollmentPrivateKey), PinnedPeerKey: payload.DevicePublicKey);

            await using var verdigris = _scanner.CreateVerdigrisPeripheral(advertisement, _options, _logger, enrollment);
            await verdigris.Peripheral.Connect(cancellationToken).ConfigureAwait(false);
            await verdigris.Enroll(identity.StaticPublicKey, cancellationToken).ConfigureAwait(false);
            await verdigris.Peripheral.Disconnect(cancellationToken).ConfigureAwait(false);

            var name = payload.DeviceName is { Length: > 0 } ? payload.DeviceName : advertisement.LocalName;
            var id = await Store(payload.DevicePublicKey, name, role, new StoredPairing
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

    public async Task<string> StorePayload(PairingRole role, NoiseQrPayload payload)
    {
        ThrowIfDisposed();
        await InitializeAsync().ConfigureAwait(false);

        await Gate.WaitAsync().ConfigureAwait(false);
        try
        {
            var identity = new LinkIdentity(payload.AppPrivateKey);
            var id = await Store(payload.DevicePublicKey, payload.DeviceName is { Length: > 0 } ? payload.DeviceName : null, role, new StoredPairing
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
    /// Records a role's pairing with the device that has this public key,
    /// adding the device if the app was not paired with it. A null name
    /// keeps the name the device already has. Returns the device's id.
    /// </summary>
    private async Task<string> Store(byte[] deviceKey, string? name, PairingRole role, StoredPairing pairing)
    {
        var id = AdvertisingIdentity.DeviceId(deviceKey);
        var device = _devices.FirstOrDefault(d => d.Id == id);
        if (device is null)
        {
            device = new StoredDevice { Id = id, Key = Convert.ToBase64String(deviceKey) };
            _devices = [.. _devices, device];
        }

        device.Name = name ?? device.Name;
        device.Set(role, pairing);
        await Save().ConfigureAwait(false);
        return id;
    }

    private async Task Save()
    {
        await PairingStore
            .SetAsync(DevicesKey, JsonSerializer.Serialize(_devices.ToList(), StoredDeviceContext.Default.ListStoredDevice))
            .ConfigureAwait(false);
        await PublishState().ConfigureAwait(false);
    }

    private async Task PublishState()
    {
        // The scanner is given the token keys before the publish, so that it
        // lists each paired device under its id by the time subscribers look.
        // The keys are worked out from the stored pairings and are not stored.
        var keys = new List<IdentityKey>();
        foreach (var device in _devices)
        {
            var pin = Convert.FromBase64String(device.Key);
            foreach (var role in new[] { PairingRole.Low, PairingRole.High })
            {
                if (device.For(role) is { } pairing &&
                    AdvertisingIdentity.DeriveKey(await IdentityFor(pairing, role).ConfigureAwait(false), pin) is { } key)
                {
                    keys.Add(AdvertisingIdentity.ScannerKey(pin, TierOf(role), key));
                }
            }
        }

        _scanner.IdentityKeys = keys;

        Publish(new NoiseCredentials([.. _devices.Select(d => new PairedDevice(d.Id, d.Name, StateOf(d.Low), StateOf(d.High)))]));
    }

    private static NoiseCredentialState StateOf(StoredPairing? pairing)
        => pairing is null
            ? NoiseCredentialState.Unpaired
            : new NoiseCredentialState(true, CredentialOriginStorage.Parse(pairing.Origin));

    /// <summary>The identity this app uses with a device in a role: the provisioned one if the pairing has it.</summary>
    private async Task<LinkIdentity> IdentityFor(StoredPairing pairing, PairingRole role)
        => pairing.Identity is { } provisioned
            ? new LinkIdentity(Convert.FromBase64String(provisioned))
            : await GetIdentity(role).ConfigureAwait(false);

    private static async Task<byte[]?> LoadCert(PairingRole role)
    {
        var stored = await PairingStore.GetAsync(CertKey(role)).ConfigureAwait(false);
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

    private void ExportPublicKeyFile(PairingRole role, LinkIdentity identity)
    {
        try
        {
            var path = Path.Combine(FileSystem.AppDataDirectory, $"noise-{RoleKey(role)}-pub.hex");
            File.WriteAllText(path, Convert.ToHexString(identity.StaticPublicKey) + Environment.NewLine);
        }
        catch (Exception ex)
        {
            _logger.Here().LogDebug(ex, "Could not export {Role} Noise public key file.", role);
        }
    }

    private async Task TryImportCertFile(PairingRole role, LinkIdentity identity)
    {
        var path = Path.Combine(FileSystem.AppDataDirectory, $"noise-{RoleKey(role)}.cert");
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

            await PairingStore.SetAsync(CertKey(role), Convert.ToBase64String(blob)).ConfigureAwait(false);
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

    private async Task<LinkIdentity> GetIdentity(PairingRole role)
    {
        if (_identities.TryGetValue(role, out var cached))
        {
            return cached;
        }

        var stored = await PairingStore.GetAsync(IdentityKey(role)).ConfigureAwait(false);
        if (stored is not null)
        {
            var restored = new LinkIdentity(Convert.FromBase64String(stored));
            _identities[role] = restored;
            return restored;
        }

        var identity = LinkIdentity.Generate();
        await PairingStore.SetAsync(IdentityKey(role), Convert.ToBase64String(identity.StaticPrivateKey)).ConfigureAwait(false);
        _identities[role] = identity;
        _logger.Here().LogInformation("Generated {Role} app link identity {Key}.", role, Convert.ToHexString(identity.StaticPublicKey));
        return identity;
    }
}
