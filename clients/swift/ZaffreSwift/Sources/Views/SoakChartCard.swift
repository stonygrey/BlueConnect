// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// The Connect time card of the soak page: a caption, the share menu, the
/// choice between the two graphs, and the graph of the samples of
/// `SoakLoop`. The card reads the samples and not the loop's counters, so it
/// is drawn again when a cycle finishes and not once a second for the
/// elapsed time.
struct SoakChartCard: View {
    @Environment(AppModel.self) private var model
    @State private var graph = SoakGraph.overTheRun
    /// The column of the graph of connect time that the user tapped.
    @State private var selected: Int?

    /// How many points the page's graph of connect time has at most. The
    /// plot is about 250 points wide on a phone 375 points wide at the
    /// default text size, so its points are 2 points apart or more.
    static let columns = 120

    var body: some View {
        let loop = model.loop
        let samples = loop.samples
        let histogram = SoakChart.histogram(samples)
        let caption = graph == .overTheRun
            ? SoakChart.runCaption(count: samples.count, limit: Self.columns)
            : SoakChart.distributionCaption(histogram)

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Connect time")
                        .font(.headline)
                    Text(caption)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("soak-caption")
                }
                Spacer()
                shareMenu(loop)
            }

            Picker("Graph", selection: $graph) {
                Text("Duration").tag(SoakGraph.overTheRun)
                Text("Distribution").tag(SoakGraph.distribution)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("soak-graph")

            if samples.isEmpty {
                Text("No cycle has finished.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("soak-empty")
            } else {
                Group {
                    switch graph {
                    case .overTheRun:
                        SoakRunChart(
                            samples: samples, limit: Self.columns, palette: .page, selected: selected,
                            select: { column in selected = selected == column ? nil : column })
                    case .distribution:
                        SoakDistributionChart(histogram: histogram, palette: .page)
                    }
                }
                // The graph is wide enough for its 11-point labels on a
                // phone, and it is not stretched across a wide window.
                .frame(maxWidth: 520)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(SoakChart.summary(samples))
                .accessibilityValue(selectedText(samples))
                .accessibilityIdentifier("soak-chart")

                if graph == .distribution, let note = SoakChart.distributionNote(histogram, count: samples.count) {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("soak-note")
                }
            }
        }
        // `SoakLoop.start` empties the samples. The column that was selected
        // in the last run is not a column of the new one.
        .onChange(of: samples.isEmpty) {
            selected = nil
        }
    }

    /// The text of the callout of the selected column, as one line, or an
    /// empty string when no column is selected or the distribution is shown.
    /// The graph is one accessibility element with its children ignored, so
    /// VoiceOver reads the selection from this value and not from the
    /// callout.
    private func selectedText(_ samples: [SoakSample]) -> String {
        let columns = SoakChart.columns(samples, limit: Self.columns)
        guard graph == .overTheRun, let selected, columns.indices.contains(selected) else {
            return ""
        }
        let text = SoakChart.callout(columns[selected])
        return "\(text.title), \(text.detail)"
    }

    /// The menu in the card's header. Each item gives the share sheet a file
    /// of the samples as they are when the menu is drawn.
    private func shareMenu(_ loop: SoakLoop) -> some View {
        let started = loop.started ?? Date()
        let data = SoakDataFile(samples: loop.samples, started: started)
        let image = SoakImageFile(samples: loop.samples, graph: graph, device: loop.deviceName, started: started)
        return Menu {
            ShareLink(item: data, preview: SharePreview(data.name)) {
                Label("Share data (CSV)", systemImage: "tablecells")
            }
            .accessibilityIdentifier("soak-share-data")
            ShareLink(item: image, preview: SharePreview(image.name)) {
                Label("Share image (PNG)", systemImage: "photo")
            }
            .accessibilityIdentifier("soak-share-image")
        } label: {
            Image(systemName: "square.and.arrow.up")
                .frame(minWidth: 44, minHeight: 44, alignment: .topTrailing)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Share")
        .accessibilityIdentifier("soak-share")
        .disabled(loop.samples.isEmpty)
    }
}

/// The CSV file that the share menu shares. The share sheet asks for it when
/// it opens, and the file is written then. The file is the only one in a
/// directory of its own under the temporary directory, and a share deletes
/// the file of the share before it.
struct SoakDataFile: Transferable {
    let samples: [SoakSample]
    let started: Date

    var name: String { SoakCsv.fileName(started: started, fileExtension: "csv") }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .commaSeparatedText) { file in
            let url = try soakShareURL(directory: "soak-data", name: file.name)
            try Data(SoakCsv.write(file.samples).utf8).write(to: url)
            return SentTransferredFile(url)
        }
    }
}

/// The PNG file that the share menu shares: `SoakImage` of the graph that
/// the card shows, drawn at two pixels to the point. It is written as
/// `SoakDataFile` is.
struct SoakImageFile: Transferable {
    let samples: [SoakSample]
    let graph: SoakGraph
    let device: String
    let started: Date

    var name: String { SoakCsv.fileName(started: started, fileExtension: "png") }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .png) { file in
            let url = try soakShareURL(directory: "soak-image", name: file.name)
            try await file.png().write(to: url)
            return SentTransferredFile(url)
        }
    }

    @MainActor
    func png() throws -> Data {
        let renderer = ImageRenderer(
            content: SoakImage(samples: samples, graph: graph, device: device, started: started))
        renderer.scale = 2
        guard let data = renderer.uiImage?.pngData() else {
            throw CocoaError(.fileWriteUnknown)
        }
        return data
    }
}

/// The URL of a shared file named `name`, in an empty directory named
/// `directory` under the temporary directory.
private func soakShareURL(directory: String, name: String) throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appending(path: directory, directoryHint: .isDirectory)
    try? FileManager.default.removeItem(at: directory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory.appending(path: name)
}

/// The shared image of a run: four lines of text over the graph, in the
/// light theme's colours on white, 712 points wide. The lines are a title,
/// the device with the start of the run, `SoakChart.summary`, and the
/// graph's caption. The image has the text size of the default setting and
/// no selected column, whatever the page shows.
struct SoakImage: View {
    let samples: [SoakSample]
    let graph: SoakGraph
    /// The name in the Device row of the soak page.
    let device: String
    let started: Date

    /// How many points the image's graph of connect time has at most, on a
    /// plot about 600 points wide.
    static let columns = 300

    var body: some View {
        let palette = SoakPalette.file
        let histogram = SoakChart.histogram(samples)
        VStack(alignment: .leading, spacing: 4) {
            Text("Soak test: connect time")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(palette.ink)
            Group {
                Text("\(device), started \(SoakChart.time(started, "yyyy-MM-dd HH:mm:ss", .current))")
                Text(SoakChart.summary(samples))
                Text(caption(histogram))
            }
            .font(.system(size: 12))
            .foregroundStyle(palette.secondaryInk)

            Group {
                switch graph {
                case .overTheRun:
                    SoakRunChart(samples: samples, limit: Self.columns, palette: palette)
                case .distribution:
                    SoakDistributionChart(histogram: histogram, palette: palette)
                }
            }
            .padding(.top, 12)
        }
        .padding(20)
        .frame(width: 712, alignment: .leading)
        .background(palette.surface)
        .environment(\.colorScheme, .light)
        .dynamicTypeSize(.large)
    }

    private func caption(_ histogram: SoakHistogram) -> String {
        switch graph {
        case .overTheRun:
            return SoakChart.runCaption(count: samples.count, limit: Self.columns)
        case .distribution:
            let caption = SoakChart.distributionCaption(histogram)
            return SoakChart.distributionNote(histogram, count: samples.count).map { "\(caption). \($0)" } ?? caption
        }
    }
}
