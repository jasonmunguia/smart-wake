import XCTest

final class PermissionUITests: XCTestCase {
    func testBlockedAdd() throws { try verifyBlocked("Add window") }
    func testBlockedSwitch() throws { try verifyBlocked("Enable window") }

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
            XCTAssertTrue(app.buttons["Find Health settings"].waitForExistence(timeout: 6), app.debugDescription)
        } else {
            let consent = system.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@", "Health Access", "Heart Rate")).firstMatch
            XCTAssertTrue(consent.waitForExistence(timeout: 8), system.debugDescription)
        }
    }
}
