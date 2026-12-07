import XCTest
import ImageIO

final class PermissionUITests: XCTestCase {
    func testBlockedAdd() throws { try verifyBlocked("Add window") }
    func testBlockedSwitch() throws { try verifyBlocked("Enable window") }

    #if targetEnvironment(simulator)
    private func windowApp(start: Int = 425, end: Int = 450, measurements: String = "[]") -> XCUIApplication {
        let app = XCUIApplication()
        let preset = #"[{"id":"A1367D24-F155-43C1-A15D-893E180B8D95","start":\#(start),"end":\#(end)}]"#
        let data = preset.utf8.map { String(format: "%02x", $0) }.joined()
        let history = measurements.utf8.map { String(format: "%02x", $0) }.joined()
        app.launchArguments += ["-smartwake.windows.v1", "<" + data + ">",
                                "-wakewindow.trial.v1", "<5b5d>", "-smartwake.measurements.v1", "<" + history + ">"]
        return app
    }

    func testCrownEditsEitherEndOfOneSavedWindow() {
        let app = windowApp()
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

    func testTouchEachArcHandleThenTurnCrown() {
        let app = windowApp()
        app.launch()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Edit window from'")).firstMatch
        row.tap()
        let arch = app.descendants(matching: .any)["wake-window-arch"].firstMatch
        let start = app.buttons["earliest-handle"], end = app.buttons["latest-handle"]
        XCTAssertTrue(arch.waitForExistence(timeout: 5))
        func turn(_ right: Bool) {
            let selected = right ? end : start, other = right ? start : end
            guard let before = selected.value as? String, let otherTime = other.value as? String else {
                return XCTFail("Missing editable time")
            }
            arch.coordinate(withNormalizedOffset: CGVector(dx: right ? 0.65 : 0.35, dy: 0.17)).tap()
            XCTAssertEqual(selected.value as? String, before)
            XCTAssertEqual(arch.label, right ? "Latest wake time" : "Earliest wake time")
            XCUIDevice.shared.rotateDigitalCrown(delta: right ? -0.12 : 0.12)
            let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", before), object: selected)
            XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 4), .completed)
            XCTAssertEqual(other.value as? String, otherTime)
        }
        turn(true)
        turn(false)
    }

    func testCenterConfirmsEarliestThenSavesLatest() throws {
        let app = windowApp()
        app.launch()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Edit window from'")).firstMatch
        row.tap()
        let confirm = app.buttons["confirm-endpoint"]
        let arch = app.descendants(matching: .any)["wake-window-arch"].firstMatch
        let start = app.buttons["earliest-handle"]
        let end = app.buttons["latest-handle"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "Confirm earliest and select latest")
        func rotate(_ delta: CGFloat, target: XCUIElement) throws -> String {
            let original = try XCTUnwrap(target.value as? String)
            XCUIDevice.shared.rotateDigitalCrown(delta: delta)
            let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", original), object: target)
            XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 4), .completed)
            return try XCTUnwrap(target.value as? String)
        }
        let savedStart = try rotate(-0.2, target: start)
        confirm.tap()
        XCTAssertEqual(arch.label, "Latest wake time")
        XCTAssertEqual(confirm.label, "Save both times")
        let savedEnd = try rotate(0.2, target: end)
        XCTAssertEqual(start.value as? String, savedStart)
        confirm.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertEqual(start.value as? String, savedStart)
        XCTAssertEqual(end.value as? String, savedEnd)
    }

    func testDragAdjustsTheLatestTimeOnTheArch() {
        let app = windowApp(start: 570, end: 660)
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
        let handle = arch.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.64))
        handle.tap()
        XCTAssertEqual(last.value as? String, originalEnd)
        let earlier = arch.coordinate(withNormalizedOffset: CGVector(dx: 0.80, dy: 0.37))
        handle.press(forDuration: 0.15, thenDragTo: earlier)
        XCTAssertEqual(first.value as? String, originalStart)
        XCTAssertNotEqual(last.value as? String, originalEnd)
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.79))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.52))
        for _ in 0..<14 {
            if element.exists && element.isHittable { return }
            start.press(forDuration: 0.12, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.15)
        }
    }

    private func checkPreviewLayout(_ preview: XCUIElement, in app: XCUIApplication, named name: String) throws {
        let screen = app.frame
        for _ in 0..<4 {
            let offset = (preview.frame.midY - screen.height * 0.55) / screen.height
            if abs(offset) < 0.04 { break }
            let startY: CGFloat = offset > 0 ? 0.82 : 0.30
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: startY))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: min(0.85, max(0.18, startY - offset))))
            start.press(forDuration: 0.12, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.15)
        }
        XCTAssertGreaterThanOrEqual(preview.frame.height, 136)
        XCTAssertLessThanOrEqual(preview.frame.maxY, screen.maxY + 1)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)

        // The mini chart is combined into the link for VoiceOver. Check the
        // painted bottom inset so a descender cannot silently escape that link.
        let png = preview.screenshot().pngRepresentation
        let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let scale = CGFloat(image.width) / preview.frame.width
        let height = Int((8 * scale).rounded())
        let margin = image.width / 9
        let strip = try XCTUnwrap(image.cropping(to: CGRect(x: margin, y: image.height - height,
                                                           width: image.width - margin * 2, height: height)))
        let context = try XCTUnwrap(CGContext(data: nil, width: strip.width, height: strip.height,
                                              bitsPerComponent: 8, bytesPerRow: strip.width,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(strip, in: CGRect(x: 0, y: 0, width: strip.width, height: strip.height))
        let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        XCTAssertLessThan(UnsafeBufferPointer(start: bytes, count: strip.width * strip.height).max()!, 105,
                          "Keep the bottom eight points clear of chart text and marks")
    }

    func testHomeResultsPreviewOpensTheDisplayedNight() throws {
        let app = windowApp()
        app.launchArguments += ["SmartWakeResultsFixture", "SmartWakePreviousNightFixture", "-smartwake.healthDataPaused", "NO"]
        app.launch()
        let preview = app.buttons["open-results"].firstMatch
        reveal(preview, in: app)
        XCTAssertTrue(preview.isHittable, app.debugDescription)
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date())!
        let labelDate = yesterday.formatted(.dateTime.month(.abbreviated).day())
        XCTAssertEqual(preview.value as? String, labelDate + " · 3h 41m asleep")
        try checkPreviewLayout(preview, in: app, named: "Recorded Results home preview")
        preview.tap()
        let period = app.buttons["history-period"]
        XCTAssertTrue(period.waitForExistence(timeout: 5))
        XCTAssertEqual(period.label, "Day, " + yesterday.formatted(.dateTime.month(.abbreviated).day().year()))
        XCTAssertTrue(app.buttons["sleep-score-details"].waitForExistence(timeout: 5))
    }

    func testAlarmSoundLeadsToDaytimeTestWithoutReplay() {
        let app = windowApp()
        app.launchArguments += ["-smartwake.healthDataPaused", "YES"]
        app.launch()
        let pausedPreview = app.buttons["open-results"].firstMatch
        reveal(pausedPreview, in: app)
        XCTAssertEqual(pausedPreview.value as? String, "Sleep data paused")
        let sound = app.descendants(matching: .any)["alarm-sound"].firstMatch
        reveal(sound, in: app)
        XCTAssertTrue(sound.exists, app.debugDescription)
        XCTAssertFalse(app.buttons["Preview alert"].exists)
        XCTAssertFalse(app.buttons["Play again"].exists)
        let health = app.switches["health-access-switch"].firstMatch
        reveal(health, in: app)
        let daytime = app.buttons["daytime-test"].firstMatch
        reveal(daytime, in: app)
        XCTAssertTrue(health.exists && daytime.isHittable, app.debugDescription)
        XCTAssertGreaterThan(health.frame.height, 0)
        XCTAssertLessThan(health.frame.maxY, daytime.frame.midY, "Daytime test follows the Health section")
        daytime.tap()
        XCTAssertTrue(app.buttons["Start 2-minute test"].waitForExistence(timeout: 5))
    }

    func testUnfinishedBatteryReadingLeavesDaytimeTestAvailable() {
        let readings = #"[{"id":"13F52C79-C04E-4D34-A41F-BBD8D410DE96","diagnostic":"Battery baseline","block":-1,"arm":"Fixed","earliest":100,"latest":220,"allowance":0,"closed":false}]"#
        let app = windowApp(measurements: readings)
        app.launch()
        let daytime = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Daytime test")).firstMatch
        reveal(daytime, in: app)
        XCTAssertTrue(daytime.isHittable, app.debugDescription)
        XCTAssertFalse(app.buttons["Finish reading"].exists)
        XCTAssertFalse(app.buttons["Battery baseline"].exists)
        daytime.tap()
        let start = app.buttons["Start 2-minute test"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertTrue(start.isEnabled)
    }

    func testBrowseRecordedDaysAndCalendarPeriods() {
        let app = XCUIApplication()
        app.launchArguments = ["SmartWakeResultsFixture"]
        app.launch()
        let open = app.buttons["open-results"].firstMatch
        reveal(open, in: app)
        open.tap()
        let period = app.buttons["history-period"]
        let previous = app.buttons["history-previous"]
        let next = app.buttons["history-next"]
        let score = app.buttons["sleep-score-details"]
        XCTAssertTrue(score.waitForExistence(timeout: 8))
        let today = period.label
        XCTAssertFalse(next.isEnabled)
        previous.tap()
        XCTAssertNotEqual(period.label, today)
        XCTAssertTrue(score.waitForExistence(timeout: 6))
        previous.tap()
        XCTAssertTrue(app.staticTexts["No recorded stages for this day."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Sample night"].exists)
        next.tap()
        XCTAssertTrue(score.waitForExistence(timeout: 6))
        app.buttons["history-current"].tap()
        XCTAssertEqual(period.label, today)
        for name in ["Week", "Month", "Year"] {
            period.tap()
            let choice = app.buttons["history-" + name]
            if !choice.isHittable { app.swipeUp() }
            choice.tap()
            XCTAssertTrue(period.label.hasPrefix(name + ","))
            XCTAssertTrue(app.staticTexts["Average main sleep"].waitForExistence(timeout: 6))
            let title = period.label
            previous.tap()
            XCTAssertNotEqual(title, period.label)
            next.tap()
            XCTAssertEqual(period.label, title)
            XCTAssertFalse(next.isEnabled)
        }
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Year in sleep"; screenshot.lifetime = .keepAlways; add(screenshot)
    }

    func testDayShowsWakePositionAndDecisionEvidenceWhileHealthIsPaused() throws {
        let app = XCUIApplication()
        let end = Calendar.current.startOfDay(for: Date()).addingTimeInterval(8 * 3600).timeIntervalSinceReferenceDate
        let opening = end - 1800, tap = end - 450
        let record: [String: Any] = [
            "id": UUID().uuidString, "block": 0, "arm": "Adaptive", "earliest": opening,
            "latest": end, "allowance": 10, "fired": tap, "reason": "Recent Apple Watch Core estimate",
            "closed": true, "decisionLog": [
                "scheduledStart": opening + 120, "startedAt": opening + 122,
                "firstEligibleCheck": end - 600, "eligibleChecks": 2,
                "signals": ["deep", "core"], "triggerStageEnd": tap - 2
            ] as [String: Any]
        ]
        let data = try JSONSerialization.data(withJSONObject: [record]).map { String(format: "%02x", $0) }.joined()
        app.launchArguments = ["-smartwake.healthDataPaused", "YES", "-wakewindow.trial.v1", "<" + data + ">"]
        app.launch()
        let open = app.buttons["open-results"].firstMatch
        reveal(open, in: app)
        open.tap()
        let position = app.staticTexts["75% through the window"]
        reveal(position, in: app)
        XCTAssertTrue(position.exists, app.debugDescription)
        XCTAssertTrue(app.staticTexts["7 min 30 s before the deadline"].exists)
        let details = app.descendants(matching: .any)["wake-decision-details"].firstMatch
        reveal(details, in: app)
        XCTAssertTrue(details.isHittable, app.debugDescription)
        details.tap()
        let stage = app.staticTexts["Triggering Core ended"].firstMatch
        reveal(stage, in: app)
        XCTAssertTrue(stage.exists, app.debugDescription)
        XCTAssertTrue(app.staticTexts["Fresh Deep"].exists)
    }

    func testHistoryComparesWakeTimingAndMorningRatings() throws {
        let app = XCUIApplication()
        let cal = Calendar.current
        let year = cal.component(.year, from: Date()) - 1
        let records: [[String: Any]] = ["Adaptive", "Fixed"].enumerated().map { i, arm in
            let deadline = cal.date(from: DateComponents(year: year, month: 6, day: 10 + i, hour: 8))!.timeIntervalSinceReferenceDate
            let fired = deadline - (i == 0 ? 720 : 0)
            return ["id": UUID().uuidString, "block": 1, "arm": arm,
                    "earliest": deadline - 1800, "latest": deadline, "allowance": 30,
                    "fired": fired, "closed": true, "wokeToAssignedAlarm": true,
                    "ratedAt": fired + 300, "grogginess": i == 0 ? 2 : 4]
        }
        let data = try JSONSerialization.data(withJSONObject: records).map { String(format: "%02x", $0) }.joined()
        app.launchArguments = ["SmartWakeResultsFixture", "-wakewindow.trial.v1", "<" + data + ">"]
        app.launch()
        let open = app.buttons["open-results"].firstMatch
        reveal(open, in: app)
        XCTAssertTrue(open.waitForExistence(timeout: 5), app.debugDescription)
        open.tap()
        app.buttons["history-period"].tap()
        let yearOption = app.buttons["history-Year"]
        reveal(yearOption, in: app)
        yearOption.tap()
        app.buttons["history-previous"].tap()
        let effect = app.staticTexts["2.0 points less groggy"].firstMatch
        reveal(effect, in: app)
        XCTAssertTrue(effect.exists, app.debugDescription)
        XCTAssertTrue(app.staticTexts["12 min earlier relative to deadline"].exists)
        XCTAssertTrue(app.staticTexts["1 rated pair"].exists)
        reveal(app.staticTexts["1 rated pair"].firstMatch, in: app)
        let snapshot = XCTAttachment(screenshot: app.screenshot())
        snapshot.name = "Wake-window comparison"; snapshot.lifetime = .keepAlways; add(snapshot)
    }

    func testDetailTimelineFitsAndSwipesThroughTheNight() {
        let app = XCUIApplication()
        app.launchArguments = ["SmartWakeResultsFixture", "SmartWakePeakFixture"]
        app.launch()
        let open = app.buttons["open-results"].firstMatch
        reveal(open, in: app)
        open.tap()
        let zoom = app.buttons["stage-zoom"]
        reveal(zoom, in: app)
        XCTAssertTrue(zoom.isHittable)
        let range = app.descendants(matching: .any)["stage-range"].firstMatch
        let fullNight = range.label
        XCTAssertFalse(fullNight.isEmpty)
        let overview = XCTAttachment(screenshot: app.screenshot())
        overview.name = "Full night with brief awake peak"; overview.lifetime = .keepAlways; add(overview)

        zoom.tap()
        let graph = app.scrollViews["stage-scroll"].firstMatch
        XCTAssertTrue(graph.waitForExistence(timeout: 3), app.debugDescription)
        let firstHour = range.label
        XCTAssertNotEqual(firstHour, fullNight)
        let earlier = app.buttons["stage-earlier"]
        let later = app.buttons["stage-later"]
        XCTAssertFalse(earlier.isEnabled)
        let start = graph.coordinate(withNormalizedOffset: CGVector(dx: 0.84, dy: 0.62))
        let end = graph.coordinate(withNormalizedOffset: CGVector(dx: 0.21, dy: 0.62))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
        let changed = NSPredicate(format: "label != %@", firstHour)
        let moved = XCTNSPredicateExpectation(predicate: changed, object: range)
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 5), .completed, app.debugDescription)
        XCTAssertTrue(earlier.isEnabled)
        for _ in 0..<4 where later.isEnabled { later.tap() }
        XCTAssertFalse(later.isEnabled)
        let lastHour = range.label
        let detail = XCTAttachment(screenshot: app.screenshot())
        detail.name = "Last interval with awake peak and gap"; detail.lifetime = .keepAlways; add(detail)
        earlier.tap()
        XCTAssertNotEqual(lastHour, range.label)
        zoom.tap()
        XCTAssertEqual(range.label, fullNight)
        XCTAssertFalse(graph.exists)
        let gap = app.staticTexts["Blank spans have no clear stage reading."]
        reveal(gap, in: app)
        XCTAssertTrue(gap.isHittable)
    }

    func testResultsStagesAndScoreBreakdown() {
        let app = XCUIApplication()
        app.launchArguments = ["SmartWakeResultsFixture"]
        app.launch()
        let open = app.buttons["open-results"].firstMatch
        reveal(open, in: app)
        XCTAssertTrue(open.isHittable, app.debugDescription)
        open.tap()
        let details = app.buttons["sleep-score-details"].firstMatch
        XCTAssertTrue(details.waitForExistence(timeout: 8))
        let overview = app.descendants(matching: .any)["stage-overview"].firstMatch
        XCTAssertTrue(overview.exists, app.debugDescription)
        // Deep is at 3.85 / 4.7 of plot height. Leave room for its full label on entry.
        XCTAssertLessThan(overview.frame.minY + 0.9 * overview.frame.height, app.frame.maxY - 2)
        let firstLook = XCTAttachment(screenshot: app.screenshot())
        firstLook.name = "Results on opening"; firstLook.lifetime = .keepAlways; add(firstLook)
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.76))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.52))
        start.press(forDuration: 0.12, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.15)
        let graph = XCTAttachment(screenshot: app.screenshot())
        graph.name = "Results stage timeline"; graph.lifetime = .keepAlways; add(graph)
        reveal(details, in: app)
        XCTAssertTrue(details.label.contains("61/100"), details.debugDescription)
        details.tap()
        let duration = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "32 / 70")).firstMatch
        XCTAssertTrue(duration.waitForExistence(timeout: 5), app.debugDescription)
        let shorter = app.buttons["Shorter sleep goal"].firstMatch
        reveal(shorter, in: app)
        XCTAssertTrue(shorter.isHittable, app.debugDescription)
        shorter.tap()
        let updated = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "33 / 70")).firstMatch
        XCTAssertTrue(updated.exists, app.debugDescription)
        app.buttons["Longer sleep goal"].firstMatch.tap()
        app.terminate()
        app.launch()
        reveal(open, in: app)
        open.tap()
        XCTAssertTrue(details.waitForExistence(timeout: 8), app.debugDescription)
        let rem = app.buttons["stage-REM"].firstMatch
        reveal(rem, in: app)
        XCTAssertTrue(rem.isHittable, app.debugDescription)
        rem.tap()
        let explanation = app.staticTexts["stage-explanation"]
        reveal(explanation, in: app)
        XCTAssertTrue(explanation.label.contains("rapid eye movement"), explanation.debugDescription)
        XCTAssertEqual(app.staticTexts["stage-share"].label, "19% of 3h 41m asleep")
    }

    func testExampleNeverDisplaysAPersonalScore() throws {
        let app = XCUIApplication()
        app.launch()
        let preview = app.buttons["open-results"].firstMatch
        reveal(preview, in: app)
        XCTAssertEqual(preview.value as? String, "Sample night")
        try checkPreviewLayout(preview, in: app, named: "Sample Results home preview")
        preview.tap()
        let sample = app.staticTexts["Sample night"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 5), app.debugDescription)
        let details = app.buttons["sleep-score-details"].firstMatch
        for _ in 0..<6 {
            if details.exists && details.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(details.exists)
        XCTAssertFalse(details.label.contains("/100"))
    }

    func testArmedWindowMustBeSwitchedOffBeforeEditing() {
        let app = XCUIApplication()
        let id = "217376E0-3473-450B-8810-577EE93F083F"
        let stamp = Int(Date().timeIntervalSinceReferenceDate)
        func data(_ json: String) -> String {
            "<" + json.utf8.map { String(format: "%02x", $0) }.joined() + ">"
        }
        app.launchArguments += [
            "-smartwake.windows.v1", data(#"[{"id":"\#(id)","start":600,"end":625}]"#),
            "-wakewindow.trial.v1", data(#"[{"id":"0265E192-ACF9-4F67-B17D-68CE7DC78114","windowID":"\#(id)","block":0,"arm":"Fixed","earliest":\#(stamp+3600),"latest":\#(stamp+5100),"allowance":0,"closed":false}]"#),
            "-smartwake.measurements.v1", data("[]")
        ]
        app.launch()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Edit window from'")).firstMatch.tap()
        let start = app.buttons["earliest-handle"], end = app.buttons["latest-handle"]
        XCTAssertFalse(start.isEnabled)
        XCTAssertFalse(end.isEnabled)
        app.buttons["Turn off to edit"].tap()
        let save = app.buttons["Save window"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertTrue(start.isEnabled && end.isEnabled)
        save.tap()
        XCTAssertTrue(app.buttons["Add window"].waitForExistence(timeout: 5))
    }

    func testDeleteFromWindowOptions() {
        let app = windowApp()
        app.launch()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Edit window from'")).firstMatch
        row.tap()
        app.buttons["Window options"].tap()
        let remove = app.buttons["Delete window"]
        if !remove.isHittable { app.swipeUp() }
        remove.tap()
        XCTAssertTrue(app.buttons["Add window"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(row.exists)
    }

    func testSunrisePrecedesTheWakeWindowControls() {
        let app = windowApp()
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
