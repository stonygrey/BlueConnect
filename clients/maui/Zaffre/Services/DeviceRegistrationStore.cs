// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using Zaffre.Services.Abstractions;

namespace Zaffre.Services;

/// <summary>
/// Stores identities and pins in the platform's store. iOS uses the Keychain and Android uses
/// EncryptedSharedPreferences. Mac Catalyst uses Preferences, because the
/// Keychain there needs a provisioning profile that a local build does not
/// have.
///
/// On iOS every item is stored "after first unlock, this device only". The MAUI
/// default lets Keychain items travel in a backup or a phone-to-phone transfer,
/// which would give a registered identity to a new phone without the registration
/// ceremony. Items written before this rule are saved again with it when first
/// read.
/// </summary>
public sealed class DeviceRegistrationStore : IDeviceRegistrationStore
{
#if IOS && !MACCATALYST
    /// <summary>Preferences flag per key: the Keychain item already carries the this-device-only rule.</summary>
    private const string LocalOnlyFlagPrefix = "zaffre.keychain.local.";

    static DeviceRegistrationStore()
        => SecureStorage.DefaultAccessible = Security.SecAccessible.AfterFirstUnlockThisDeviceOnly;
#endif

    public async Task<string?> GetAsync(string key)
    {
#if MACCATALYST
        return await Task.FromResult(Preferences.Default.Get<string?>(key, null)).ConfigureAwait(false);
#else
        var value = await SecureStorage.Default.GetAsync(key).ConfigureAwait(false);
#if IOS
        if (value is not null && !Preferences.Default.Get(LocalOnlyFlagPrefix + key, false))
        {
            // SetAsync removes the existing record and adds a new one with
            // the current DefaultAccessible, which converts a migratable item.
            await SecureStorage.Default.SetAsync(key, value).ConfigureAwait(false);
            Preferences.Default.Set(LocalOnlyFlagPrefix + key, true);
#if DEBUG
            Console.WriteLine($"ZAFFRE-KEYCHAIN: re-saved '{key}' as this-device-only");
#endif
        }
#endif
        return value;
#endif
    }

    public async Task SetAsync(string key, string value)
    {
#if MACCATALYST
        Preferences.Default.Set(key, value);
        await Task.CompletedTask.ConfigureAwait(false);
#else
        await SecureStorage.Default.SetAsync(key, value).ConfigureAwait(false);
#if IOS
        Preferences.Default.Set(LocalOnlyFlagPrefix + key, true);
#endif
#endif
    }

    public void Remove(string key)
    {
#if MACCATALYST
        Preferences.Default.Remove(key);
#else
        SecureStorage.Default.Remove(key);
#if IOS
        Preferences.Default.Remove(LocalOnlyFlagPrefix + key);
#endif
#endif
    }
}
