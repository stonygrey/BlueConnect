// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using StonyGrey.BlueConnect.Core;
using StonyGrey.BlueConnect.Secure;

namespace Zaffre.Trace;

/// <summary>
/// What one side sent at one time, at each layer the log has it: the request
/// or response (<see cref="Plain"/>), the frame that carried it (<see
/// cref="Frame"/>, with its type byte), and the segments that carried the
/// frame. A handshake frame has no <see cref="Plain"/>. A layer the log does
/// not have is null or empty. <see cref="Time"/> is the time of the first
/// line.
/// </summary>
public sealed record Transmission(IoDirection Direction, DateTimeOffset? Time, byte[]? Plain, byte[]? Frame, IReadOnlyList<byte[]> Segments);

/// <summary>
/// Joins <c>_BLE_IO</c> lines into <see cref="Transmission"/>s. The link
/// logs a write from the top down: the plaintext, the frame, and then each
/// segment. It logs a read from the bottom up: each segment, the frame, and
/// then the plaintext. A line that does not continue the transmission in
/// progress ends it, so a log that lacks a layer still gives one
/// transmission for each frame.
/// </summary>
public sealed class TransmissionAssembler
{
    private Pending? _pending;

    /// <summary>Takes the next line, and returns each transmission it completes.</summary>
    public IEnumerable<Transmission> Add(IoLine line)
    {
        if (_pending is { } pending && !pending.Continues(line))
        {
            _pending = null;
            yield return pending.Taken();
        }

        _pending ??= new Pending(line.Direction, line.Time);
        _pending.Take(line);
        if (_pending.IsComplete)
        {
            pending = _pending;
            _pending = null;
            yield return pending.Taken();
        }
    }

    /// <summary>
    /// Returns the transmission in progress, if there is one. A read of a
    /// sealed frame waits for its plaintext line, which a log without
    /// plaintext does not have, so the caller calls this at the end of the
    /// input.
    /// </summary>
    public IEnumerable<Transmission> Flush()
    {
        if (_pending is { } pending)
        {
            _pending = null;
            yield return pending.Taken();
        }
    }

    private sealed class Pending(IoDirection direction, DateTimeOffset? time)
    {
        private readonly List<byte[]> _segments = [];
        private byte[]? _plain;
        private byte[]? _frame;
        private bool _segmentsEnded;
        private bool _aborted;

        private bool IsSealed => _frame is { Length: > 0 } frame && frame[0] == FrameType.Encrypted;

        public bool IsComplete => direction == IoDirection.Write
            ? _segmentsEnded
            : _aborted || _plain is not null || (_frame is not null && !IsSealed);

        public bool Continues(IoLine line)
        {
            if (line.Direction != direction)
            {
                return false;
            }

            return (direction, line.Kind) switch
            {
                (IoDirection.Write, IoKind.Plain) => false,
                (IoDirection.Write, IoKind.Message) => _frame is null && _segments.Count == 0 && (line.Bytes is [FrameType.Encrypted, ..]) == (_plain is not null),
                (IoDirection.Write, _) => !_segmentsEnded,
                (IoDirection.Read, IoKind.Segment) => _frame is null && _plain is null && !_segmentsEnded,
                (IoDirection.Read, IoKind.Message) => _frame is null && _plain is null,
                _ => IsSealed && _plain is null,
            };
        }

        public void Take(IoLine line)
        {
            switch (line.Kind)
            {
                case IoKind.Plain:
                    _plain = line.Bytes;
                    break;
                case IoKind.Message:
                    _frame = line.Bytes;
                    break;
                default:
                    _segments.Add(line.Bytes);
                    var flags = line.Bytes.Length > 0 ? SegmentHeader.Flags(line.Bytes[0]) : SegmentHeader.Abort;
                    _aborted = SegmentHeader.Has(flags, SegmentHeader.Abort);
                    _segmentsEnded = _aborted || SegmentHeader.Has(flags, SegmentHeader.End);
                    break;
            }
        }

        public Transmission Taken() => new(direction, time, _plain, _frame, _segments);
    }
}
