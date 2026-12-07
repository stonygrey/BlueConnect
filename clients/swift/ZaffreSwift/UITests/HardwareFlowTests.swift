// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import Foundation
import XCTest

/// Drives the app against a board over the radio: colour the
/// board's line in the signal strength graph, select the board, register both
/// tiers, run the High and Low commands, run the soak loop for 30 seconds or
/// more, use the soak graph, and unregister. The advertising interval write
/// changes the board's address, so the later steps pass only if the scanner
/// kept the board under one id.
///
/// Each step attaches a screenshot that is kept when the test passes, so
/// the graphs drawn from the board's readings can be looked at in the
/// result bundle.
///
/// It needs the board advertising, the Bluetooth permission granted, and
/// `lib/device confirm` running in a loop to stand in for the button (see
/// `documents/clients.md`).
final class HardwareFlowTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testRegisterCommandsLoopAndUnregister() throws {
        let app = XCUIApplication()
        app.launch()

        // Other boards may be in range, so the board under test is the row
        // marked as registered with this app, or else the row that advertises a
        // serial number.
        openDevices(app)
        let registered = deviceRow(app, labelled: ".*registered: .*")
        if registered.waitForExistence(timeout: 15) {
            press(registered)
            // Selecting a row opens the device's page. The tiers the app holds
            // from earlier use are unregistered on its Security page. The board then advertises its
            // serial number from a new address, and the scanner lists it
            // under the platform's id.
            openSection(app, "security")
            for tier in ["high", "low"] {
                let unregister = app.descendants(matching: .any).matching(identifier: "unregister-\(tier)").firstMatch
                if unregister.waitForExistence(timeout: 3) {
                    waitUntilEnabled(unregister)
                    press(unregister)
                    let status = app.descendants(matching: .any).matching(identifier: "status-\(tier)").firstMatch
                    XCTAssertTrue(waitFor(status, toContain: "Not registered", timeout: 45), "\(tier) did not unregister first")
                }
            }
            openDevices(app)
        }
        let named = deviceRow(app, labelled: Self.serialRow)
        XCTAssertTrue(named.waitForExistence(timeout: 60), "no unregistered BlueConnect device found")
        let card = app.descendants(matching: .any).matching(identifier: "rssi-card").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), "no signal strength card")
        attachScreenshot("scan page, grey lines")

        // The marker is a button inside a selectable row. A tap on it colours
        // the board's line and leaves the device list open.
        let marker = app.descendants(matching: .any).matching(
            NSPredicate(
                format: "identifier == 'device-marker' AND label MATCHES %@",
                "Colour the line of " + Self.serialRow)
        ).firstMatch
        XCTAssertTrue(marker.waitForExistence(timeout: 10), "no marker in the board's row")
        XCTAssertFalse(marker.isSelected, "the board's line was coloured before the tap")
        press(marker)
        XCTAssertTrue(waitUntil(timeout: 5) { marker.isSelected }, "the marker did not report a coloured line")
        XCTAssertTrue(app.navigationBars["Devices"].exists, "the marker tap left the device list")

        // The chevron button is inside a selectable row too. A tap on it
        // expands the row's advertisement summary and leaves the device list
        // open.
        let toggle = app.buttons.matching(identifier: "advertisement-toggle").firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "no chevron in the device list")
        press(toggle)
        XCTAssertTrue(app.buttons["all-fields"].waitForExistence(timeout: 5), "the chevron did not expand the row")
        XCTAssertTrue(app.navigationBars["Devices"].exists, "the chevron tap left the device list")
        XCTAssertFalse(
            app.descendants(matching: .any).matching(identifier: "connection").firstMatch.exists,
            "the marker tap opened the device page")
        // The coloured line has one reading a second, so it is several
        // seconds long when the screenshot is taken.
        RunLoop.current.run(until: Date().addingTimeInterval(8))
        attachScreenshot("scan page, board's line coloured")
        press(named)

        // A run that stopped before its last step leaves the app's record of
        // a registration that `clear all` removed from the board. The row then has
        // no "registered:" mark, and the Security page shows Unregister. Unregister clears
        // the app's record when the board refuses the command.
        openSection(app, "security")
        for tier in ["high", "low"] {
            let unregister = app.descendants(matching: .any).matching(identifier: "unregister-\(tier)").firstMatch
            if unregister.waitForExistence(timeout: 3) {
                waitUntilEnabled(unregister)
                press(unregister)
                let status = app.descendants(matching: .any).matching(identifier: "status-\(tier)").firstMatch
                XCTAssertTrue(waitFor(status, toContain: "Not registered", timeout: 45), "\(tier) did not unregister first")
            }
        }

        // Register High, then Low, confirming each over USB.
        for tier in ["high", "low"] {
            let register = app.descendants(matching: .any).matching(identifier: "register-\(tier)").firstMatch
            XCTAssertTrue(register.waitForExistence(timeout: 10))
            waitUntilEnabled(register)
            press(register)
            confirmOnBoard()
            let status = app.descendants(matching: .any).matching(identifier: "status-\(tier)").firstMatch
            XCTAssertTrue(
                waitFor(status, toContain: "Sessions are encrypted", timeout: 45),
                "\(tier) did not register: \(status.label)")
        }

        // High: the temperature, and the advertising interval read and
        // written. Write sends the interval that Read returned, so the board
        // keeps its interval.
        openSection(app, "commands")
        chooseSegment(app, "High privilege")
        tapAndExpectToast(app, "temperature-read-high", containing: "Temperature", timeout: 45)
        tapAndExpectToast(app, "interval-read-high", containing: "Advertising interval", timeout: 45)
        tapAndExpectToast(app, "interval-write-high", containing: "Advertising interval is now", timeout: 45)

        // Low: the temperature is read, and the device refuses to read the
        // advertising interval.
        chooseSegment(app, "Low privilege")
        tapAndExpectToast(app, "temperature-read-low", containing: "Temperature", timeout: 45)
        tapAndExpectToast(app, "interval-read-low", containing: "permissionDenied", timeout: 45)

        // MCUmgr: the image list comes back as a table, on a high privilege
        // session.
        openSection(app, "mcumgr")
        let list = app.descendants(matching: .any).matching(identifier: "command-image-list").firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 60), "image list command not found")
        press(list)
        let run = app.descendants(matching: .any).matching(identifier: "run").firstMatch
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        waitUntilEnabled(run)
        press(run)
        let table = app.descendants(matching: .any).matching(identifier: "table").firstMatch
        XCTAssertTrue(table.waitForExistence(timeout: 60), "image list returned no table")

        // Connect on the device's page opens a high privilege session,
        // because the app is registered in both tiers. The device accepts one
        // connection, so a High command and an MCUmgr command pass only if
        // they run on that session. A Low command is refused by the app.
        openDevicePage(app)
        let connection = app.descendants(matching: .any).matching(identifier: "connection").firstMatch
        let connect = app.descendants(matching: .any).matching(identifier: "connect").firstMatch
        waitUntilEnabled(connect)
        press(connect)
        XCTAssertTrue(
            waitFor(connection, toContain: "Connected, high privilege", timeout: 45),
            "did not connect: \(connection.label)")
        openSection(app, "commands")
        chooseSegment(app, "High privilege")
        tapAndExpectToast(app, "temperature-read-high", containing: "Temperature", timeout: 45)
        chooseSegment(app, "Low privilege")
        tapAndExpectToast(app, "temperature-read-low", containing: "The open session is high privilege", timeout: 45)
        openSection(app, "mcumgr")
        XCTAssertTrue(list.waitForExistence(timeout: 60), "image list command not found on the open session")
        press(list)
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        waitUntilEnabled(run)
        press(run)
        XCTAssertTrue(table.waitForExistence(timeout: 60), "image list returned no table on the open session")
        openDevicePage(app)
        XCTAssertTrue(
            connection.label.contains("Connected, high privilege"),
            "the session closed during the commands: \(connection.label)")

        // After Disconnect a command connects for itself again.
        let disconnect = app.descendants(matching: .any).matching(identifier: "disconnect").firstMatch
        waitUntilEnabled(disconnect)
        press(disconnect)
        XCTAssertTrue(waitFor(connection, toContain: "Not connected", timeout: 45), "did not disconnect: \(connection.label)")
        openSection(app, "commands")
        chooseSegment(app, "Low privilege")
        tapAndExpectToast(app, "temperature-read-low", containing: "Temperature", timeout: 45)

        // Soak test: three cycles or more, over 30 seconds or more, with no
        // failures.
        openSection(app, "soak")
        let start = app.descendants(matching: .any).matching(identifier: "loop-start").firstMatch
        waitUntilEnabled(start)
        press(start)
        let soakStarted = Date()
        let tests = app.descendants(matching: .any).matching(identifier: "loop-tests").firstMatch
        XCTAssertTrue(waitFor(tests, atLeast: 3, timeout: 180), "loop ran \(tests.label) cycles")
        RunLoop.current.run(until: soakStarted.addingTimeInterval(32))
        attachScreenshot("soak page, running")
        press(app.descendants(matching: .any).matching(identifier: "loop-stop").firstMatch)
        XCTAssertTrue(waitUntil(timeout: 60) { !app.descendants(matching: .any).matching(identifier: "loop-stop").firstMatch.isEnabled })

        // The soak graph, after Stop, so that no cycle changes it between the
        // taps. The graph's accessibility value is the text of the callout of
        // the selected column, and empty when no column is selected.
        let chart = app.descendants(matching: .any).matching(identifier: "soak-chart").firstMatch
        XCTAssertTrue(chart.waitForExistence(timeout: 10), "no soak graph")
        reveal(chart)
        attachScreenshot("soak graph, over the run")
        press(chart, at: CGVector(dx: 0.55, dy: 0.3))
        XCTAssertTrue(
            waitUntil(timeout: 5) { (chart.value as? String)?.hasPrefix("Cycle") == true },
            "no callout after a tap on the graph: '\(chart.value ?? "")'")
        attachScreenshot("soak graph, column selected")
        press(chart, at: CGVector(dx: 0.55, dy: 0.3))
        XCTAssertTrue(
            waitUntil(timeout: 5) { (chart.value as? String)?.isEmpty ?? true },
            "the callout stayed after a second tap: '\(chart.value ?? "")'")
        attachScreenshot("soak graph, selection cleared")

        chooseSegment(app, "Distribution")
        let caption = app.descendants(matching: .any).matching(identifier: "soak-caption").firstMatch
        XCTAssertTrue(waitFor(caption, toContain: "ms band", timeout: 5), "caption was '\(caption.label)'")
        attachScreenshot("soak graph, distribution")

        // The share menu has both items. The menu is closed with a tap on the
        // navigation bar, so no share sheet opens.
        press(app.descendants(matching: .any).matching(identifier: "soak-share").firstMatch)
        let shareData = app.buttons["Share data (CSV)"].firstMatch
        let shareImage = app.buttons["Share image (PNG)"].firstMatch
        XCTAssertTrue(shareData.waitForExistence(timeout: 10), "no Share data item")
        XCTAssertTrue(shareImage.exists, "no Share image item")
        attachScreenshot("soak share menu")
        press(app.navigationBars.firstMatch, at: CGVector(dx: 0.5, dy: 0.5))
        XCTAssertTrue(waitUntil(timeout: 5) { !shareData.exists }, "the share menu stayed open")

        // The Results rows are below the Connect time card. The list creates
        // a row only when it is on the screen, so the page is scrolled to
        // each row before its label is read.
        for identifier in ["loop-connection-failures", "loop-command-failures"] {
            let row = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
            scrollTo(row)
            XCTAssertEqual(row.label, "0", "\(identifier)")
        }

        // Unregister both tiers.
        openSection(app, "security")
        for tier in ["high", "low"] {
            let unregister = app.descendants(matching: .any).matching(identifier: "unregister-\(tier)").firstMatch
            XCTAssertTrue(unregister.waitForExistence(timeout: 10))
            waitUntilEnabled(unregister)
            press(unregister)
            let status = app.descendants(matching: .any).matching(identifier: "status-\(tier)").firstMatch
            XCTAssertTrue(waitFor(status, toContain: "Not registered", timeout: 45), "\(tier) did not unregister: \(status.label)")
            let toast = app.descendants(matching: .any).matching(identifier: "toast").firstMatch
            XCTAssertFalse(
                toast.exists && toast.label.contains("Device not reached"), "\(tier) unregister did not reach the board: \(toast.label)")
        }

        // The app clears its record even when the board is not reached, so
        // the statuses do not show that the board cleared its slots. The
        // board's advertisement does: its row's Slots pinned value is None.
        openDevices(app)
        let cleared = deviceRow(app, labelled: Self.serialRow)
        XCTAssertTrue(cleared.waitForExistence(timeout: 60), "the board did not advertise its serial number after unregister")
        let rows = app.descendants(matching: .any).matching(identifier: "device-row").allElementsBoundByIndex
        let index = try XCTUnwrap(rows.firstIndex { $0.label.range(of: Self.serialRow, options: .regularExpression) != nil })
        press(app.buttons.matching(identifier: "advertisement-toggle").element(boundBy: index))
        XCTAssertTrue(
            waitUntil(timeout: 30) { slotsPinned(app) == "None" },
            "Slots pinned was '\(slotsPinned(app) ?? "")' after unregister")
        attachScreenshot("scan page, board unregistered")
    }

    /// The label of the row of a board that advertises its serial number:
    /// `ProductConstants.deviceName`, the kit's name when the app has one for
    /// the board's model, and the serial number, as `DeviceModels.title`
    /// writes them.
    private static let serialRow =
        ".*" + NSRegularExpression.escapedPattern(for: ProductConstants.deviceName) + ": ([^:]+: )?[0-9]+.*"

    /// The Slots pinned value in the expanded summary of the board's row,
    /// or nil when the row is not expanded. The summary's texts follow the
    /// row's label in the list's texts, and a value follows its label.
    private func slotsPinned(_ app: XCUIApplication) -> String? {
        let texts = app.staticTexts.allElementsBoundByIndex.map { $0.label }
        guard let row = texts.firstIndex(where: { $0.range(of: Self.serialRow, options: .regularExpression) != nil }),
            let label = texts[row...].firstIndex(of: "Slots pinned"), label + 1 < texts.count
        else { return nil }
        return texts[label + 1]
    }

    // MARK: Helpers

    /// The first row of the device list whose label matches `pattern`. A
    /// row's label is its name, its id, and the tiers the app is registered in.
    private func deviceRow(_ app: XCUIApplication, labelled pattern: String) -> XCUIElement {
        app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'device-row' AND label MATCHES %@", pattern)).firstMatch
    }

    /// Opens a section of the selected device. A narrow window shows one
    /// column at a time, so the open page is closed first.
    private func openSection(_ app: XCUIApplication, _ name: String) {
        let row = app.descendants(matching: .any).matching(identifier: "section-\(name)").firstMatch
        for _ in 0..<3 where !row.waitForExistence(timeout: 2) {
            back(app)
        }
        XCTAssertTrue(row.waitForExistence(timeout: 10), "section \(name) not found")
        press(row)
    }

    /// Shows the selected device's page, which has the Connect button and the
    /// connection line. A narrow window closes the open section first.
    private func openDevicePage(_ app: XCUIApplication) {
        let line = app.descendants(matching: .any).matching(identifier: "connection").firstMatch
        for _ in 0..<3 where !line.waitForExistence(timeout: 2) {
            back(app)
        }
        XCTAssertTrue(line.waitForExistence(timeout: 10), "device page not found")
    }

    /// Shows the device list. A narrow window closes its open pages.
    private func openDevices(_ app: XCUIApplication) {
        let title = app.navigationBars["Devices"].firstMatch
        for _ in 0..<3 where !title.waitForExistence(timeout: 2) {
            back(app)
        }
    }

    private func back(_ app: XCUIApplication) {
        let button = app.navigationBars.buttons.firstMatch
        if button.waitForExistence(timeout: 2), button.isHittable {
            press(button)
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }
    }

    /// Chooses a segment of a segmented control, such as a tier on the
    /// Commands page or a graph on the soak page. Mac Catalyst may report
    /// the segments as radio buttons.
    private func chooseSegment(_ app: XCUIApplication, _ title: String) {
        for candidate in [app.segmentedControls.buttons[title], app.radioButtons[title], app.buttons[title]] {
            let segment = candidate.firstMatch
            if segment.waitForExistence(timeout: 3) {
                press(segment)
                return
            }
        }
        XCTFail("segment \(title) not found")
    }

    /// A Mac Catalyst app driven from a macOS test runner needs mouse clicks;
    /// `tap()` is delivered but SwiftUI buttons there do not act on it. A
    /// target below the fold of the list is scrolled into view first.
    private func press(_ element: XCUIElement) {
        reveal(element)
        #if targetEnvironment(macCatalyst)
            element.click()
        #else
            element.tap()
        #endif
    }

    /// Presses `element` at a point given as fractions of its width and
    /// height from its top left corner.
    private func press(_ element: XCUIElement, at offset: CGVector) {
        reveal(element)
        let point = element.coordinate(withNormalizedOffset: offset)
        #if targetEnvironment(macCatalyst)
            point.click()
        #else
            point.tap()
        #endif
    }

    /// Attaches a screenshot of the screen to the test result. It is kept
    /// when the test passes.
    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Scrolls the page up until `element` exists and can be tapped. A row
    /// of a list below the screen does not exist until it is scrolled into
    /// view, which `reveal` does not do.
    private func scrollTo(_ element: XCUIElement) {
        let app = XCUIApplication()
        for _ in 0..<6 where !(element.exists && element.isHittable) {
            #if targetEnvironment(macCatalyst)
                app.collectionViews.firstMatch.scroll(byDeltaX: 0, deltaY: -250)
            #else
                app.swipeUp()
            #endif
            RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        }
        XCTAssertTrue(element.exists, "\(element) not found")
    }

    private func reveal(_ element: XCUIElement) {
        let app = XCUIApplication()
        for _ in 0..<6 where element.exists && !element.isHittable {
            #if targetEnvironment(macCatalyst)
                app.collectionViews.firstMatch.scroll(byDeltaX: 0, deltaY: -250)
            #else
                app.swipeUp()
            #endif
            RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        }
        // A click is delivered to stale coordinates while the list is still moving:
        // wait until the element's frame has stopped changing.
        var previous = element.exists ? element.frame : .zero
        for _ in 0..<10 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            let current = element.exists ? element.frame : .zero
            if current == previous { break }
            previous = current
        }
    }

    private func tapAndExpectToast(_ app: XCUIApplication, _ identifier: String, containing text: String, timeout: TimeInterval) {
        let button = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), "\(identifier) not found")
        waitUntilEnabled(button)
        press(button)
        let toast = app.descendants(matching: .any).matching(identifier: "toast").firstMatch
        XCTAssertTrue(waitFor(toast, toContain: text, timeout: timeout), "after \(identifier): toast was '\(toast.exists ? toast.label : "")'")
    }

    private func waitUntilEnabled(_ element: XCUIElement, timeout: TimeInterval = 60) {
        XCTAssertTrue(waitUntil(timeout: timeout) { element.exists && element.isEnabled }, "\(element) stayed disabled")
    }

    private func waitFor(_ element: XCUIElement, toContain text: String, timeout: TimeInterval) -> Bool {
        waitUntil(timeout: timeout) { element.exists && element.label.contains(text) }
    }

    private func waitFor(_ element: XCUIElement, atLeast count: Int, timeout: TimeInterval) -> Bool {
        waitUntil(timeout: timeout) { element.exists && (Int(element.label) ?? 0) >= count }
    }

    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        return condition()
    }

    /// The button press is simulated over USB: `lib/device confirm` must run
    /// while the registration window is open (see `documents/clients.md`). On an
    /// iPhone, press the button.
    private func confirmOnBoard() {
        RunLoop.current.run(until: Date().addingTimeInterval(1))
    }
}

