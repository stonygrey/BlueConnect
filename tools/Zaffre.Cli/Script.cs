// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.CommandLine;
using System.Text;
using System.Text.Json;

using Google.Protobuf;
using Google.Protobuf.Reflection;

using Jint;
using Jint.Native;
using Jint.Native.Promise;
using Jint.Runtime;
using Jint.Runtime.Modules;

using Microsoft.Extensions.DependencyInjection;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Link;

using Zaffre.Protocol;
using Zaffre.Services.Abstractions;

namespace Zaffre.Cli;

/// <summary>
/// The <c>run</c> command, which runs a JavaScript file with the Jint engine.
/// The script has one function for each application command, named as the
/// command's field is in protobuf JSON, such as <c>getTemperature</c>. A function takes
/// the command's message as an object and returns the device's response as an
/// object, both in the protobuf JSON form, in which bytes are base64. It
/// returns when the device has answered. A command that fails throws an
/// <c>Error</c> with <c>kind</c>, and with <c>status</c> and <c>detail</c> when
/// the device refused the command.
///
/// The script also has <c>connect</c>, <c>disconnect</c>, <c>run</c>, which
/// runs any command line of the tool and returns its exit code,
/// <c>sleep</c>, <c>print</c>, <c>console</c>, <c>exit</c>, <c>base64</c>, and
/// <c>text</c>.
/// An exception that one of these throws in .NET is an <c>Error</c> in the
/// script, which the script can catch. The two exceptions are <c>exit</c> and
/// the cancellation that Control-C causes, which end the script.
/// </summary>
internal static class Script
{
    /// <summary>
    /// Defines the script's functions over the functions that <see
    /// cref="Run"/> gives the engine, each of which takes and returns text.
    /// A reply is JSON: <c>{"ok": true, "result": ...}</c>, or
    /// <c>{"ok": false, "kind": ..., "message": ...}</c>.
    ///
    /// <c>JSON.stringify</c> writes NaN and the infinities as <c>null</c>,
    /// which protobuf JSON reads as the default value of the field, 0. The
    /// <c>number</c> function writes them as the text protobuf JSON has for
    /// them, so that a double field receives the value and a whole number
    /// field refuses it.
    ///
    /// <c>print</c> writes text as it is and any other value as JSON. A value
    /// that JSON has no form for is written as <c>String</c> gives it:
    /// <c>undefined</c>, a function, a symbol, a BigInt, an <c>Error</c>, and
    /// an object that refers to itself. A BigInt inside an object is written
    /// as its digits in a string, which is the protobuf JSON form of a 64-bit
    /// integer. <c>console.log</c> and <c>console.info</c> are <c>print</c>.
    /// <c>console.warn</c> and <c>console.error</c> write the same text to
    /// standard error.
    ///
    /// A command function takes <c>undefined</c> or a plain object, which is
    /// an object whose prototype is <c>Object.prototype</c> or null. It
    /// refuses any other value with kind <c>usage</c>, null included,
    /// because <c>JSON.stringify</c> writes a function as nothing, an array
    /// as a list, and a Date as text, none of which is a message.
    ///
    /// <c>exit</c> checks its code and calls <c>__exit</c>, which ends the
    /// script. A process has an exit code of 8 bits, so a code that is not a
    /// whole number from 0 to 255 is refused with kind <c>usage</c>, and the
    /// script does not exit.
    /// </summary>
    private const string Prelude = """
        (function () {
            function usage(message) {
                const error = new Error(message);
                error.kind = "usage";
                throw error;
            }
            function given(value) {
                if (value === null) return "null";
                if (Array.isArray(value)) return "an array";
                if (typeof value === "object") return "an object that is not a plain object";
                return (typeof value === "undefined" ? "" : "a ") + typeof value;
            }
            function plain(value) {
                if (typeof value !== "object" || value === null) return false;
                const prototype = Object.getPrototypeOf(value);
                return prototype === Object.prototype || prototype === null;
            }
            function unwrap(reply) {
                const r = JSON.parse(reply);
                if (r.ok) return r.result;
                const error = new Error(r.message);
                error.kind = r.kind;
                if (r.status !== undefined) error.status = r.status;
                if (r.detail !== undefined) error.detail = r.detail;
                throw error;
            }
            function number(key, value) {
                return typeof value === "number" && !Number.isFinite(value) ? String(value) : value;
            }
            function show(value) {
                if (typeof value === "string") return value;
                if (value === undefined || value instanceof Error || ["bigint", "symbol", "function"].includes(typeof value)) return String(value);
                try {
                    return JSON.stringify(value, (key, v) => typeof v === "bigint" ? v.toString() : v) ?? String(value);
                } catch {
                    return String(value);
                }
            }
            for (const name of JSON.parse(__commands())) {
                globalThis[name] = (message) => {
                    const json = message === undefined ? "{}" : plain(message) ? JSON.stringify(message, number) : undefined;
                    if (typeof json !== "string") {
                        const what = plain(message) ? "an object that JSON.stringify writes nothing for" : given(message);
                        usage(`${name} takes one object, which holds the fields of its message, or no argument. It was given ${what}.`);
                    }
                    return unwrap(__send(name, json));
                };
            }
            globalThis.connect = (options) => {
                return unwrap(__connect(JSON.stringify(options ?? {})));
            };
            globalThis.disconnect = () => {
                return unwrap(__disconnect());
            };
            globalThis.run = (line) => {
                if (typeof line !== "string" && !(Array.isArray(line) && line.every((word) => typeof word === "string"))) {
                    usage(`run takes a command line as text, or as an array in which each word is text. It was given ${given(line)}.`);
                }
                return unwrap(__run(JSON.stringify(line)));
            };
            globalThis.print = (...values) => {
                __print(values.map(show).join(" "), false);
            };
            const error = (...values) => {
                __print(values.map(show).join(" "), true);
            };
            globalThis.console = { log: globalThis.print, info: globalThis.print, warn: error, error };
            globalThis.exit = (code = 0) => {
                if (!Number.isInteger(code) || code < 0 || code > 255) {
                    usage("exit takes a whole number from 0 to 255, or no argument for 0.");
                }
                __exit(code);
            };
        })();
        """;

    /// <summary>The longest time <c>sleep</c> takes, which is the longest that <see cref="Task.Delay(TimeSpan, CancellationToken)"/> takes.</summary>
    private const double MaxSleepMilliseconds = int.MaxValue;

    /// <summary>What <c>exit</c> in a script throws, to end the script with a chosen exit code.</summary>
    private sealed class ExitException(int code) : Exception
    {
        public int Code { get; } = code;
    }

    /// <summary>
    /// The module loader of the engine, which loads nothing. A script is one
    /// file. Jint calls <see cref="Resolve"/> for <c>import("x")</c>, and
    /// rejects the promise of that call with the <c>Error</c> thrown here,
    /// which the script can handle. The loader Jint has by default throws
    /// <see cref="InvalidOperationException"/>, which ended the script with
    /// no <c>Error</c>.
    /// </summary>
    private sealed class NoModules : IModuleLoader
    {
        /// <summary>The engine whose <c>Error</c> constructor makes the error. <see cref="Run"/> sets it when the engine exists.</summary>
        public Engine? Engine { get; set; }

        public ResolvedSpecifier Resolve(string? referencingModuleLocation, ModuleRequest moduleRequest)
            => throw new JavaScriptException(
                Engine!.Intrinsics.Error,
                $"A script is one file, and modules are not available. import(\"{moduleRequest.Specifier}\") loads nothing.");

        public Module LoadModule(Engine engine, ResolvedSpecifier resolved) => throw new NotSupportedException();
    }

    public static Command Command(RootCommand root)
    {
        var file = new Argument<FileInfo>("script") { Description = "A JavaScript file." };
        var command = new Command("run", "Runs a JavaScript file. It has a function for each application command, and connect, disconnect, run, sleep, print, console, exit, base64, and text. exit(code) ends the script at once with that exit code, and no finally block runs. A script names its tier in connect. A function or a run line with no session open uses --device, unless the line has its own, and the default tier, unless the line has its own --tier.") { file };
        command.SetAction((parseResult, cancellationToken) => Commands.Guard(services =>
            Commands.InShell(
                services,
                parseResult.GetValue(Commands.Device),
                null,
                () => Task.Run(() => Run(root, services, parseResult.GetValue(file)!, cancellationToken), cancellationToken))));
        return command;
    }

    private static int Run(RootCommand root, IServiceProvider services, FileInfo file, CancellationToken cancellationToken)
    {
        string source;
        try
        {
            source = File.ReadAllText(file.FullName);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            // There is no such file, it is a directory, or it cannot be read.
            Commands.Error($"{file.Name}: {ex.Message}");
            return Commands.Misused;
        }

        var ops = Request.Descriptor.Oneofs.Single(o => o.Name == "op").Fields.ToDictionary(f => f.JsonName);
        var sessions = services.GetRequiredService<ISessionService>();
        var modules = new NoModules();
        var engine = new Engine(options =>
        {
            options.CancellationToken(cancellationToken);
            options.EnableModules(modules);

            // An exception from one of the functions below is thrown in the
            // script as an Error. The cancellation that Control-C causes is
            // left as it is, and Commands.Guard reports it.
            options.CatchClrExceptions(ex => Find<ExitException>(ex) is null && Find<OperationCanceledException>(ex) is null);

            // A function that calls itself without end throws a RangeError.
            // Without this option it uses up the thread's stack, and the
            // runtime ends the process.
            options.Constraints.StackOverflowGuard = true;
        });

        modules.Engine = engine;

        // The promises that were rejected with no handler, each with the
        // value it was rejected with. The engine reports a rejection as
        // Reject, and reports Handle when a handler is added afterwards. The
        // engine has no other report of a rejection, so this is a C# event.
        var rejected = new List<(JsValue Promise, JsValue Reason)>();
        engine.Advanced.PromiseRejectionTracker += (_, e) =>
        {
            rejected.RemoveAll(r => ReferenceEquals(r.Promise, e.Promise));
            if (e.Operation == PromiseRejectionOperation.Reject)
            {
                rejected.Add((e.Promise, e.Value ?? JsValue.Undefined));
            }
        };

        // The id of the device that the script has a session with, from
        // connect until disconnect. It stays set when the link drops, so that
        // the commands after a drop throw and do not connect for themselves.
        // A command that connected for itself would run in the default tier,
        // which may not be the tier the script gave connect.
        string? held = null;
        ISecurePeripheral Held() => sessions.With(held!)
            ?? throw new BlueConnectException("The connection was lost and the session has ended. Call disconnect, or call connect to open another session.");

        engine.SetValue("__commands", new Func<string>(() => JsonSerializer.Serialize(ops.Keys)));
        engine.SetValue("__send", new Func<string, string, string>((name, json) => Reply(async () =>
        {
            var op = ops[name];
            var request = new Request();
            op.Accessor.SetValue(request, JsonParser.Default.Parse(json, op.MessageType));

            // The script chose the device and the tier of its session with
            // connect, so the command runs in that session whatever --device
            // is. With no session open, Commands.FindRegistered reads --device,
            // and the command runs in the default tier.
            var response = held is null
                ? await Commands.OnSession(
                    services,
                    null,
                    null,
                    v => v.Invoke(request, cancellationToken),
                    cancellationToken)
                : await Held().Invoke(request, cancellationToken);
            return ApplicationCommandLine.Json.Format(response);
        })));
        engine.SetValue("__connect", new Func<string, string>(json => Reply(async () =>
        {
            using var options = JsonDocument.Parse(json);
            // For a device the script left out, Commands.FindRegistered reads
            // --device. A tier the script left out is the default tier.
            var device = Option(options.RootElement, "device");
            var tier = Option(options.RootElement, "tier");
            var (advertisement, role) = await Commands.FindRegistered(services, device, tier, cancellationToken);
            await services.GetRequiredService<ICommandService>().Connect(advertisement, role, cancellationToken);
            held = advertisement.Id;
            return JsonSerializer.Serialize(new { device = advertisement.Id, tier = Commands.Name(role) });
        })));
        engine.SetValue("__disconnect", new Func<string>(() => Reply(async () =>
        {
            held = null;
            await services.GetRequiredService<ICommandService>().Disconnect(cancellationToken);
            return "{}";
        })));
        engine.SetValue("__print", new Action<string, bool>((line, error) => (error ? Console.Error : Console.Out).WriteLine(line)));
        engine.SetValue("__run", new Func<string, string>(json => Reply(async () =>
        {
            // The prelude gives the line as JSON: text, which the parser
            // splits into words, or an array of text, in which each element
            // is one word as it is. An element can therefore hold a space or
            // a double quote.
            using var line = JsonDocument.Parse(json);
            var parsed = line.RootElement.ValueKind == JsonValueKind.String
                ? root.Parse(line.RootElement.GetString()!)
                : root.Parse([.. line.RootElement.EnumerateArray().Select(word => word.GetString()!)]);

            // After a loss, a connect or a disconnect line runs, as the
            // functions of those names do.
            if (held is not null && !Commands.IsSessionLine(parsed))
            {
                Held();
            }

            var code = await Commands.Run(parsed, cancellationToken);
            held = Commands.HeldAfter(sessions, held);
            return JsonSerializer.Serialize(code);
        })));
        engine.SetValue("sleep", new Action<double>(milliseconds =>
        {
            // Task.Delay takes -1 ms as a wait with no end, and the other
            // values outside this range are not a length of time.
            if (!(milliseconds >= 0 && milliseconds <= MaxSleepMilliseconds))
            {
                throw new ArgumentException($"sleep takes a number of milliseconds from 0 to {MaxSleepMilliseconds:F0}.");
            }

            Task.Delay(TimeSpan.FromMilliseconds(milliseconds), cancellationToken).GetAwaiter().GetResult();
        }));
        engine.SetValue("__exit", new Action<double>(code => throw new ExitException((int)code)));
        engine.SetValue("base64", new Func<string, string>(text => Convert.ToBase64String(Encoding.UTF8.GetBytes(text))));
        engine.SetValue("text", new Func<string, string>(base64 => Encoding.UTF8.GetString(Convert.FromBase64String(base64))));

        engine.Execute(Prelude);

        Prepared<Acornima.Ast.Script> script;
        try
        {
            script = Engine.PrepareScript(source, file.Name);
        }
        catch (ScriptPreparationException ex)
        {
            // The file is not valid JavaScript.
            Commands.Error($"{file.Name}: {ex.InnerException?.Message ?? ex.Message}");
            return Commands.Misused;
        }

        // True when the script ended with an error it did not catch, which
        // is written here.
        var failed = false;
        try
        {
            engine.Execute(script);
        }
        catch (JavaScriptException ex)
        {
            // An error the script threw or did not catch. The stack names the
            // line of the script, where the error's own location is a line of
            // the prelude when a command threw it.
            Commands.Error(Describe(engine, ex.Error));
            Console.Error.WriteLine(Shortened(ex.JavaScriptStackTrace));
            failed = true;
        }
        catch (Exception ex) when (Find<ExitException>(ex) is { } exit)
        {
            return exit.Code;
        }

        // An error thrown in an async function, or in a then callback, rejects
        // a promise and is not thrown by Execute. With no handler in the
        // script, it is reported as an error the script did not catch.
        foreach (var (_, reason) in rejected)
        {
            Commands.Error($"{Describe(engine, reason)} (in a promise)");
            if (reason is Jint.Native.Object.ObjectInstance error && error.Get("stack") is { } stack && stack.IsString())
            {
                Console.Error.WriteLine(Shortened(stack.AsString()));
            }

            failed = true;
        }

        return failed ? Commands.Failed : 0;
    }

    /// <summary>How many lines of a stack are printed for an error the script did not catch.</summary>
    private const int StackLines = 20;

    /// <summary>
    /// The first <see cref="StackLines"/> lines of a stack. The stack of a
    /// function that called itself without end has several thousand lines.
    /// </summary>
    private static string? Shortened(string? stack)
    {
        if (stack?.Split('\n') is not { Length: > StackLines } lines)
        {
            return stack;
        }

        return $"{string.Join('\n', lines.Take(StackLines))}\n    and {lines.Length - StackLines} more lines";
    }

    /// <summary>
    /// One option of <c>connect</c>, which is text. Null when the script gave
    /// none.
    /// </summary>
    private static string? Option(JsonElement options, string name)
    {
        if (options.ValueKind != JsonValueKind.Object)
        {
            throw new ArgumentException("connect takes an object with device and tier, such as { tier: \"low\" }.");
        }

        // A misspelt option would otherwise be left out, and the session
        // would open in the default tier.
        foreach (var property in options.EnumerateObject())
        {
            if (property.Name is not ("device" or "tier"))
            {
                throw new ArgumentException($"connect has no option \"{property.Name}\". Its options are device and tier.");
            }
        }

        if (!options.TryGetProperty(name, out var value) || value.ValueKind == JsonValueKind.Null)
        {
            return null;
        }

        return value.ValueKind == JsonValueKind.String
            ? value.GetString()
            : throw new ArgumentException($"The {name} option of connect is text.");
    }

    /// <summary>
    /// What is printed for a value the script threw. An <c>Error</c> is its
    /// message. Another object is written as JSON, where its text form would
    /// be "[object Object]".
    /// </summary>
    private static string Describe(Engine engine, JsValue thrown)
    {
        if (thrown is not Jint.Native.Object.ObjectInstance instance)
        {
            return thrown.ToString();
        }

        if (instance.Get("message") is { } message && message.IsString())
        {
            return message.AsString();
        }

        try
        {
            return new Jint.Native.Json.JsonSerializer(engine).Serialize(thrown) is { } json && json.IsString() ? json.AsString() : thrown.ToString();
        }
        catch (JavaScriptException)
        {
            // JSON has no form for the object, as when it refers to itself.
            return thrown.ToString();
        }
    }

    /// <summary>
    /// Runs one of the script's commands to its end on the calling thread, and
    /// returns its reply as JSON. A failure is a reply too, so that the script
    /// throws it as an <c>Error</c> that the script can catch.
    /// </summary>
    private static string Reply(Func<Task<string>> command)
    {
        try
        {
            return $"{{\"ok\":true,\"result\":{command().GetAwaiter().GetResult()}}}";
        }
        catch (CommandException ex)
        {
            return JsonSerializer.Serialize(new { ok = false, kind = "device", status = ex.Status.ToString(), detail = ex.Detail ?? string.Empty, message = ex.Message });
        }
        catch (TimeoutException ex)
        {
            return JsonSerializer.Serialize(new { ok = false, kind = "timeout", message = ex.Message });
        }
        catch (BlueConnectException ex)
        {
            return JsonSerializer.Serialize(new { ok = false, kind = "link", message = Commands.Text(ex) });
        }
        catch (Exception ex) when (ex is ArgumentException or FormatException or InvalidProtocolBufferException or JsonException)
        {
            return JsonSerializer.Serialize(new { ok = false, kind = "usage", message = ex.Message });
        }
        catch (InvalidOperationException ex)
        {
            return JsonSerializer.Serialize(new { ok = false, kind = "state", message = ex.Message });
        }
    }

    private static T? Find<T>(Exception? exception)
        where T : Exception
    {
        for (; exception is not null; exception = exception.InnerException)
        {
            if (exception is T found)
            {
                return found;
            }
        }

        return null;
    }
}
