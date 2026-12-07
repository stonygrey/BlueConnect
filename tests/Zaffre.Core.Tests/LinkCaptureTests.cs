// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Text;

using Google.Protobuf;

using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Core;
using StonyGrey.BlueConnect.Link;
using StonyGrey.BlueConnect.Secure;

using Zaffre.Protocol;
using Zaffre.Services;
using Zaffre.Services.Abstractions;
using Zaffre.Trace;

using LinkRequest = StonyGrey.BlueConnect.Link.Protocol.Request;
using LinkResponse = StonyGrey.BlueConnect.Link.Protocol.Response;

namespace Zaffre.Core.Tests;

/// <summary>
/// <see cref="LinkCapture"/>, fed through a logger of <see cref="LinkLog"/>
/// as the link code feeds it. A numbered line is a <c>message</c> line whose
/// frame starts with its number in four bytes, so that a test can read from
/// the export which lines were kept.
/// </summary>
public sealed class LinkCaptureTests : IDisposable
{
    /// <summary>The frame length of a numbered line in the capacity tests. Its line is 4,087 bytes of text.</summary>
    private const int LongFrame = 2000;

    private readonly LinkLog _log = new();
    private readonly BlueConnectOptions _options = new();
    private readonly LinkCapture _capture;
    private readonly ILogger _logger;

    public LinkCaptureTests()
    {
        _capture = new LinkCapture(_log, Options.Create(_options));
        _logger = _log.CreateLogger("link");
    }

    public void Dispose()
    {
        _capture.Dispose();
        _log.Dispose();
    }

    private void LogNumbered(int number, int frameLength = 4)
    {
        var frame = new byte[frameLength];
        BitConverter.TryWriteBytes(frame, number);
        _logger.LogInformation("{Line}", IoLog.Message("write", 0x02, frame));
    }

    /// <summary>The export, as one parsed line for each line of text. A line that does not parse fails the test.</summary>
    private List<IoLine> Exported()
    {
        var text = Encoding.UTF8.GetString(_capture.Export());
        if (text.Length == 0)
        {
            return [];
        }

        Assert.EndsWith("\n", text);
        return [.. text[..^1].Split('\n').Select(line => Assert.IsType<IoLine>(IoLine.TryParse(line)))];
    }

    private List<int> ExportedNumbers() => [.. Exported().Select(line => BitConverter.ToInt32(line.Bytes))];

    /// <summary>The device answers every request with a temperature of 21.5 °C.</summary>
    private static byte[] Answer(byte[] request)
    {
        var head = new LinkResponse { Id = LinkRequest.Parser.ParseFrom(request).Id };
        var result = new Response { Temperature = new TemperatureResponse { Celsius = 21.5 } };
        return [.. head.ToByteArray(), .. result.ToByteArray()];
    }

    [Fact]
    public void The_switch_is_on_and_the_capacity_is_8_MB_until_they_are_set()
    {
        Assert.Equal(new LinkCaptureState(true, 8 * 1024 * 1024, 0, 0), _capture.State);
        Assert.True(_options.LogPlaintext);
        Assert.True(_logger.IsEnabled(LogLevel.Information));

        LogNumbered(1);

        Assert.Equal([1], ExportedNumbers());
    }

    [Fact]
    public void Nothing_is_kept_while_the_switch_is_off()
    {
        _capture.SetEnabled(false);
        Assert.False(_logger.IsEnabled(LogLevel.Information));

        LogNumbered(1);
        LogNumbered(2);

        Assert.Equal(new LinkCaptureState(false, 8 * 1024 * 1024, 0, 0), _capture.State);
        Assert.Empty(_capture.Export());
    }

    [Fact]
    public void Lines_are_kept_in_order_while_the_switch_is_on()
    {
        for (var number = 1; number <= 5; number++)
        {
            LogNumbered(number);
        }

        Assert.Equal([1, 2, 3, 4, 5], ExportedNumbers());
        Assert.Equal(5, _capture.State.Lines);
        Assert.Equal(_capture.Export().Length, _capture.State.Used);
    }

    [Fact]
    public void Turning_the_switch_off_keeps_the_lines_and_adds_no_more()
    {
        LogNumbered(1);
        _capture.SetEnabled(false);
        LogNumbered(2);

        Assert.Equal([1], ExportedNumbers());
        Assert.False(_capture.State.IsEnabled);
        Assert.False(_logger.IsEnabled(LogLevel.Information));

        _capture.SetEnabled(true);
        LogNumbered(3);

        Assert.Equal([1, 3], ExportedNumbers());
    }

    [Fact]
    public void The_oldest_whole_lines_are_dropped_at_capacity_and_the_total_never_exceeds_it()
    {
        const int Capacity = 2 * 1024 * 1024;
        const int Count = 700;
        var largest = 0;
        using var states = _capture.Subscribe(state => largest = Math.Max(largest, state.Used));
        _capture.SetCapacity(Capacity);

        for (var number = 1; number <= Count; number++)
        {
            LogNumbered(number, LongFrame);
        }

        // Every line is the same length, so the lines kept are the newest
        // ones that fit, and one more would not.
        var text = _capture.Export();
        var lineLength = text.Length / _capture.State.Lines;
        var kept = Capacity / lineLength;
        Assert.True(kept < Count);
        Assert.Equal(Enumerable.Range(Count - kept + 1, kept), ExportedNumbers());
        Assert.Equal(kept * lineLength, text.Length);
        Assert.Equal(text.Length, _capture.State.Used);
        Assert.InRange(largest, Capacity - lineLength + 1, Capacity);
    }

    [Fact]
    public void A_smaller_capacity_drops_the_oldest_lines_and_a_larger_one_drops_none()
    {
        const int Smaller = 2 * 1024 * 1024;
        const int Count = 700;
        for (var number = 1; number <= Count; number++)
        {
            LogNumbered(number, LongFrame);
        }

        Assert.Equal(Count, _capture.State.Lines);
        var lineLength = _capture.State.Used / Count;

        _capture.SetCapacity(Smaller);

        var kept = Smaller / lineLength;
        Assert.Equal(new LinkCaptureState(true, Smaller, kept * lineLength, kept), _capture.State);
        Assert.Equal(Enumerable.Range(Count - kept + 1, kept), ExportedNumbers());

        _capture.SetCapacity(32 * 1024 * 1024);

        Assert.Equal(new LinkCaptureState(true, 32 * 1024 * 1024, kept * lineLength, kept), _capture.State);
    }

    [Fact]
    public void Each_of_the_five_capacities_is_taken_and_any_other_is_refused()
    {
        Assert.Equal([2 * 1024 * 1024, 4 * 1024 * 1024, 8 * 1024 * 1024, 16 * 1024 * 1024, 32 * 1024 * 1024], LinkCaptureState.Capacities);
        foreach (var capacity in LinkCaptureState.Capacities)
        {
            _capture.SetCapacity(capacity);
            Assert.Equal(capacity, _capture.State.Capacity);
        }

        Assert.Throws<ArgumentOutOfRangeException>(() => _capture.SetCapacity(1024 * 1024));
        Assert.Throws<ArgumentOutOfRangeException>(() => _capture.SetCapacity(6 * 1024 * 1024));
        Assert.Equal(32 * 1024 * 1024, _capture.State.Capacity);
    }

    [Fact]
    public void Clear_empties_it()
    {
        LogNumbered(1);
        LogNumbered(2);

        _capture.Clear();

        Assert.Equal(new LinkCaptureState(true, 8 * 1024 * 1024, 0, 0), _capture.State);
        Assert.Empty(_capture.Export());

        LogNumbered(3);

        Assert.Equal([3], ExportedNumbers());
    }

    [Fact]
    public void Every_exported_line_parses_and_keeps_its_time()
    {
        var logged = new List<IoLine>();
        using var lines = _log.Subscribe(logged.Add);

        _logger.LogInformation("{Line}", IoLog.Plain("write", [0x08, 0x01]));
        _logger.LogInformation("{Line}", IoLog.Message("write", 0x02, [0x02, 0xAA, 0xBB]));
        _logger.LogInformation("{Line}", IoLog.Segment("write", 3, SegmentHeader.Start | SegmentHeader.End, [0x33, 0x02, 0xAA, 0xBB]));
        _logger.LogInformation("{Line}", IoLog.Segment("read", 4, SegmentHeader.Start, [0x41, 0x02]));
        _logger.LogInformation("The link is idle.");

        var exported = Exported();
        Assert.Equal(4, logged.Count);
        Assert.Equal(logged.Count, exported.Count);
        foreach (var (kept, line) in exported.Zip(logged))
        {
            Assert.NotNull(kept.Time);
            Assert.Equal(line.Time, kept.Time);
            Assert.Equal(line.Time!.Value.Offset, kept.Time!.Value.Offset);
            Assert.Equal(line.Kind, kept.Kind);
            Assert.Equal(line.Direction, kept.Direction);
            Assert.Equal(line.Bytes, kept.Bytes);
            Assert.Equal(line.Text, kept.Text);
        }
    }

    [Fact]
    public async Task Lines_logged_on_several_threads_are_all_kept_whole()
    {
        const int Threads = 8;
        const int Each = 500;

        await Task.WhenAll(Enumerable.Range(0, Threads).Select(thread => Task.Run(() =>
        {
            for (var i = 0; i < Each; i++)
            {
                LogNumbered((thread * Each) + i);
            }
        })));

        var numbers = ExportedNumbers();
        Assert.Equal(Enumerable.Range(0, Threads * Each), numbers.Order());
        Assert.Equal(new LinkCaptureState(true, 8 * 1024 * 1024, _capture.Export().Length, Threads * Each), _capture.State);
    }

    [Fact]
    public async Task A_session_opened_while_the_switch_is_on_has_its_plaintext_in_the_export()
    {
        var scanner = new FakeScanner { Answer = Answer };
        var security = new LinkSecurity(LinkIdentity.Generate(), PinnedPeerKey: null);

        await using (var session = scanner.CreateSecurePeripheral(new FakeAdvertisement("AEFFF50F7461F6BC"), _options, _logger, security))
        {
            await session.Peripheral.Connect();
            await session.Establish();
            await session.GetTemperature();
        }

        // The session ends with Close, which is in the export with the command.
        var exported = Exported();
        Assert.Equal(4, exported.Count(line => line.Kind == IoKind.Plain));

        var assembler = new TransmissionAssembler();
        var formatter = new TraceFormatter();
        var trace = exported
            .SelectMany(assembler.Add)
            .Concat(assembler.Flush())
            .SelectMany(t => formatter.Format(t, TraceView.Commands, TraceFormatter.DefaultNoteWidth))
            .Select(line => line.ToString())
            .ToList();
        Assert.Equal(4, trace.Count);
        Assert.EndsWith("-> get-temperature #1", trace[0]);
        Assert.Contains("<- get-temperature #1  celsius=21.5", trace[1]);
        Assert.EndsWith("-> close #2", trace[2]);
        Assert.Contains("<- close #2", trace[3]);
    }

    [Fact]
    public async Task A_session_opened_after_the_switch_is_turned_off_logs_no_plaintext()
    {
        var scanner = new FakeScanner { Answer = Answer };
        var security = new LinkSecurity(LinkIdentity.Generate(), PinnedPeerKey: null);
        var logged = new List<IoLine>();
        using var lines = _log.Subscribe(line =>
        {
            lock (logged)
            {
                logged.Add(line);
            }
        });
        _capture.SetEnabled(false);
        Assert.False(_options.LogPlaintext);

        await using (var session = scanner.CreateSecurePeripheral(new FakeAdvertisement("AEFFF50F7461F6BC"), _options, _logger, security))
        {
            await session.Peripheral.Connect();
            await session.Establish();
            await session.GetTemperature();
        }

        lock (logged)
        {
            Assert.Contains(logged, line => line.Kind == IoKind.Message);
            Assert.DoesNotContain(logged, line => line.Kind == IoKind.Plain);
        }

        Assert.Empty(_capture.Export());
    }
}
