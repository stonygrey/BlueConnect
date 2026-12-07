// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Reactive.Disposables;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Secure;

using Zaffre.Services.Abstractions;

namespace Zaffre.Core.Tests;

/// <summary>
/// An <see cref="INoiseCredentialService"/> with no store. <see
/// cref="GetLinkSecurity"/> returns what <see cref="LinkSecurity"/> returns,
/// which a test sets to throw or to wait. The members that register, unregister, and
/// store are not supported.
/// </summary>
internal sealed class FakeCredentials : INoiseCredentialService
{
    /// <summary>What <see cref="GetLinkSecurity"/> calls. The default returns a new identity with no pin.</summary>
    public Func<CancellationToken, Task<LinkSecurity>> LinkSecurity { get; set; }
        = _ => Task.FromResult(new LinkSecurity(LinkIdentity.Generate(), PinnedPeerKey: null));

    public NoiseCredentials State { get; } = new([]);

    public Task InitializeAsync(CancellationToken cancellationToken = default) => Task.CompletedTask;

    public Task<LinkSecurity> GetLinkSecurity(string deviceId, RegistrationRole role, CancellationToken cancellationToken = default)
        => LinkSecurity(cancellationToken);

    public Task<IAdvertisement> FindDevice(string deviceId, CancellationToken cancellationToken = default)
        => Task.FromResult<IAdvertisement>(new FakeAdvertisement(deviceId));

    public Task<string> Register(IAdvertisement advertisement, RegistrationRole role, Action? waitingForButton = null, CancellationToken cancellationToken = default)
        => throw new NotSupportedException();

    public Task<bool> Unregister(string deviceId, RegistrationRole role, CancellationToken cancellationToken = default)
        => throw new NotSupportedException();

    public Task RememberDeviceName(string deviceId, string name) => throw new NotSupportedException();

    public Task<string> StorePayload(RegistrationRole role, NoiseQrPayload payload) => throw new NotSupportedException();

    public Task<string> Enroll(IAdvertisement advertisement, NoiseEnrollmentPayload payload, CancellationToken cancellationToken = default)
        => throw new NotSupportedException();

    public Task InstallEndorsement(RegistrationRole role, byte[] blob) => throw new NotSupportedException();

    public Task<byte[]> GetStaticPublicKey(RegistrationRole role, CancellationToken cancellationToken = default)
        => throw new NotSupportedException();

    public IDisposable Subscribe(IObserver<NoiseCredentials> observer)
    {
        observer.OnNext(State);
        return Disposable.Empty;
    }

    public void Dispose()
    {
    }

    public ValueTask DisposeAsync() => ValueTask.CompletedTask;
}
