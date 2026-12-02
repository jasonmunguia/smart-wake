import XCTest

// Exercise the Apple Watch Settings interface independently of the app.
final class WatchSettingsNavigation: XCTestCase {
    private let system = XCUIApplication(bundleIdentifier: "com.apple.Carousel")
    private let settings = XCUIApplication(bundleIdentifier: "com.apple.NanoSettings")

    func testShowHealthPermissions() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SMART_WAKE_SETTINGS_NAVIGATION"] == "1")
        openSmartWakePermissions()
    }

    #if targetEnvironment(simulator)
    func testRestoreBothPermissionsOnWatchAfterDenial() throws {
        guard #available(watchOS 27, *) else { throw XCTSkip("Requires the watchOS 27 permission editor.") }
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SMART_WAKE_TEST_DENIED_FIXTURE"] == "1",
                          "Requires a disposable simulator with both read permissions denied.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let useData = app.switches["health-access-switch"].firstMatch
        func scrollToAccess() {
            for _ in 0..<12 {
                if useData.exists && useData.isHittable { return }
                app.swipeUp()
            }
        }
        scrollToAccess()
        XCTAssertEqual(useData.value as? String, "0")
        openSmartWakePermissions()
        for name in ["Heart Rate", "Sleep"] {
            let permission = system.cells[name].switches.firstMatch
            XCTAssertEqual(permission.value as? String, "0")
            permission.tap()
        }
        system.swipeUp()
        let next = system.cells["Continue"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        next.tap()
        let period = system.cells["Past 30 Days and Future Data"]
        XCTAssertTrue(period.waitForExistence(timeout: 5))
        period.tap()
        system.swipeUp()
        system.cells["Done"].tap()
        app.activate()
        scrollToAccess()
        let on = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: useData)
        XCTAssertEqual(XCTWaiter.wait(for: [on], timeout: 8), .completed)
    }
    #endif

    private func openSmartWakePermissions() {
        continueAfterFailure = false
        if #available(watchOS 27, *), smartWakeReview.exists || smartWakeChoices.exists {
            showChoices()
            return
        }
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
                if #available(watchOS 27, *) {
                    let change = settings.cells["Change Access"].firstMatch
                    if change.exists {
                        openRow("Change Access")
                        showChoices()
                        return
                    }
                }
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

    private var smartWakeReview: XCUIElement {
        system.staticTexts.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@",
            "UIA.Health.WatchAuthSheet.DescriptionLabel", "Smart Wake")).firstMatch
    }

    private var smartWakeChoices: XCUIElement {
        system.cells.matching(NSPredicate(format: "identifier == %@ AND value CONTAINS %@",
            "UIA.Health.WatchAuthSheet.StaticText.Label", "Smart Wake")).firstMatch
    }

    private func showChoices() {
        if !smartWakeChoices.exists {
            XCTAssertTrue(smartWakeReview.waitForExistence(timeout: 5))
            let review = system.buttons["UIA.Health.WatchAuthSheet.ReviewButton"]
            XCTAssertTrue(review.isHittable)
            review.tap()
        }
        let lower = system.coordinate(withNormalizedOffset: CGVector(dx: 0.34, dy: 0.76))
        let upper = system.coordinate(withNormalizedOffset: CGVector(dx: 0.34, dy: 0.54))
        let heart = system.cells["Heart Rate"].switches.firstMatch
        let sleep = system.cells["Sleep"].switches.firstMatch
        let top = system.navigationBars["Read Access"].frame.maxY
        let bottom = system.frame.maxY - 4
        for _ in 0..<12 {
            if heart.exists && sleep.exists && heart.isHittable && heart.frame.minY >= top {
                let bothFit = sleep.frame.maxY - heart.frame.minY <= bottom - top
                if !bothFit || (sleep.isHittable && sleep.frame.maxY <= bottom) { return }
            }
            lower.press(forDuration: 0.08, thenDragTo: upper, withVelocity: .slow, thenHoldForDuration: 0.12)
        }
        XCTFail("The editable Heart Rate and Sleep switches did not appear together.")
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
