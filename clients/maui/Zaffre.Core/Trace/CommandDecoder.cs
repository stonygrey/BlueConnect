// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Buffers.Binary;
using System.Collections;
using System.Formats.Cbor;
using System.Globalization;
using System.Text;

using Google.Protobuf;
using Google.Protobuf.Reflection;

using ApplicationRequest = Zaffre.Protocol.Request;
using ApplicationResponse = Zaffre.Protocol.Response;
using LinkRequest = StonyGrey.BlueConnect.Link.Protocol.Request;
using LinkResponse = StonyGrey.BlueConnect.Link.Protocol.Response;
using McuMgrRequest = StonyGrey.BlueConnect.Link.Protocol.McuMgrRequest;
using McuMgrResponse = StonyGrey.BlueConnect.Link.Protocol.McuMgrResponse;
using Status = StonyGrey.BlueConnect.Link.Protocol.Status;

namespace Zaffre.Trace;

/// <summary>
/// A request or a response, decoded. <see cref="Name"/> is the member of the
/// <c>op</c> or <c>result</c> oneof that is set, with dashes as the tool
/// spells its commands (<c>set-led</c>), and is null when none is set.
/// <see cref="Fields"/> is that member's fields as <c>name=value</c>.
/// <see cref="Failure"/> is the status and detail of a response whose status
/// is not <c>STATUS_OK</c>. <see cref="Command"/> is the group and the name of
/// an MCUmgr command, for example <c>os tasks</c>. It is null for any other
/// command, and for an MCUmgr frame that does not say which command it is.
/// </summary>
public sealed record DecodedMessage(uint Id, string? Name, string Fields, string? Failure = null, string? Command = null);

/// <summary>
/// Decodes the plaintext of a frame with the descriptors of both .proto
/// files. <c>link.proto</c> gives the id, the status, and the link commands.
/// <c>application.proto</c> gives the application commands. The BlueConnect
/// library has only the first file, which is why this class is here and not
/// beside the link code. A command added to either file is named after a
/// rebuild. The one command this class names is <c>mcumgr</c>, whose frame it
/// decodes further: <see cref="SmpCommands"/> names the MCUmgr command that
/// the frame carries.
/// </summary>
public static class CommandDecoder
{
    /// <summary>Decodes an encoded <c>Request</c>. Null means the bytes are not a protobuf message.</summary>
    public static DecodedMessage? Request(ReadOnlySpan<byte> plain)
    {
        try
        {
            var link = LinkRequest.Parser.ParseFrom(plain);
            var member = Member(link, "op", null) ?? Member(ApplicationRequest.Parser.ParseFrom(plain), "op", null);
            return new DecodedMessage(link.Id, member?.Name, member?.Fields ?? string.Empty, Command: member?.Command);
        }
        catch (InvalidProtocolBufferException)
        {
            return null;
        }
    }

    /// <summary>
    /// Decodes an encoded <c>Response</c>. Null means the bytes are not a
    /// protobuf message. <paramref name="command"/> is <see
    /// cref="DecodedMessage.Command"/> of the request that the response
    /// answers. It names an MCUmgr response whose own frame does not say
    /// which command it is, which is the response to <c>image test</c> and
    /// to <c>image confirm</c>.
    /// </summary>
    public static DecodedMessage? Response(ReadOnlySpan<byte> plain, string? command = null)
    {
        try
        {
            var link = LinkResponse.Parser.ParseFrom(plain);
            var member = Member(link, "result", command) ?? Member(ApplicationResponse.Parser.ParseFrom(plain), "result", command);
            var failure = link.Status == Status.Ok
                ? null
                : link.Detail.Length > 0 ? $"{Words(link.Status)}: {link.Detail}" : Words(link.Status);
            return new DecodedMessage(link.Id, member?.Name, member?.Fields ?? string.Empty, failure, member?.Command);
        }
        catch (InvalidProtocolBufferException)
        {
            return null;
        }
    }

    /// <summary>
    /// The member of a oneof that is set, its fields, and the MCUmgr command
    /// when the member is an MCUmgr frame. Null when none is set.
    /// </summary>
    private static (string Name, string Fields, string? Command)? Member(IMessage message, string oneof, string? command)
    {
        var field = message.Descriptor.Oneofs.Single(o => o.Name == oneof).Accessor.GetCaseFieldDescriptor(message);
        if (field is null)
        {
            return null;
        }

        var name = field.Name.Replace('_', '-');
        return field.Accessor.GetValue(message) switch
        {
            // The frame field of these two holds an SMP header and a CBOR
            // map, so it is decoded as those and not printed as bytes.
            McuMgrRequest request => (name, Smp(request.Frame.Span), SmpCommand(request.Frame.Span)),
            McuMgrResponse response => (name, Smp(response.Frame.Span, command), SmpCommand(response.Frame.Span) ?? command),
            var value => (name, Fields((IMessage)value), null),
        };
    }

    /// <summary><c>STATUS_PERMISSION_DENIED</c> as <c>permission denied</c>.</summary>
    private static string Words(Status status)
    {
        var name = LinkResponse.Descriptor.FindFieldByNumber(LinkResponse.StatusFieldNumber).EnumType.FindValueByNumber((int)status)?.Name;
        return name is null
            ? $"status {(int)status}"
            : name.Replace("STATUS_", string.Empty, StringComparison.Ordinal).Replace('_', ' ').ToLowerInvariant();
    }

    /// <summary>
    /// Every field of a message as <c>name=value</c>. A field that holds its
    /// default value is printed too, because proto3 does not encode it and
    /// <c>interval_ms=0</c> is what the peripheral was sent.
    /// </summary>
    private static string Fields(IMessage message)
        => string.Join(' ', message.Descriptor.Fields.InDeclarationOrder().Select(f => $"{f.Name}={Value(f, f.Accessor.GetValue(message))}"));

    private static string Value(FieldDescriptor field, object? value) => value switch
    {
        null => "none",
        string text => Quoted(text),
        ByteString bytes => Bytes(bytes.Span),
        bool flag => flag ? "true" : "false",
        IMessage message => $"{{{Fields(message)}}}",
        IDictionary map => $"{{{string.Join(' ', map.Cast<DictionaryEntry>().Select(e => $"{e.Key}={Scalar(e.Value)}"))}}}",
        IEnumerable list => $"[{string.Join(' ', list.Cast<object>().Select(item => Value(field, item)))}]",
        Enum => field.EnumType.FindValueByNumber(Convert.ToInt32(value, CultureInfo.InvariantCulture))?.Name ?? Scalar(value),
        _ => Scalar(value),
    };

    private static string Scalar(object? value) => Convert.ToString(value, CultureInfo.InvariantCulture) ?? string.Empty;

    /// <summary>
    /// Text in quotation marks. A line break or a tab in it is written as
    /// <c>\n</c>, <c>\r</c>, or <c>\t</c>, so that the output of a shell
    /// command on the peripheral stays on the trace line of its response.
    /// </summary>
    internal static string Quoted(string text)
        => $"\"{text.Replace("\n", "\\n", StringComparison.Ordinal).Replace("\r", "\\r", StringComparison.Ordinal).Replace("\t", "\\t", StringComparison.Ordinal)}\"";

    /// <summary>The longest byte string that is printed whole, as hexadecimal and as text.</summary>
    private const int WholeHex = 16;

    private const int WholeText = 64;

    /// <summary>How many bytes of a longer one are printed.</summary>
    private const int LeadingHex = 8;

    private const int LeadingText = 32;

    /// <summary>
    /// Bytes as text when every one is a printable ASCII character, and as
    /// hexadecimal otherwise. A value longer than <see cref="WholeHex"/> bytes of
    /// hexadecimal or <see cref="WholeText"/> of text is cut to its start
    /// and its length, so that a chunk of a firmware image is one short
    /// value.
    /// </summary>
    internal static string Bytes(ReadOnlySpan<byte> bytes)
    {
        if (bytes.Length > 0 && !bytes.ContainsAnyExceptInRange((byte)0x20, (byte)0x7E))
        {
            return bytes.Length <= WholeText
                ? Quoted(Encoding.ASCII.GetString(bytes))
                : $"{Quoted(Encoding.ASCII.GetString(bytes[..LeadingText]))}... ({bytes.Length} bytes)";
        }

        return bytes.Length <= WholeHex
            ? $"0x{Convert.ToHexString(bytes)}"
            : $"0x{Convert.ToHexString(bytes[..LeadingHex])}... ({bytes.Length} bytes)";
    }

    internal const int SmpHeaderLength = 8;

    private const int ImageGroup = 1;

    /// <summary>The state of images command, which is <c>list</c>, <c>test</c>, and <c>confirm</c>.</summary>
    private const int ImageState = 0;

    /// <summary>The MCUmgr groups that Zephyr serves, by their numbers.</summary>
    private static readonly Dictionary<int, string> SmpGroups = new()
    {
        [0] = "os",
        [ImageGroup] = "image",
        [2] = "stat",
        [3] = "settings",
        [8] = "fs",
        [9] = "shell",
        [10] = "enum",
        [63] = "zephyr",
    };

    /// <summary>
    /// The names of the MCUmgr commands, by group and command number, as a
    /// read and as a write. The numbers are those of the Zephyr headers
    /// under <c>include/zephyr/mgmt/mcumgr/grp</c>, which give each command a
    /// description and no name. A command that <c>DeviceCommands</c> lists
    /// has the name it has there, so that the trace names a command as the
    /// MCUmgr page of the app and <c>zaffre mcumgr</c> do. That list has two
    /// names for a command that reads and writes (<c>time</c> and
    /// <c>set-time</c> are both command 4 of the os group). Any other
    /// command has a name made from its description. A command that is not
    /// here is printed as its number.
    /// </summary>
    private static readonly Dictionary<(int Group, int Command), (string Read, string Write)> SmpCommands = new()
    {
        [(0, 0)] = ("echo", "echo"),
        [(0, 1)] = ("console-echo", "console-echo"),
        [(0, 2)] = ("tasks", "tasks"),
        [(0, 3)] = ("memory", "memory"),
        [(0, 4)] = ("time", "set-time"),
        [(0, 5)] = ("reset", "reset"),
        [(0, 6)] = ("mcumgr-params", "mcumgr-params"),
        [(0, 7)] = ("info", "info"),
        [(0, 8)] = ("bootloader-info", "bootloader-info"),

        // A write of this command is test or confirm, which SmpCommand reads from the frame.
        [(ImageGroup, ImageState)] = ("list", "list"),
        [(ImageGroup, 1)] = ("upload", "upload"),
        [(ImageGroup, 2)] = ("file", "file"),
        [(ImageGroup, 3)] = ("corelist", "corelist"),
        [(ImageGroup, 4)] = ("coreload", "coreload"),
        [(ImageGroup, 5)] = ("erase", "erase"),
        [(ImageGroup, 6)] = ("slots", "slots"),

        [(2, 0)] = ("read", "read"),
        [(2, 1)] = ("list", "list"),

        [(3, 0)] = ("read", "write"),
        [(3, 1)] = ("delete", "delete"),
        [(3, 2)] = ("commit", "commit"),
        [(3, 3)] = ("load", "save"),

        [(8, 0)] = ("download", "upload"),
        [(8, 1)] = ("length", "length"),
        [(8, 2)] = ("hash", "hash"),
        [(8, 3)] = ("hash-types", "hash-types"),
        [(8, 4)] = ("close", "close"),

        [(9, 0)] = ("run", "run"),

        [(10, 0)] = ("count", "count"),
        [(10, 1)] = ("list", "list"),
        [(10, 2)] = ("single", "single"),
        [(10, 3)] = ("details", "details"),

        [(63, 0)] = ("erase-storage", "erase-storage"),
    };

    /// <summary>
    /// An SMP frame: the group, command, operation, and sequence number of
    /// its 8-byte header, and the fields of the CBOR map that follows.
    /// <paramref name="command"/> names the command when the frame does not.
    /// </summary>
    internal static string Smp(ReadOnlySpan<byte> frame, string? command = null)
    {
        if (frame.Length < SmpHeaderLength)
        {
            return $"frame={Bytes(frame)}";
        }

        var (group, name) = SmpGroup(frame);
        var header = $"{SmpCommand(frame) ?? command ?? $"{name ?? $"group {group}"} command {frame[7]}"}, {SmpOperation(frame)}, seq {frame[6]}";
        var body = frame[SmpHeaderLength..];
        if (body.Length == 0)
        {
            return header;
        }

        try
        {
            var reader = new CborReader(body.ToArray(), CborConformanceMode.Lax);
            var fields = Cbor(reader, top: true);
            return fields.Length == 0 ? header : $"{header}: {fields}";
        }
        catch (Exception ex) when (ex is CborContentException or InvalidOperationException or FormatException)
        {
            return $"{header}: {body.Length} bytes that are not CBOR";
        }
    }

    /// <summary>The operation in bits 0 to 2 of byte 0 of an SMP header.</summary>
    internal static string SmpOperation(ReadOnlySpan<byte> header) => (header[0] & 0x07) switch
    {
        0 => "read",
        1 => "read response",
        2 => "write",
        3 => "write response",
        var other => $"operation {other}",
    };

    /// <summary>
    /// The group and the name of the command of an SMP frame, for example
    /// <c>os tasks</c>. Null means the command is not in <see
    /// cref="SmpCommands"/>, or the frame does not say which command it is:
    /// <c>image test</c> and <c>image confirm</c> are one command, the
    /// request's <c>confirm</c> field says which, and the response does not
    /// have that field.
    /// </summary>
    internal static string? SmpCommand(ReadOnlySpan<byte> frame)
    {
        if (frame.Length < SmpHeaderLength)
        {
            return null;
        }

        var (group, name) = SmpGroup(frame);
        var operation = frame[0] & 0x07;
        if (operation > 3 || !SmpCommands.TryGetValue((group, frame[7]), out var names))
        {
            return null;
        }

        var write = operation >= 2;
        if (group == ImageGroup && frame[7] == ImageState && write)
        {
            return operation == 2 ? $"{name} {(Confirms(frame[SmpHeaderLength..]) ? "confirm" : "test")}" : null;
        }

        return $"{name} {(write ? names.Write : names.Read)}";
    }

    /// <summary>True when the CBOR map of an image state request has <c>confirm</c> set to true.</summary>
    private static bool Confirms(ReadOnlySpan<byte> body)
    {
        try
        {
            var reader = new CborReader(body.ToArray(), CborConformanceMode.Lax);
            reader.ReadStartMap();
            while (reader.PeekState() != CborReaderState.EndMap)
            {
                if (reader.PeekState() != CborReaderState.TextString)
                {
                    reader.SkipValue();
                }
                else if (reader.ReadTextString() == "confirm")
                {
                    return reader.PeekState() == CborReaderState.Boolean && reader.ReadBoolean();
                }

                reader.SkipValue();
            }
        }
        catch (Exception ex) when (ex is CborContentException or InvalidOperationException or FormatException)
        {
        }

        return false;
    }

    /// <summary>The group in bytes 4 and 5 of an SMP header, and its name when it is one of <see cref="SmpGroups"/>.</summary>
    internal static (int Number, string? Name) SmpGroup(ReadOnlySpan<byte> header)
    {
        var group = BinaryPrimitives.ReadUInt16BigEndian(header[4..]);
        return (group, SmpGroups.GetValueOrDefault(group));
    }

    /// <summary>
    /// Reads one CBOR value and returns it as text. A map at the top of an
    /// SMP body is printed without braces.
    /// </summary>
    internal static string Cbor(CborReader reader, bool top = false)
    {
        switch (reader.PeekState())
        {
            case CborReaderState.StartMap:
                reader.ReadStartMap();
                var fields = new List<string>();
                while (reader.PeekState() != CborReaderState.EndMap)
                {
                    var key = reader.PeekState() == CborReaderState.TextString ? reader.ReadTextString() : Cbor(reader);
                    fields.Add($"{key}={Cbor(reader)}");
                }

                reader.ReadEndMap();
                return top ? string.Join(' ', fields) : $"{{{string.Join(' ', fields)}}}";
            case CborReaderState.StartArray:
                reader.ReadStartArray();
                var items = new List<string>();
                while (reader.PeekState() != CborReaderState.EndArray)
                {
                    items.Add(Cbor(reader));
                }

                reader.ReadEndArray();
                return $"[{string.Join(' ', items)}]";
            case CborReaderState.UnsignedInteger:
                return reader.ReadUInt64().ToString(CultureInfo.InvariantCulture);
            case CborReaderState.NegativeInteger:
                return reader.ReadInt64().ToString(CultureInfo.InvariantCulture);
            case CborReaderState.TextString or CborReaderState.StartIndefiniteLengthTextString:
                return Quoted(reader.ReadTextString());
            case CborReaderState.ByteString or CborReaderState.StartIndefiniteLengthByteString:
                return Bytes(reader.ReadByteString());
            case CborReaderState.Boolean:
                return reader.ReadBoolean() ? "true" : "false";
            case CborReaderState.Null:
                reader.ReadNull();
                return "null";
            case CborReaderState.HalfPrecisionFloat or CborReaderState.SinglePrecisionFloat or CborReaderState.DoublePrecisionFloat:
                return reader.ReadDouble().ToString("R", CultureInfo.InvariantCulture);
            default:
                reader.SkipValue();
                return "?";
        }
    }
}
