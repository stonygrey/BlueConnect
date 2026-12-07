// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Reactive;
using System.Reactive.Disposables.Fluent;
using System.Reactive.Linq;

using ReactiveUI.Reactive;

using StonyGrey.McuMgr;

using Zaffre.Management;
using Zaffre.Services.Abstractions;

namespace Zaffre.ViewModels;

/// <summary>The commands of one MCUmgr group, under the group's name.</summary>
public sealed record CommandGroup(string Name, IReadOnlyList<DeviceCommand> Commands);

/// <summary>What the user has entered for one parameter of a command: text, or a chosen file.</summary>
public sealed class ParameterInput(Parameter parameter)
{
    public Parameter Parameter { get; } = parameter;

    public string Label => Parameter.Optional ? $"{Parameter.Name} (optional)" : Parameter.Name;

    public bool IsFile => Parameter.Kind == ParameterKind.InputFile;

    public string Text { get; set; } = string.Empty;

    public PickedFile? File { get; set; }

    public string FileName => File?.Name ?? "No file chosen";
}

/// <summary>
/// The MCUmgr pages: the list of commands by group, and the command the user
/// has open, with the values of its parameters and what the device returned.
/// </summary>
public sealed class ManagementViewModel : ViewModelBase
{
    private readonly IManagementService _managementService;
    private readonly IFilePickService _filePickService;
    private readonly IFileShareService _fileShareService;
    private readonly SelectedDevice _selectedDevice;
    private readonly IToasts _toasts;
    private readonly ObservableAsPropertyHelper<bool> _isRegisteredHigh;
    private readonly ObservableAsPropertyHelper<bool> _canRun;
    private readonly System.Collections.Concurrent.ConcurrentDictionary<string, IReadOnlyList<int>> _served = new();
    private IReadOnlyList<CommandGroup> _groups = AllGroups;
    private bool _isReadingGroups;
    private DeviceCommand? _command;
    private IReadOnlyList<ParameterInput> _inputs = [];
    private bool _isRunning;
    private Report? _report;
    private string _status = string.Empty;

    public ManagementViewModel(
        IManagementService managementService,
        IFilePickService filePickService,
        IFileShareService fileShareService,
        IFirmwareUpdateService firmwareUpdateService,
        INoiseCredentialService noiseCredentialService,
        SelectedDevice selectedDevice,
        IToasts toasts)
    {
        _toasts = toasts;
        _managementService = managementService;
        _filePickService = filePickService;
        _fileShareService = fileShareService;
        _selectedDevice = selectedDevice;

        // The device serves MCUmgr on a high privilege session only.
        var registeredHigh = noiseCredentialService
            .CombineLatest(_selectedDevice.WhenAnyValue(x => x.State), (credentials, selected) => credentials.For(selected.Id, RegistrationRole.High).IsRegistered)
            .DistinctUntilChanged();

        _isRegisteredHigh = registeredHigh
            .ToProperty(this, x => x.IsRegisteredHigh)
            .DisposeWith(Disposables);

        // The device accepts one connection, which a firmware update holds
        // for as long as it runs.
        _canRun = registeredHigh
            .CombineLatest(
                firmwareUpdateService.Select(s => s.IsRunning),
                this.WhenAnyValue(x => x.IsRunning),
                (registered, updating, running) => registered && !updating && !running)
            .ToProperty(this, x => x.CanRun)
            .DisposeWith(Disposables);

        // New firmware may serve other groups, so the answers kept from
        // before an update are dropped when it ends.
        firmwareUpdateService
            .Select(s => s.IsRunning)
            .DistinctUntilChanged()
            .Where(running => !running)
            .Subscribe(_ => _served.Clear())
            .DisposeWith(Disposables);

        ReadGroups = ReactiveCommand.CreateFromTask(ReadServedGroups).DisposeWith(Disposables);
        Run = ReactiveCommand.CreateFromTask(Execute).DisposeWith(Disposables);
        ChooseFile = ReactiveCommand.CreateFromTask<ParameterInput>(Choose).DisposeWith(Disposables);
        Save = ReactiveCommand.CreateFromTask(SaveFile).DisposeWith(Disposables);
    }

    /// <summary>
    /// The groups to list: the ones the selected device serves, once
    /// <see cref="ReadGroups"/> has asked it, and every group before that.
    /// </summary>
    public IReadOnlyList<CommandGroup> Groups
    {
        get => _groups;
        private set => this.RaiseAndSetIfChanged(ref _groups, value);
    }

    public bool IsReadingGroups
    {
        get => _isReadingGroups;
        private set => this.RaiseAndSetIfChanged(ref _isReadingGroups, value);
    }

    public bool IsRegisteredHigh => _isRegisteredHigh.Value;

    public bool CanRun => _canRun.Value;

    /// <summary>The command the user has open, or null before one is opened.</summary>
    public DeviceCommand? Command
    {
        get => _command;
        private set => this.RaiseAndSetIfChanged(ref _command, value);
    }

    public IReadOnlyList<ParameterInput> Inputs
    {
        get => _inputs;
        private set => this.RaiseAndSetIfChanged(ref _inputs, value);
    }

    public bool IsRunning
    {
        get => _isRunning;
        private set => this.RaiseAndSetIfChanged(ref _isRunning, value);
    }

    /// <summary>What the last run returned. The page draws its table.</summary>
    public Report? Report
    {
        get => _report;
        private set => this.RaiseAndSetIfChanged(ref _report, value);
    }

    /// <summary>The text of the last report, or why the last run failed.</summary>
    public string Status
    {
        get => _status;
        private set => this.RaiseAndSetIfChanged(ref _status, value);
    }

    /// <summary>Asks the selected device which groups it serves. An answer is kept until the app closes or a firmware update ends.</summary>
    public ReactiveCommand<Unit, Unit> ReadGroups { get; }

    public ReactiveCommand<Unit, Unit> Run { get; }

    public ReactiveCommand<ParameterInput, Unit> ChooseFile { get; }

    public ReactiveCommand<Unit, Unit> Save { get; }

    /// <summary>
    /// Makes a command the open one. Opening the command that is already open
    /// keeps what the user entered and what the device returned.
    /// </summary>
    public void Open(string group, string name)
    {
        if (Command is { } open && open.Group == group && open.Name == name)
        {
            return;
        }

        var command = DeviceCommands.All.FirstOrDefault(c => c.Group == group && c.Name == name);
        Inputs = command is null ? [] : [.. command.Parameters.Select(p => new ParameterInput(p))];
        Report = null;
        Status = string.Empty;
        Command = command;
    }

    private async Task Execute(CancellationToken cancellationToken)
    {
        if (Command is not { } command || _selectedDevice.State.Id is not { } deviceId)
        {
            return;
        }

        IsRunning = true;
        Report? report = null;
        string status;
        try
        {
            var values = new Dictionary<string, object>();
            foreach (var input in Inputs)
            {
                if (input.IsFile && input.File is { } file)
                {
                    values[input.Parameter.Name] = file.Data;
                }
                else if (!input.IsFile && input.Text.Trim() is { Length: > 0 } typed)
                {
                    values[input.Parameter.Name] = Arguments.Convert(input.Parameter, typed);
                }
                else if (!input.Parameter.Optional)
                {
                    throw new ArgumentException($"Enter a value for {input.Parameter.Name}.");
                }
            }

            report = await _managementService.Run(deviceId, command, new Arguments(values), cancellationToken).ConfigureAwait(false);
            status = report.Text ?? string.Empty;
        }
        catch (ArgumentException ex)
        {
            // A value the user typed is missing or is not valid. The page
            // says so beside the command, and nothing was sent.
            status = ex.Message;
        }
        catch (McuMgrException ex)
        {
            status = ErrorText.For(ex);
            _toasts.Error(status);
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            status = ex.Message;
            _toasts.Error(status);
        }
        finally
        {
            IsRunning = false;
        }

        Report = report;
        Status = status;
    }

    private static IReadOnlyList<CommandGroup> AllGroups { get; } =
        [.. DeviceCommands.All.GroupBy(c => c.Group).Select(g => new CommandGroup(g.Key, [.. g]))];

    /// <summary>
    /// The MCUmgr group numbers behind each group name of the command list.
    /// "device" holds commands of the enumeration group and of Zephyr's own
    /// group.
    /// </summary>
    private static readonly Dictionary<string, int[]> GroupNumbers = new()
    {
        ["os"] = [0],
        ["image"] = [1],
        ["stat"] = [2],
        ["settings"] = [3],
        ["fs"] = [8],
        ["shell"] = [9],
        ["device"] = [10, 63],
    };

    private async Task ReadServedGroups(CancellationToken cancellationToken)
    {
        if (_selectedDevice.State.Id is not { } deviceId || !IsRegisteredHigh)
        {
            Groups = AllGroups;
            return;
        }

        if (!_served.TryGetValue(deviceId, out var served))
        {
            IsReadingGroups = true;
            try
            {
                served = await _managementService.ReadGroups(deviceId, cancellationToken).ConfigureAwait(false);
                if (served is not null)
                {
                    _served[deviceId] = served;
                }
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                // The device was not reached. Every group is listed, and the
                // next visit to the page asks again.
                served = null;
            }
            finally
            {
                IsReadingGroups = false;
            }
        }

        Groups = served is null
            ? AllGroups
            : [.. AllGroups.Where(g => GroupNumbers[g.Name].Any(served.Contains))];
    }

    private async Task Choose(ParameterInput input, CancellationToken cancellationToken)
    {
        if (await _filePickService.Pick(cancellationToken).ConfigureAwait(false) is { } file)
        {
            input.File = file;
            this.RaisePropertyChanged(nameof(Inputs));
        }
    }

    private async Task SaveFile(CancellationToken cancellationToken)
    {
        if (Report is { File: { } data } report)
        {
            await _fileShareService.Share(report.FileName ?? "download.bin", data, cancellationToken).ConfigureAwait(false);
        }
    }
}
