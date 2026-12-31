import XCTest

/// Market opens on the day: the word, the lots at their closing times and 31 days. The fixture replays one
/// real results day before its first close, ten minutes in, half way and finished.
final class MarketFrontUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func open(_ phase: String, size: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor",
                               "-exploreMode", "YES", "-explore.signals.upload", "NO"]
        if let size { app.launchArguments += ["-UIPreferredContentSizeCategoryName", size] }
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "live-two-houses", "NUKE_FIXTURE_WEEK": "1", "NUKE_FIXTURE_DAY": phase]
        app.launch()
        waitForForegroundAndElement(app, app.buttons["market.verdict"])
        return app
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    func testAFinishedDaySaysRedAndAPastDayTakesTheHeadlineUntilLatest() {
        let app = open("closed")
        let verdict = app.buttons["market.verdict"]
        XCTAssertTrue(verdict.label.contains("Red."), verdict.label)
        XCTAssertTrue(verdict.label.contains("50% of reserves met, usually 61%"), verdict.label)
        let strip = any(app, "market.day")
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
        keep(app, "front-closed")

        strip.coordinate(withNormalizedOffset: .init(dx: 0.30, dy: 0.9)).tap()
        let reading = app.staticTexts["market.day.reading"]
        XCTAssertTrue(reading.waitForExistence(timeout: 4))
        XCTAssertTrue(reading.label.contains(":"), reading.label)
        keep(app, "front-column")

        let days = any(app, "market.history")
        days.coordinate(withNormalizedOffset: .init(dx: 3.5 / 31, dy: 0.4)).tap()
        let latest = app.buttons["market.latest"]
        XCTAssertTrue(latest.waitForExistence(timeout: 4))
        XCTAssertTrue(verdict.label.contains("Green."), verdict.label)
        XCTAssertTrue(verdict.label.contains("well above usual"), verdict.label)
        // Today's lots never stand under another day's word.
        XCTAssertFalse(strip.exists)
        keep(app, "front-past-day")
        latest.tap()
        XCTAssertTrue(strip.waitForExistence(timeout: 4))
        XCTAssertTrue(verdict.label.contains("Red."))
    }

    func testBeforeTheFirstCloseTheLastFinishedDayLeadsAndTheClockRuns() {
        let app = open("before")
        let verdict = app.buttons["market.verdict"]
        XCTAssertTrue(verdict.label.contains("53% of reserves met, below usual"), verdict.label)
        let today = app.buttons["market.today"]
        XCTAssertTrue(today.waitForExistence(timeout: 4))
        XCTAssertTrue(today.label.contains("first close in 3:5"), today.label)
        // The squares belong to the finished day in the headline: no row of empty ones.
        XCTAssertTrue(any(app, "market.day.key").label.contains("72 met reserve"), any(app, "market.day.key").label)
        XCTAssertFalse(any(app, "market.day").exists)
        keep(app, "front-before")
    }

    func testAYoungDayIsOneLineUnderTheLastFinishedOneAndOpensOnATap() {
        let app = open("early")
        let verdict = app.buttons["market.verdict"]
        XCTAssertTrue(verdict.label.contains("Red."), verdict.label)
        XCTAssertTrue(verdict.label.contains("53% of reserves met, below usual"), verdict.label)
        let today = app.buttons["market.today"]
        XCTAssertTrue(today.waitForExistence(timeout: 4))
        XCTAssertTrue(today.label.contains(": 4 of 5 reserves met, 143 open"), today.label)
        let strip = any(app, "market.day")
        XCTAssertFalse(strip.exists)
        keep(app, "front-early")

        verdict.tap()
        XCTAssertTrue(verdict.label.contains("more reserves met than usual"), verdict.label)
        verdict.tap()

        today.tap()
        XCTAssertTrue(strip.waitForExistence(timeout: 4))
        XCTAssertTrue(verdict.label.contains(" open."), verdict.label)
        XCTAssertFalse(today.exists)
        keep(app, "front-early-today")
        app.buttons["market.latest"].tap()
        XCTAssertTrue(today.waitForExistence(timeout: 4))
        XCTAssertTrue(verdict.label.contains("Red."), verdict.label)
    }

    func testHalfWayTheDayIsStillOpen() {
        let app = open("open")
        XCTAssertTrue(app.buttons["market.verdict"].label.contains("so far"))
        XCTAssertTrue(any(app, "market.day.key").label.contains("open"))
        keep(app, "front-open")
    }

    func testTheLargestTypeKeepsTheWholeFront() {
        let app = open("open", size: "UICTContentSizeCategoryAccessibilityXXXL")
        XCTAssertTrue(app.buttons["market.verdict"].isHittable)
        keep(app, "front-largest-type")
        app.swipeUp()
        keep(app, "front-largest-type-2")
    }
}
