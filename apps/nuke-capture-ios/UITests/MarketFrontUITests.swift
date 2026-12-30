import XCTest

/// Market opens on the day: the word, the lots at their closing times, 31 days and every make. The fixture replays one
/// real results day before its first close, half way and finished.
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
        XCTAssertTrue(any(app, "market.makes").waitForExistence(timeout: 8))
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

    func testAMakeOpensTheSoldMapAtThatMakeAndBackReturns() {
        let app = open("closed")
        let map = any(app, "market.makes")
        XCTAssertTrue(map.waitForExistence(timeout: 8))
        let porsche = map.buttons.matching(NSPredicate(format: "label CONTAINS 'Porsche'")).firstMatch
        XCTAssertTrue(porsche.waitForExistence(timeout: 5), map.debugDescription)
        porsche.tap()
        XCTAssertTrue(any(app, "ledger.treemap").waitForExistence(timeout: 12) || app.navigationBars.firstMatch.exists)
        XCTAssertFalse(app.buttons["ledger.back"].exists)
        keep(app, "make-opened")
        app.navigationBars.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(app.buttons["market.verdict"].waitForExistence(timeout: 8))
    }

    func testBeforeTheFirstCloseTheLastFinishedDayLeadsAndTheClockRuns() {
        let app = open("before")
        let verdict = app.buttons["market.verdict"]
        XCTAssertTrue(verdict.label.contains("53% of reserves met, below usual"), verdict.label)
        let wait = any(app, "market.firstClose")
        XCTAssertTrue(wait.waitForExistence(timeout: 4))
        XCTAssertTrue(wait.label.contains("first close in 3:5"), wait.label)
        XCTAssertTrue(any(app, "market.day.key").label.contains("open"))
        keep(app, "front-before")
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
