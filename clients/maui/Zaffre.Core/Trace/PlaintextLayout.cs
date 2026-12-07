// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Buffers.Binary;
using System.Formats.Cbor;
using System.Globalization;
using System.Text;

using Google.Protobuf.Reflection;

using ApplicationRequest = Zaffre.Protocol.Request;
using ApplicationResponse = Zaffre.Protocol.Response;
using LinkRequest = StonyGrey.BlueConnect.Link.Protocol.Request;
using LinkResponse = StonyGrey.BlueConnect.Link.Protocol.Response;
using McuMgrRequest = StonyGrey.BlueConnect.Link.Protocol.McuMgrRequest;
using McuMgrResponse = StonyGrey.BlueConnect.Link.Protocol.McuMgrResponse;

namespace Zaffre.Trace;

/// <summary>
/// The layout of a request or a response before it is sealed: one run for
/// each protobuf field, with a note that names the field and gives its
/// value. The trace prints each run on its own row, so that a reader can
/// check an encoding byte by byte.
///
/// It reads the wire format itself and takes the names from the descriptors
/// of <c>link.proto</c> and <c>application.proto</c>, which describe the one
/// message between them. Google.Protobuf decodes a message to its values and
/// does not report which bytes each field took. A field number that neither
/// file declares is given a run and its number, so a message from a newer
/// peripheral is still accounted for.
///
/// The frame of an MCUmgr request or response is taken further: its SMP
/// header is one run, and each entry of its CBOR map is one.
/// </summary>
public static class PlaintextLayout
{
    private const int Varint = 0;

    private const int Fixed64 = 1;

    private const int LengthDelimited = 2;

    private const int Fixed32 = 5;

    /// <summary>The runs of a plaintext, in order. They cover every byte.</summary>
    public static IReadOnlyList<ByteRun> Runs(byte[] plain, IoDirection direction)
    {
        var runs = new List<ByteRun>();
        MessageDescriptor[] messages = direction == IoDirection.Write
            ? [LinkRequest.Descriptor, ApplicationRequest.Descriptor]
            : [LinkResponse.Descriptor, ApplicationResponse.Descriptor];
        Message(plain, 0, plain.Length, messages, parent: null, runs);
        return runs;
    }

    /// <summary>
    /// Reads the fields of one message from <paramref name="start"/> to
    /// <paramref name="end"/>. <paramref name="messages"/> is the message's
    /// descriptor, or the two descriptors of a request or a response.
    /// <paramref name="parent"/> is the name of the field that holds the
    /// message, and null for the request or response itself.
    /// </summary>
    private static void Message(byte[] bytes, int start, int end, IReadOnlyList<MessageDescriptor> messages, string? parent, List<ByteRun> runs)
    {
        var at = start;
        while (at < end)
        {
            var from = at;
            if (!TryVarint(bytes, ref at, end, out var tag))
            {
                Rest(from);
                return;
            }

            var number = (int)(tag >> 3);
            var field = messages.Select(m => m.FindFieldByNumber(number)).FirstOrDefault(f => f is not null);
            var name = field is null
                ? $"Field {number}, not in the .proto files"
                : parent is null ? $"Field {number}, {field.Name}" : $"Field {number} of {parent}, {field.Name}";
            switch ((int)(tag & 7))
            {
                case Varint when TryVarint(bytes, ref at, end, out var value):
                    Add(from, at, $"{name}: {Number(field, value)}.");
                    break;
                case Fixed64 when end - at >= 8:
                    var eight = BinaryPrimitives.ReadUInt64LittleEndian(bytes.AsSpan(at));
                    at += 8;
                    Add(from, at, $"{name}: {Fixed(field, eight, BitConverter.UInt64BitsToDouble(eight).ToString("R", CultureInfo.InvariantCulture))}.");
                    break;
                case Fixed32 when end - at >= 4:
                    var four = BinaryPrimitives.ReadUInt32LittleEndian(bytes.AsSpan(at));
                    at += 4;
                    Add(from, at, $"{name}: {Fixed(field, four, BitConverter.UInt32BitsToSingle(four).ToString("R", CultureInfo.InvariantCulture))}.");
                    break;
                case LengthDelimited when TryVarint(bytes, ref at, end, out var declared) && declared <= (ulong)(end - at):
                    var length = (int)declared;
                    if (field?.FieldType == FieldType.Message)
                    {
                        Add(from, at, $"{name}: {Kind(field)}{Size(length)}");
                        Message(bytes, at, at + length, [field.MessageType], field.Name, runs);
                    }
                    else if (field is not null && IsSmpFrame(field))
                    {
                        Add(from, at, $"{name}: an SMP frame of {FrameLayout.Count(length, "byte")}.");
                        Smp(bytes, at, at + length, runs);
                    }
                    else
                    {
                        Add(from, at + length, $"{name}: {Text(field, bytes.AsSpan(at, length))}.");
                    }

                    at += length;
                    break;
                default:
                    Rest(from);
                    return;
            }
        }

        void Add(int from, int to, string note) => runs.Add(new ByteRun(ByteRole.Plaintext, from, to - from, note));

        // A tag or a length that runs past the end of the message, or a wire
        // type protobuf no longer uses. What follows cannot be read as fields.
        void Rest(int from) => Add(from, end, "Bytes that are not a protobuf field.");
    }

    /// <summary>What a field that holds a message is, when it is a member of the <c>op</c> or the <c>result</c> oneof.</summary>
    private static string Kind(FieldDescriptor field) => field.ContainingOneof?.Name switch
    {
        "op" => "the command, ",
        "result" => "the result, ",
        _ => string.Empty,
    };

    // proto3 does not encode a field that holds its default value, so
    // set-led with on=false is a message of no bytes.
    private static string Size(int length)
        => length > 0 ? $"a message of {FrameLayout.Count(length, "byte")}." : "an empty message.";

    private static bool IsSmpFrame(FieldDescriptor field)
        => field.FieldType == FieldType.Bytes
            && (field.ContainingType == McuMgrRequest.Descriptor || field.ContainingType == McuMgrResponse.Descriptor);

    private static string Number(FieldDescriptor? field, ulong value) => field?.FieldType switch
    {
        FieldType.Bool => value != 0 ? "true" : "false",
        FieldType.Enum => field.EnumType.FindValueByNumber((int)value)?.Name ?? value.ToString(CultureInfo.InvariantCulture),
        FieldType.SInt32 or FieldType.SInt64 => ((long)(value >> 1) ^ -(long)(value & 1)).ToString(CultureInfo.InvariantCulture),
        FieldType.Int32 or FieldType.Int64 => ((long)value).ToString(CultureInfo.InvariantCulture),
        _ => value.ToString(CultureInfo.InvariantCulture),
    };

    /// <summary>A value of 4 or 8 bytes. <paramref name="real"/> is the same bits read as a float or a double.</summary>
    private static string Fixed(FieldDescriptor? field, ulong bits, string real) => field?.FieldType switch
    {
        FieldType.Double or FieldType.Float => real,
        FieldType.SFixed64 => ((long)bits).ToString(CultureInfo.InvariantCulture),
        FieldType.SFixed32 => ((int)bits).ToString(CultureInfo.InvariantCulture),
        FieldType.Fixed64 or FieldType.Fixed32 => bits.ToString(CultureInfo.InvariantCulture),
        _ => $"0x{bits:X}",
    };

    private static string Text(FieldDescriptor? field, ReadOnlySpan<byte> content) => field?.FieldType switch
    {
        FieldType.String => CommandDecoder.Quoted(Encoding.UTF8.GetString(content)),
        null or FieldType.Bytes => content.Length == 0 ? "no bytes" : CommandDecoder.Bytes(content),
        _ => $"{FrameLayout.Count(content.Length, "byte")} of packed values",
    };

    private static bool TryVarint(byte[] bytes, ref int at, int end, out ulong value)
    {
        value = 0;
        for (var shift = 0; shift < 64 && at < end; shift += 7)
        {
            var next = bytes[at++];
            value |= (ulong)(next & 0x7F) << shift;
            if ((next & 0x80) == 0)
            {
                return true;
            }
        }

        return false;
    }

    /// <summary>The runs of an SMP frame: its 8-byte header, and the parts of the CBOR map after it.</summary>
    private static void Smp(byte[] bytes, int start, int end, List<ByteRun> runs)
    {
        if (end - start < CommandDecoder.SmpHeaderLength)
        {
            if (end > start)
            {
                runs.Add(new ByteRun(ByteRole.Plaintext, start, end - start, "Fewer bytes than the 8 of an SMP header."));
            }

            return;
        }

        var header = bytes.AsSpan(start, CommandDecoder.SmpHeaderLength);
        var (group, name) = CommandDecoder.SmpGroup(header);

        // The name is after the group's name in what SmpCommand returns.
        var command = CommandDecoder.SmpCommand(bytes.AsSpan(start, end - start)) is { } named ? $" ({named[(name!.Length + 1)..]})" : string.Empty;
        runs.Add(new ByteRun(
            ByteRole.Plaintext,
            start,
            CommandDecoder.SmpHeaderLength,
            $"SMP header: {CommandDecoder.SmpOperation(header)}, group {group}{(name is null ? string.Empty : $" ({name})")}, command {header[7]}{command}, sequence {header[6]}."));
        Cbor(bytes, start + CommandDecoder.SmpHeaderLength, end, runs);
    }

    /// <summary>The runs of a CBOR map: its first byte or bytes, one run for each entry, and the byte that ends a map of indefinite length.</summary>
    private static void Cbor(byte[] bytes, int start, int end, List<ByteRun> runs)
    {
        if (end == start)
        {
            return;
        }

        var reader = new CborReader(bytes.AsMemory(start, end - start), CborConformanceMode.Lax);
        var at = start;

        // The reader counts down the bytes it has left, which gives the
        // bytes each read took.
        void Add(string note)
        {
            var to = end - reader.BytesRemaining;
            if (to > at)
            {
                runs.Add(new ByteRun(ByteRole.Plaintext, at, to - at, note));
                at = to;
            }
        }

        try
        {
            if (reader.PeekState() != CborReaderState.StartMap)
            {
                runs.Add(new ByteRun(ByteRole.Plaintext, start, end - start, "A CBOR value that is not a map."));
                return;
            }

            var entries = reader.ReadStartMap();
            Add(entries switch
            {
                null => "A CBOR map of indefinite length.",
                1 => "A CBOR map of 1 entry.",
                var count => $"A CBOR map of {count} entries.",
            });
            while (reader.PeekState() != CborReaderState.EndMap)
            {
                var key = reader.PeekState() == CborReaderState.TextString ? reader.ReadTextString() : CommandDecoder.Cbor(reader);
                Add($"{key} = {CommandDecoder.Cbor(reader)}.");
            }

            reader.ReadEndMap();
            Add("The end of the map.");
            if (at < end)
            {
                runs.Add(new ByteRun(ByteRole.Plaintext, at, end - at, "Bytes after the end of the map."));
            }
        }
        catch (Exception ex) when (ex is CborContentException or InvalidOperationException or FormatException)
        {
            runs.Add(new ByteRun(ByteRole.Plaintext, at, end - at, "Bytes that are not CBOR."));
        }
    }
}
