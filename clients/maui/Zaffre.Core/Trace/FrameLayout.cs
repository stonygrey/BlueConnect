// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using StonyGrey.BlueConnect.Secure;

namespace Zaffre.Trace;

/// <summary>What a byte of a segment or a frame is.</summary>
public enum ByteRole
{
    /// <summary>Byte 0 of a segment: the sequence number and the START, END, and ABORT flags.</summary>
    SegmentHeader,

    /// <summary>Byte 0 of a frame.</summary>
    FrameType,

    /// <summary>A Noise ephemeral public key, 32 bytes, sent in the clear.</summary>
    EphemeralKey,

    /// <summary>A Noise static public key, 32 bytes, encrypted.</summary>
    StaticKey,

    /// <summary>The 16-byte tag of the encrypted static key.</summary>
    KeyTag,

    /// <summary>The encrypted handshake payload, which is the endorsement.</summary>
    Payload,

    /// <summary>The 16-byte tag of the handshake payload. An empty payload still has it.</summary>
    PayloadTag,

    /// <summary>The body of a sealed frame, without its tag.</summary>
    Ciphertext,

    /// <summary>The 16-byte tag of a sealed frame.</summary>
    Tag,

    /// <summary>An encoded request or response.</summary>
    Plaintext,

    /// <summary>Bytes of no layout this class has: a frame of another type, a handshake message of another length, or a segment whose frame the log does not have.</summary>
    Data,
}

/// <summary>
/// A run of bytes that have one role. <see cref="Note"/> is one statement of
/// what the run is, which the trace prints beside it when notes are asked
/// for.
/// </summary>
public readonly record struct ByteRun(ByteRole Role, int Offset, int Length, string? Note = null);

/// <summary>
/// The layout of a frame, by the role of each byte. A handshake message is
/// recognised by its length and its direction, because the frame does not
/// say which message of which pattern it is. The central is the initiator of
/// every session, so a write is the initiator's message and a read is the
/// peripheral's.
/// </summary>
public static class FrameLayout
{
    private const int Key = LinkProtocol.KeyLength;

    private const int Tag = LinkProtocol.TagLength;

    private sealed record Part(ByteRole Role, int Length, string Note);

    private sealed record Handshake(IoDirection Direction, string Name, string Note, Part[] Parts)
    {
        public int Length { get; } = Parts.Sum(p => p.Length);
    }

    private static readonly Part CentralEphemeral = new(ByteRole.EphemeralKey, Key, "The central's ephemeral public key.");

    private static readonly Part PeripheralEphemeral = new(ByteRole.EphemeralKey, Key, "The peripheral's ephemeral public key.");

    private static readonly Part CentralStatic = new(ByteRole.StaticKey, Key, "The central's static public key, encrypted.");

    private static readonly Part PeripheralStatic = new(ByteRole.StaticKey, Key, "The peripheral's static public key, encrypted.");

    private static readonly Part KeyTag = new(ByteRole.KeyTag, Tag, "The tag of the encrypted static key.");

    private static readonly Part EmptyPayloadTag = new(ByteRole.PayloadTag, Tag, "The tag of the empty handshake payload.");

    private static readonly Handshake[] Handshakes =
    [
        new(
            IoDirection.Write,
            "XX message 1",
            "The central opened the session with Noise XX message 1.",
            [CentralEphemeral]),
        new(
            IoDirection.Read,
            "XX message 2",
            "The peripheral answered with XX message 2.",
            [PeripheralEphemeral, PeripheralStatic, KeyTag, EmptyPayloadTag]),
        new(
            IoDirection.Write,
            "XX message 3",
            "The central completed the handshake with XX message 3.",
            [CentralStatic, KeyTag, EmptyPayloadTag]),
        new(
            IoDirection.Write,
            "XX message 3 with endorsement",
            "The central completed the handshake with XX message 3 and its endorsement.",
            [
                CentralStatic,
                KeyTag,
                new(ByteRole.Payload, ClientEndorsement.BlobLength, "The central's endorsement, encrypted."),
                new(ByteRole.PayloadTag, Tag, "The tag of the endorsement."),
            ]),
        new(
            IoDirection.Write,
            "IK message 1",
            "The central opened the session with Noise IK message 1.",
            [CentralEphemeral, CentralStatic, KeyTag, EmptyPayloadTag]),
        new(
            IoDirection.Read,
            "IK message 2",
            "The peripheral completed the handshake with IK message 2.",
            [PeripheralEphemeral, EmptyPayloadTag]),
    ];

    /// <summary>
    /// What a frame is, in a few words: <c>encrypted</c>, <c>handshake</c>
    /// and the message's name when its length is a known one, or the type
    /// byte of any other frame.
    /// </summary>
    public static string Describe(ReadOnlySpan<byte> frame, IoDirection direction)
    {
        if (frame.Length == 0)
        {
            return "empty";
        }

        return frame[0] switch
        {
            FrameType.Encrypted => "encrypted",
            FrameType.Handshake => Find(frame.Length - 1, direction) is { } handshake ? $"handshake  {handshake.Name}" : "handshake",
            FrameType.Plaintext => "plaintext (reserved)",
            var type => $"type 0x{type:X2}",
        };
    }

    /// <summary>What a frame is, as the sentence the trace prints beside it.</summary>
    public static string Note(ReadOnlySpan<byte> frame, IoDirection direction)
    {
        if (frame.Length == 0)
        {
            return "A frame with no bytes.";
        }

        var body = frame.Length - 1;
        return frame[0] switch
        {
            FrameType.Encrypted when body >= Tag =>
                $"The frame that carried the {(direction == IoDirection.Write ? "request" : "response")}.",
            FrameType.Encrypted => "An encrypted frame that is shorter than its tag.",
            FrameType.Handshake => Find(body, direction)?.Note ?? "A handshake message of a length the link does not send.",
            FrameType.Plaintext => "A frame of type 00, which is reserved.",
            _ => "A frame of a type the link does not define.",
        };
    }

    /// <summary>The runs of a frame, in order. They cover every byte.</summary>
    public static IReadOnlyList<ByteRun> Runs(ReadOnlySpan<byte> frame, IoDirection direction)
    {
        var runs = new List<ByteRun>();
        if (frame.Length == 0)
        {
            return runs;
        }

        var body = frame.Length - 1;
        if (frame[0] == FrameType.Encrypted && body >= Tag)
        {
            runs.Add(new ByteRun(ByteRole.FrameType, 0, 1, "Frame type 02 is encrypted."));
            Add(runs, ByteRole.Ciphertext, body - Tag, direction == IoDirection.Write ? "The request, encrypted." : "The response, encrypted.");
            Add(runs, ByteRole.Tag, Tag, "The authentication tag.");
        }
        else if (frame[0] == FrameType.Handshake)
        {
            runs.Add(new ByteRun(ByteRole.FrameType, 0, 1, "Frame type 01 is handshake."));
            if (Find(body, direction) is { } handshake)
            {
                foreach (var part in handshake.Parts)
                {
                    Add(runs, part.Role, part.Length, part.Note);
                }
            }
            else
            {
                Add(runs, ByteRole.Data, body, "The body of the handshake message.");
            }
        }
        else
        {
            runs.Add(new ByteRun(ByteRole.FrameType, 0, 1, frame[0] == FrameType.Plaintext
                ? "Frame type 00 is reserved."
                : frame[0] == FrameType.Encrypted ? "Frame type 02 is encrypted." : $"Frame type {frame[0]:X2} is not one the link defines."));
            Add(runs, ByteRole.Data, body, "The body of the frame.");
        }

        return runs;
    }

    /// <summary>
    /// The runs of one segment: its header, and then the runs of the frame
    /// that fall in the <paramref name="length"/> bytes the segment carries
    /// from <paramref name="offset"/> of the frame. The offsets returned are
    /// offsets in the segment. A run that starts in an earlier segment has no
    /// note here, because the note is beside its first byte.
    /// </summary>
    public static IReadOnlyList<ByteRun> SegmentRuns(IReadOnlyList<ByteRun> frame, int offset, int length)
    {
        var runs = new List<ByteRun> { new(ByteRole.SegmentHeader, 0, 1) };
        foreach (var run in frame)
        {
            var start = Math.Max(run.Offset, offset);
            var end = Math.Min(run.Offset + run.Length, offset + length);
            if (end > start)
            {
                runs.Add(new ByteRun(run.Role, 1 + start - offset, end - start, start == run.Offset ? run.Note : null));
            }
        }

        return runs;
    }

    internal static string Count(int count, string noun) => count == 1 ? $"1 {noun}" : $"{count} {noun}s";

    private static Handshake? Find(int length, IoDirection direction)
        => Handshakes.FirstOrDefault(h => h.Direction == direction && h.Length == length);

    private static void Add(List<ByteRun> runs, ByteRole role, int length, string note)
    {
        if (length > 0)
        {
            var last = runs[^1];
            runs.Add(new ByteRun(role, last.Offset + last.Length, length, note));
        }
    }
}
