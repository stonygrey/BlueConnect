// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Runtime.InteropServices;

namespace Zaffre.Cli;

/// <summary>
/// Control-C (SIGINT) and SIGTERM. The first of either cancels <see
/// cref="Token"/>, which every command takes, and sets <see cref="ExitCode"/>.
/// The process is not ended, so that <see cref="Commands.Guard"/> disposes the
/// services, which closes an open session. A second signal ends the process
/// at once, for a command that does not stop.
/// </summary>
internal static class Termination
{
    private static readonly CancellationTokenSource Source = new();

    private static int _exitCode;

    /// <summary>Cancelled by the first SIGINT or SIGTERM.</summary>
    public static CancellationToken Token => Source.Token;

    /// <summary>
    /// The exit code of the signal that arrived: <see
    /// cref="Commands.Interrupted"/> or <see cref="Commands.Terminated"/>.
    /// Null when none has.
    /// </summary>
    public static int? ExitCode => Volatile.Read(ref _exitCode) is var code and not 0 ? code : null;

    /// <summary>
    /// Registers the two handlers. <see cref="PosixSignalRegistration"/>
    /// reports a signal only to a callback.
    /// </summary>
    public static IDisposable Listen()
    {
        var interrupt = PosixSignalRegistration.Create(PosixSignal.SIGINT, context => Handle(context, Commands.Interrupted));
        var terminate = PosixSignalRegistration.Create(PosixSignal.SIGTERM, context => Handle(context, Commands.Terminated));
        return new Registrations(interrupt, terminate);
    }

    private static void Handle(PosixSignalContext context, int exitCode)
    {
        // The exit code is set before the token is cancelled, so that the
        // command that the cancellation ends reads it.
        if (Interlocked.CompareExchange(ref _exitCode, exitCode, 0) == 0)
        {
            context.Cancel = true;
            Source.Cancel();
        }
    }

    private sealed class Registrations(params IDisposable[] items) : IDisposable
    {
        public void Dispose()
        {
            foreach (var item in items)
            {
                item.Dispose();
            }
        }
    }
}
