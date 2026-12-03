import XCTest

final class PermissionUITests: XCTestCase {
    func testBlockedAdd() throws { try verifyBlocked("Add window") }
    func testBlockedSwitch() throws { try verifyBlocked("Enable window") }

    #if targetEnvironment(simulator)
    func testCrownEditsEitherEndOfOneSavedWindow() {
        let app = XCUIApplication()
        app.launch()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Edit window from'")).firstMatch
        row.tap()
        let first = app.buttons["earliest-handle"]
        let last = app.buttons["latest-handle"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        let originalStart = first.value as? String
        let originalEnd = last.value as? String
        XCTAssertNotNil(originalStart)
        XCTAssertNotNil(originalEnd)
        first.tap()
        XCUIDevice.shared.rotateDigitalCrown(delta: -0.2)
        let changedStart = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", originalStart!), object: first)
        XCTAssertEqual(XCTWaiter.wait(for: [changedStart], timeout: 4), .completed)
        XCTAssertEqual(last.value as? String, originalEnd)
        last.tap()
        XCUIDevice.shared.rotateDigitalCrown(delta: 0.2)
        let changedEnd = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", originalEnd!), object: last)
        XCTAssertEqual(XCTWaiter.wait(for: [changedEnd], timeout: 4), .completed)
        let savedStart = first.value as? String
        let savedEnd = last.value as? String
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Wake window dial"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let save = app.buttons["Save window"]
        if !save.isHittable { app.swipeUp() }
        save.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertEqual(first.value as? String, savedStart)
        XCTAssertEqual(last.value as? String, savedEnd)
    }

    func testDragAdjustsTheLatestTimeOnTheArch() {
        let app = XCUIApplication()
        let preset = #"[{"id":"A1367D24-F155-43C1-A15D-893E180B8D95","start":570,"end":660}]"#
        let data = preset.utf8.map { String(format: "%02x", $0) }.joined()
        app.launchArguments += ["-smartwake.windows.v1", "<" + data + ">"]
        app.launch()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Edit window from'")).firstMatch
        row.tap()
        let first = app.buttons["earliest-handle"]
        let last = app.buttons["latest-handle"]
        XCTAssertTrue(last.waitForExistence(timeout: 5))
        guard let originalStart = first.value as? String, let originalEnd = last.value as? String else {
            return XCTFail("Both endpoints should expose their clock times.")
        }
        XCTAssertTrue(originalStart.contains("9:30"), originalStart)
        XCTAssertTrue(originalEnd.contains("11:00"), originalEnd)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Ninety minute wake arch"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let arch = app.descendants(matching: .any)["wake-window-arch"].firstMatch
        let handle = arch.coordinate(withNormalizedOffset: CGVector(dx: 0.66, dy: 0.18))
        handle.tap()
        XCTAssertEqual(last.value as? String, originalEnd)
        let earlier = arch.coordinate(withNormalizedOffset: CGVector(dx: 0.57, dy: 0.14))
        handle.press(forDuration: 0.15, thenDragTo: earlier)
        XCTAssertEqual(first.value as? String, originalStart)
        XCTAssertNotEqual(last.value as? String, originalEnd)
    }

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
        let recovery = app.staticTexts["health-permission-recovery"]
        XCTAssertTrue(recovery.waitForExistence(timeout: 5))
        XCTAssertTrue(toggle.isEnabled)
        XCTAssertEqual(toggle.value as? String, "0")
        tapAccess()
        XCTAssertTrue(recovery.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertEqual(app.state, .runningForeground)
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
            XCTAssertTrue(app.staticTexts["health-permission-recovery"].waitForExistence(timeout: 5))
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
        func scrollToAccess() {
            for _ in 0..<12 {
                if toggle.exists && toggle.isHittable { return }
                app.swipeUp()
            }
        }
        scrollToAccess()
        XCTAssertTrue(toggle.isEnabled)
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let system = XCUIApplication(bundleIdentifier: "com.apple.Carousel")
        let review = system.buttons["Review"]
        if app.staticTexts["health-permission-recovery"].exists { throw XCTSkip("This simulator has already answered the permission request.") }
        XCTAssertTrue(review.waitForExistence(timeout: 6), system.debugDescription)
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
        func expectValue(_ value: String) {
            let state = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@ AND enabled == true", value), object: toggle)
            XCTAssertEqual(XCTWaiter.wait(for: [state], timeout: 8), .completed, app.debugDescription)
        }
        expectValue("1")
        toggle.tap()
        expectValue("0")
        XCTAssertTrue(app.staticTexts["Paused in Smart Wake."].exists)
        app.terminate()
        app.launch()
        scrollToAccess()
        expectValue("0")
        XCTAssertTrue(app.staticTexts["Paused in Smart Wake."].exists)
        let add = app.buttons["Add window"]
        func scrollToAdd() {
            for _ in 0..<12 {
                if add.exists && add.isHittable { return }
                app.swipeDown()
            }
        }
        scrollToAdd()
        add.tap()
        let resume = app.buttons["Resume data use"]
        XCTAssertTrue(resume.waitForExistence(timeout: 5), app.debugDescription)
        resume.tap()
        let arch = app.descendants(matching: .any)["wake-window-arch"].firstMatch
        XCTAssertTrue(arch.waitForExistence(timeout: 8), app.debugDescription)
        let save = app.buttons["Save window"]
        XCTAssertTrue(save.exists)
        if !save.isHittable { app.swipeUp() }
        save.tap()
        scrollToAdd()
        XCTAssertTrue(add.isHittable)
        add.tap()
        XCTAssertTrue(arch.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["earliest-handle"].exists && app.buttons["latest-handle"].exists)
        app.terminate()
        app.launch()
        scrollToAccess()
        expectValue("1")
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertFalse(review.exists)
        XCTAssertFalse(app.staticTexts["health-permission-recovery"].exists)
    }
}
#endif
