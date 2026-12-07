// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Formats.Cbor;

using Google.Protobuf;

using Microsoft.Extensions.Logging;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Link;
using StonyGrey.BlueConnect.Secure;

using Zaffre.Protocol;
using Zaffre.Trace;

using LinkRequest = StonyGrey.BlueConnect.Link.Protocol.Request;
using LinkResponse = StonyGrey.BlueConnect.Link.Protocol.Response;
using McuMgrResponse = StonyGrey.BlueConnect.Link.Protocol.McuMgrResponse;
using Status = StonyGrey.BlueConnect.Link.Protocol.Status;

namespace Zaffre.Core.Tests;

/// <summary>
/// The trace of a session, from the lines the link code logs. A <see
/// cref="SecurePeripheral"/> runs commands against the device end of a <see
/// cref="FakePeripheral"/>, so the lines are the ones a session with a
/// device gives: an XX handshake, and then a sealed frame each way for each
/// command. The lines are given times 10 ms apart.
/// </summary>
public class TraceTests
{
    private static readonly DateTimeOffset Start = new(2026, 11, 30, 12, 0, 0, TimeSpan.Zero);

    /// <summary>Collects what is logged, as text.</summary>
    private sealed class Logged : ILogger
    {
        private readonly List<string> _lines = [];

        public IReadOnlyList<string> Lines
        {
            get
            {
                lock (_lines)
                {
                    return [.. _lines];
                }
            }
        }

        public IDisposable? BeginScope<TState>(TState state)
            where TState : notnull => null;

        public bool IsEnabled(LogLevel logLevel) => true;

        public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception, Func<TState, Exception?, string> formatter)
        {
            lock (_lines)
            {
                _lines.Add(formatter(state, exception));
            }
        }
    }

    /// <summary>
    /// The device: set-advertising-interval is refused, get-temperature
    /// returns 21.5, and an MCUmgr frame is answered with <c>rc</c> and
    /// <c>off</c> in a frame that has the request's group, sequence number,
    /// and command.
    /// </summary>
    private static byte[] Answer(byte[] request)
    {
        var link = LinkRequest.Parser.ParseFrom(request);
        var application = Request.Parser.ParseFrom(request);
        var head = new LinkResponse { Id = link.Id };
        var result = new Response();
        if (link.OpCase == LinkRequest.OpOneofCase.Mcumgr)
        {
            var frame = link.Mcumgr.Frame.ToByteArray();
            head.Mcumgr = new McuMgrResponse { Frame = ByteString.CopyFrom(Smp(3, frame[5], frame[6], frame[7], w =>
            {
                w.WriteTextString("rc");
                w.WriteInt32(0);
                w.WriteTextString("off");
                w.WriteInt32(3);
            })) };
        }
        else if (application.OpCase == Request.OpOneofCase.GetTemperature)
        {
            result.Temperature = new TemperatureResponse { Celsius = 21.5 };
        }
        else
        {
            head.Status = Status.PermissionDenied;
            head.Detail = "needs the high tier";
        }

        return [.. head.ToByteArray(), .. result.ToByteArray()];
    }

    /// <summary>An SMP frame of version 2: the 8-byte header and a CBOR map of two entries.</summary>
    private static byte[] Smp(int operation, byte group, byte sequence, byte command, Action<CborWriter> entries, int count = 2)
    {
        var writer = new CborWriter();
        writer.WriteStartMap(count);
        entries(writer);
        writer.WriteEndMap();
        var body = writer.Encode();
        return [(byte)(operation | 0x08), 0, (byte)(body.Length >> 8), (byte)body.Length, 0, group, sequence, command, .. body];
    }

    /// <summary>
    /// Runs <paramref name="commands"/> in a session and returns the
    /// <c>_BLE_IO</c> lines they logged. The lines are read before the
    /// session is disposed, so the <c>Close</c> that ends it is not among
    /// them.
    /// </summary>
    private static async Task<List<IoLine>> Session(bool plaintext, Func<ISecurePeripheral, Task> commands)
    {
        var scanner = new FakeScanner { Answer = Answer };
        var log = new Logged();
        var security = new LinkSecurity(LinkIdentity.Generate(), PinnedPeerKey: null);
        await using var session = scanner.CreateSecurePeripheral(new FakeAdvertisement("AEFFF50F7461F6BC"), new BlueConnectOptions { LogPlaintext = plaintext }, log, security);
        await session.Peripheral.Connect();
        await session.Establish();
        await commands(session);

        return [.. log.Lines.Select(text => IoLine.TryParse(text)).OfType<IoLine>().Select((line, i) => line with { Time = Start.AddMilliseconds(10 * i) })];
    }

    private static List<string> Trace(IEnumerable<IoLine> lines, TraceView view, int noteWidth = TraceFormatter.DefaultNoteWidth)
    {
        var assembler = new TransmissionAssembler();
        var formatter = new TraceFormatter();
        return [.. lines.SelectMany(assembler.Add).Concat(assembler.Flush()).SelectMany(t => formatter.Format(t, view, noteWidth)).Select(l => l.ToString())];
    }

    /// <summary>A trace line with its note: the text out to the note column, the bar, and the note.</summary>
    private static string Noted(string text, string note) => $"{text.PadRight(TraceFormatter.NoteColumn)}| {note}";

    [Fact]
    public async Task Commands_are_named_with_their_fields_and_paired_with_their_responses()
    {
        var lines = await Session(plaintext: true, async session =>
        {
            await Assert.ThrowsAsync<CommandException>(() => session.SetAdvertisingInterval(250));
            await session.GetTemperature();
            await session.McuMgr(Smp(2, 1, 7, 1, w =>
            {
                w.WriteTextString("off");
                w.WriteInt32(0);
                w.WriteTextString("data");
                w.WriteByteString([1, 2, 3]);
            }));
        });

        // The handshake is six lines. Each command is then six: the request
        // from its plaintext to its segment, and the response from its
        // segment to its plaintext.
        Assert.Equal(
            [
                "12:00:00.060 -> set-advertising-interval #1  interval_ms=250",
                "12:00:00.090 <- set-advertising-interval #1  permission denied: needs the high tier  30 ms",
                "12:00:00.120 -> get-temperature #2",
                "12:00:00.150 <- get-temperature #2  celsius=21.5  30 ms",
                "12:00:00.180 -> mcumgr #3  image upload, write, seq 7: off=0 data=0x010203",
                "12:00:00.210 <- mcumgr #3  image upload, write response, seq 7: rc=0 off=3  30 ms",
            ],
            Trace(lines, TraceView.Commands));
    }

    [Fact]
    public async Task Every_layer_of_a_command_is_printed_with_its_bytes_by_role()
    {
        var lines = await Session(plaintext: true, session => session.GetTemperature());
        var request = lines.Skip(6).Take(3).ToList();
        var sealedFrame = string.Join(' ', Convert.ToHexString(request[1].Bytes).Chunk(2).Select(pair => new string(pair)));
        var indent = new string(' ', 16);

        // The request is 4 bytes of plaintext: the id, and the
        // get_temperature member, which is an empty message. The frame is its
        // type, those 4 bytes encrypted, and the tag. One segment carries it.
        Assert.Equal(
            [
                "12:00:00.060 -> get-temperature #1",
                $"{indent}  plaintext    08 01 22 00",
                $"{indent}frame  encrypted  21 bytes",
                $"{indent}  type         02",
                $"{indent}  ciphertext   {sealedFrame[3..14]}",
                $"{indent}  tag          {sealedFrame[15..]}",
                $"{indent}segment  seq {request[2].Bytes[0] >> 4} start end  22 bytes",
                $"{indent}  header       {request[2].Bytes[0]:X2}",
                $"{indent}  type         02",
                $"{indent}  ciphertext   {sealedFrame[3..14]}",
                $"{indent}  tag          {sealedFrame[15..]}",
            ],
            Trace(request, TraceView.All));
    }

    [Fact]
    public async Task The_handshake_frames_are_named_by_their_length_and_direction()
    {
        var lines = await Session(plaintext: true, _ => Task.CompletedTask);

        Assert.Equal(
            [
                "12:00:00.000 -> frame  handshake  XX message 1  33 bytes",
                "12:00:00.020 <- frame  handshake  XX message 2  97 bytes",
                "12:00:00.040 -> frame  handshake  XX message 3  65 bytes",
            ],
            Trace(lines, TraceView.Frames));
        Assert.Empty(Trace(lines, TraceView.Commands));
    }

    /// <summary>
    /// An MCUmgr upload frame whose data is 577 bytes of 0xAB. The frame is
    /// 599 bytes, and the request that carries it is 608.
    /// </summary>
    private static byte[] LongUpload() => Smp(2, 1, 7, 1, w =>
    {
        w.WriteTextString("off");
        w.WriteInt32(0);
        w.WriteTextString("data");
        w.WriteByteString(Enumerable.Repeat((byte)0xAB, 577).ToArray());
    });

    [Fact]
    public async Task A_frame_of_several_segments_gives_each_segment_the_roles_of_its_bytes()
    {
        var lines = await Session(plaintext: true, session => session.McuMgr(LongUpload()));
        var trace = Trace(lines.Skip(6).TakeWhile(l => l.Direction == IoDirection.Write), TraceView.Commands | TraceView.Segments | TraceView.Hex);

        // The request is 608 bytes and its frame is 625. The peripheral's ATT
        // value is 244 bytes, so the frame is three segments, with the type
        // in the first and the tag in the last. The plaintext is longer than
        // 256 bytes, so 528 of them are not printed.
        Assert.Equal("12:00:00.060 -> mcumgr #1  image upload, write, seq 7: off=0 data=0xABABABABABABABAB... (577 bytes)", trace[0]);
        Assert.Contains(trace, l => l.EndsWith("... 528 bytes ...", StringComparison.Ordinal));
        var segments = trace.Select((line, i) => (line, i)).Where(x => x.line.TrimStart().StartsWith("segment", StringComparison.Ordinal)).ToList();
        Assert.Equal(3, segments.Count);
        Assert.EndsWith("start  244 bytes", segments[0].line);
        Assert.EndsWith("end  140 bytes", segments[2].line);
        Assert.StartsWith("header", trace[segments[0].i + 1].TrimStart());
        Assert.StartsWith("type", trace[segments[0].i + 2].TrimStart());
        Assert.StartsWith("ciphertext", trace[segments[1].i + 2].TrimStart());
        Assert.StartsWith("tag", trace[^1].TrimStart());
    }

    [Fact]
    public async Task A_log_without_plaintext_gives_the_frames_and_no_commands()
    {
        var lines = await Session(plaintext: false, session => session.GetTemperature());

        Assert.DoesNotContain(lines, l => l.Kind == IoKind.Plain);
        Assert.Empty(Trace(lines, TraceView.Commands));
        Assert.Equal(
            ["12:00:00.060 -> frame  encrypted  21 bytes", "12:00:00.080 <- frame  encrypted  30 bytes"],
            Trace(lines, TraceView.Frames).Skip(3));
    }

    [Fact]
    public async Task Notes_say_what_each_line_of_a_command_is()
    {
        var lines = await Session(plaintext: true, session => session.GetTemperature());
        var request = lines.Skip(6).Take(3).ToList();
        var sealedFrame = string.Join(' ', Convert.ToHexString(request[1].Bytes).Chunk(2).Select(pair => new string(pair)));
        var header = request[2].Bytes[0];
        var indent = new string(' ', 16);

        // With notes, the plaintext is one row for each protobuf field. Each
        // note is shorter than 96 characters, so it is one line beside its
        // row. The frame is printed above the segment, so the segment's
        // bytes have one note between them.
        Assert.Equal(
            [
                Noted("12:00:00.060 -> get-temperature #1", "The central sent request 1: the get-temperature command."),
                Noted($"{indent}  plaintext    08 01", "Field 1, id: 1."),
                Noted($"{indent}               22 00", "Field 4, get_temperature: the command, an empty message."),
                Noted($"{indent}frame  encrypted  21 bytes", "The frame that carried the request."),
                Noted($"{indent}  type         02", "Frame type 02 is encrypted."),
                Noted($"{indent}  ciphertext   {sealedFrame[3..14]}", "The request, encrypted."),
                Noted($"{indent}  tag          {sealedFrame[15..]}", "The authentication tag."),
                Noted($"{indent}segment  seq {header >> 4} start end  22 bytes", "The one GATT write that carried the frame."),
                Noted($"{indent}  header       {header:X2}", $"Sequence number {header >> 4}, START + END."),
                Noted($"{indent}  type         02", "The frame's bytes again."),
                $"{indent}  ciphertext   {sealedFrame[3..14]}",
                $"{indent}  tag          {sealedFrame[15..]}",
            ],
            Trace(request, TraceView.All | TraceView.Notes));
    }

    [Fact]
    public async Task A_note_is_wrapped_to_the_width_it_is_given_and_stays_in_its_column()
    {
        // Most notes are longer than 24 characters and none has a word that
        // long, so most notes are wrapped.
        const int Width = 24;
        var lines = await Session(plaintext: true, async session =>
        {
            await session.GetTemperature();
            await session.GetTemperature();
        });
        var plain = Trace(lines, TraceView.All);
        var noted = Trace(lines, TraceView.Frames | TraceView.Segments | TraceView.Hex | TraceView.Notes, noteWidth: Width);
        var first = string.Join(' ', Convert.ToHexString(lines[0].Bytes).Chunk(2).Select(pair => new string(pair)));
        var indent = new string(' ', 16);

        // The note of the first frame is three lines at this width, and the
        // note of its type is two. Each of them has one row, so the lines
        // after the first have a line of their own. The ephemeral key is two
        // rows, so the second line of its note is beside the second row.
        Assert.Equal(
            [
                Noted("12:00:00.000 -> frame  handshake  XX message 1  33 bytes", "The central opened the"),
                Noted(string.Empty, "session with Noise XX"),
                Noted(string.Empty, "message 1."),
                Noted($"{indent}  type         01", "Frame type 01 is"),
                Noted(string.Empty, "handshake."),
                Noted($"{indent}  ephemeral    {first[3..50]}", "The central's ephemeral"),
                Noted($"{indent}               {first[51..]}", "public key."),
            ],
            noted.Take(7));

        // Every line of the trace without notes is under 80 columns, so a bar
        // is at column 80 or the line has none.
        Assert.All(plain, line => Assert.True(line.Length < TraceFormatter.NoteColumn));
        Assert.Contains(noted, line => line.Length > TraceFormatter.NoteColumn);
        Assert.All(noted.Where(line => line.Length > TraceFormatter.NoteColumn), line =>
        {
            Assert.Equal("| ", line.Substring(TraceFormatter.NoteColumn, 2));
            Assert.True(line.Length <= TraceFormatter.NoteColumn + 2 + Width, line);
        });

        // Without the notes and the lines that hold only a note, the frames
        // and the segments are the lines of the trace that has no notes.
        var stripped = noted.Select(line => line.Length > TraceFormatter.NoteColumn ? line[..TraceFormatter.NoteColumn].TrimEnd() : line).Where(line => line.Length > 0);
        Assert.Equal(Trace(lines, TraceView.Frames | TraceView.Segments | TraceView.Hex), stripped);
    }

    [Fact]
    public async Task The_notes_of_a_handshake_name_the_pattern_and_time_the_peripheral()
    {
        var lines = await Session(plaintext: true, _ => Task.CompletedTask);

        var trace = Trace(lines, TraceView.Frames | TraceView.Hex | TraceView.Notes);

        Assert.Equal(
            Noted("12:00:00.000 -> frame  handshake  XX message 1  33 bytes", "The central opened the session with Noise XX message 1."),
            trace[0]);
        Assert.Contains(
            Noted("12:00:00.020 <- frame  handshake  XX message 2  97 bytes", "The peripheral answered with XX message 2, after 20 ms."),
            trace);
        Assert.Contains(trace, line => line.EndsWith("| The peripheral's static public key, encrypted.", StringComparison.Ordinal));
        Assert.Contains(trace, line => line.EndsWith("| The central completed the handshake with XX message 3.", StringComparison.Ordinal));
    }

    [Fact]
    public async Task The_notes_of_a_frame_of_several_segments_say_which_bytes_each_carried()
    {
        var lines = await Session(plaintext: true, session => session.McuMgr(LongUpload()));
        var trace = Trace(lines.Skip(6).TakeWhile(l => l.Direction == IoDirection.Write), TraceView.All | TraceView.Notes);

        Assert.Contains(trace, line => line.EndsWith("| GATT write 1 of the 3 that carried the frame.", StringComparison.Ordinal));
        Assert.Contains(trace, line => line.EndsWith("| Bytes 1 to 243 of the frame.", StringComparison.Ordinal));
        Assert.Contains(trace, line => line.EndsWith("| GATT write 3 of the 3 that carried the frame.", StringComparison.Ordinal));
        Assert.Contains(trace, line => line.EndsWith("| Bytes 487 to 625 of the frame.", StringComparison.Ordinal));
        Assert.Contains(trace, line => line.EndsWith("| Field 1 of mcumgr, frame: an SMP frame of 599 bytes.", StringComparison.Ordinal));
    }

    [Fact]
    public void The_plaintext_is_one_run_for_each_field_and_the_runs_cover_it()
    {
        var refused = new LinkResponse { Id = 2, Status = Status.PermissionDenied, Detail = "needs the high tier" }.ToByteArray();
        var mcumgr = new LinkRequest
        {
            Id = 4,
            Mcumgr = new StonyGrey.BlueConnect.Link.Protocol.McuMgrRequest
            {
                Frame = ByteString.CopyFrom(Smp(2, 1, 7, 1, w =>
                {
                    w.WriteTextString("off");
                    w.WriteInt32(0);
                    w.WriteTextString("data");
                    w.WriteByteString([1, 2, 3]);
                })),
            },
        }.ToByteArray();

        Assert.Equal(
            ["Field 1, id: 2.", "Field 2, status: STATUS_PERMISSION_DENIED.", "Field 3, detail: \"needs the high tier\"."],
            Notes(refused, IoDirection.Read));
        Assert.Equal(
            [
                "Field 1, id: 4.",
                "Field 103, mcumgr: the command, a message of 25 bytes.",
                "Field 1 of mcumgr, frame: an SMP frame of 23 bytes.",
                "SMP header: write, group 1 (image), command 1 (upload), sequence 7.",
                "A CBOR map of 2 entries.",
                "off = 0.",
                "data = 0x010203.",
            ],
            Notes(mcumgr, IoDirection.Write));

        // Field 77 is in neither .proto file. The last three bytes declare a
        // field of 6 bytes and hold 1.
        Assert.Equal(
            ["Field 1, id: 1.", "Field 77, not in the .proto files: 5."],
            Notes([0x08, 0x01, 0xE8, 0x04, 0x05], IoDirection.Write));
        Assert.Equal(
            ["Field 1, id: 1.", "Bytes that are not a protobuf field."],
            Notes([0x08, 0x01, 0x22, 0x06, 0x0A], IoDirection.Write));
    }

    /// <summary>The notes of the runs of a plaintext, after a check that the runs are in order and cover every byte.</summary>
    private static List<string?> Notes(byte[] plain, IoDirection direction)
    {
        var runs = PlaintextLayout.Runs(plain, direction);
        var at = 0;
        foreach (var run in runs)
        {
            Assert.Equal(at, run.Offset);
            Assert.True(run.Length > 0);
            at += run.Length;
        }

        Assert.Equal(plain.Length, at);
        return [.. runs.Select(r => r.Note)];
    }

    [Fact]
    public void An_mcumgr_command_is_named_by_its_group_its_number_and_its_operation()
    {
        DecodedMessage Sent(int operation, byte group, byte command)
            => CommandDecoder.Request(new LinkRequest
            {
                Id = 1,
                Mcumgr = new StonyGrey.BlueConnect.Link.Protocol.McuMgrRequest { Frame = ByteString.CopyFrom(Smp(operation, group, 0, command, _ => { }, count: 0)) },
            }.ToByteArray())!;

        // A read and its response have one name, and so have a write and its response.
        Assert.Equal("os tasks", Sent(0, 0, 2).Command);
        Assert.Equal("os tasks", Sent(1, 0, 2).Command);
        Assert.Equal("os time", Sent(0, 0, 4).Command);
        Assert.Equal("os set-time", Sent(2, 0, 4).Command);
        Assert.Equal("os set-time", Sent(3, 0, 4).Command);
        Assert.Equal("fs download", Sent(0, 8, 0).Command);
        Assert.Equal("fs upload", Sent(2, 8, 0).Command);
        Assert.Equal("settings load", Sent(0, 3, 3).Command);
        Assert.Equal("settings save", Sent(2, 3, 3).Command);
        Assert.Equal("enum details", Sent(0, 10, 3).Command);
        Assert.Equal("zephyr erase-storage", Sent(2, 63, 0).Command);
        Assert.Equal("os tasks, read, seq 0", Sent(0, 0, 2).Fields);

        // A command or a group that is not in the table keeps its number.
        Assert.Null(Sent(0, 0, 9).Command);
        Assert.Equal("os command 9, read, seq 0", Sent(0, 0, 9).Fields);
        Assert.Null(Sent(0, 5, 0).Command);
        Assert.Equal("group 5 command 0, read, seq 0", Sent(0, 5, 0).Fields);
    }

    [Fact]
    public void Image_test_and_confirm_are_told_apart_by_the_request_and_their_responses_take_its_name()
    {
        byte[] State(byte sequence, bool confirm) => Smp(2, 1, sequence, 0, w =>
        {
            w.WriteTextString("hash");
            w.WriteByteString([1, 2, 3]);
            w.WriteTextString("confirm");
            w.WriteBoolean(confirm);
        });
        byte[] Answer(byte sequence) => Smp(3, 1, sequence, 0, w =>
        {
            w.WriteTextString("rc");
            w.WriteInt32(0);
        }, count: 1);
        Transmission Request(uint id, byte[] frame, int at) => new(
            IoDirection.Write,
            Start.AddMilliseconds(at),
            new LinkRequest { Id = id, Mcumgr = new StonyGrey.BlueConnect.Link.Protocol.McuMgrRequest { Frame = ByteString.CopyFrom(frame) } }.ToByteArray(),
            null,
            []);
        byte[] Plain(uint id, byte[] frame)
            => new LinkResponse { Id = id, Mcumgr = new StonyGrey.BlueConnect.Link.Protocol.McuMgrResponse { Frame = ByteString.CopyFrom(frame) } }.ToByteArray();
        Transmission Response(uint id, byte[] frame, int at) => new(IoDirection.Read, Start.AddMilliseconds(at), Plain(id, frame), null, []);

        var formatter = new TraceFormatter();
        Transmission[] sent = [Request(4, State(0, false), 0), Response(4, Answer(0), 30), Request(5, State(1, true), 60), Response(5, Answer(1), 90)];
        Assert.Equal(
            [
                "12:00:00.000 -> mcumgr #4  image test, write, seq 0: hash=0x010203 confirm=false",
                "12:00:00.030 <- mcumgr #4  image test, write response, seq 0: rc=0  30 ms",
                "12:00:00.060 -> mcumgr #5  image confirm, write, seq 1: hash=0x010203 confirm=true",
                "12:00:00.090 <- mcumgr #5  image confirm, write response, seq 1: rc=0  30 ms",
            ],
            sent.SelectMany(t => formatter.Format(t, TraceView.Commands)).Select(l => l.ToString()));

        // The response alone does not say which of the two it answers.
        var alone = CommandDecoder.Response(Plain(4, Answer(0)))!;
        Assert.Null(alone.Command);
        Assert.Equal("image command 0, write response, seq 0: rc=0", alone.Fields);

        // The line reaches the note column, so its note is on the line under it.
        Assert.Equal(
            Noted(string.Empty, "The central sent request 4: the mcumgr command, image test."),
            new TraceFormatter().Format(sent[0], TraceView.Commands | TraceView.Notes)[1].ToString());
    }

    [Fact]
    public async Task A_view_shows_the_lines_whose_part_it_has()
    {
        var lines = await Session(plaintext: true, session => session.GetTemperature());
        var assembler = new TransmissionAssembler();
        var transmissions = lines.SelectMany(assembler.Add).Concat(assembler.Flush()).ToList();

        // The text of a line after its time and direction, or the spaces under them.
        static string Text(TraceLine line) => string.Concat(line.Spans.Skip(line.Lead).Select(span => span.Text));
        List<string> Shown(TraceView view, Func<TraceLine, bool> shows)
        {
            var formatter = new TraceFormatter();
            return [.. transmissions.SelectMany(t => formatter.Format(t, view)).Where(shows).Select(Text)];
        }

        TraceView[] views =
        [
            TraceView.Commands,
            TraceView.Frames,
            TraceView.Segments,
            TraceView.Commands | TraceView.Hex,
            TraceView.Frames | TraceView.Segments,
            TraceView.Frames | TraceView.Segments | TraceView.Hex,
        ];
        Assert.All(views, view => Assert.Equal(Shown(view, _ => true), Shown(TraceView.All, line => (view & line.Part) == line.Part)));
    }

    [Fact]
    public async Task A_page_has_every_layer_of_a_transmission_with_the_classes_its_boxes_hide()
    {
        var lines = await Session(plaintext: true, session => session.GetTemperature());
        var assembler = new TransmissionAssembler();
        var formatter = new TraceFormatter();
        var blocks = lines.SelectMany(assembler.Add).Concat(assembler.Flush()).Select(t => TraceHtml.Block(formatter.Format(t, TraceHtml.Whole))).ToList();

        // The first message of the handshake has a frame and no command. The
        // fourth transmission is the get-temperature request.
        Assert.StartsWith("<div class=\"tx hf\"><div class=\"ln f\">", blocks[0]);
        var request = blocks[3];
        Assert.StartsWith("<div class=\"tx hc hf\"><div class=\"ln c\">", request);
        Assert.EndsWith("</div></div>", request);

        // The command, the frame, and the first segment each have the time
        // and the direction, and the spaces that the style sheet shows in
        // their place on a line that is not the first shown.
        const string At = "<span class=\"at\"><span class=\"quiet\">12:00:00.060 </span><span class=\"write\">\u2192</span> </span><span class=\"pad\">                </span>";
        Assert.Contains($"<div class=\"ln c\">{At}<span class=\"name\">get-temperature</span>", request);
        Assert.Contains($"<div class=\"ln f\">{At}<span class=\"quiet\">frame  </span>encrypted", request);
        Assert.Contains($"<div class=\"ln s s1\">{At}<span class=\"quiet\">segment  </span>", request);
        Assert.Equal(3, request.Split("class=\"at\"").Length - 1);

        // A row of bytes has the class of its layer and x, and its lead is the spaces.
        Assert.Contains("<div class=\"ln c x\">                <span class=\"quiet\">  plaintext    </span>", request);
        Assert.Contains("<div class=\"ln f x\">", request);
        Assert.Contains("<div class=\"ln s x\">", request);

        // A note is in one element, after the line's own text.
        Assert.Contains("<span class=\"side\">", request);
        Assert.Contains("<span class=\"note\">The central sent request 1: the get-temperature command.</span></span></div>", request);
    }

    [Fact]
    public void A_line_that_is_not_trace_has_no_layer_and_its_text_is_not_markup()
    {
        var line = new TraceLine([new("$ zaffre get-temperature --device \"<a&b>\"", TraceStyle.Command)]);

        Assert.Equal(
            "<div class=\"ln\"><span class=\"command\">$ zaffre get-temperature --device &quot;&lt;a&amp;b&gt;&quot;</span></div>",
            TraceHtml.Block([line]));
    }

    [Fact]
    public void A_page_checks_the_boxes_of_its_view_and_has_a_rule_for_every_style()
    {
        var head = TraceHtml.Head("a<b>.html", TraceView.Commands | TraceView.Notes);

        Assert.Contains("<title>a&lt;b&gt;.html</title>", head);
        Assert.EndsWith("<div class=\"trace\">", head);
        Assert.Contains("id=\"show-commands\" checked>", head);
        Assert.Contains("id=\"show-frames\">", head);
        Assert.Contains("id=\"show-segments\">", head);
        Assert.Contains("id=\"show-hex\">", head);
        Assert.Contains("id=\"show-notes\" checked>", head);
        Assert.All(
            Enum.GetValues<TraceStyle>().Where(style => style is not (TraceStyle.Text or TraceStyle.Note)),
            style => Assert.Contains($".{style.ToString().ToLowerInvariant()}", head));
    }

    [Fact]
    public void Long_text_is_cut_and_a_line_break_in_text_is_written_as_an_escape()
    {
        var upload = new LinkRequest
        {
            Mcumgr = new StonyGrey.BlueConnect.Link.Protocol.McuMgrRequest
            {
                Frame = ByteString.CopyFrom(Smp(2, 1, 1, 1, w =>
                {
                    w.WriteTextString("data");
                    w.WriteByteString(Enumerable.Repeat((byte)'A', 100).ToArray());
                }, count: 1)),
            },
        };
        var shell = new LinkResponse
        {
            Mcumgr = new McuMgrResponse
            {
                Frame = ByteString.CopyFrom(Smp(3, 9, 1, 0, w =>
                {
                    w.WriteTextString("o");
                    w.WriteTextString("a\nb");
                    w.WriteTextString("ret");
                    w.WriteInt32(0);
                })),
            },
        };

        Assert.EndsWith($"data=\"{new string('A', 32)}\"... (100 bytes)", CommandDecoder.Request(upload.ToByteArray())!.Fields);
        Assert.EndsWith("o=\"a\\nb\" ret=0", CommandDecoder.Response(shell.ToByteArray())!.Fields);
    }

    [Fact]
    public void A_line_is_parsed_from_its_prefix_and_takes_the_time_in_front_of_it()
    {
        var line = IoLine.TryParse("2026-11-30T19:39:00.1367960-08:00 Links.Send:210 _BLE_IO plain write len=2 hex=0801");

        Assert.NotNull(line);
        Assert.Equal((IoKind.Plain, IoDirection.Write), (line.Kind, line.Direction));
        Assert.Equal(new byte[] { 8, 1 }, line.Bytes);
        Assert.Equal(new DateTimeOffset(2026, 11, 30, 19, 39, 0, TimeSpan.FromHours(-8)).AddTicks(1367960), line.Time);
        Assert.Equal("_BLE_IO plain write len=2 hex=0801", line.Text);
        Assert.Null(IoLine.TryParse("Links.Send:210 _BLE_IO segment read seq=2 flags=start+end len=2 hex=2302")!.Time);
    }

    [Fact]
    public void A_line_that_is_cut_short_is_not_parsed()
    {
        const string Cut = "_BLE_IO message read type=02 len=25 hex=02AFEE89";

        Assert.Null(IoLine.TryParse(Cut));
        Assert.True(IoLine.IsIoLine(Cut));
        Assert.False(IoLine.IsIoLine("Secure link established; peer static key 00."));
    }

    [Theory]
    [InlineData("commands", TraceView.Commands)]
    [InlineData("frames,hex", TraceView.Frames | TraceView.Hex)]
    [InlineData("hex", TraceView.Commands | TraceView.Hex)]
    [InlineData("segments,commands", TraceView.Commands | TraceView.Segments)]
    [InlineData("all", TraceView.All)]
    [InlineData("notes", TraceView.Commands | TraceView.Notes)]
    [InlineData("all,notes", TraceView.All | TraceView.Notes)]
    public void A_list_of_words_selects_the_view(string list, TraceView view) => Assert.Equal(view, TraceViews.Parse(list));

    [Theory]
    [InlineData("")]
    [InlineData("frame")]
    [InlineData("frames, hex")]
    [InlineData("Frames")]
    public void A_word_that_is_not_one_of_the_six_is_refused(string list) => Assert.Null(TraceViews.Parse(list));
}
