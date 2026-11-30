import XCTest

// Invoked on demand by the development Mac. The only tappable destinations
// here are navigation rows and Back. Apple's permission switches belong to the user.
final class WatchSettingsNavigation: XCTestCase {
    private let settings = XCUIApplication(bundleIdentifier: "com.apple.NanoSettings")

    func testShowHealthPermissions() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SMART_WAKE_SETTINGS_NAVIGATION"] == "1")
        continueAfterFailure = false
        if settings.state != .runningForeground {
            XCUIDevice.shared.press(.home)
            settings.activate()
        }
        XCTAssertTrue(settings.navigationBars.firstMatch.waitForExistence(timeout: 5))
        for _ in 0..<12 {
            let bar = settings.navigationBars.firstMatch
            let page = bar.identifier
            switch page {
            case "Smart Wake":
                let heart = settings.cells["Heart Rate"].firstMatch
                let sleep = settings.cells["Sleep"].firstMatch
                XCTAssertTrue(scrollUntil { self.onScreen(heart) && self.onScreen(sleep) },
                              "The two permission rows could not be shown together.")
                return
            case "Apps":
                openRow("Smart Wake")
            case "Health":
                openRow("Apps")
            case "Settings":
                openRow("com.apple.NanoHealthSettings")
            default:
                let back = bar.buttons["BackButton"].firstMatch
                XCTAssertTrue(back.isHittable, "Settings is on an unrecognized page.")
                back.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            }
            _ = settings.navigationBars[page].firstMatch.waitForNonExistence(timeout: 1)
        }
        XCTFail("Smart Wake’s permission page did not open.")
    }

    private func openRow(_ identifier: String) {
        let row = settings.cells[identifier].firstMatch
        XCTAssertTrue(scrollUntil { self.onScreen(row) }, "The requested Settings row was unavailable.")
        row.tap()
    }

    private func onScreen(_ row: XCUIElement) -> Bool {
        guard row.exists else { return false }
        let center = row.frame.midY
        return center > settings.navigationBars.firstMatch.frame.maxY && center < settings.frame.maxY - 8
    }

    private func scrollUntil(_ found: () -> Bool) -> Bool {
        if found() { return true }
        let upper = settings.coordinate(withNormalizedOffset: CGVector(dx: 0.42, dy: 0.32))
        let lower = settings.coordinate(withNormalizedOffset: CGVector(dx: 0.42, dy: 0.83))
        // Settings may reopen anywhere in a long list. Search in both directions.
        for (start, end) in [(lower, upper), (upper, lower)] {
            var previousTop: CGRect?
            var unchanged = 0
            for _ in 0..<28 {
                guard settings.state == .runningForeground else { return false }
                let first = settings.cells.firstMatch
                let top = first.exists ? first.frame.integral : nil
                unchanged = top == previousTop ? unchanged + 1 : 0
                if unchanged >= 3 { break }
                previousTop = top
                start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
                if found() { return true }
            }
        }
        return false
    }
}
