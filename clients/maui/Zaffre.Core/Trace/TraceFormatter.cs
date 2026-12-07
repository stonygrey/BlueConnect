// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Globalization;
using System.Text;

using StonyGrey.BlueConnect.Core;
using StonyGrey.BlueConnect.Secure;

namespace Zaffre.Trace;

/// <summary>
/// What a trace shows. <see cref="Commands"/>, <see cref="Frames"/>, and <see
/// cref="Segments"/> are the three layers of a <see cref="Transmission"/>.
/// <see cref="Hex"/> adds the bytes of each layer that is shown. <see
/// cref="Notes"/> adds a column that says what each line is. <see cref="All"/>
/// does not include the notes, because they make a trace twice as wide.
/// </summary>
[Flags]
public enum TraceView
{
    None = 0,
    Commands = 1,
    Frames = 2,
    Segments = 4,
    Hex = 8,
    Notes = 16,
    All = Commands | Frames | Segments | Hex,
}

public static class TraceViews
{
    /// <summary>The words <see cref="Parse"/> takes.</summary>
    public static readonly IReadOnlyList<string> Words = ["commands", "frames", "segments", "hex", "notes", "all"];

    /// <summary>
    /// Reads a list of <see cref="Words"/> separated by commas, for example
    /// <c>frames,hex</c>. A list that names no layer shows the commands, so
    /// <c>hex</c> alone is the commands and their bytes. Null means a word
    /// is not one of <see cref="Words"/>.
    /// </summary>
    public static TraceView? Parse(string text)
    {
        var view = TraceView.None;
        foreach (var word in text.Split(','))
        {
            switch (word)
            {
                case "commands": view |= TraceView.Commands; break;
                case "frames": view |= TraceView.Frames; break;
                case "segments": view |= TraceView.Segments; break;
                case "hex": view |= TraceView.Hex; break;
                case "notes": view |= TraceView.Notes; break;
                case "all": view |= TraceView.All; break;
                default: return null;
            }
        }

        return (view & ~(TraceView.Hex | TraceView.Notes)) == TraceView.None ? view | TraceView.Commands : view;
    }
}

/// <summary>
/// How a piece of a trace line is drawn. A program that draws no colour
/// ignores it. <see cref="Command"/>, <see cref="Result"/>, and <see
/// cref="Error"/> are for the lines of a trace file that are not trace: the
/// command line, and what the command wrote to standard output and to
/// standard error.
/// </summary>
public enum TraceStyle
{
    Text,
    Quiet,
    Write,
    Read,
    Name,
    Failure,
    Header,
    Type,
    Key,
    Tag,
    Ciphertext,
    Plaintext,
    Note,
    Command,
    Result,
    Error,
}

public readonly record struct TraceSpan(string Text, TraceStyle Style);

/// <summary>
/// One line of a trace. <see cref="ToString"/> is the line with no colour.
///
/// <see cref="Part"/> is what the line is part of: one of the three layers,
/// with <see cref="TraceView.Hex"/> for a row of a layer's bytes. A view that
/// has every flag of it shows the line. It is <see cref="TraceView.None"/>
/// for a line that is not trace, such as a line a command printed.
///
/// The first <see cref="Lead"/> spans are the time and the direction, or the
/// spaces under them. The last <see cref="Note"/> spans are the note, with
/// the spaces and the bar before it. <see cref="TraceHtml"/> reads the three
/// to write a page whose layers and notes can be hidden.
/// </summary>
public sealed record TraceLine(IReadOnlyList<TraceSpan> Spans, TraceView Part = TraceView.None, int Lead = 0, int Note = 0)
{
    public override string ToString() => string.Concat(Spans.Select(s => s.Text)).TrimEnd();
}

/// <summary>
/// Writes a <see cref="Transmission"/> as lines of text. The first line has
/// the time and the direction, and the lines of the layers under it are
/// indented to the same column. A response is named by its request, which
/// has the same id, and ends with the time since that request. The class
/// holds the requests that have no response yet, so one instance formats
/// one log in order.
///
/// It formats the log of a central: a write carries a request to the
/// peripheral, and a read carries a response from it.
///
/// With <see cref="TraceView.Notes"/>, each line has a note from <see
/// cref="NoteColumn"/> on, after a bar. A note that is longer than the width
/// it is given continues on the lines under it: on the other rows of the
/// same bytes when there are some, and otherwise on lines that have only the
/// note. The plaintext is then printed one protobuf field to a row, from
/// <see cref="PlaintextLayout"/>.
/// </summary>
public sealed class TraceFormatter
{
    /// <summary>The column of the bar that starts a note. The widest line without a note is 78 columns.</summary>
    public const int NoteColumn = 80;

    /// <summary>The width of a note in a trace that is not written to a terminal.</summary>
    public const int DefaultNoteWidth = 96;

    /// <summary>The width of the time, the direction, and the spaces after each.</summary>
    private const int Lead = 16;

    private const int BytesPerRow = 16;

    /// <summary>The width of a row's label. With it, a row of <see cref="BytesPerRow"/> bytes is 78 columns.</summary>
    private const int LabelWidth = 13;

    /// <summary>The longest run of bytes that is printed whole.</summary>
    private const int WholeRun = 256;

    /// <summary>How many bytes of a longer run are printed before the gap. The last row is printed after it.</summary>
    private const int LeadingRun = 64;

    private static readonly string Indent = new(' ', Lead);

    private readonly Dictionary<uint, (string? Name, string? Command, DateTimeOffset? Time)> _requests = [];

    /// <summary>The time of the last write, from which a handshake message of the peripheral is timed.</summary>
    private DateTimeOffset? _written;

    /// <summary>A line before its note is placed: its text, the note as the lines it wraps to, and <see cref="TraceLine.Part"/>.</summary>
    private sealed record Row(List<TraceSpan> Spans, IReadOnlyList<string>? Note, TraceView Part);

    public IReadOnlyList<TraceLine> Format(Transmission transmission, TraceView view, int noteWidth = DefaultNoteWidth)
    {
        var hex = view.HasFlag(TraceView.Hex);
        var noted = view.HasFlag(TraceView.Notes);
        var write = transmission.Direction == IoDirection.Write;
        var rows = new List<Row>();
        IReadOnlyList<string>? Noted(string note) => noted ? Wrap(note, noteWidth) : null;

        // The command is decoded whatever the view is, so that a response is
        // registered with its request when a later line of a shell shows commands.
        if (transmission.Plain is { } plain)
        {
            var (command, note) = Command(transmission, plain);
            if (view.HasFlag(TraceView.Commands))
            {
                rows.Add(new Row(command, Noted(note), TraceView.Commands));
                if (hex)
                {
                    rows.AddRange(Dump(plain, noted ? PlaintextLayout.Runs(plain, transmission.Direction) : [new ByteRun(ByteRole.Plaintext, 0, plain.Length)], TraceView.Commands, noted, noteWidth));
                }
            }
        }

        var frameRuns = transmission.Frame is { } frame ? FrameLayout.Runs(frame, transmission.Direction) : null;
        var framed = view.HasFlag(TraceView.Frames) && transmission.Frame is not null;
        if (framed)
        {
            var shown = transmission.Frame!;
            var note = FrameLayout.Note(shown, transmission.Direction);
            if (!write && shown is [FrameType.Handshake, ..] && transmission.Time - _written is { } waited)
            {
                // Each note of FrameLayout.Note ends with a full stop, and
                // the time goes before it.
                note = $"{note[..^1]}, after {Milliseconds(waited)}.";
            }

            rows.Add(new Row([Quiet("frame  "), new(FrameLayout.Describe(shown, transmission.Direction), TraceStyle.Text), Quiet($"  {Count(shown.Length)}")], Noted(note), TraceView.Frames));
            if (hex)
            {
                rows.AddRange(Dump(shown, frameRuns!, TraceView.Frames, noted, noteWidth));
            }
        }

        if (view.HasFlag(TraceView.Segments))
        {
            // The segments of a frame carry its bytes in order, so each
            // byte of a segment has the role of the frame's byte. A log that
            // lacks the frame, or a segment of it, gives no roles.
            var carried = transmission.Segments.Sum(s => Math.Max(0, s.Length - 1));
            var known = frameRuns is not null && carried == transmission.Frame!.Length;
            var offset = 0;
            for (var i = 0; i < transmission.Segments.Count; i++)
            {
                var segment = transmission.Segments[i];
                var length = Math.Max(0, segment.Length - 1);
                rows.Add(new Row(Segment(segment), Noted(SegmentNote(transmission, i, known)), TraceView.Segments));
                if (hex && segment.Length > 0)
                {
                    List<ByteRun> runs = known
                        ? [.. FrameLayout.SegmentRuns(frameRuns!, offset, length)]
                        : length == 0 ? [new(ByteRole.SegmentHeader, 0, 1)] : [new(ByteRole.SegmentHeader, 0, 1), new(ByteRole.Data, 1, length)];
                    runs[0] = runs[0] with { Note = HeaderNote(segment[0]) };

                    // With the frame printed above, its bytes have their
                    // notes there, and here one note says which they are.
                    if (known && framed && runs.Count > 1)
                    {
                        for (var r = 1; r < runs.Count; r++)
                        {
                            runs[r] = runs[r] with { Note = null };
                        }

                        runs[1] = runs[1] with
                        {
                            Note = transmission.Segments.Count == 1
                                ? "The frame's bytes again."
                                : $"Bytes {offset + 1} to {offset + length} of the frame.",
                        };
                    }

                    rows.AddRange(Dump(segment, runs, TraceView.Segments, noted, noteWidth));
                }

                offset += length;
            }
        }

        if (write)
        {
            _written = transmission.Time;
        }

        if (rows.Count == 0)
        {
            return [];
        }

        var time = transmission.Time?.ToString("HH:mm:ss.fff", CultureInfo.InvariantCulture) ?? new string(' ', 12);
        var arrow = write ? new TraceSpan("->", TraceStyle.Write) : new TraceSpan("<-", TraceStyle.Read);
        TraceSpan[] lead = [Quiet($"{time} "), arrow, new(" ", TraceStyle.Text)];
        TraceSpan[] indent = [new(Indent, TraceStyle.Text)];
        return [.. rows.SelectMany((row, i) => Lines(row, i == 0 ? lead : indent))];
    }

    /// <summary>
    /// A row as the lines that are printed for it, after <paramref
    /// name="lead"/>. The first line of the note goes beside the row, and
    /// the others go on lines of their own under it. A row whose text
    /// reaches <see cref="NoteColumn"/> has its whole note under it.
    /// </summary>
    private static IEnumerable<TraceLine> Lines(Row row, TraceSpan[] lead)
    {
        List<TraceSpan> text = [.. lead, .. row.Spans];
        if (row.Note is not { Count: > 0 } note)
        {
            yield return new TraceLine(text, row.Part, lead.Length);
            yield break;
        }

        var width = text.Sum(s => s.Text.Length);
        var beside = width < NoteColumn;
        yield return beside
            ? new TraceLine([.. text, .. NoteAt(width, note[0])], row.Part, lead.Length, NoteSpans)
            : new TraceLine(text, row.Part, lead.Length);
        foreach (var line in note.Skip(beside ? 1 : 0))
        {
            yield return new TraceLine(NoteAt(0, line), row.Part, Note: NoteSpans);
        }
    }

    /// <summary>How many spans <see cref="NoteAt"/> makes.</summary>
    private const int NoteSpans = 3;

    /// <summary>The spaces from <paramref name="width"/> to the note column, the bar, and one line of a note.</summary>
    private static TraceSpan[] NoteAt(int width, string note)
        => [new(new string(' ', NoteColumn - width), TraceStyle.Text), Quiet("| "), new(note, TraceStyle.Note)];

    /// <summary>The line of a request or a response, and its note.</summary>
    private (List<TraceSpan> Line, string Note) Command(Transmission transmission, byte[] plain)
    {
        var request = transmission.Direction == IoDirection.Write;
        var read = request ? CommandDecoder.Request(plain) : CommandDecoder.Response(plain);

        // The response to image test and to image confirm does not say which
        // of the two it answers, so it is decoded again with the name of its
        // request.
        if (!request && read is { Command: null } && _requests.TryGetValue(read.Id, out var asked) && asked.Command is not null)
        {
            read = CommandDecoder.Response(plain, asked.Command);
        }

        if (read is not { } decoded)
        {
            return ([new("undecoded", TraceStyle.Failure), Quiet($"  {Count(plain.Length)}")], "The plaintext is not a protobuf message.");
        }

        var name = decoded.Name;
        TimeSpan? elapsed = null;
        if (request)
        {
            _requests[decoded.Id] = (name, decoded.Command, transmission.Time);
        }
        else if (_requests.Remove(decoded.Id, out var sent))
        {
            name = sent.Name ?? name;
            elapsed = transmission.Time - sent.Time;
        }

        var line = new List<TraceSpan>
        {
            new(name ?? (request ? "request" : "response"), TraceStyle.Name),
            Quiet($" #{decoded.Id}"),
        };
        if (decoded.Failure is { } failure)
        {
            line.Add(new($"  {failure}", TraceStyle.Failure));
        }
        else if (decoded.Fields.Length > 0)
        {
            line.Add(new($"  {decoded.Fields}", TraceStyle.Text));
        }

        if (elapsed is { } taken)
        {
            line.Add(Quiet($"  {Milliseconds(taken)}"));
        }

        var after = elapsed is { } waited ? $" after {Milliseconds(waited)}" : string.Empty;
        var note = request
            ? decoded.Name is null
                ? $"The central sent request {decoded.Id}, a command not in the .proto files."
                : $"The central sent request {decoded.Id}: the {decoded.Name} command{(decoded.Command is null ? string.Empty : $", {decoded.Command}")}."
            : decoded.Failure is null
                ? $"The peripheral answered request {decoded.Id}{after}."
                : $"The peripheral refused request {decoded.Id}{after}.";
        return (line, note);
    }

    private static List<TraceSpan> Segment(byte[] segment)
    {
        if (segment.Length == 0)
        {
            return [Quiet("segment  "), new("empty", TraceStyle.Failure)];
        }

        var flags = SegmentHeader.Flags(segment[0]);
        var words = new StringBuilder($"seq {SegmentHeader.Seq(segment[0])}");
        foreach (var (flag, word) in ((byte, string)[])[(SegmentHeader.Start, "start"), (SegmentHeader.End, "end"), (SegmentHeader.Abort, "abort")])
        {
            if (SegmentHeader.Has(flags, flag))
            {
                words.Append(' ').Append(word);
            }
        }

        return [Quiet("segment  "), new(words.ToString(), TraceStyle.Text), Quiet($"  {Count(segment.Length)}")];
    }

    /// <summary>
    /// What a segment is: a GATT write of the central or a notification of
    /// the peripheral, and which of the frame's segments it is.
    /// </summary>
    private static string SegmentNote(Transmission transmission, int index, bool known)
    {
        var segment = transmission.Segments[index];
        var gatt = transmission.Direction == IoDirection.Write ? "write" : "notification";
        if (segment.Length == 0)
        {
            return $"A GATT {gatt} of no bytes.";
        }

        if (SegmentHeader.Has(SegmentHeader.Flags(segment[0]), SegmentHeader.Abort))
        {
            return $"A GATT {gatt} of an ABORT segment.";
        }

        if (!known)
        {
            return $"A GATT {gatt} of one segment.";
        }

        return transmission.Segments.Count == 1
            ? $"The one GATT {gatt} that carried the frame."
            : $"GATT {gatt} {index + 1} of the {transmission.Segments.Count} that carried the frame.";
    }

    /// <summary>The sequence number of a segment header and the flags that are set in it.</summary>
    private static string HeaderNote(byte header)
    {
        var flags = SegmentHeader.Flags(header);
        var set = new List<string>();
        foreach (var (flag, word) in ((byte, string)[])[(SegmentHeader.Start, "START"), (SegmentHeader.End, "END"), (SegmentHeader.Abort, "ABORT")])
        {
            if (SegmentHeader.Has(flags, flag))
            {
                set.Add(word);
            }
        }

        return $"Sequence number {SegmentHeader.Seq(header)}, {(set.Count == 0 ? "no flag" : string.Join(" + ", set))}.";
    }

    /// <summary>
    /// The bytes of a layer, one labelled group of rows for each run. A run
    /// longer than <see cref="WholeRun"/> bytes is printed as its first <see
    /// cref="LeadingRun"/> bytes and its last row, with the number of bytes
    /// between them. A frame of a firmware upload is over 2000 bytes, which
    /// is 130 rows printed whole. A run that has the role of the run before
    /// it has no label, which is how the fields of a plaintext are printed
    /// under one.
    /// </summary>
    private static IEnumerable<Row> Dump(byte[] bytes, IReadOnlyList<ByteRun> runs, TraceView layer, bool noted, int noteWidth)
    {
        var part = layer | TraceView.Hex;
        ByteRole? before = null;
        foreach (var run in runs)
        {
            var (label, style) = Drawn(run.Role);
            if (run.Role == before)
            {
                label = string.Empty;
            }

            before = run.Role;
            var note = noted && run.Note is not null ? Wrap(run.Note, noteWidth) : [];
            var used = 0;
            IReadOnlyList<string>? Next() => used < note.Count ? [note[used++]] : null;

            var cut = run.Length > WholeRun;
            var tail = cut ? run.Length - BytesPerRow : run.Length;
            for (var at = 0; at < run.Length; at += BytesPerRow)
            {
                if (cut && at == LeadingRun)
                {
                    yield return new Row([Quiet($"  {string.Empty,-LabelWidth}... {tail - LeadingRun} bytes ...")], Next(), part);
                    at = tail;
                }

                var shown = bytes.AsSpan(run.Offset + at, Math.Min(BytesPerRow, run.Length - at));
                yield return new Row([Quiet($"  {(at == 0 ? label : string.Empty),-LabelWidth}"), new(Convert.ToHexString(shown).Chunked(), style)], Next(), part);
            }

            // The lines of the note that the run has no row for.
            if (used < note.Count)
            {
                yield return new Row([], [.. note.Skip(used)], part);
            }
        }
    }

    /// <summary>Breaks a note into lines of <paramref name="width"/> characters at most, at its spaces.</summary>
    private static IReadOnlyList<string> Wrap(string note, int width)
    {
        var lines = new List<string>();
        var line = new StringBuilder();
        foreach (var word in note.Split(' '))
        {
            if (line.Length > 0 && line.Length + 1 + word.Length > width)
            {
                lines.Add(line.ToString());
                line.Clear();
            }

            line.Append(line.Length > 0 ? " " : string.Empty).Append(word);
        }

        lines.Add(line.ToString());
        return lines;
    }

    private static (string Label, TraceStyle Style) Drawn(ByteRole role) => role switch
    {
        ByteRole.SegmentHeader => ("header", TraceStyle.Header),
        ByteRole.FrameType => ("type", TraceStyle.Type),
        ByteRole.EphemeralKey => ("ephemeral", TraceStyle.Key),
        ByteRole.StaticKey => ("static key", TraceStyle.Key),
        ByteRole.KeyTag => ("key tag", TraceStyle.Tag),
        ByteRole.Payload => ("payload", TraceStyle.Ciphertext),
        ByteRole.PayloadTag => ("payload tag", TraceStyle.Tag),
        ByteRole.Ciphertext => ("ciphertext", TraceStyle.Ciphertext),
        ByteRole.Tag => ("tag", TraceStyle.Tag),
        ByteRole.Plaintext => ("plaintext", TraceStyle.Plaintext),
        _ => ("data", TraceStyle.Text),
    };

    private static TraceSpan Quiet(string text) => new(text, TraceStyle.Quiet);

    private static string Count(int bytes) => FrameLayout.Count(bytes, "byte");

    private static string Milliseconds(TimeSpan time) => $"{time.TotalMilliseconds.ToString("F0", CultureInfo.InvariantCulture)} ms";
}

internal static class HexText
{
    /// <summary><c>0A1B2C</c> as <c>0A 1B 2C</c>.</summary>
    public static string Chunked(this string hex)
    {
        var text = new StringBuilder(hex.Length + (hex.Length / 2));
        for (var i = 0; i < hex.Length; i += 2)
        {
            if (i > 0)
            {
                text.Append(' ');
            }

            text.Append(hex, i, 2);
        }

        return text.ToString();
    }
}
