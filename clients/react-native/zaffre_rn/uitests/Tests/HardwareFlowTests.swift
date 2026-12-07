// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Foundation
import XCTest

/// Drives the React Native app against a board over the radio: select
/// the board, register both tiers, run the High and Low commands, list the board's
/// images through MCUmgr, run three loop cycles, and unregister. The advertising interval write changes the board's address, so
/// the later steps pass only if the scanner kept the board under one id.
///
/// It needs the board advertising, the Bluetooth permissions granted, and
/// `lib/device confirm` running in a loop to stand in for the button (see
/// `documents/clients.md`).
///
/// The test launches the installed app by bundle identifier, so the app must be
/// on the phone first. The `testID` props are the accessibility identifiers.
final class HardwareFlowTests: XCTestCase {
    static let bundleIdentifier = "com.stonygrey.zaffre.react"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testRegisterCommandsLoopAndUnregister() throws {
        let app = XCUIApplication(bundleIdentifier: Self.bundleIdentifier)
        app.launch()

        // Other boards may be in range, so the board under test is the row
        // marked as registered with this app, or else the row that advertises a
        // serial number. The app opens the page of a device it restored at
        // start, so the test goes back to the list first.
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        openDevices(app)
        let registered = deviceRow(app, labelled: ".*registered: .*")
        if registered.waitForExistence(timeout: 15) {
            press(app, registered)
            openSection(app, "security")
            // The tiers the app holds from earlier use are unregistered. The board then advertises its
            // serial number from a new address, and the scanner lists it
            // under the platform's id.
            for tier in ["high", "low"] {
                let unregister = element(app, "unregister-\(tier)")
                if unregister.waitForExistence(timeout: 3) {
                    waitUntilEnabled(unregister)
                    press(app, unregister)
                    XCTAssertTrue(waitFor(element(app, "status-\(tier)"), toContain: "Not registered", timeout: 45), "\(tier) did not unregister first")
                }
            }
            openDevices(app)
        }
        let named = deviceRow(app, labelled: serialPattern)
        XCTAssertTrue(named.waitForExistence(timeout: 60), "no unregistered BlueConnect device found")
        press(app, named)
        openSection(app, "security")

        // Register High, then Low, confirming each over USB.
        for tier in ["high", "low"] {
            let register = element(app, "register-\(tier)")
            XCTAssertTrue(register.waitForExistence(timeout: 10))
            waitUntilEnabled(register)
            press(app, register)
            confirmOnBoard()
            let status = element(app, "status-\(tier)")
            XCTAssertTrue(waitFor(status, toContain: "Sessions are encrypted", timeout: 45), "\(tier) did not register: \(status.label)")
        }

        // High: the temperature, and the advertising interval read and
        // written. Write sends the interval that Read returned, so the board
        // keeps its interval.
        openSection(app, "commands")
        tapAndExpectToast(app, "temperature-read-high", containing: "Temperature", timeout: 45)
        tapAndExpectToast(app, "interval-read-high", containing: "Advertising interval", timeout: 45)
        tapAndExpectToast(app, "interval-write-high", containing: "Advertising interval is now", timeout: 45)

        // Low: the temperature is read, and the device refuses to read the
        // advertising interval.
        press(app, element(app, "tier-low"))
        tapAndExpectToast(app, "temperature-read-low", containing: "Temperature", timeout: 45)
        tapAndExpectToast(app, "interval-read-low", containing: "PERMISSION_DENIED", timeout: 45)

        // MCUmgr: the image list comes back as a table.
        openSection(app, "mcumgr")
        let list = element(app, "command-image-list")
        XCTAssertTrue(list.waitForExistence(timeout: 60), "the MCUmgr commands were not listed")
        press(app, list)
        let run = element(app, "run")
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        waitUntilEnabled(run)
        press(app, run)
        XCTAssertTrue(element(app, "table").waitForExistence(timeout: 45), "the image list did not come back")

        // Connect on the device's page opens a high privilege session,
        // because the app is registered in both tiers. The device accepts one
        // connection, so a High command and an MCUmgr command pass only if
        // they run on that session. A Low command is refused by the app.
        openDevicePage(app)
        let connection = element(app, "connection")
        waitUntilEnabled(element(app, "connect"))
        press(app, element(app, "connect"))
        XCTAssertTrue(waitFor(connection, toContain: "Connected, high privilege", timeout: 45), "did not connect: \(connection.label)")
        openSection(app, "commands")
        press(app, element(app, "tier-high"))
        tapAndExpectToast(app, "temperature-read-high", containing: "Temperature", timeout: 45)
        press(app, element(app, "tier-low"))
        tapAndExpectToast(app, "temperature-read-low", containing: "The open session is high privilege", timeout: 45)
        openSection(app, "mcumgr")
        XCTAssertTrue(list.waitForExistence(timeout: 60), "the MCUmgr commands were not listed on the open session")
        press(app, list)
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        waitUntilEnabled(run)
        press(app, run)
        XCTAssertTrue(element(app, "table").waitForExistence(timeout: 45), "the image list did not come back on the open session")
        openDevicePage(app)
        XCTAssertTrue(connection.label.contains("Connected, high privilege"), "the session closed during the commands: \(connection.label)")

        // After Disconnect a command connects for itself again.
        waitUntilEnabled(element(app, "disconnect"))
        press(app, element(app, "disconnect"))
        XCTAssertTrue(waitFor(connection, toContain: "Not connected", timeout: 45), "did not disconnect: \(connection.label)")
        openSection(app, "commands")
        press(app, element(app, "tier-low"))
        tapAndExpectToast(app, "temperature-read-low", containing: "Temperature", timeout: 45)

        // Loop: three cycles with no failures.
        openSection(app, "soak")
        let start = element(app, "loop-start")
        waitUntilEnabled(start)
        press(app, start)
        let tests = element(app, "loop-tests")
        XCTAssertTrue(waitFor(tests, atLeast: 3, timeout: 180), "loop ran \(tests.label) cycles")
        press(app, element(app, "loop-stop"))
        XCTAssertTrue(waitUntil(timeout: 60) { !element(app, "loop-stop").isEnabled })
        XCTAssertEqual(element(app, "loop-connection-failures").label, "0")
        XCTAssertEqual(element(app, "loop-command-failures").label, "0")

        // Unregister both tiers.
        openSection(app, "security")
        for tier in ["high", "low"] {
            let unregister = element(app, "unregister-\(tier)")
            XCTAssertTrue(unregister.waitForExistence(timeout: 10))
            waitUntilEnabled(unregister)
            press(app, unregister)
            let status = element(app, "status-\(tier)")
            XCTAssertTrue(waitFor(status, toContain: "Not registered", timeout: 45), "\(tier) did not unregister: \(status.label)")
            let toast = element(app, "toast")
            XCTAssertFalse(toast.exists && toast.label.contains("Device not reached"), "\(tier) unregister did not reach the board: \(toast.label)")
        }

        // The app clears its registration even when the board refused or missed
        // the Unregister command, so the statuses do not show that the board
        // cleared its slots. The board advertises the slots that hold a
        // pinned key, so after both
        // tiers are unregistered, its row's summary shows None for Slots pinned. The row's
        // chevron is the `advertisement-toggle` at the same index as the row.
        openDevices(app)
        let board = deviceRow(app, labelled: serialPattern)
        XCTAssertTrue(board.waitForExistence(timeout: 60), "the board's row was not found after unregister")
        let rows = app.descendants(matching: .any).matching(identifier: "device-row").allElementsBoundByIndex
        let index = try XCTUnwrap(rows.firstIndex { matches($0.label, serialPattern) }, "the board's row has no index")
        press(app, app.descendants(matching: .any).matching(identifier: "advertisement-toggle").element(boundBy: index))
        var slots: String?
        let cleared = waitUntil(timeout: 30) {
            slots = slotsPinned(app, rowLabelled: serialPattern)
            return slots == "None"
        }
        XCTAssertTrue(cleared, "the board still pins slots after unregister: Slots pinned is \(slots ?? "not shown")")
    }

    // MARK: Helpers

    /// The label of the board under test's row: its name has the serial
    /// number the board advertises while no slot holds this app's key. A
    /// row's label is its name, a comma, and its id, and the name ends with a
    /// colon, a space, and the serial number's digits. The pattern has no
    /// product name, because the scanner lists only the devices that
    /// advertise the link service, and each row's name begins with the
    /// product's name.
    private let serialPattern = ".*: [0-9]+, .*"

    private func matches(_ label: String, _ pattern: String) -> Bool {
        NSPredicate(format: "SELF MATCHES %@", pattern).evaluate(with: label)
    }

    /// The Slots pinned value in the expanded summary of the first row whose
    /// label matches `pattern`, or nil when that row shows none. The summary
    /// is in the row's card, between the row and the next row.
    private func slotsPinned(_ app: XCUIApplication, rowLabelled pattern: String) -> String? {
        let rows = app.descendants(matching: .any).matching(identifier: "device-row").allElementsBoundByIndex
        guard let index = rows.firstIndex(where: { matches($0.label, pattern) }) else { return nil }
        let top = rows[index].frame.maxY
        let bottom = index + 1 < rows.count ? rows[index + 1].frame.minY : .greatestFiniteMagnitude
        let values = app.descendants(matching: .any).matching(identifier: "summary-slots").allElementsBoundByIndex
        return values.first { $0.frame.minY >= top && $0.frame.maxY <= bottom }?.label
    }

    /// The first row of the device list whose label matches `pattern`. A
    /// row's label is its name, its id, and the tiers the app is registered in.
    private func deviceRow(_ app: XCUIApplication, labelled pattern: String) -> XCUIElement {
        app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'device-row' AND label MATCHES %@", pattern)).firstMatch
    }

    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// The Back button is the first button of the navigation bar. The device
    /// list has none.
    private func back(_ app: XCUIApplication) -> Bool {
        let button = app.navigationBars.buttons.firstMatch
        guard button.exists else { return false }
        button.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        return true
    }

    /// Goes back until the device list is the open page.
    private func openDevices(_ app: XCUIApplication) {
        for _ in 0..<4 where back(app) {}
    }

    /// Goes back until the selected device's page, which has the Connect
    /// button and the connection line, is the open page.
    private func openDevicePage(_ app: XCUIApplication) {
        let line = element(app, "connection")
        for _ in 0..<4 where !line.waitForExistence(timeout: 2) {
            _ = back(app)
        }
        XCTAssertTrue(line.waitForExistence(timeout: 10), "device page not found")
    }

    /// Opens a section of the selected device's page. The test goes back
    /// until the page with the section's row is the open page.
    private func openSection(_ app: XCUIApplication, _ name: String) {
        let row = element(app, "section-\(name)")
        for _ in 0..<4 where !row.waitForExistence(timeout: 2) {
            _ = back(app)
        }
        XCTAssertTrue(row.waitForExistence(timeout: 10), "section \(name) not found")
        press(app, row)
    }

    /// A target below the fold of a scroll view is swiped into view first,
    /// then the tap waits for its frame to settle.
    private func press(_ app: XCUIApplication, _ element: XCUIElement) {
        for _ in 0..<6 where element.exists && !element.isHittable {
            app.swipeUp()
            RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        }
        var previous = element.exists ? element.frame : .zero
        for _ in 0..<10 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            let current = element.exists ? element.frame : .zero
            if current == previous { break }
            previous = current
        }
        element.tap()
    }

    private func tapAndExpectToast(_ app: XCUIApplication, _ identifier: String, containing text: String, timeout: TimeInterval) {
        let button = element(app, identifier)
        XCTAssertTrue(button.waitForExistence(timeout: 10), "\(identifier) not found")
        waitUntilEnabled(button)
        press(app, button)
        let toast = element(app, "toast")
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

    /// The button press is simulated over USB: `lib/device confirm` must run in
    /// a loop on the host while the test runs (see `documents/clients.md`).
    private func confirmOnBoard() {
        RunLoop.current.run(until: Date().addingTimeInterval(1))
    }
}
