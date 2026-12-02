import XCTest

final class PermissionUITests: XCTestCase {
    func testBlockedAdd() throws { try verifyBlocked("Add window") }
    func testBlockedSwitch() throws { try verifyBlocked("Enable window") }

    func testConfirmedAccessSurvivesSettingsWithAlarmOff() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SMART_WAKE_TEST_SETTINGS_HELPER"] == "1", "Requires a running Settings helper.")
        let app = XCUIApplication()
        app.activate()
        let window = app.switches.matching(NSPredicate(format: "label BEGINSWITH 'Alarm from'")).firstMatch
        for _ in 0..<8 {
            if window.exists && window.isHittable { break }
            app.swipeDown()
        }
        try XCTSkipUnless(window.exists && window.value as? String == "0", "Requires a disarmed, ready-to-use window.")
        let access = app.switches["health-access-switch"].firstMatch
        for _ in 0..<12 {
            if access.exists && access.isHittable { break }
            app.swipeUp()
        }
        try XCTSkipUnless(access.exists && access.value as? String == "1", "Requires confirmed Health access.")
        access.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let settings = XCUIApplication(bundleIdentifier: "com.apple.NanoSettings")
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 12))
        app.activate()
        let confirmed = app.staticTexts["Sleep access confirmed by you"]
        let checking = app.staticTexts["Checking Health…"]
        XCTAssertTrue(access.waitForExistence(timeout: 5))
        XCTAssertTrue(checking.waitForNonExistence(timeout: 5))
        XCTAssertEqual(access.value as? String, "1")
        // The fresh-watch fixture must retain the user's confirmation after the trip.
        if app.staticTexts["First night · uses latest time"].exists {
            XCTAssertTrue(confirmed.exists)
        }
        for _ in 0..<8 {
            if window.exists && window.isHittable { break }
            app.swipeDown()
        }
        XCTAssertEqual(window.value as? String, "0")
    }

    #if targetEnvironment(simulator)
    func testSunrisePrecedesTheWakeWindowControls() {
        let app = XCUIApplication()
        app.launch()
        let title = app.staticTexts["smart-wake-banner"]
        let add = app.buttons["Add window"]
        let window = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Edit window from'")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(add.isHittable && window.isHittable)
        XCTAssertLessThanOrEqual(title.frame.maxY, add.frame.minY)
        XCTAssertLessThanOrEqual(add.frame.midY, window.frame.minY)
    }

    func testAccessAfterDenyingHealthPermissions() throws {
        guard #available(watchOS 27, *) else { throw XCTSkip("Uses the watchOS 27 consent form.") }
        let app = XCUIApplication()
        app.launch()
        let toggle = app.switches["health-access-switch"].firstMatch
        for _ in 0..<12 {
            if toggle.exists && toggle.isHittable { break }
            app.swipeUp()
        }
        try XCTSkipUnless(toggle.exists && toggle.value as? String == "0", "Requires unconnected Health access.")
        func tapAccess() { toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        if toggle.isEnabled { tapAccess() }
        let system = XCUIApplication(bundleIdentifier: "com.apple.Carousel")
        let review = system.buttons["Review"]
        let firstRequest = review.waitForExistence(timeout: 4)
        if firstRequest {
            review.tap()
            system.swipeUp()
            system.swipeUp()
            let done = system.cells["Done"]
            XCTAssertTrue(done.waitForExistence(timeout: 5), system.debugDescription)
            done.tap()
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        }
        #if SMART_WAKE_STORE
        let recorded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == false"), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [recorded], timeout: 5), .completed)
        XCTAssertEqual(toggle.value as? String, "0")
        #else
        if firstRequest { tapAccess() }
        if ProcessInfo.processInfo.environment["SMART_WAKE_TEST_SETTINGS_HELPER"] == "1" {
            let settings = XCUIApplication(bundleIdentifier: "com.apple.NanoSettings")
            XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 12))
        } else {
            XCTAssertTrue(app.staticTexts["Settings connection unavailable."].waitForExistence(timeout: 12))
        }
        #endif
    }

    func testAccessSwitchOpensConsentAndReturnsToApp() throws {
        let app = XCUIApplication()
        app.launch()
        let toggle = app.switches["health-access-switch"].firstMatch
        for _ in 0..<12 {
            if toggle.exists && toggle.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(toggle.exists && toggle.isHittable, app.debugDescription)
        try XCTSkipUnless(toggle.value as? String == "0", "Use a simulator with unconnected Health access.")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let system = XCUIApplication(bundleIdentifier: "com.apple.Carousel")
        let consent = system.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@", "Health Access", "Heart Rate")
        ).firstMatch
        if !consent.waitForExistence(timeout: 4) {
            #if SMART_WAKE_STORE
            XCTAssertFalse(toggle.isEnabled, app.debugDescription)
            #else
            let unavailable = app.staticTexts["Settings connection unavailable."]
            XCTAssertTrue(unavailable.waitForExistence(timeout: 12), app.debugDescription)
            #endif
        } else {
            let cancel = system.buttons.matching(NSPredicate(format: "label IN %@", ["Close", "Cancel"])).firstMatch
            XCTAssertTrue(cancel.exists, system.debugDescription)
            cancel.tap()
        }
        XCTAssertTrue(toggle.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertEqual(toggle.value as? String, "0")
    }
    #endif

    private func verifyBlocked(_ name: String) throws {
        let app = XCUIApplication()
        app.launch()
        // Avoid changing an armed or ready-to-arm watch when testing a blocked control.
        try XCTSkipUnless(app.buttons["Enable window"].waitForExistence(timeout: 5), "Requires an unconnected window.")
        let control = app.buttons[name]
        XCTAssertTrue(control.waitForExistence(timeout: 8), app.debugDescription)
        control.tap()
        let alert = app.staticTexts.matching(NSPredicate(format: "label IN %@", ["Connect Health first", "Check Health access"])).firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5), app.debugDescription)
        let isInitialRequest = alert.label == "Connect Health first"
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "OK")).firstMatch.tap()
        let system = XCUIApplication(bundleIdentifier: "com.apple.Carousel")
        if !isInitialRequest {
            XCTAssertTrue(app.switches["health-access-switch"].waitForExistence(timeout: 6), app.debugDescription)
        } else {
            let consent = system.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@", "Health Access", "Heart Rate")).firstMatch
            XCTAssertTrue(consent.waitForExistence(timeout: 8), system.debugDescription)
        }
    }
}

#if targetEnvironment(simulator)
final class PermissionGrantUITests: XCTestCase {
    func testApproveHealthAccessAndReturn() throws {
        guard #available(watchOS 27, *) else {
            throw XCTSkip("This test uses the watchOS 27 limited-history consent sheet.")
        }
        let app = XCUIApplication()
        app.launch()
        let toggle = app.switches["health-access-switch"].firstMatch
        for _ in 0..<12 {
            if toggle.exists && toggle.isHittable { break }
            app.swipeUp()
        }
        try XCTSkipUnless(toggle.exists && toggle.value as? String == "0", "Requires an unconnected simulator.")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let system = XCUIApplication(bundleIdentifier: "com.apple.Carousel")
        let review = system.buttons["Review"]
        try XCTSkipUnless(review.waitForExistence(timeout: 5), "Apple has already handled this simulator’s permission request.")
        review.tap()
        let all = system.cells["UIA.Health.WatchAuthSheet.SwitchCellALL_REQUESTED_DATA"]
        XCTAssertTrue(all.waitForExistence(timeout: 4), system.debugDescription)
        all.switches.firstMatch.tap()
        system.swipeUp()
        system.swipeUp()
        let next = system.cells["Continue"]
        XCTAssertTrue(next.waitForExistence(timeout: 4), system.debugDescription)
        next.tap()
        let period = system.cells["Past 30 Days and Future Data"]
        XCTAssertTrue(period.waitForExistence(timeout: 4), system.debugDescription)
        period.tap()
        system.swipeUp()
        let done = system.cells["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 4), system.debugDescription)
        done.tap()
        let green = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [green], timeout: 8), .completed, app.debugDescription)
    }
}
#endif
