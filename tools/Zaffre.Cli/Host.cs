// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

using StonyGrey.BlueConnect.Abstractions;

using Zaffre.Services;
using Zaffre.Services.Abstractions;
using Zaffre.Trace;

namespace Zaffre.Cli;

/// <summary>
/// The services of one run of the tool: the platform's scanner, the store
/// file, and the services of Zaffre.Core.
/// </summary>
internal static class Host
{
    /// <summary>
    /// The tool's data folder: <c>~/Library/Application Support/zaffre-cli</c> on
    /// macOS and <c>%APPDATA%\zaffre-cli</c> on Windows.
    /// </summary>
    public static string DataPath { get; } =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "zaffre-cli");

    public static ServiceProvider Build()
    {
        var services = new ServiceCollection();

        // The link code logs its traffic, and LinkLog is the one provider
        // the log has. The plaintext lines are always on, so that a line of
        // a shell can start a trace in a session an earlier line opened.
        services.AddSingleton<LinkLog>();
        services.AddSingleton<ILoggerProvider>(provider => provider.GetRequiredService<LinkLog>());
        services.AddSingleton(Printed.Instance);
        services.AddSingleton<Tracer>();
        services.AddLogging();
        services.AddSingleton(Options.Create(new BlueConnectOptions()));
#if MACOS
        services.AddSingleton<IScanner, StonyGrey.BlueConnect.CoreBluetooth.Scanner>();
#elif WINDOWS
        services.AddSingleton<IScanner, StonyGrey.BlueConnect.WinRT.Scanner>();
#endif
        services.AddSingleton(new DataFolder(DataPath));
        services.AddSingleton<IDeviceRegistrationStore, FileDeviceRegistrationStore>();
        services.AddSingleton<ISessionService, SessionService>();
        services.AddSingleton<INoiseCredentialService, NoiseCredentialService>();
        services.AddSingleton<ICommandService, CommandService>();
        services.AddSingleton<IDiagnosticsService, DiagnosticsService>();
        services.AddSingleton<IFirmwareUpdateService, FirmwareUpdateService>();
        services.AddSingleton<IManagementService, ManagementService>();
        return services.BuildServiceProvider();
    }
}
