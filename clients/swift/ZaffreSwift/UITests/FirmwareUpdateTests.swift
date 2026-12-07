// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import Foundation
import XCTest

/// Updates a board's firmware over the radio on Mac Catalyst: select
/// the board, register the high tier if the app is not registered in it, read the
/// running version, choose the image, and run the update until the board has
/// restarted and the image is confirmed.
///
/// It needs the board advertising, the Bluetooth permission granted,
/// `lib/device confirm` running in a loop if the app is not yet registered, and
/// the path of a signed image with a version higher than the board's in
/// `FIRMWARE_IMAGE`. xcodebuild passes it to the test when it is set as
/// `TEST_RUNNER_FIRMWARE_IMAGE`.
final class FirmwareUpdateTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testUpdate() throws {
        let image = try XCTUnwrap(ProcessInfo.processInfo.environment["FIRMWARE_IMAGE"], "FIRMWARE_IMAGE is not set")
        let app = XCUIApplication()
        app.launch()

        // The board under test is the row marked as registered with this app, or
        // else the row that advertises a serial number.
        let registered = deviceRow(app, labelled: ".*registered: .*")
        if registered.waitForExistence(timeout: 15) {
            press(registered)
        } else {
            let name = NSRegularExpression.escapedPattern(for: ProductConstants.deviceName)
            let named = deviceRow(app, labelled: ".*" + name + " [0-9]+.*")
            XCTAssertTrue(named.waitForExistence(timeout: 60), "no BlueConnect device found")
            press(named)
        }

        // Selecting a row opens the device's page.
        openSection(app, "security")
        let register = element(app, "register-high")
        if register.waitForExistence(timeout: 5) {
            waitUntilEnabled(register)
            press(register)
            let status = element(app, "status-high")
            XCTAssertTrue(waitFor(status, toContain: "Sessions are encrypted", timeout: 45), "high did not register: \(status.label)")
        }

        openSection(app, "firmware")
        let read = element(app, "update-read")
        XCTAssertTrue(read.waitForExistence(timeout: 10))
        waitUntilEnabled(read)
        press(read)
        let version = element(app, "update-device-version")
        XCTAssertTrue(waitUntil(timeout: 60) { version.label.first?.isNumber == true }, "version not read: \(version.label)")
        let before = version.label

        // The file dialog takes a typed path after Command-Shift-G.
        press(element(app, "update-choose"))
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        app.typeKey("g", modifierFlags: [.command, .shift])
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        app.typeText(image + "\n")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        app.typeText("\n")
        let chosen = element(app, "update-image")
        XCTAssertTrue(waitFor(chosen, toContain: "version", timeout: 15), "image not chosen: \(chosen.label)")

        let start = element(app, "update-start")
        waitUntilEnabled(start)
        press(start)
        let status = element(app, "update-status")
        XCTAssertTrue(
            waitUntil(timeout: 600) {
                status.exists && (status.label.hasPrefix("Updated") || status.label.hasPrefix("Failed") || status.label == "Canceled")
            }, "update did not finish: \(status.exists ? status.label : "")")
        XCTAssertTrue(status.label.hasPrefix("Updated"), status.label)

        // The app reads the version again after the update.
        XCTAssertTrue(waitUntil(timeout: 60) { version.label != before }, "version is still \(version.label)")
    }

    // MARK: Helpers

    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func deviceRow(_ app: XCUIApplication, labelled pattern: String) -> XCUIElement {
        app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'device-row' AND label MATCHES %@", pattern)).firstMatch
    }

    /// Opens a section of the selected device. Mac Catalyst shows the
    /// device's sections beside the open page.
    private func openSection(_ app: XCUIApplication, _ name: String) {
        let row = element(app, "section-\(name)")
        XCTAssertTrue(row.waitForExistence(timeout: 10), "section \(name) not found")
        press(row)
    }

    /// A Mac Catalyst app driven from a macOS test runner needs mouse clicks.
    /// A target below the fold of the list is scrolled into view first.
    private func press(_ element: XCUIElement) {
        let app = XCUIApplication()
        for _ in 0..<6 where element.exists && !element.isHittable {
            app.collectionViews.firstMatch.scroll(byDeltaX: 0, deltaY: -250)
            RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        }
        var previous = element.exists ? element.frame : .zero
        for _ in 0..<10 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            let current = element.exists ? element.frame : .zero
            if current == previous { break }
            previous = current
        }
        element.click()
    }

    private func waitUntilEnabled(_ element: XCUIElement, timeout: TimeInterval = 60) {
        XCTAssertTrue(waitUntil(timeout: timeout) { element.exists && element.isEnabled }, "\(element) stayed disabled")
    }

    private func waitFor(_ element: XCUIElement, toContain text: String, timeout: TimeInterval) -> Bool {
        waitUntil(timeout: timeout) { element.exists && element.label.contains(text) }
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
}
