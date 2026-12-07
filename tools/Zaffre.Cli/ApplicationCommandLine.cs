// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.CommandLine;
using System.Globalization;
using System.Text;

using Google.Protobuf;
using Google.Protobuf.Reflection;

using Zaffre.Protocol;

namespace Zaffre.Cli;

/// <summary>
/// The application commands, built from the descriptors of
/// <c>proto/application.proto</c>. Each member of the <c>op</c> oneof of <see
/// cref="Request"/> is one command, and each field of its message is one
/// option. A command added to the .proto file is in the tool after a rebuild,
/// and no code here names a command.
/// </summary>
internal static class ApplicationCommandLine
{
    /// <summary>One command: its member of the <c>op</c> oneof, and the option for each of its fields.</summary>
    private sealed record Definition(FieldDescriptor Op, IReadOnlyList<(FieldDescriptor Field, Option<string?> Option)> Fields, Option<string?> Json);

    /// <summary>
    /// Prints a field that holds its default value, such as <c>false</c> or 0.
    /// The default formatter leaves such a field out.
    /// </summary>
    internal static readonly JsonFormatter Json = new(JsonFormatter.Settings.Default.WithFormatDefaultValues(true));

    /// <summary>
    /// Adds the application commands to the tool. Each one is a command of the
    /// tool itself, except one whose name the tool already uses. <c>call</c>
    /// has all of them as subcommands, which is how a command with such a name
    /// is run.
    /// </summary>
    public static void AddTo(RootCommand root)
    {
        var taken = root.Subcommands.Select(c => c.Name).Append("call").ToHashSet();
        foreach (var command in Build())
        {
            if (!taken.Contains(command.Name))
            {
                root.Add(command);
            }
        }

        var call = new Command("call", "Runs an application command. It is needed only for a command whose name the tool also uses.");
        foreach (var command in Build())
        {
            call.Add(command);
        }

        root.Add(call);
    }

    /// <summary>
    /// One command for each member of the <c>op</c> oneof. A command has one
    /// option for each field of its message that holds a single number, text,
    /// bytes, or enum value, and <c>--json</c> for a message that has other
    /// fields. It prints the device's response as JSON.
    /// </summary>
    private static IEnumerable<Command> Build()
    {
        foreach (var op in Request.Descriptor.Oneofs.Single(o => o.Name == "op").Fields)
        {
            var json = new Option<string?>("--json") { Description = $"The whole {op.MessageType.Name} message, as protobuf JSON. An option given with it replaces that field." };
            var command = new Command(Dashed(op.Name), $"Sends {op.MessageType.Name} and prints the response.") { json, Commands.Tier };
            var fields = new List<(FieldDescriptor, Option<string?>)>();
            foreach (var field in op.MessageType.Fields.InDeclarationOrder().Where(f => !f.IsRepeated && f.FieldType is not (FieldType.Message or FieldType.Group)))
            {
                var option = new Option<string?>($"--{Dashed(field.Name)}") { Description = Describe(field) };
                command.Add(option);
                fields.Add((field, option));
            }

            var definition = new Definition(op, fields, json);
            command.SetAction((parseResult, cancellationToken) => Commands.Guard(async services =>
            {
                var request = Build(definition, parseResult);
                var response = await Commands.OnSession(services, parseResult, v => v.Invoke(request, cancellationToken), cancellationToken);

                // Console.WriteLine writes the response on one line.
                // AnsiConsole.WriteLine breaks a line at 80 columns when the
                // output is a pipe or a file, and a break inside a string is
                // not valid JSON.
                Console.WriteLine(Json.Format(response));
            }));
            yield return command;
        }
    }

    private static Request Build(Definition definition, ParseResult parseResult)
    {
        IMessage message;
        try
        {
            message = parseResult.GetValue(definition.Json) is { } json
                ? JsonParser.Default.Parse(json, definition.Op.MessageType)
                : definition.Op.MessageType.Parser.ParseFrom(ByteString.Empty);
        }
        catch (Exception ex) when (ex is InvalidProtocolBufferException or InvalidJsonException)
        {
            // The text is not JSON, or it is not this message. The command
            // line is not valid, which is exit code 2.
            throw new ArgumentException($"--json is not a {definition.Op.MessageType.Name} message: {ex.Message}");
        }

        foreach (var (field, option) in definition.Fields)
        {
            if (parseResult.GetValue(option) is { } text)
            {
                field.Accessor.SetValue(message, Convert(field, text));
            }
        }

        var request = new Request();
        definition.Op.Accessor.SetValue(request, message);
        return request;
    }

    private static object Convert(FieldDescriptor field, string text)
    {
        var culture = CultureInfo.InvariantCulture;
        try
        {
            return field.FieldType switch
            {
                FieldType.Bool => bool.Parse(text),
                FieldType.Int32 or FieldType.SInt32 or FieldType.SFixed32 => int.Parse(text, culture),
                FieldType.Int64 or FieldType.SInt64 or FieldType.SFixed64 => long.Parse(text, culture),
                FieldType.UInt32 or FieldType.Fixed32 => uint.Parse(text, culture),
                FieldType.UInt64 or FieldType.Fixed64 => ulong.Parse(text, culture),
                FieldType.Double => double.Parse(text, culture),
                FieldType.Float => float.Parse(text, culture),
                FieldType.String => text,
                FieldType.Bytes => text.StartsWith("0x", StringComparison.OrdinalIgnoreCase)
                    ? ByteString.CopyFrom(System.Convert.FromHexString(text.AsSpan(2)))
                    : ByteString.CopyFrom(text, Encoding.UTF8),
                FieldType.Enum => Enum.ToObject(
                    field.EnumType.ClrType,
                    (field.EnumType.Values.FirstOrDefault(v => string.Equals(v.Name, text, StringComparison.OrdinalIgnoreCase))
                        ?? throw new FormatException()).Number),
                _ => throw new FormatException(),
            };
        }
        catch (Exception ex) when (ex is FormatException or OverflowException)
        {
            throw new ArgumentException($"--{Dashed(field.Name)} takes {Takes(field)}.");
        }
    }

    /// <summary>The help text of a field's option.</summary>
    private static string Describe(FieldDescriptor field)
    {
        var takes = Takes(field);
        return $"{char.ToUpperInvariant(takes[0])}{takes[1..]}.";
    }

    /// <summary>What a field's option takes, as the end of a sentence.</summary>
    private static string Takes(FieldDescriptor field) => field.FieldType switch
    {
        FieldType.Bool => "true or false",
        FieldType.String => "text",
        FieldType.Bytes => "text, which is sent as UTF-8, or 0x and hexadecimal digits",
        FieldType.Enum => $"one of {string.Join(", ", field.EnumType.Values.Select(v => v.Name))}",
        FieldType.Double or FieldType.Float => "a number",
        _ => "a whole number",
    };

    private static string Dashed(string name) => name.Replace('_', '-');
}
