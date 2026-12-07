// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.CommandLine;

using Microsoft.Extensions.DependencyInjection;

using Spectre.Console;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Secure;
using StonyGrey.BlueConnect.Link;
using StonyGrey.McuMgr;

using Zaffre.Management;
using Zaffre.Protocol;
using Zaffre.Services.Abstractions;
using Zaffre.Trace;

namespace Zaffre.Cli;

/// <summary>
/// The command tree of <c>zaffre</c>. Each command builds the services, finds the
/// device, and calls one service of Zaffre.Core. The MCUmgr commands come from
/// <see cref="DeviceCommands.All"/>, one subcommand for each, under
/// <c>mcumgr</c> and the name of its group. The application commands come
/// from <see cref="ApplicationCommandLine"/>.
/// </summary>
internal static class Commands
{
    internal static readonly Option<string?> Device = new("--device")
    {
        Description = "The device: the name zaffre scan lists, or its id. It may be left out when the tool is registered with one device.",
        Recursive = true,
    };

    /// <summary>
    /// The <c>--tier</c> of every application command.
    /// <c>register</c>, <c>unregister</c>, <c>connect</c>, and <c>shell</c> each have
    /// an option of their own, because System.CommandLine prints one
    /// description for an option and their defaults differ.
    /// </summary>
    internal static readonly Option<string?> Tier = TierOption(
        "The registration tier to use, high or low. A command in an open session uses that session's tier. With no session open, the default is high when the tool has a high registration with the device, and low otherwise.");

    /// <summary>
    /// The <c>--trace</c> of every command. It takes a value, because an
    /// option whose value may be left out takes the word after it, which in
    /// <c>update --trace image.bin</c> is the file.
    /// </summary>
    internal static readonly Option<string?> TraceOption = TraceList();

    internal static readonly Option<FileInfo?> LogOption = new("--log")
    {
        Description = "A file to write the link traffic to, as _BLE_IO lines, each with its time. zaffre trace prints such a file. The file holds the requests and responses in plaintext.",
        Recursive = true,
    };

    internal static readonly Option<FileInfo?> TraceFileOption = new("--trace-file")
    {
        Description = "A file to write the trace to. The trace is then not printed. The file also holds the command line and what the command printed. A file named .html is a page that holds every layer and the notes, with a checkbox to show each, and --trace says which are checked. Any other file is text. With no --trace, it is all.",
        Recursive = true,
    };

    private static Option<string?> TraceList()
    {
        var option = new Option<string?>("--trace")
        {
            Description = "Prints the link traffic on standard error as it is sent and received. It takes what to print, as a list separated by commas: commands, frames, segments, and hex, which adds the bytes of each. all is the four of them. notes adds a column that says what each line is.",
            Recursive = true,
        };
        option.CompletionSources.Add([.. TraceViews.Words]);
        option.Validators.Add(result =>
        {
            if (result.Tokens.Any(t => TraceViews.Parse(t.Value) is null))
            {
                result.AddError("--trace takes a list of commands, frames, segments, hex, notes, and all, separated by commas.");
            }
        });
        return option;
    }

    /// <summary>
    /// What <c>--trace</c>, <c>--log</c>, and <c>--trace-file</c> select, and
    /// the command line they were on, as it was typed.
    /// </summary>
    private sealed record Tracing(TraceView View, FileInfo? Log, FileInfo? File, string Command);

    /// <summary>
    /// What the command that is running was given. A line of a shell or a
    /// script that lacks one of the three options takes the one
    /// <c>shell</c> or <c>run</c> was given.
    /// </summary>
    private static Tracing _tracing = new(TraceView.None, null, null, string.Empty);

    /// <summary>
    /// Reads the three options from a command line that is about to run.
    /// <see cref="Guard(Func{IServiceProvider, Task{int}})"/> gives them to
    /// the <see cref="Tracer"/>. A trace file with no <c>--trace</c> holds
    /// every layer and the bytes, because a file with no trace in it is not
    /// what the option was given for.
    /// </summary>
    internal static void Select(ParseResult parseResult)
    {
        var view = parseResult.GetValue(TraceOption) is { } list && TraceViews.Parse(list) is { } given ? given : _tracing.View;
        var file = parseResult.GetValue(TraceFileOption) ?? _tracing.File;
        _tracing = new Tracing(
            file is not null && view == TraceView.None ? TraceView.All : view,
            parseResult.GetValue(LogOption) ?? _tracing.Log,
            file,
            string.Join(' ', parseResult.Tokens.Select(t => t.Value.Contains(' ') || t.Value.Length == 0 ? $"\"{t.Value}\"" : t.Value)));
    }

    private static readonly Option<FileInfo?> PayloadFile = new("--file")
    {
        Description = "A file that holds the payload. The default is standard input.",
    };

    private static readonly Option<FileInfo?> Output = new("--output")
    {
        Description = "Where to save the file a command returns. The default is the file's own name, in the current directory.",
    };

    /// <summary>How long a device named on the command line is looked for.</summary>
    private const int FindSeconds = 10;

    private const int LowSlot = 0;

    private const int HighSlot = 1;

    /// <summary>
    /// The <c>--tier</c> option. The parser accepts <c>high</c> and
    /// <c>low</c>, in lower case, and reports any other value as an error of
    /// the command line, so that no command runs with a misspelt tier. The
    /// validator is written here because the message of
    /// <c>AcceptOnlyFromAmong</c> is three lines and does not name the
    /// option, and the tool prints a failure as one line. <paramref
    /// name="description"/> is the help text, which states the default of the
    /// command the option is added to.
    /// </summary>
    private static Option<string?> TierOption(string description)
    {
        var option = new Option<string?>(TierName) { Description = description };
        string[] tiers = ["high", "low"];
        option.CompletionSources.Add(tiers);
        option.Validators.Add(result =>
        {
            if (result.Tokens.Any(t => !tiers.Contains(t.Value)))
            {
                result.AddError(TierMessage);
            }
        });
        return option;
    }

    private const string TierMessage = "The tier is high or low, in lower case.";

    private const string TierName = "--tier";

    /// <summary>The sentence of a <c>--tier</c> description for a command whose default is <see cref="DefaultTier"/>.</summary>
    private const string DefaultTierText = "The default is high when the tool has a high registration with the device, and low otherwise.";

    /// <summary>
    /// The <c>--tier</c> a command line was given, or null. The value is read
    /// by the option's name, because the commands do not share one option.
    /// Every caller is a command that has the option.
    /// </summary>
    private static string? TierGiven(ParseResult parseResult) => parseResult.GetValue<string?>(TierName);

    public static RootCommand Build()
    {
        var root = new RootCommand($"Registration, commands, firmware update, and MCUmgr for {ProductConstants.DeviceName} devices.") { Device, TraceOption, LogOption, TraceFileOption };
        root.Add(Scan());
        root.Add(Registered());
        root.Add(Register());
        root.Add(Unregister());
        root.Add(Provision());
        root.Add(Enroll());
        root.Add(Connect());
        root.Add(Disconnect());
        root.Add(Shell(root));
        root.Add(Script.Command(root));
        root.Add(Update());
        root.Add(Soak());
        root.Add(TraceFile());

        var mcumgr = new Command("mcumgr", "MCUmgr commands, sent through a high privilege session.");
        foreach (var group in DeviceCommands.All.GroupBy(c => c.Group))
        {
            var parent = new Command(group.Key, $"The {group.Key} commands.");
            foreach (var command in group)
            {
                parent.Add(Management(command));
            }

            mcumgr.Add(parent);
        }

        root.Add(mcumgr);

        // The application commands go in last, so that a command of the tool
        // keeps its name when an application command has the same one.
        ApplicationCommandLine.AddTo(root);
        return root;
    }

    /// <summary>How often <c>scan --live</c> looks for a key.</summary>
    private static readonly TimeSpan KeyPoll = TimeSpan.FromMilliseconds(50);

    /// <summary>
    /// The <c>scan</c> command. It scans for <c>--seconds</c> and prints the
    /// list once. With <c>--live</c> it shows the list and draws it again as
    /// advertisements arrive, until a key is pressed, or for <c>--seconds</c>
    /// when that is given too. The live list needs a terminal for the keys
    /// and for the drawing, and a person to press the key, so it is refused
    /// in a shell or a script and when standard input or standard output is
    /// redirected.
    /// </summary>
    private static Command Scan()
    {
        var seconds = new Option<int?>("--seconds") { Description = "How long to scan. The default is 5, and with --live it is until a key is pressed." };
        var live = new Option<bool>("--live") { Description = "Shows the list as devices are heard, until a key is pressed. It needs a terminal, and is refused in a shell or a script." };
        var command = new Command("scan", $"Lists the {ProductConstants.DeviceName} devices that are advertising.") { seconds, live };
        command.SetAction((parseResult, cancellationToken) => Guard(async services =>
        {
            var given = parseResult.GetValue(seconds) is { } s ? TimeSpan.FromSeconds(s) : (TimeSpan?)null;
            if (parseResult.GetValue(live))
            {
                if (_shell is not null)
                {
                    throw new ArgumentException("scan --live is not available in a shell or a script. Use scan --seconds.");
                }

                if (Console.IsInputRedirected || Console.IsOutputRedirected)
                {
                    throw new ArgumentException("scan --live needs a terminal for its input and its output. Use scan --seconds.");
                }

                await ScanLive(await Start(services, cancellationToken), given, cancellationToken);
                return;
            }

            var scanner = await Start(services, cancellationToken);
            await Task.Delay(given ?? TimeSpan.FromSeconds(5), cancellationToken);
            AnsiConsole.Write(Scanned(scanner));
        }));
        return command;
    }

    /// <summary>
    /// Shows the list of <c>scan</c> and draws it again at each event of the
    /// scanner: a device heard, heard again, or expired. It ends when a key
    /// is pressed, or after <paramref name="length"/> when that is given. The
    /// key is not echoed. The list that is left on the screen is the last
    /// one, without the caption.
    /// </summary>
    private static async Task ScanLive(IScanner scanner, TimeSpan? length, CancellationToken cancellationToken)
    {
        // A key typed before the list is shown would end it at once.
        while (Console.KeyAvailable)
        {
            Console.ReadKey(intercept: true);
        }

        Table Drawn(bool scanning)
        {
            var table = Scanned(scanner);
            return scanning ? table.Caption($"[{Quiet}]Press any key to stop.[/]") : table;
        }

        // The scanner reports an event on its own thread. The count says only
        // that the list changed, so several events are drawn as one.
        var changed = new SemaphoreSlim(0);
        using var subscription = scanner.Subscribe(new Changed(changed));
        var elapsed = System.Diagnostics.Stopwatch.StartNew();
        await AnsiConsole.Live(Drawn(true)).StartAsync(async context =>
        {
            while (!Console.KeyAvailable && !(elapsed.Elapsed >= length))
            {
                if (await changed.WaitAsync(KeyPoll, cancellationToken))
                {
                    while (changed.Wait(0))
                    {
                    }

                    context.UpdateTarget(Drawn(true));
                }
            }

            if (Console.KeyAvailable)
            {
                Console.ReadKey(intercept: true);
            }

            context.UpdateTarget(Drawn(false));
        });
    }

    /// <summary>Releases a semaphore at each event of the scanner.</summary>
    private sealed class Changed(SemaphoreSlim signal) : IObserver<ScanState>
    {
        public void OnNext(ScanState value) => signal.Release();

        public void OnError(Exception error)
        {
        }

        public void OnCompleted()
        {
        }
    }

    /// <summary>
    /// The colours of the <c>scan</c> table, as Spectre.Console markup. They
    /// are muted, so that the table reads on a dark and on a light terminal.
    /// AnsiConsole writes none of them when the output is not a terminal or
    /// NO_COLOR is set, and gives the nearest colour on a terminal with fewer.
    /// </summary>
    internal const string Quiet = "#8a8a8a";

    internal const string Strong = "#87af87";

    internal const string Fair = "#d7af87";

    internal const string Weak = "#af8787";

    internal const string High = "#87afd7";

    internal const string Low = "#afafd7";

    internal const string Id = "#d7d75f";

    /// <summary>The signal at or above which a device is drawn as <see cref="Strong"/>, and the one at or above which it is <see cref="Fair"/>.</summary>
    private const int StrongDbm = -60;

    private const int FairDbm = -80;

    /// <summary>
    /// The table of <c>scan</c>: the devices the scanner has heard, the
    /// strongest signal first. The signal is coloured by its strength and the
    /// registration by its tier. The id is yellow, and the headings and the border are grey.
    /// </summary>
    private static Table Scanned(IScanner scanner)
    {
        var keys = scanner.IdentityKeys;
        var table = new Table().Border(TableBorder.Rounded).BorderColor(Color.Grey35);
        foreach (var column in (string[])["Name", "Model", "Id", "Signal", "Registered"])
        {
            table.AddColumn($"[{Quiet}]{column}[/]");
        }

        foreach (var a in scanner.Peripherals.OrderByDescending(a => a.Rssi.ValueDbm))
        {
            var dbm = a.Rssi.ValueDbm;
            var signal = dbm >= StrongDbm ? Strong : dbm >= FairDbm ? Fair : Weak;
            table.AddRow(
                Markup.Escape(a.LocalName),
                Markup.Escape(DeviceModels.Name(a.Model)),
                $"[{Id}]{Markup.Escape(a.Id)}[/]",
                $"[{signal}]{dbm} dBm[/]",
                string.Join(", ", new[] { Verifies(keys, a, HighSlot) ? $"[{High}]high[/]" : null, Verifies(keys, a, LowSlot) ? $"[{Low}]low[/]" : null }.Where(x => x is not null)));
        }

        return table;
    }

    private static Command Registered()
    {
        var command = new Command("registered", "Lists the devices the tool is registered with. No device is contacted.");
        command.SetAction((_, cancellationToken) => Guard(async services =>
        {
            var credentials = services.GetRequiredService<INoiseCredentialService>();
            await credentials.InitializeAsync(cancellationToken);
            Print(Report.Table(
                ["Name", "Id", "High", "Low"],
                credentials.State.Devices.Select(d => (IReadOnlyList<string>)
                [
                    BlueConnectConstants.DisplayName(d.Name),
                    d.Id,
                    d.High.IsRegistered ? d.High.Origin.ToString().ToLowerInvariant() : string.Empty,
                    d.Low.IsRegistered ? d.Low.Origin.ToString().ToLowerInvariant() : string.Empty,
                ])), null);
            Line($"The registrations and the tool's keys are in {Host.DataPath}.");
        }));
        return command;
    }

    private static Command Register()
    {
        var command = new Command("register", "Registers with a device in a tier. --device is the name or the id that zaffre scan lists for it. A press of the second button on the device confirms the high tier, and the first button the low tier. It is refused while a session is open.")
        {
            TierOption("The tier to register in, high or low. The default is high."),
        };
        command.SetAction((parseResult, cancellationToken) => Guard(async services =>
        {
            RefuseInSession(services, "registration needs");
            var role = ParseTier(TierOf(parseResult)) ?? RegistrationRole.High;
            var credentials = services.GetRequiredService<INoiseCredentialService>();
            var advertisement = await Find(services, DeviceOf(parseResult), cancellationToken);
            var id = await credentials.Register(
                advertisement,
                role,
                () => Line($"Press {DeviceModels.ConfirmButton(role)} on the device now. It waits 30 s."),
                cancellationToken);

            // Register has stored the name the device advertised. A device that
            // has a slot pinned advertises no serial number outside registration
            // mode, and its record keeps the name it had, which is printed.
            Line($"Registered with {BlueConnectConstants.DisplayName(credentials.State.Find(id)?.Name)} in the {Name(role)} tier. Its id is {id}.");
        }));
        return command;
    }

    private static Command Unregister()
    {
        var command = new Command("unregister", "Clears a tier's registration, on the device and in the tool. The tool's side is cleared even when the device is not reached, and a warning is printed. It is refused while a session is open.")
        {
            TierOption($"The tier whose registration is cleared, high or low. {DefaultTierText}"),
        };
        command.SetAction((parseResult, cancellationToken) => Guard(async services =>
        {
            RefuseInSession(services, "unregistering needs");
            var credentials = services.GetRequiredService<INoiseCredentialService>();
            await Start(services, cancellationToken);
            var device = RegisteredDevice(credentials, DeviceOf(parseResult));
            var role = ParseTier(TierOf(parseResult)) ?? DefaultTier(device);
            var deviceCleared = await credentials.Unregister(device.Id, role, cancellationToken);
            Line($"The {Name(role)} tier registration with {BlueConnectConstants.DisplayName(device.Name)} is cleared.");

            // The unregister is complete once the tool's record is cleared, so the
            // exit code stays 0. The warning goes to standard error and reports
            // only that the device's slot was not cleared by this command.
            if (!deviceCleared)
            {
                Console.Error.WriteLine("Warning: the device was not reached, so its slot was not cleared.");
            }
        }));
        return command;
    }

    private static Command Provision()
    {
        var command = new Command("provision", "Stores a credential that lib/device noise-provision low or high created. Reads the payload from the file, or from standard input. No device is contacted.") { PayloadFile };
        command.SetAction((parseResult, cancellationToken) => Guard(async services =>
        {
            var text = await ReadPayload(parseResult.GetValue(PayloadFile), "SGNK1:", cancellationToken);
            if (!NoiseQrPayload.TryParse(text, out var payload))
            {
                throw new FormatException("The SGNK1 payload is not valid.");
            }

            var credentials = services.GetRequiredService<INoiseCredentialService>();
            await credentials.InitializeAsync(cancellationToken);
            var role = payload!.Tier == StonyGrey.BlueConnect.Secure.Tier.High ? RegistrationRole.High : RegistrationRole.Low;
            var id = await credentials.StorePayload(role, payload);
            Line($"Stored the {Name(role)} tier credential for {BlueConnectConstants.DisplayName(payload.DeviceName)}. Its id is {id}.");
        }));
        return command;
    }

    private static Command Enroll()
    {
        var command = new Command("enroll", "Enrolls the tool's low tier key with a device, from what lib/device noise-provision enroll created. Reads the payload from the file, or from standard input. It is refused while a session is open.") { PayloadFile };
        command.SetAction((parseResult, cancellationToken) => Guard(async services =>
        {
            // The refusal comes before the payload is read. With no --file,
            // ReadPayload reads standard input to its end, and a shell with
            // no --file reads its remaining lines from the same input.
            RefuseInSession(services, "enrolling needs");
            var text = await ReadPayload(parseResult.GetValue(PayloadFile), NoiseEnrollmentPayload.Prefix + ":", cancellationToken);
            if (!NoiseEnrollmentPayload.TryParse(text, out var payload))
            {
                throw new FormatException("The SGNE1 payload is not valid.");
            }

            // The payload names its device, which the option can replace.
            var named = DeviceOf(parseResult) ?? payload!.DeviceName
                ?? throw new ArgumentException("The payload does not name its device. Name it with --device.");
            var advertisement = await Find(services, named, cancellationToken);
            var credentials = services.GetRequiredService<INoiseCredentialService>();
            var id = await credentials.Enroll(advertisement, payload!, cancellationToken);
            Line($"Enrolled with {BlueConnectConstants.DisplayName(credentials.State.Find(id)?.Name)} in the low tier. Its id is {id}.");
        }));
        return command;
    }

    private static Command Soak()
    {
        var tests = new Option<int?>("--tests") { Description = "How many cycles to run. The default is to run until Control-C." };
        var command = new Command("soak", "Runs the connection soak test: connect, send MCUmgr's os echo, disconnect, wait, and repeat. It needs the high tier registration, because the device runs MCUmgr commands only in the high tier. With --tests, it stops after that many cycles, and the exit code is 0, or 1 when a cycle failed. Without --tests, it runs until Control-C. Control-C or SIGTERM stops the test and the totals are printed, and the exit code is 130 or 143. It is refused while a session is open.") { tests };
        command.SetAction((parseResult, cancellationToken) => Guard(async services =>
        {
            RefuseInSession(services, "the soak test opens and closes");
            var credentials = services.GetRequiredService<INoiseCredentialService>();
            var diagnostics = services.GetRequiredService<IDiagnosticsService>();
            await Start(services, cancellationToken);
            var device = RegisteredDevice(credentials, DeviceOf(parseResult));
            var advertisement = await credentials.FindDevice(device.Id, cancellationToken);
            var limit = parseResult.GetValue(tests);

            var reached = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var printed = 0;
            using var shown = diagnostics.Subscribe(state =>
            {
                if (state.TestCount > printed)
                {
                    printed = state.TestCount;
                    Line($"Test {state.TestCount}: {state.ConnectionFailures} connection failures, {state.CommandFailures} command failures, connect {Milliseconds(state.MinConnectTime)} to {Milliseconds(state.MaxConnectTime)} ms");
                }

                if (limit is { } count && state.TestCount >= count)
                {
                    reached.TrySetResult();
                }
            });

            // Control-C or SIGTERM ends the wait. The test is stopped and the
            // totals are printed either way.
            await diagnostics.StartConnectTest(advertisement, cancellationToken);
            using (cancellationToken.Register(() => reached.TrySetResult()))
            {
                await reached.Task;
            }

            await diagnostics.StopConnectTest(CancellationToken.None);
            var result = diagnostics.State;
            Print(Report.Table(
                ["Item", "Value"],
                [
                    ["Tests", result.TestCount.ToString()],
                    ["Connection failures", result.ConnectionFailures.ToString()],
                    ["Command failures", result.CommandFailures.ToString()],
                    ["Min connect time", $"{Milliseconds(result.MinConnectTime)} ms"],
                    ["Average connect time", $"{Milliseconds(result.AverageConnectTime)} ms"],
                    ["Max connect time", $"{Milliseconds(result.MaxConnectTime)} ms"],
                    ["Elapsed", result.ElapsedTime.ToString(@"hh\:mm\:ss")],
                ]), null);

            // A test that a signal stopped did not run to its end, so the
            // exit code is the signal's and not 0 or 1. Guard returns that
            // code for the exception thrown here and prints "Interrupted." or
            // "Terminated." on standard error, as it does for every command.
            cancellationToken.ThrowIfCancellationRequested();
            if (result.ConnectionFailures + result.CommandFailures > 0)
            {
                throw new InvalidOperationException("The soak test had failures.");
            }
        }));
        return command;
    }

    private static string Milliseconds(TimeSpan time) => time.TotalMilliseconds.ToString("F0");

    /// <summary>
    /// Reads a provisioning payload: the first word that starts with the
    /// prefix, in the file or in standard input. lib/device prints the payload
    /// on a line of its own, after the word "payload:", so its whole output
    /// can be piped in. A payload holds a private key, which is why it is not
    /// taken as a command-line argument: the shell would keep it in its
    /// history, and other processes could read it.
    /// </summary>
    private static async Task<string> ReadPayload(FileInfo? file, string prefix, CancellationToken cancellationToken)
    {
        if (file is null && !Console.IsInputRedirected)
        {
            throw new ArgumentException($"Give the payload in a file with --file, or pipe it in: lib/device noise-provision ... | zaffre {(prefix.StartsWith("SGNK", StringComparison.Ordinal) ? "provision" : "enroll")}.");
        }

        var text = file is not null
            ? await File.ReadAllTextAsync(file.FullName, cancellationToken)
            : await Console.In.ReadToEndAsync(cancellationToken);
        return text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).FirstOrDefault(w => w.StartsWith(prefix, StringComparison.Ordinal))
            ?? throw new FormatException($"There is no {prefix.TrimEnd(':')} payload in the input.");
    }

    private static Command Update()
    {
        var file = new Argument<FileInfo>("file") { Description = "A signed image from lib/build-update-image." };
        var command = new Command("update", "Installs a firmware image: upload, trial start, reset, and confirm. It needs the high tier.") { file };
        command.SetAction((parseResult, cancellationToken) => Guard(async services =>
        {
            var credentials = services.GetRequiredService<INoiseCredentialService>();
            var updates = services.GetRequiredService<IFirmwareUpdateService>();
            await Start(services, cancellationToken);
            var device = RegisteredDevice(credentials, Named(services, parseResult));

            var image = parseResult.GetValue(file)!;
            updates.ChooseImage(image.Name, await File.ReadAllBytesAsync(image.FullName, cancellationToken));
            if (updates.State.ImageName is null)
            {
                throw new FormatException(updates.State.Status);
            }

            if (services.GetRequiredService<Tracer>().IsPrinting)
            {
                // The trace lines would break up the progress bar, so the
                // trace is printed without it.
                await updates.Update(device.Id, cancellationToken);
            }
            else
            {
                await AnsiConsole.Progress()
                    .Columns(new TaskDescriptionColumn(), new ProgressBarColumn(), new PercentageColumn(), new ElapsedTimeColumn())
                    .StartAsync(async context =>
                    {
                        var bar = context.AddTask($"Version {updates.State.ImageVersion}", maxValue: 1);
                        using var shown = updates.Subscribe(state =>
                        {
                            if (StatusText(state) is { Length: > 0 } status)
                            {
                                bar.Description = Markup.Escape(status);
                            }

                            if (state.Progress is { } progress)
                            {
                                bar.Value = progress;
                            }
                        });
                        await updates.Update(device.Id, cancellationToken);
                        bar.Value = 1;
                    });
            }

            var result = updates.State;
            if (result.Failure is not null || !result.Status.StartsWith("Updated", StringComparison.Ordinal))
            {
                throw new InvalidOperationException(StatusText(result));
            }

            Line(result.Status);
        }));
        return command;
    }

    /// <summary>
    /// The status of an update as the tool prints it. <see
    /// cref="FirmwareUpdateState.Status"/> of a failed update holds the
    /// exception's own message, which Zaffre.Core words for the app. The tool
    /// writes the sentence of <see cref="Text"/> from <see
    /// cref="FirmwareUpdateState.Failure"/> in its place.
    /// </summary>
    private static string StatusText(FirmwareUpdateState state)
        => state.Failure is { } failure ? $"Failed: {Text(failure)}" : state.Status;

    /// <summary>
    /// The <c>trace</c> command. It prints the <c>_BLE_IO</c> lines of a
    /// file as <c>--trace</c> prints them for a command that runs: a file
    /// that <c>--log</c> wrote, or the log of an app. The trace is the
    /// command's result, so it is written to standard output. The commands
    /// are named only when the file has the plaintext lines. A line whose
    /// hex is shorter than its <c>len</c>, as logcat leaves a line it has
    /// cut, is left out and counted.
    /// </summary>
    private static Command TraceFile()
    {
        var file = new Argument<FileInfo>("file") { Description = "A log that has _BLE_IO lines." };
        var command = new Command("trace", "Prints the link traffic of a log file: one that --log wrote, or an app's log. --trace says what to print, and the default is commands. No device is contacted.") { file };
        command.SetAction((parseResult, cancellationToken) => Guard(async services =>
        {
            var log = parseResult.GetValue(file)!;
            var view = _tracing.View == TraceView.None ? TraceView.Commands : _tracing.View;
            var tracer = services.GetRequiredService<Tracer>();
            var printer = new TracePrinter(Console.Out);
            var width = tracer.File is null ? printer.NoteWidth : tracer.NoteWidth;
            var assembler = new TransmissionAssembler();
            var formatter = new TraceFormatter();

            // With --trace-file, the trace is written to the file and not
            // printed, as it is for a command that runs.
            void Traced(IEnumerable<Transmission> transmissions)
            {
                if (tracer.File is { } written)
                {
                    foreach (var transmission in transmissions)
                    {
                        written.Write(formatter.Format(transmission, written.Formatted(view), width));
                    }
                }
                else
                {
                    printer.Print(transmissions.SelectMany(t => formatter.Format(t, view, width)));
                }
            }

            var (read, cut) = (0, 0);
            try
            {
                await foreach (var text in File.ReadLinesAsync(log.FullName, cancellationToken))
                {
                    if (IoLine.TryParse(text) is { } line)
                    {
                        read++;
                        Traced(assembler.Add(line));
                    }
                    else if (IoLine.IsIoLine(text))
                    {
                        cut++;
                    }
                }
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                throw new ArgumentException($"{log.Name}: {ex.Message}");
            }

            Traced(assembler.Flush());
            if (read + cut == 0)
            {
                throw new FormatException($"{log.Name} has no _BLE_IO lines.");
            }

            if (cut > 0)
            {
                Error(cut == 1
                    ? $"{log.Name}: 1 _BLE_IO line is cut short and was left out."
                    : $"{log.Name}: {cut} _BLE_IO lines are cut short and were left out.");
            }
        }));
        return command;
    }

    /// <summary>The subcommand of one MCUmgr command: an argument for each parameter, in order.</summary>
    private static Command Management(DeviceCommand definition)
    {
        var command = new Command(definition.Name, definition.Description) { Output };
        var arguments = new List<(Parameter Parameter, Argument Argument)>();
        foreach (var parameter in definition.Parameters)
        {
            Argument argument = parameter.Kind switch
            {
                ParameterKind.Words => new Argument<string[]>(parameter.Name) { Description = parameter.Description, Arity = ArgumentArity.OneOrMore },
                ParameterKind.InputFile => new Argument<FileInfo>(parameter.Name) { Description = parameter.Description },
                _ => new Argument<string?>(parameter.Name) { Description = parameter.Description, Arity = parameter.Optional ? ArgumentArity.ZeroOrOne : ArgumentArity.ExactlyOne },
            };
            arguments.Add((parameter, argument));
            command.Add(argument);
        }

        command.SetAction((parseResult, cancellationToken) => Guard(async services =>
        {
            var values = new Dictionary<string, object>();
            foreach (var (parameter, argument) in arguments)
            {
                switch (argument)
                {
                    case Argument<string[]> words:
                        values[parameter.Name] = parseResult.GetValue(words)!;
                        break;
                    case Argument<FileInfo> file:
                        values[parameter.Name] = await File.ReadAllBytesAsync(parseResult.GetValue(file)!.FullName, cancellationToken);
                        break;
                    case Argument<string?> text when parseResult.GetValue(text) is { } typed:
                        values[parameter.Name] = Arguments.Convert(parameter, typed);
                        break;
                }
            }

            var credentials = services.GetRequiredService<INoiseCredentialService>();
            await Start(services, cancellationToken);
            var device = RegisteredDevice(credentials, Named(services, parseResult));
            Print(
                await services.GetRequiredService<IManagementService>().Run(device.Id, definition, new Arguments(values), cancellationToken),
                parseResult.GetValue(Output));
        }));
        return command;
    }

    /// <summary>
    /// Throws when a session is open. <c>register</c>, <c>unregister</c>,
    /// <c>enroll</c>, and <c>soak</c> call this before anything else. Each of
    /// them makes a connection of its own, and the device accepts one
    /// central, so <c>NoiseCredentialService</c> and
    /// <c>DiagnosticsService</c> close the open session first and report
    /// nothing. The Zaffre app shows that on its page. A script or a file of
    /// shell lines would run its next command with no session, in the default
    /// tier, so the tool refuses the command and leaves the session open.
    /// <paramref name="need"/> is the start of the second sentence of the
    /// message.
    /// </summary>
    private static void RefuseInSession(IServiceProvider services, string need)
    {
        if (services.GetRequiredService<ISessionService>().State.IsOpen)
        {
            throw new InvalidOperationException($"A session is open, and {need} a connection of its own. Disconnect first.");
        }
    }

    /// <summary>
    /// Loads the stored registrations, which gives the scanner its token keys, and
    /// starts the scan. In a shell, where every line calls this, the scan is
    /// started by the first line that needs it.
    /// </summary>
    private static async Task<IScanner> Start(IServiceProvider services, CancellationToken cancellationToken)
    {
        await services.GetRequiredService<INoiseCredentialService>().InitializeAsync(cancellationToken);
        var scanner = services.GetRequiredService<IScanner>();
        if (!ReferenceEquals(_scanning, scanner))
        {
            await scanner.Start(cancellationToken);
            _scanning = scanner;
        }

        return scanner;
    }

    /// <summary>
    /// The device a command names. With no name, it is the device of the open
    /// session, and with no session it is the <c>--device</c> of the running
    /// shell or script.
    /// </summary>
    private static string? Named(IServiceProvider services, ParseResult parseResult)
        => parseResult.GetValue(Device) ?? services.GetRequiredService<ISessionService>().State.DeviceId ?? _shell?.Device;

    /// <summary>The <c>--device</c> of a command line. A line of a shell or a script that has none takes the one <c>shell</c> or <c>run</c> was given.</summary>
    private static string? DeviceOf(ParseResult parseResult) => parseResult.GetValue(Device) ?? _shell?.Device;

    /// <summary>The <c>--tier</c> of a command line. A line of a shell that has none takes the one <c>shell</c> was given. <c>run</c> has no <c>--tier</c>.</summary>
    private static string? TierOf(ParseResult parseResult) => TierGiven(parseResult) ?? _shell?.Tier;

    /// <summary>
    /// Runs <paramref name="action"/> in the open session when there is one.
    /// A command line that names another device or tier is refused, because
    /// the device accepts one central. The <c>--device</c> that <c>shell</c>
    /// or <c>run</c> was given and the <c>--tier</c> that <c>shell</c> was
    /// given are not compared with the open session, because a
    /// <c>connect</c> line may have chosen another device or tier. With no session open, this finds the registered device,
    /// connects, runs the action, and disconnects.
    /// </summary>
    internal static Task<T> OnSession<T>(IServiceProvider services, ParseResult parseResult, Func<ISecurePeripheral, Task<T>> action, CancellationToken cancellationToken)
        => OnSession(services, parseResult.GetValue(Device), TierGiven(parseResult), action, cancellationToken);

    /// <summary>
    /// <see cref="OnSession{T}(IServiceProvider, ParseResult, Func{ISecurePeripheral, Task{T}}, CancellationToken)"/>
    /// with the device and the tier given as values. Each is null when the
    /// caller names none.
    /// </summary>
    internal static async Task<T> OnSession<T>(IServiceProvider services, string? device, string? tier, Func<ISecurePeripheral, Task<T>> action, CancellationToken cancellationToken)
    {
        var sessions = services.GetRequiredService<ISessionService>();
        if (sessions.State is { DeviceId: { } id, Role: { } held } && sessions.With(id) is { } open)
        {
            var credentials = services.GetRequiredService<INoiseCredentialService>();
            if (device is not null && Match(credentials, device)?.Id != id)
            {
                throw new InvalidOperationException("A session is open with another device. Disconnect first.");
            }

            if (ParseTier(tier) is { } asked && asked != held)
            {
                throw new InvalidOperationException($"The open session is in the {Name(held)} tier. Disconnect to use the {Name(asked)} tier.");
            }

            return await action(open);
        }

        var (advertisement, role) = await FindRegistered(services, device, tier, cancellationToken);
        return await services.GetRequiredService<ICommandService>().Run(advertisement, role, action, cancellationToken);
    }

    /// <summary>
    /// Finds the device that <c>register</c> or <c>enroll</c> names, by what it
    /// advertises. The name selects an advertisement in three ways: it is
    /// the advertised name, as <c>zaffre scan</c> lists it or as the serial
    /// number alone, it is the advertised id, or it is the name of a registration
    /// record whose id the scanner worked out from the advertised tokens.
    /// The third way finds a device that has a slot pinned and is not in
    /// registration mode, which advertises no serial number.
    ///
    /// Every record of the name is tried, and no record is needed. A record
    /// can be left from a device that has since been wiped, and such a
    /// device advertises tokens the record does not verify. A search for the
    /// first record of the name alone waited for that id and failed.
    ///
    /// With no name, the device is the registered device when there is one
    /// record.
    /// </summary>
    private static async Task<IAdvertisement> Find(IServiceProvider services, string? named, CancellationToken cancellationToken)
    {
        var credentials = services.GetRequiredService<INoiseCredentialService>();
        var scanner = await Start(services, cancellationToken);
        if (named is null)
        {
            return Match(credentials, null) is { } only
                ? await credentials.FindDevice(only.Id, cancellationToken)
                : throw new ArgumentException("Name the device with --device. zaffre scan lists the devices that are advertising.");
        }

        var recorded = credentials.State.Devices.Where(d => Selects(d, named)).Select(d => d.Id).ToHashSet();
        var displayed = BlueConnectConstants.DisplayName(named);
        try
        {
            // An advertisement in the scanner's list can be minutes old, and
            // the device may since have changed its name or its address, so
            // the search waits for a new one.
            return await scanner.ScanForDevice(
                a => Is(a.LocalName, named) || Is(a.LocalName, displayed) || Is(a.Id, named) || recorded.Contains(a.Id),
                FindSeconds,
                skipCache: true,
                cancellationToken);
        }
        catch (Exception ex) when (ex is TimeoutException or BleTransportException)
        {
            throw new TimeoutException($"No device named \"{named}\" advertised within {FindSeconds} s. A device that is registered advertises its serial number only in registration mode, which a press of its first or second button starts. zaffre scan lists the id of each device.");
        }
    }

    /// <summary>Finds a registered device, and the tier to use with it.</summary>
    internal static Task<(IAdvertisement Advertisement, RegistrationRole Role)> FindRegistered(IServiceProvider services, ParseResult parseResult, CancellationToken cancellationToken)
        => FindRegistered(services, Named(services, parseResult), TierGiven(parseResult), cancellationToken);

    /// <summary>
    /// <see cref="FindRegistered(IServiceProvider, ParseResult, CancellationToken)"/>
    /// with the device and the tier given as values. A null device takes the
    /// <c>--device</c> of the running shell or script, and a null tier takes
    /// the <c>--tier</c> of the running shell. A tier
    /// the tool has no registration in is refused here, before <c>FindDevice</c>
    /// waits for the device. <c>GetLinkSecurity</c> gives such a tier a
    /// session that is encrypted and not pinned, so <c>connect</c> would
    /// succeed and every command after it would fail.
    /// </summary>
    internal static async Task<(IAdvertisement Advertisement, RegistrationRole Role)> FindRegistered(IServiceProvider services, string? named, string? tier, CancellationToken cancellationToken)
    {
        // The parser has checked a --tier. The tier option of connect in a
        // script is checked here, before the device is looked up, so that a
        // tier that is not high or low is a usage error whichever device is
        // named.
        var asked = ParseTier(tier ?? _shell?.Tier);
        var credentials = services.GetRequiredService<INoiseCredentialService>();
        await Start(services, cancellationToken);
        var device = RegisteredDevice(credentials, named ?? _shell?.Device);
        var role = asked ?? DefaultTier(device);
        if (!device.For(role).IsRegistered)
        {
            throw new InvalidOperationException($"The tool is not registered with {BlueConnectConstants.DisplayName(device.Name)} in the {Name(role)} tier. zaffre registered lists the registrations.");
        }

        return (await credentials.FindDevice(device.Id, cancellationToken), role);
    }

    private static RegisteredDevice RegisteredDevice(INoiseCredentialService credentials, string? named)
        => Match(credentials, named)
            ?? throw new InvalidOperationException(named is null
                ? credentials.State.Devices.Count == 0
                    ? "The tool is not registered with a device. Register with zaffre register."
                    : "The tool is registered with several devices. Name one with --device. zaffre registered lists them."
                : $"The tool is not registered with \"{named}\". zaffre registered lists the registered devices.");

    /// <summary>The registered device the name selects. With no name, it is the registered device when there is only one.</summary>
    private static RegisteredDevice? Match(INoiseCredentialService credentials, string? named)
    {
        var devices = credentials.State.Devices;
        return named is null
            ? devices.Count == 1 ? devices[0] : null
            : devices.FirstOrDefault(d => Selects(d, named));
    }

    /// <summary>True when the name is the record's id, its stored name, or the name the tool shows for it.</summary>
    private static bool Selects(RegisteredDevice device, string named)
        => Is(device.Id, named) || Is(device.Name, named) || Is(BlueConnectConstants.DisplayName(device.Name), named);

    private static bool Is(string? value, string named) => string.Equals(value, named, StringComparison.OrdinalIgnoreCase);

    private static RegistrationRole DefaultTier(RegisteredDevice device) => device.High.IsRegistered ? RegistrationRole.High : RegistrationRole.Low;

    private static RegistrationRole? ParseTier(string? tier) => tier switch
    {
        null => null,
        "high" => RegistrationRole.High,
        "low" => RegistrationRole.Low,
        _ => throw new ArgumentException(TierMessage),
    };

    internal static string Name(RegistrationRole role) => role == RegistrationRole.High ? "high" : "low";

    /// <summary>
    /// True when the device's advertised token for the slot verifies under one
    /// of the tool's token keys, which only a device that has the tool's key
    /// pinned in that slot can produce.
    /// </summary>
    private static bool Verifies(IReadOnlyList<IdentityKey> keys, IAdvertisement advertisement, int slot)
        => keys.Any(k => k.DeviceId == advertisement.Id && k.Slot == slot && k.Matches(advertisement.IdentityTokens.Span));

    /// <summary>The table of a report that has one, as AnsiConsole draws it.</summary>
    private static Table Drawing(Report report)
    {
        var table = new Table().Border(TableBorder.Rounded);
        foreach (var column in report.Columns!)
        {
            table.AddColumn(column);
        }

        foreach (var row in report.Rows!)
        {
            table.AddRow(row.Select(Markup.Escape).ToArray());
        }

        return table;
    }

    private static void Print(Report report, FileInfo? output)
    {
        if (report is { Columns: not null, Rows: not null })
        {
            AnsiConsole.Write(Drawing(report));
        }

        if (report.File is { } content)
        {
            var path = output?.FullName ?? Path.GetFullPath(report.FileName ?? "download.bin");
            File.WriteAllBytes(path, content);
            Line($"Saved {path}");
        }

        if (report.Text is { } text)
        {
            Line(text);
        }
    }

    /// <summary>Exit code of a command that failed: the device refused it, or the link failed.</summary>
    internal const int Failed = 1;

    /// <summary>Exit code of a command line that is not valid.</summary>
    internal const int Misused = 2;

    /// <summary>Exit code of a tool that Control-C ended: 128 and the number of SIGINT.</summary>
    internal const int Interrupted = 130;

    /// <summary>Exit code of a tool that SIGTERM ended: 128 and the number of SIGTERM.</summary>
    internal const int Terminated = 143;

    /// <summary>
    /// How a command line is invoked. System.CommandLine does not handle the
    /// two signals, because it does not report which one arrived. <see
    /// cref="Termination"/> handles them.
    /// </summary>
    internal static readonly InvocationConfiguration Invocation = new() { ProcessTerminationTimeout = null };

    /// <summary>
    /// A running shell or script: the services that every line uses, and the
    /// <c>--device</c> that <c>shell</c> or <c>run</c> was given and the
    /// <c>--tier</c> that <c>shell</c> was given, which a line with none of
    /// its own takes. <c>Tier</c> is null for a script.
    /// </summary>
    private sealed record Running(ServiceProvider Services, string? Device, string? Tier);

    /// <summary>The running shell or script. Null outside one.</summary>
    private static Running? _shell;

    /// <summary>
    /// Standard error as Spectre.Console reads it: whether it is a terminal,
    /// and whether it takes ANSI colour, which NO_COLOR and TERM decide.
    /// </summary>
    private static readonly Lazy<Profile> ErrorProfile = new(() =>
        AnsiConsole.Create(new AnsiConsoleSettings { Out = new AnsiConsoleOutput(Console.Error) }).Profile);

    /// <summary>
    /// Writes a failure to standard error as one line, so that standard output
    /// holds only results. The line is red when standard error is a terminal.
    /// <see cref="Console.Error"/> writes it, because AnsiConsole breaks a
    /// line at 80 columns when the output is a pipe or a file.
    /// </summary>
    internal static void Error(string message)
    {
        var profile = ErrorProfile.Value;
        var red = profile.Out.IsTerminal && profile.Capabilities.Ansi && profile.Capabilities.ColorSystem != ColorSystem.NoColors;
        Console.Error.WriteLine(red ? $"\u001b[31m{message}\u001b[0m" : message);
    }

    /// <summary>
    /// Writes a line of a result to standard output. <see cref="Console.Out"/>
    /// writes it, for the reason <see cref="Error"/> gives: a store path, a
    /// device name with its id, or an MCUmgr result can be longer than 80
    /// columns. The tables and the progress bar of <c>update</c> are written
    /// by AnsiConsole.
    /// </summary>
    private static void Line(string text) => Console.Out.WriteLine(text);

    /// <summary>
    /// The sentence the tool prints for an exception. Zaffre.Core words two
    /// failures for the app: a registered device that is not advertising, where
    /// the message names the app's Security page, and the two MCUmgr protocol
    /// version codes. The tool has its own sentence for each.
    /// </summary>
    internal static string Text(Exception exception) => exception switch
    {
        DeviceNotAdvertisingException ex => $"{ex.DeviceName} is not advertising to the tool. It may be out of range, or it may have been reset. To register again, run zaffre unregister first.",
        McuMgrException { Group: null, Code: 12 } => "The device's MCUmgr protocol is older than the tool's.",
        McuMgrException { Group: null, Code: 13 } => "The device's MCUmgr protocol is newer than the tool's.",
        McuMgrException ex => ErrorText.For(ex),
        _ => exception.Message,
    };

    /// <summary>The scanner that <see cref="Start"/> has started.</summary>
    private static IScanner? _scanning;

    internal static Task<int> Guard(Func<IServiceProvider, Task> run)
        => Guard(async services =>
        {
            await run(services);
            return 0;
        });

    /// <summary>
    /// Runs a command and prints a failure as one line on standard error.
    /// Returns the process exit code: 0, <see cref="Failed"/>, <see
    /// cref="Misused"/>, or the code of a signal. A command builds its own
    /// services and disposes them, which closes a session it opened. A line of
    /// a shell uses the shell's services, so that a session one line opens is
    /// there for the next.
    /// </summary>
    internal static async Task<int> Guard(Func<IServiceProvider, Task<int>> run)
    {
        var line = _shell is not null;
        var services = _shell?.Services ?? Host.Build();
        try
        {
            var tracer = services.GetRequiredService<Tracer>();
            tracer.Select(_tracing.View, _tracing.Log, _tracing.File);
            tracer.Began($"{(line ? "> " : "$ zaffre ")}{_tracing.Command}");
            return await run(services);
        }
        catch (Exception) when (Termination.ExitCode is { } code)
        {
            // Control-C or SIGTERM ended the command, whatever exception the
            // cancelled call threw. A line of a shell prints nothing, and Run
            // throws for it, which ends the shell.
            if (!line)
            {
                Error(code == Interrupted ? "Interrupted." : "Terminated.");
            }

            return code;
        }
        catch (Exception ex) when (ex is ArgumentException or FormatException)
        {
            Error(ex.Message);
            return Misused;
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            Error(Text(ex));
            return Failed;
        }
        finally
        {
            if (_shell is null)
            {
                await services.DisposeAsync();
            }
        }
    }

    private static Command Connect()
    {
        var command = new Command("connect", "Opens a session with a registered device and keeps it open. The commands that follow in a shell or a script use it, until disconnect. Run by itself, it shows that the device is reached, and the session closes when the tool exits.")
        {
            TierOption($"The tier of the session, high or low. {DefaultTierText}"),
        };
        command.SetAction((parseResult, cancellationToken) => Guard(async services =>
        {
            var (advertisement, role) = await FindRegistered(services, parseResult, cancellationToken);
            await services.GetRequiredService<ICommandService>().Connect(advertisement, role, cancellationToken);
            Line($"Connected in the {Name(role)} tier.");
        }));
        return command;
    }

    private static Command Disconnect()
    {
        var command = new Command("disconnect", "Closes the session that connect opened.");
        command.SetAction((_, cancellationToken) => Guard(async services =>
        {
            await services.GetRequiredService<ICommandService>().Disconnect(cancellationToken);
        }));
        return command;
    }

    /// <summary>
    /// The <c>shell</c> command. A line is a command of the tool as it is
    /// typed after <c>zaffre</c>, for example <c>set-advertising-interval --interval-ms 250</c>. Lines
    /// come from the file, or from standard input. When standard input is a
    /// terminal, a line that fails is reported and the next line is read. From
    /// a file or a pipe, the first line that fails ends the run with that
    /// line's exit code, so that a script stops where it failed.
    /// </summary>
    private static Command Shell(RootCommand root)
    {
        var file = new Option<FileInfo?>("--file") { Description = "A file of commands, one on each line. The default is standard input." };
        var shell = new Command("shell", "Runs one command of the tool for each line read, in one run of the tool. A session that connect opens stays open for the lines that follow. A line with no --device or --tier of its own takes the shell's.")
        {
            file,
            TierOption("The tier of a line that has no --tier of its own, high or low. With no --tier here, such a line uses its command's default."),
        };
        shell.SetAction((parseResult, cancellationToken) => Guard(async services =>
        {
            var script = parseResult.GetValue(file);
            var interactive = script is null && !Console.IsInputRedirected;
            StreamReader? reader = null;
            if (script is not null)
            {
                try
                {
                    reader = new StreamReader(script.FullName);
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
                {
                    // There is no such file, it is a directory, or it cannot
                    // be read. No line ran, which is exit code 2, as it is
                    // for the file of run.
                    Error($"{script.Name}: {ex.Message}");
                    return Misused;
                }
            }

            using var input = reader ?? Console.In;
            // The id of the device that a connect line opened a session with,
            // until a line closes it. It stays set when the link drops.
            var sessions = services.GetRequiredService<ISessionService>();
            string? held = null;
            return await InShell(services, parseResult.GetValue(Device), TierGiven(parseResult), async () =>
            {
                while (true)
                {
                    if (interactive)
                    {
                        Console.Write("> ");
                    }

                    if (await input.ReadLineAsync(cancellationToken) is not { } line)
                    {
                        return 0;
                    }

                    line = line.Trim();
                    if (line.Length == 0 || line.StartsWith('#'))
                    {
                        continue;
                    }

                    if (interactive && line is "exit" or "quit")
                    {
                        return 0;
                    }

                    // A line after the link drops would connect for itself, in
                    // the tier of its own --tier and not the tier connect was
                    // given. The first line after a drop is not run. A file
                    // stops there. At a terminal the person has been told, and
                    // the lines after it run with no session.
                    // A connect or a disconnect line runs after a drop, because
                    // each of them says what the session is to be.
                    int code;
                    var parsed = root.Parse(line);
                    if (held is not null && sessions.With(held) is null && !IsSessionLine(parsed))
                    {
                        held = null;
                        Error("The connection was lost and the session has ended. This line was not run.");
                        code = Failed;
                    }
                    else
                    {
                        code = await Run(parsed, cancellationToken);
                        held = HeldAfter(sessions, held);
                    }

                    if (code != 0 && !interactive)
                    {
                        return code;
                    }
                }
            });
        }));
        return shell;
    }

    /// <summary>
    /// Runs <paramref name="body"/> as a shell: every command it runs with <see
    /// cref="Run"/> uses <paramref name="services"/>, so that a session one
    /// command opens is there for the next. <paramref name="device"/> is the
    /// <c>--device</c> of the <c>shell</c> or <c>run</c> command line, and
    /// <paramref name="tier"/> is the <c>--tier</c> of <c>shell</c>. It is
    /// null for <c>run</c>, which has no <c>--tier</c>, because the option
    /// changed the tier a script tests with no change to the script. A
    /// command the body runs that names none takes them, which <see cref="Named"/>, <see
    /// cref="DeviceOf"/>, <see cref="TierOf"/>, and <see
    /// cref="FindRegistered(IServiceProvider, string?, string?, CancellationToken)"/>
    /// read from <see cref="_shell"/>.
    /// </summary>
    internal static async Task<int> InShell(IServiceProvider services, string? device, string? tier, Func<Task<int>> body)
    {
        if (_shell is not null)
        {
            throw new ArgumentException("A shell or a script is already running.");
        }

        _shell = new Running((ServiceProvider)services, device, tier);
        try
        {
            return await body();
        }
        finally
        {
            _shell = null;
        }
    }

    /// <summary>True when the line is the <c>connect</c> or the <c>disconnect</c> command.</summary>
    internal static bool IsSessionLine(ParseResult parseResult)
        => parseResult.Errors.Count == 0 && parseResult.CommandResult.Command.Name is "connect" or "disconnect";

    /// <summary>
    /// The id of the device a shell or a script has a session with, after a
    /// line has run. A line that opened a session gives its device, and a
    /// line that closed the session gives null. When the link dropped during
    /// the line, as it does when the device resets during a scan,
    /// <paramref name="held"/> is kept, so that the next line is refused.
    /// </summary>
    internal static string? HeldAfter(ISessionService sessions, string? held)
        => sessions.State switch
        {
            { DeviceId: { } id } => id,
            { Lost: true } => held,
            _ => null,
        };

    /// <summary>
    /// Runs a parsed command line and returns its exit code. A line that does
    /// not parse is reported in one line for each error, with exit code <see
    /// cref="Misused"/>. This throws when Control-C or SIGTERM ended the line,
    /// so that the shell or the script that ran it ends too.
    /// </summary>
    internal static async Task<int> Run(ParseResult parseResult, CancellationToken cancellationToken = default)
    {
        if (parseResult.Errors.Count > 0)
        {
            foreach (var error in parseResult.Errors)
            {
                Error(error.Message);
            }

            return Misused;
        }

        // The line's own --trace and --log last for the line. The shell's are
        // put back for the lines after it, and for a function of a script,
        // which does not come through here.
        var outer = _tracing;
        Select(parseResult);
        int code;
        try
        {
            code = await parseResult.InvokeAsync(Invocation, cancellationToken);
        }
        finally
        {
            _tracing = outer;
            _shell?.Services.GetRequiredService<Tracer>().Select(outer.View, outer.Log, outer.File);
        }

        Termination.Token.ThrowIfCancellationRequested();
        return code;
    }
}
