// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Net;
using System.Text;

namespace Zaffre.Trace;

/// <summary>
/// A trace as an HTML page. Each line is a <c>div</c> that holds the line as
/// <see cref="TraceFormatter"/> lays it out, so the page reads as the text
/// trace does, and each piece of a line is a <c>span</c> whose class is the
/// name of its <see cref="TraceStyle"/> in lower case. The colours are in the
/// page's own style sheet, for a light and for a dark background, and the
/// page refers to no other file. They are not the colours of the terminal
/// trace, which are chosen for a dark terminal and are pale on a white page.
/// The direction, the segment header byte, and the frame type byte are
/// filled with their colour, because each is two characters and two colours
/// of thin text are hard to tell apart.
///
/// The page has a checkbox for each of the five words of <c>--trace</c>. A
/// trace that is written to a page is formatted with every layer, the bytes,
/// and the notes, and the style sheet hides the lines of a box that is not
/// checked. The rules use the <c>:has()</c> selector on the boxes, so the
/// page has no script. A line has the class <c>c</c>, <c>f</c>, or <c>s</c>
/// for its layer, <c>x</c> when it is a row of bytes, and <c>n</c> when it
/// has only a note.
///
/// The time and the direction are on the first line that is shown of a
/// transmission, and which line that is depends on the boxes. So each line
/// that can be the first has them and the spaces that replace them, and the
/// style sheet shows one of the two. The lines of a transmission are in a
/// <c>div</c> whose classes <c>hc</c> and <c>hf</c> say that it has a command
/// line and a frame line, because the frame line is the first of a handshake,
/// which has no command.
///
/// The page is written as the trace is made: <see cref="Head"/> when the
/// file is opened, <see cref="Block"/> for each transmission and each line
/// that is not trace, and <see cref="Foot"/> when it is closed. A browser
/// shows a page that lacks the foot, which is what a run that was killed
/// leaves.
/// </summary>
public static class TraceHtml
{
    /// <summary>The end of the page.</summary>
    public const string Foot = "</div>\n</body>\n</html>";

    /// <summary>What a trace that is written to a page is formatted with, whatever its boxes show at first.</summary>
    public const TraceView Whole = TraceView.All | TraceView.Notes;

    /// <summary>The boxes, in the order of the page: the flag, the id of the box, and its label.</summary>
    private static readonly (TraceView View, string Id, string Label)[] Boxes =
    [
        (TraceView.Commands, "show-commands", "commands"),
        (TraceView.Frames, "show-frames", "frames"),
        (TraceView.Segments, "show-segments", "segments"),
        (TraceView.Hex, "show-hex", "hex"),
        (TraceView.Notes, "show-notes", "notes"),
    ];

    /// <summary>
    /// The page's icon: the Zaffre app icon of
    /// <c>clients/maui/Zaffre/Resources/AppIcon</c>, the white foreground of
    /// <c>appiconfg.svg</c> on the blue square of <c>appicon.svg</c>, as a
    /// <c>data:</c> URL. The page carries it because it refers to no other file.
    /// </summary>
    private static readonly string Icon = "data:image/svg+xml;base64," + Convert.ToBase64String(Encoding.UTF8.GetBytes(
        """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 456 456">
        <rect width="456" height="456" fill="#0014A8"/>
        <g transform="translate(-42.1062,64.814)" fill="none" stroke="white" stroke-width="30" stroke-linecap="round">
        <path d="M366,132C366,93.599 334.401,62 296,62"/>
        <path d="M420,132C420,63.976 364.024,8 296,8"/>
        </g>
        <path transform="translate(-103.897,185.841)" fill="white" d="M182.004,197.345L188.754,164.861L307.441,25.642L211.394,25.642L218.566,-8.811L367.207,-8.811L361.019,23.533L241.066,163.595C253.816,163.314 261.176,163.174 263.144,163.174C272.144,163.174 284.566,163.08 300.41,162.892L349.066,162.892L341.894,197.345L182.004,197.345Z"/>
        </svg>
        """));

    /// <summary>
    /// The start of the page, up to the opening of the element that holds
    /// the lines. The boxes of <paramref name="shown"/> are checked.
    /// </summary>
    public static string Head(string title, TraceView shown)
    {
        var boxes = string.Join('\n', Boxes.Select(box =>
            $"<label><input type=\"checkbox\" id=\"{box.Id}\"{(shown.HasFlag(box.View) ? " checked" : string.Empty)}> {box.Label}</label>"));
        return $$"""
            <!doctype html>
            <html lang="en">
            <head>
            <meta charset="utf-8">
            <link rel="icon" href="{{Icon}}">
            <title>{{WebUtility.HtmlEncode(title)}}</title>
            <style>
            :root {
              color-scheme: light dark;
              --page: #ffffff; --text: #1f2328;
              --quiet: #64748b; --write: #2563eb; --read: #047857; --name: #7c3aed; --failure: #dc2626;
              --header: #a21caf; --type: #b45309; --key: #0f766e; --tag: #e11d48; --ciphertext: #2563eb; --plaintext: #c2410c;
            }
            @media (prefers-color-scheme: dark) {
              :root {
                --page: #111318; --text: #e6e8eb;
                --quiet: #94a3b8; --write: #60a5fa; --read: #34d399; --name: #a78bfa; --failure: #f87171;
                --header: #e879f9; --type: #fbbf24; --key: #2dd4bf; --tag: #fb7185; --ciphertext: #60a5fa; --plaintext: #fb923c;
              }
            }
            body { margin: 0 1.5rem 1.5rem; background: var(--page); color: var(--text); }
            header { position: sticky; top: 0; display: flex; flex-wrap: wrap; gap: 0.25rem 1.25rem; padding: 0.75rem 0; margin-bottom: 0.75rem; background: var(--page); border-bottom: 1px solid var(--quiet); font: 13px system-ui, sans-serif; }
            header label { display: flex; align-items: center; gap: 0.35rem; }
            .trace { font: 13px/1.45 ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; }
            .ln { white-space: pre; min-height: 1.45em; }
            .quiet { color: var(--quiet); }

            /* The direction is an arrow on its colour. It is two columns wide, as -> is in the text trace,
               whatever width the font draws the arrow at. */
            .write, .read { display: inline-block; width: 2ch; text-align: center; color: var(--page); border-radius: 3px; font-weight: 700; }
            .write { background: var(--write); }
            .read { background: var(--read); }
            .name { color: var(--name); font-weight: 600; }
            .failure, .error { color: var(--failure); }

            /* The two bytes that say what the others are, filled. The margin takes back the width of the padding. */
            .header, .type { color: var(--page); border-radius: 3px; padding: 0 0.35ch; margin: 0 -0.35ch; }
            .header { background: var(--header); }
            .type { background: var(--type); }
            .key { color: var(--key); }
            .tag { color: var(--tag); }
            .ciphertext { color: var(--ciphertext); }
            .plaintext { color: var(--plaintext); }
            .command, .result, .error { font-weight: 600; }

            /* A box that is not checked hides its lines. A row of bytes has the class of its layer too. */
            body:has(#show-commands:not(:checked)) .c,
            body:has(#show-frames:not(:checked)) .f,
            body:has(#show-segments:not(:checked)) .s,
            body:has(#show-hex:not(:checked)) .x,
            body:has(#show-notes:not(:checked)) .side,
            body:has(#show-notes:not(:checked)) .n { display: none; }

            /* The time and the direction are on the first line that is shown: the command, or the frame
               when no command is shown, or the first segment when neither is. */
            .at { display: var(--at, none); }
            .pad { display: var(--pad, inline); }
            .c,
            body:has(#show-commands:not(:checked)) .f,
            .tx:not(.hc) .f,
            body:has(#show-commands:not(:checked)):has(#show-frames:not(:checked)) .s1,
            body:has(#show-commands:not(:checked)) .tx:not(.hf) .s1,
            body:has(#show-frames:not(:checked)) .tx:not(.hc) .s1,
            .tx:not(.hc):not(.hf) .s1 { --at: inline; --pad: none; }
            </style>
            </head>
            <body>
            <header>
            {{boxes}}
            </header>
            <div class="trace">
            """;
    }

    /// <summary>
    /// The lines of one transmission, as <see cref="TraceFormatter.Format"/>
    /// returns them, or lines that are not trace. Text of the style <see
    /// cref="TraceStyle.Text"/> has no <c>span</c>.
    /// </summary>
    public static string Block(IReadOnlyList<TraceLine> lines)
    {
        var html = new StringBuilder();
        if (lines.All(line => line.Part == TraceView.None))
        {
            foreach (var line in lines)
            {
                html.Append("<div class=\"ln\">").Append(Spans(line.Spans)).Append("</div>");
            }

            return html.ToString();
        }

        // The time and the direction are the lead of the first line.
        var lead = Spans(lines[0].Spans.Take(lines[0].Lead));
        var pad = new string(' ', lines[0].Spans.Take(lines[0].Lead).Sum(span => span.Text.Length));
        html.Append("<div class=\"tx")
            .Append(lines.Any(line => Heads(line, TraceView.Commands)) ? " hc" : string.Empty)
            .Append(lines.Any(line => Heads(line, TraceView.Frames)) ? " hf" : string.Empty)
            .Append("\">");
        var segments = 0;
        foreach (var line in lines)
        {
            var text = line.Spans.Skip(line.Lead).Take(line.Spans.Count - line.Lead - line.Note);
            var first = Heads(line, TraceView.Commands) || Heads(line, TraceView.Frames) || (Heads(line, TraceView.Segments) && segments++ == 0);
            html.Append("<div class=\"ln ")
                .Append(line.Part.HasFlag(TraceView.Commands) ? 'c' : line.Part.HasFlag(TraceView.Frames) ? 'f' : 's')
                .Append(line.Part.HasFlag(TraceView.Hex) ? " x" : string.Empty)
                .Append(line.Spans.Count == line.Lead + line.Note ? " n" : string.Empty)
                .Append(first && line.Part == TraceView.Segments ? " s1" : string.Empty)
                .Append("\">");
            if (first)
            {
                html.Append("<span class=\"at\">").Append(lead).Append("</span><span class=\"pad\">").Append(pad).Append("</span>");
            }
            else
            {
                html.Append(Spans(line.Spans.Take(line.Lead)));
            }

            html.Append(Spans(text));
            if (line.Note > 0)
            {
                html.Append("<span class=\"side\">").Append(Spans(line.Spans.Skip(line.Spans.Count - line.Note))).Append("</span>");
            }

            html.Append("</div>");
        }

        return html.Append("</div>").ToString();
    }

    /// <summary>True for the line of a layer itself, which is not a row of its bytes and not a line that has only a note.</summary>
    private static bool Heads(TraceLine line, TraceView layer)
        => line.Part == layer && line.Spans.Count > line.Lead + line.Note;

    private static string Spans(IEnumerable<TraceSpan> spans)
    {
        var html = new StringBuilder();
        foreach (var span in spans)
        {
            // The direction is one arrow character in a page, which the
            // style sheet fills with its colour. The text trace keeps -> and
            // <-, which any terminal and any search has.
            var text = WebUtility.HtmlEncode(span switch
            {
                { Style: TraceStyle.Write, Text: "->" } => "\u2192",
                { Style: TraceStyle.Read, Text: "<-" } => "\u2190",
                _ => span.Text,
            });
            html.Append(span.Style == TraceStyle.Text ? text : $"<span class=\"{span.Style.ToString().ToLowerInvariant()}\">{text}</span>");
        }

        return html.ToString();
    }
}
