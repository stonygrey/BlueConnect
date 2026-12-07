// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using System.Globalization;
using System.Reactive;
using System.Reactive.Disposables.Fluent;
using System.Reactive.Linq;
using System.Text;

using Microsoft.Maui.ApplicationModel.DataTransfer;

using ReactiveUI.Reactive;

using StonyGrey.BlueConnect.Abstractions;

using Zaffre.Advertising;
using Zaffre.Protocol;
using Zaffre.Services.Abstractions;

namespace Zaffre.ViewModels;

/// <summary>
/// The advertisements that the device list's expanded rows and the
/// Advertisement screens show. It holds which rows are expanded, and which
/// device the screens show, and it follows each of those devices' latest
/// advertisement at the device list's sampling rate. Expansion and the
/// screens are independent of the selected device. The texts come from
/// <see cref="AdvertisementView"/>; this class only selects the
/// advertisements and runs the buttons.
/// </summary>
public sealed class AdvertisementViewModel : ViewModelBase
{
    private readonly IScanner _scanner;
    private readonly INoiseCredentialService _noiseCredentialService;
    private readonly IFileShareService _fileShareService;
    private readonly IClipboard _clipboard;
    private readonly IToasts _toasts;
    private string? _shownId;
    private IAdvertisement? _advertisement;
    private AdvertisementPage _page = AdvertisementPage.Empty;
    private string _title = string.Empty;
    private ExpandedRows _expanded = ExpandedRows.Empty;
    private IReadOnlyDictionary<string, AdvertisementPage> _summaries = new Dictionary<string, AdvertisementPage>();

    public AdvertisementViewModel(
        IScanner scanner,
        INoiseCredentialService noiseCredentialService,
        IFileShareService fileShareService,
        IClipboard clipboard,
        IToasts toasts)
    {
        _scanner = scanner;
        _noiseCredentialService = noiseCredentialService;
        _fileShareService = fileShareService;
        _clipboard = clipboard;
        _toasts = toasts;

        // The same timer and sampling as the device list, so that the
        // packet count and the time since the last packet move on while the
        // device is quiet.
        _scanner
            .Select(_ => 0L)
            .Merge(Observable.Interval(TimeSpan.FromSeconds(1)))
            .Sample(TimeSpan.FromMilliseconds(500))
            .Subscribe(_ => Refresh())
            .DisposeWith(Disposables);

        var hasRaw = this.WhenAnyValue(x => x.Page).Select(p => p.HasRaw);
        CopyHex = ReactiveCommand.CreateFromTask(Copy, hasRaw).DisposeWith(Disposables);
        Share = ReactiveCommand.CreateFromTask(ShareText, hasRaw).DisposeWith(Disposables);
    }

    /// <summary>The latest advertisement of the device that the screens show; null before <see cref="Show"/> or when the scanner no longer lists the device.</summary>
    public IAdvertisement? Advertisement
    {
        get => _advertisement;
        private set => this.RaiseAndSetIfChanged(ref _advertisement, value);
    }

    /// <summary>The device's title as the device list shows it, such as "<name>: nRF52840: 7030".</summary>
    public string Title
    {
        get => _title;
        private set => this.RaiseAndSetIfChanged(ref _title, value);
    }

    /// <summary>The rows, sections, and bytes of <see cref="Advertisement"/>.</summary>
    public AdvertisementPage Page
    {
        get => _page;
        private set => this.RaiseAndSetIfChanged(ref _page, value);
    }

    /// <summary>The device ids whose rows in the device list are expanded.</summary>
    public ExpandedRows Expanded
    {
        get => _expanded;
        private set => this.RaiseAndSetIfChanged(ref _expanded, value);
    }

    /// <summary>The summary rows of each expanded row's device that the scanner lists, by device id.</summary>
    public IReadOnlyDictionary<string, AdvertisementPage> Summaries
    {
        get => _summaries;
        private set => this.RaiseAndSetIfChanged(ref _summaries, value);
    }

    /// <summary>Expands the device's row, or collapses it when it is expanded. The selection does not change.</summary>
    public void ToggleExpanded(string id)
    {
        Expanded = Expanded.Toggle(id);
        Refresh();
    }

    /// <summary>Makes the device the one that the Advertisement screens show. The selection does not change.</summary>
    public void Show(string id)
    {
        _shownId = id;
        Refresh();
    }

    /// <summary>Puts <see cref="AdvertisementPage.ShareText"/> on the clipboard.</summary>
    public ReactiveCommand<Unit, Unit> CopyHex { get; }

    /// <summary>Shares <see cref="AdvertisementPage.ShareText"/> as a file, for example <c>zaffre-advertisement-20261202-161530.txt</c>.</summary>
    public ReactiveCommand<Unit, Unit> Share { get; }

    private void Refresh()
    {
        var now = DateTimeOffset.Now;
        var peripherals = _scanner.Peripherals;
        var advertisement = _shownId is { } id ? peripherals.FirstOrDefault(a => a.Id == id) : null;
        Advertisement = advertisement;
        Page = advertisement is null ? AdvertisementPage.Empty : AdvertisementView.Build(advertisement, now);
        Title = advertisement is null
            ? (_shownId is { } shown ? _noiseCredentialService.State.Find(shown)?.Name ?? shown : string.Empty)
            : DeviceModels.Title(advertisement.LocalName, advertisement.Model, _noiseCredentialService.State.Find(advertisement.Id)?.Name);
        Summaries = peripherals
            .Where(a => Expanded.Contains(a.Id))
            .ToDictionary(a => a.Id, a => AdvertisementView.Build(a, now));
    }

    private async Task Copy()
    {
        var text = Page.ShareText;
        await MainThread.InvokeOnMainThreadAsync(() => _clipboard.SetTextAsync(text));
        _toasts.Info("The advertisement's bytes are on the clipboard.");
    }

    private async Task ShareText(CancellationToken cancellationToken)
    {
        try
        {
            var name = $"zaffre-advertisement-{DateTime.Now.ToString("yyyyMMdd-HHmmss", CultureInfo.InvariantCulture)}.txt";
            await _fileShareService.Share(name, Encoding.UTF8.GetBytes(Page.ShareText + "\n"), cancellationToken);
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            _toasts.Error(ex.Message);
        }
    }
}
