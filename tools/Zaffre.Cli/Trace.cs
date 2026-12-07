// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Reactive.Subjects;
using System.Text;
using System.Text.RegularExpressions;

using Spectre.Console;

using Zaffre.Trace;

namespace Zaffre.Cli;

/// <summary>One line that the tool wrote to standard output, or to standard error when <see cref="Error"/> is set.</summary>
internal readonly record struct PrintedLine(string Text, bool Error);

/// <summary>
/// The lines the tool writes to standard output and standard error, as it
/// writes them. A trace file holds them beside the trace, so it needs what
/// every command prints, and the commands print in several ways: <see
/// cref="Console.Out"/>, AnsiConsole, and the <c>print</c> of a script. <see
/// cref="Install"/> puts a writer in front of each stream that passes every
/// character on and publishes each finished line here, without the escape
/// codes that colour it on a terminal.
/// </summary>
internal sealed partial class Printed : IObservable<PrintedLine>
{
    private readonly Subject<PrintedLine> _lines = new();
    private readonly Lock _gate = new();

    public static Printed Instance { get; } = new();

    /// <summary>Called once, before the tool writes anything.</summary>
    public void Install()
    {
        Console.SetOut(new Copy(Console.Out, this, error: false));
        Console.SetError(new Copy(Console.Error, this, error: true));
    }

    public IDisposable Subscribe(IObserver<PrintedLine> observer) => _lines.Subscribe(observer);

    /// <summary>A colour or cursor code of a terminal: an escape, a bracket, and the characters up to a letter.</summary>
    [GeneratedRegex(@"\x1B\[[0-?]*[ -/]*[@-~]")]
    private static partial Regex Escape();

    private sealed class Copy(TextWriter inner, Printed printed, bool error) : TextWriter
    {
        private readonly StringBuilder _line = new();

        public override Encoding Encoding => inner.Encoding;

        public override void Write(char value)
        {
            inner.Write(value);
            Take([value]);
        }

        public override void Write(char[] buffer, int index, int count)
        {
            inner.Write(buffer, index, count);
            Take(buffer.AsSpan(index, count));
        }

        public override void Write(string? value)
        {
            inner.Write(value);
            Take(value);
        }

        public override void Flush() => inner.Flush();

        private void Take(ReadOnlySpan<char> text)
        {
            // Standard output and standard error are written on different
            // threads, and a subject takes one value at a time.
            lock (printed._gate)
            {
                foreach (var character in text)
                {
                    if (character != '\n')
                    {
                        _line.Append(character);
                        continue;
                    }

                    var line = Escape().Replace(_line.ToString(), string.Empty).TrimEnd('\r');
                    _line.Clear();
                    if (printed._lines.HasObservers)
                    {
                        printed._lines.OnNext(new PrintedLine(line, error));
                    }
                }
            }
        }
    }
}

/// <summary>
/// The file that <c>--trace-file</c> names. Its extension selects what is
/// written: <c>.html</c> or <c>.htm</c> is a page from <see
/// cref="TraceHtml"/>, and any other is text, as the trace is printed with
/// no colour. Each line is written to the disk as it is given, so the file
/// of a run that was killed holds the trace up to that point.
///
/// A page holds every layer, the bytes, and the notes, and has a box for
/// each that shows or hides it. <c>--trace</c> then says which boxes are
/// checked when the page opens, and not what the file holds.
/// </summary>
internal sealed class TraceFile : IDisposable
{
    private readonly StreamWriter _writer;
    private readonly bool _html;

    /// <summary><paramref name="view"/> is what <c>--trace</c> selects when the file is opened, which a page checks its boxes from.</summary>
    public TraceFile(string path, TraceView view)
    {
        _html = System.IO.Path.GetExtension(path).ToLowerInvariant() is ".html" or ".htm";
        _writer = new StreamWriter(path) { AutoFlush = true };
        if (_html)
        {
            _writer.WriteLine(TraceHtml.Head(System.IO.Path.GetFileName(path), view));
        }
    }

    /// <summary>What a transmission is formatted with for this file: <paramref name="view"/> for text, and everything for a page.</summary>
    public TraceView Formatted(TraceView view) => _html ? TraceHtml.Whole : view;

    /// <summary>Writes the lines of one transmission, or lines that are not trace.</summary>
    public void Write(IReadOnlyList<TraceLine> lines)
    {
        if (_html)
        {
            if (lines.Count > 0)
            {
                _writer.WriteLine(TraceHtml.Block(lines));
            }

            return;
        }

        foreach (var line in lines)
        {
            _writer.WriteLine(line.ToString());
        }
    }

    public void Dispose()
    {
        if (_html)
        {
            _writer.WriteLine(TraceHtml.Foot);
        }

        _writer.Dispose();
    }
}

/// <summary>
/// Prints the trace that <c>--trace</c> selects, and writes the files that
/// <c>--log</c> and <c>--trace-file</c> name.
///
/// With no trace file, the trace is printed on standard error. Standard
/// output holds only the result of a command, so a pipe or a script that
/// reads it is not affected.
///
/// With a trace file, the trace is written to the file and not printed. The
/// file also holds each command line and every line the command wrote to
/// standard output and standard error, in the order they were written, so it
/// is the whole record of a run. The command still prints those lines.
///
/// The log file holds each <c>_BLE_IO</c> line with the time it was logged in
/// front of it, which is the input of <c>zaffre trace</c>. It includes the
/// plaintext lines, so it holds what the commands carried.
/// </summary>
internal sealed class Tracer : IDisposable
{
    private readonly LinkLog _log;
    private readonly Printed _printed;
    private readonly TransmissionAssembler _assembler = new();
    private readonly TraceFormatter _formatter = new();
    private readonly TracePrinter _printer = new(Console.Error);
    private readonly HashSet<string> _written = [];
    private readonly Dictionary<string, TraceFile> _files = [];
    private readonly Lock _gate = new();
    private IDisposable? _subscription;
    private IDisposable? _copied;
    private TraceView _view;
    private StreamWriter? _logFile;
    private string? _logPath;
    private string? _path;

    public Tracer(LinkLog log, Printed printed)
    {
        _log = log;
        _printed = printed;
    }

    /// <summary>True while a trace is made. <c>update</c> then draws no progress bar, which the trace lines would break up on a terminal and which is no use in a file.</summary>
    public bool IsPrinting => _view != TraceView.None;

    /// <summary>The trace file of the command that is running. <c>zaffre trace</c> writes its lines to it.</summary>
    public TraceFile? File => _path is null ? null : _files[_path];

    /// <summary>The width a note is wrapped to: the terminal's on standard error, and the default in a file.</summary>
    public int NoteWidth => File is null ? _printer.NoteWidth : TraceFormatter.DefaultNoteWidth;

    /// <summary>
    /// Sets what is traced and which files are written, for the command that
    /// is about to run. A line of a shell can select its own. A log file that
    /// an earlier line of the same run wrote is added to, and any other is
    /// replaced. A trace file stays open until the run ends, so that a line
    /// that selects it again adds to it.
    /// </summary>
    public void Select(TraceView view, FileInfo? log, FileInfo? traceFile)
    {
        lock (_gate)
        {
            Emit(_assembler.Flush());
            _view = view;
            if (log?.FullName != _logPath)
            {
                _logFile?.Dispose();
                _logFile = null;
                _logPath = log?.FullName;
                if (_logPath is not null)
                {
                    try
                    {
                        _logFile = new StreamWriter(_logPath, append: !_written.Add(_logPath)) { AutoFlush = true };
                    }
                    catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
                    {
                        // The command has not run, which is exit code 2, as
                        // it is for the file of shell and of run.
                        _logPath = null;
                        throw new ArgumentException($"--log: {ex.Message}");
                    }
                }
            }

            _path = traceFile?.FullName;
            if (_path is not null && !_files.ContainsKey(_path))
            {
                try
                {
                    _files[_path] = new TraceFile(_path, view);
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
                {
                    _path = null;
                    throw new ArgumentException($"--trace-file: {ex.Message}");
                }
            }

            if (_view == TraceView.None && _logFile is null)
            {
                _subscription?.Dispose();
                _subscription = null;
            }
            else
            {
                _subscription ??= _log.Subscribe(Take);
            }

            if (_path is null)
            {
                _copied?.Dispose();
                _copied = null;
            }
            else
            {
                _copied ??= _printed.Subscribe(Take);
            }
        }
    }

    /// <summary>
    /// Writes the command line that is about to run to the trace file, when
    /// there is one. <paramref name="command"/> is the line as it was typed,
    /// after <c>$ zaffre</c> for a command of the tool or <c>&gt;</c> for a
    /// line of a shell.
    /// </summary>
    public void Began(string command)
    {
        lock (_gate)
        {
            File?.Write([new TraceLine([new(command, TraceStyle.Command)])]);
        }
    }

    public void Dispose()
    {
        Select(TraceView.None, null, null);
        lock (_gate)
        {
            foreach (var file in _files.Values)
            {
                file.Dispose();
            }

            _files.Clear();
        }
    }

    private void Take(IoLine line)
    {
        lock (_gate)
        {
            _logFile?.WriteLine($"{line.Time?.ToString(IoLine.TimeFormat)} {line.Text}");
            if (_view != TraceView.None)
            {
                Emit(_assembler.Add(line));
            }
        }
    }

    private void Take(PrintedLine line)
    {
        lock (_gate)
        {
            File?.Write([new TraceLine([new(line.Text, line.Error ? TraceStyle.Error : TraceStyle.Result)])]);
        }
    }

    private void Emit(IEnumerable<Transmission> transmissions)
    {
        if (File is { } file)
        {
            foreach (var transmission in transmissions)
            {
                file.Write(_formatter.Format(transmission, file.Formatted(_view), NoteWidth));
            }
        }
        else
        {
            _printer.Print(transmissions.SelectMany(t => _formatter.Format(t, _view, NoteWidth)));
        }
    }
}

/// <summary>
/// Writes trace lines to standard output or standard error. The lines are
/// coloured when the stream is a terminal that takes colour, and are plain
/// text otherwise, so that a trace sent to a file has no escape codes.
/// </summary>
internal sealed class TracePrinter(TextWriter writer)
{
    private readonly IAnsiConsole _console = AnsiConsole.Create(new AnsiConsoleSettings { Out = new AnsiConsoleOutput(writer) });

    /// <summary>The narrowest a note is made. A terminal of fewer than 123 columns then breaks each line that has a note.</summary>
    private const int NarrowestNote = 40;

    /// <summary>
    /// The width a note is wrapped to. On a terminal it is what is left of a
    /// line after the note column, the bar, and one column that stays empty,
    /// because a terminal starts a new line after a character in its last
    /// column. A file or a pipe has no width, and takes the default.
    /// </summary>
    public int NoteWidth => _console.Profile.Out.IsTerminal
        ? Math.Max(NarrowestNote, _console.Profile.Width - TraceFormatter.NoteColumn - 3)
        : TraceFormatter.DefaultNoteWidth;

    public void Print(IEnumerable<TraceLine> lines)
    {
        var profile = _console.Profile;
        var coloured = profile.Out.IsTerminal && profile.Capabilities.Ansi && profile.Capabilities.ColorSystem != ColorSystem.NoColors;
        foreach (var line in lines)
        {
            if (coloured)
            {
                _console.MarkupLine(string.Concat(line.Spans.Select(Drawn)));
            }
            else
            {
                writer.WriteLine(line.ToString());
            }
        }
    }

    private static string Drawn(TraceSpan span)
    {
        var text = Markup.Escape(span.Text);
        return Colour(span.Style) is { } colour ? $"[{colour}]{text}[/]" : text;
    }

    /// <summary>The colours of the <c>scan</c> table, given to the parts of a trace line.</summary>
    private static string? Colour(TraceStyle style) => style switch
    {
        TraceStyle.Quiet => Commands.Quiet,
        TraceStyle.Write => Commands.High,
        TraceStyle.Read => Commands.Strong,
        TraceStyle.Name => Commands.Id,
        TraceStyle.Failure => Commands.Weak,
        TraceStyle.Header => Commands.Low,
        TraceStyle.Type => Commands.Id,
        TraceStyle.Key => Commands.Strong,
        TraceStyle.Tag => Commands.Weak,
        TraceStyle.Ciphertext => Commands.High,
        TraceStyle.Plaintext => Commands.Fair,
        _ => null,
    };
}
