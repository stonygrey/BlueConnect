// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Reactive.Subjects;

using Microsoft.Extensions.Logging;

using StonyGrey.BlueConnect.Core;

namespace Zaffre.Trace;

/// <summary>
/// The <c>_BLE_IO</c> lines that the link code logs, as they are logged.
/// The link code writes them to an <see cref="ILogger"/>, so this class is a
/// logger provider. It parses each line, gives it the time it was logged,
/// and publishes it. It drops every other log line, and it formats no line
/// while it has no subscriber.
/// </summary>
public sealed class LinkLog : ILoggerProvider, IObservable<IoLine>
{
    private readonly Subject<IoLine> _lines = new();
    private readonly Lock _gate = new();

    public ILogger CreateLogger(string categoryName) => new Logger(this);

    public IDisposable Subscribe(IObserver<IoLine> observer) => _lines.Subscribe(observer);

    public void Dispose() => _lines.Dispose();

    private sealed class Logger(LinkLog log) : ILogger
    {
        public IDisposable? BeginScope<TState>(TState state)
            where TState : notnull => null;

        /// <summary><see cref="IoLog"/> lines are logged at <see cref="LogLevel.Information"/>.</summary>
        public bool IsEnabled(LogLevel logLevel) => logLevel == LogLevel.Information && log._lines.HasObservers;

        public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception, Func<TState, Exception?, string> formatter)
        {
            if (!IsEnabled(logLevel))
            {
                return;
            }

            var time = DateTimeOffset.Now;
            if (IoLine.TryParse(formatter(state, exception), time) is { } line)
            {
                // A read and a write are logged on different threads, and a
                // subject takes one value at a time.
                lock (log._gate)
                {
                    log._lines.OnNext(line);
                }
            }
        }
    }
}
