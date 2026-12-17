import XCTest

/// A new person's first visit, against the fixture backend: one line, their car, the photo picker, and no request for the library.
final class StartCarUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func keep(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name; shot.lifetime = .keepAlways
        add(shot)
    }

    func testAGuestStartsTheirCarFromOneLine() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client"]
        app.launchEnvironment = ["NUKE_FIXTURE_GUEST": "1", "NUKE_FIXTURE_SCENARIO": "navigation-garage"]
        app.resetAuthorizationStatus(for: .photos)
        app.launch()

        let input = app.textFields["startCar.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists, "a guest is not asked for the library")
        keep("1-start", app)

        input.tap()
        input.typeText("Land Rover Defender\n")
        XCTAssertTrue(app.staticTexts["startCar.message"].waitForExistence(timeout: 8), app.debugDescription)
        keep("2-missing-year", app)

        input.tap()
        input.typeText(" 1995\n")
        XCTAssertTrue(app.buttons["startCar.pick"].waitForExistence(timeout: 8), app.debugDescription)
        keep("3-photos", app)

        app.buttons["startCar.pick"].tap()
        XCTAssertTrue(app.navigationBars["Photos"].waitForExistence(timeout: 10) || app.buttons["Cancel"].waitForExistence(timeout: 5))
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists, "the picker needs no permission")
        keep("4-picker", app)
    }
}
