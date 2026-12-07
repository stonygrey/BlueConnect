// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using Zaffre.Cli;

#if MACOS
// The macOS build calls CoreBluetooth, and .NET's bindings to Apple's
// frameworks are set up by this call. The program starts no application run
// loop, so macOS opens no window and shows no Dock icon for it.
AppKit.NSApplication.Init();

// Init installs a synchronization context that runs each continuation on the
// main run loop. This program has no run loop, so a continuation posted to
// it would never run.
SynchronizationContext.SetSynchronizationContext(null);

// The .NET runtime for macOS makes the application bundle the current
// directory. The shell's directory is put back, so that a relative path on
// the command line resolves against it.
if (Environment.GetEnvironmentVariable("PWD") is { } shellDirectory && Directory.Exists(shellDirectory))
{
    Directory.SetCurrentDirectory(shellDirectory);
}
#endif

// A trace file holds what the tool prints, so the copy of standard output and
// standard error is in place before anything is printed.
Printed.Instance.Install();

var parsed = Commands.Build().Parse(args);
using var signals = Termination.Listen();

// Help and the version are printed by the library, which also prints the
// usage for a command line with nothing on it.
if (parsed.Errors.Count > 0 && args.Length > 0 && !args.Any(a => a is "--help" or "-h" or "-?"))
{
    return await Commands.Run(parsed);
}

if (parsed.Errors.Count == 0)
{
    Commands.Select(parsed);
}

return await parsed.InvokeAsync(Commands.Invocation, Termination.Token);
