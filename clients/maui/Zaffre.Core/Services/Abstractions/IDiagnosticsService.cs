// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Collections.Immutable;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.Shared.Services.Abstractions;

namespace Zaffre.Services.Abstractions;

/// <summary>How one cycle of the connection test ended.</summary>
public enum SoakResult
{
    /// <summary>The connection was made and MCUmgr's os echo returned the text it was sent.</summary>
    Passed,

    /// <summary>The cycle threw outside the command: while it read the registration or connected.</summary>
    ConnectionFailed,

    /// <summary>The connection was made and MCUmgr's os echo failed or returned other text.</summary>
    CommandFailed,
}

/// <summary>
/// One finished cycle of the connection test. <paramref name="Cycle"/>
/// counts from 1. <paramref name="ConnectTime"/> is null for a cycle that
/// failed before its connection was made.
/// </summary>
public readonly record struct SoakSample(int Cycle, DateTime Started, TimeSpan? ConnectTime, SoakResult Result);

/// <summary>
/// Cumulative test results
/// </summary>
public record struct ConnectionTestState(
    string DeviceName = "",
    TimeSpan MinConnectTime = default,
    TimeSpan MaxConnectTime = default,
    TimeSpan AverageConnectTime = default,
    TimeSpan ElapsedTime = default,
    DateTime StartTime = default,
    int TestCount = 0,
    int ConnectionFailures = 0,
    int CommandFailures = 0,
    bool IsRunning = false)
{
    private readonly ImmutableList<SoakSample>? _samples;

    /// <summary>
    /// The finished cycles of the run, oldest first. The soak page draws its
    /// graph from them and <c>SoakCsv</c> writes them to a file. A cycle
    /// that Stop interrupted is in <see cref="TestCount"/> and has no
    /// sample. The list is not capped: a sample is 32 bytes, so a run of a
    /// week at one cycle every 4 seconds holds about 150,000 of them.
    /// </summary>
    public ImmutableList<SoakSample> Samples
    {
        // A state made with new ConnectionTestState() has a null field,
        // because a struct's parameterless constructor runs no initializer.
        readonly get => _samples ?? ImmutableList<SoakSample>.Empty;
        init => _samples = value;
    }
}

public interface IDiagnosticsService : IObservableService<ConnectionTestState>
{
    Task StartConnectTest(IAdvertisement ad, CancellationToken cancellationToken = default);
    Task StopConnectTest(CancellationToken cancellationToken = default);
}
