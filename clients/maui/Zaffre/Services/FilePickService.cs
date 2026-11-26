// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using Zaffre.Services.Abstractions;

namespace Zaffre.Services;

public sealed class FilePickService : IFilePickService
{
    public async Task<PickedFile?> Pick(CancellationToken cancellationToken = default)
    {
        // The picker is a platform view, which is shown from the main thread.
        var result = await MainThread.InvokeOnMainThreadAsync(() => FilePicker.Default.PickAsync()).ConfigureAwait(false);
        if (result is null)
        {
            return null;
        }

        await using var stream = await result.OpenReadAsync().ConfigureAwait(false);
        using var buffer = new MemoryStream();
        await stream.CopyToAsync(buffer, cancellationToken).ConfigureAwait(false);
        return new PickedFile(result.FileName, buffer.ToArray());
    }
}
