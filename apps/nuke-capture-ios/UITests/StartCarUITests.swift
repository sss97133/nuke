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

    /// He picks through the system picker, which needs no permission. Nothing else may ask for his library unasked.
    func testLookingAroundNeverAsksForTheLibrary() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES"]
        app.launchEnvironment = ["NUKE_FIXTURE_GUEST": "1", "NUKE_FIXTURE_SCENARIO": "navigation-garage"]
        app.resetAuthorizationStatus(for: .photos)
        app.launch()
        let prompt = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        XCTAssertTrue(app.buttons["startCar.skip"].waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["startCar.skip"].tap()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.tabBars.buttons["Market"].isSelected, app.debugDescription)
        // Look before touching anything: a tap makes XCTest dismiss a system alert on its own, and the check would miss it.
        XCTAssertFalse(prompt.waitForExistence(timeout: 8), "asked for the library when the tabs opened: \(prompt.label)")
        let tabs = app.tabBars.buttons
        for i in 0..<tabs.count {
            let tab = tabs.element(boundBy: i)
            tab.tap()
            XCTAssertFalse(prompt.waitForExistence(timeout: 5), "asked for the library on the \(tab.label) tab")
        }
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertFalse(prompt.waitForExistence(timeout: 6), "asked for the library on coming back")
        // An alert that XCTest dismissed on its own would have left "denied" here.
        XCTAssertEqual(app.descendants(matching: .any)["fixture.photos"].label, "undecided")
        keep("9-tabs", app)
    }

    /// Full access to Photos is not consent to send. The fixture backend logs any request that names a library photo.
    func testFullAccessNamesNoLibraryPhotoToTheServer() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES",
                               "-personalMode.v2", "0"]  // show photos as they are: no cover to wait on
        app.launchEnvironment = ["NUKE_FIXTURE_GUEST": "1", "NUKE_FIXTURE_ASK_LIBRARY": "1", "NUKE_FIXTURE_SCENARIO": "navigation-garage"]
        app.resetAuthorizationStatus(for: .photos)
        app.launch()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow Full Access"].firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 20), app.debugDescription)
        allow.tap()
        XCTAssertTrue(app.buttons["startCar.skip"].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["startCar.skip"].tap()

        let library = app.tabBars.buttons["Photos"]
        XCTAssertTrue(library.waitForExistence(timeout: 10), app.debugDescription)
        library.tap()
        let all = app.buttons["photos.all"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 10), app.debugDescription)
        all.tap()
        let photo = app.buttons["Photo"].firstMatch
        // The first load reads every photo on the phone, and a slow machine can't describe its screen meanwhile. That
        // wait may time out; the check after it may not.
        XCTExpectFailure("the library's first load can outlast one screen read", strict: false) {
            _ = photo.waitForExistence(timeout: 90)
        }
        XCTAssertTrue(photo.waitForExistence(timeout: 90), "no photo in the simulator's library to open: \(app.debugDescription)")
        photo.tap()
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 10), app.debugDescription)
        // The simulator can't run the on-device privacy check, and a covered photo asks for nothing: uncover it.
        if app.buttons["Show this photo"].waitForExistence(timeout: 8) { app.buttons["Show this photo"].tap() }
        XCTAssertTrue(app.buttons["Photo info"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(app.staticTexts["Photo connections"].waitForExistence(timeout: 4), "its groups come from the server")
        keep("5-photo", app)
        app.buttons["Photo info"].tap()
        _ = app.wait(for: .notRunning, timeout: 4)
        keep("7-info", app)
        app.swipeDown(velocity: .fast)
        app.buttons["Close"].tap()
        let back = app.navigationBars["All photos"].buttons["BackButton"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 8))
        back.tap()
        let recorded = app.buttons["photos.records"].firstMatch
        if !recorded.isHittable { app.swipeUp() }
        XCTAssertTrue(recorded.waitForExistence(timeout: 8), app.debugDescription)
        recorded.tap()
        let day = app.buttons.matching(NSPredicate(format: "label MATCHES %@", ".*day, .*[0-9]{4}.*")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 15), app.debugDescription)
        day.tap()
        XCTAssertTrue(app.navigationBars["Days"].waitForNonExistence(timeout: 8), "a day is open, not the list")
        _ = app.wait(for: .notRunning, timeout: 4)
        keep("8-day", app)
        XCUIDevice.shared.press(.home)
        app.activate()
        // Long enough for the foreground pass and the album pass that waits three seconds.
        XCTAssertFalse(app.wait(for: .notRunning, timeout: 12))
        XCTAssertEqual(app.state, .runningForeground)
        // Album names and photo tags carry no photo id, so the tripwire cannot see them; the writer log can.
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
        keep("6-after", app)

        // A phone that gave access long ago: a cold start reads the library with nothing asking again.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["startCar.skip"].waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["startCar.skip"].tap()
        XCTAssertTrue(library.waitForExistence(timeout: 10), app.debugDescription)
        library.tap()
        XCTAssertTrue(all.waitForExistence(timeout: 10), app.debugDescription)
        all.tap()
        XCTAssertTrue(app.buttons["Photo"].firstMatch.waitForExistence(timeout: 90), "the library is empty after a cold start with access")
        XCTAssertEqual(app.descendants(matching: .any)["fixture.photos"].label, "full")
    }
}
