// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using Microsoft.Maui.ApplicationModel.DataTransfer;

using Zaffre.Services.Abstractions;

namespace Zaffre.Services;

public sealed class FileShareService : IFileShareService
{
    public async Task Share(string name, byte[] data, CancellationToken cancellationToken = default)
    {
        var path = Path.Combine(FileSystem.CacheDirectory, name);
        await File.WriteAllBytesAsync(path, data, cancellationToken).ConfigureAwait(false);

        // The share sheet is a platform view, which is shown from the main thread.
        await MainThread.InvokeOnMainThreadAsync(
            () => Microsoft.Maui.ApplicationModel.DataTransfer.Share.Default.RequestAsync(new ShareFileRequest(name, new ShareFile(path)))).ConfigureAwait(false);
    }
}
