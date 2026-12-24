import XCTest

/// The Live board and Explore with lots from Bring a Trailer and two other houses (scenario live-two-houses).
final class LiveHousesUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false; XCUIDevice.shared.orientation = .portrait }

    private func launch(_ mode: String, _ extra: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor",
                               "-explore.tuning.v1", "reset", "-explore.preferences.v1", "reset",
                               "-explore.signals.upload", "NO"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "app", "NUKE_DEBUG_EXPLORE_MODE": mode,
                                 "NUKE_FIXTURE_SCENARIO": "live-two-houses"].merging(extra) { $1 }
        app.launch()
        waitForForeground(app)
        return app
    }
    private func text(_ app: XCUIApplication, _ part: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }
    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name; a.lifetime = .keepAlways
        add(a)
    }

    func testLiveBoardShowsEachHouseInItsOwnCurrency() {
        let app = launch("live")
        XCTAssertTrue(text(app, "7 open lots").waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(text(app, "Collecting Cars 2").exists)
        XCTAssertTrue(text(app, "£41,500").exists)
        XCTAssertFalse(text(app, "$41,500").exists)
        shot("two-houses-live")
        app.swipeUp()
        XCTAssertTrue(text(app, "$62,000").waitForExistence(timeout: 5), app.debugDescription)
        shot("two-houses-live-2")
    }

    func testBringATrailerShowsBeforeASlowSecondRead() {
        let app = launch("live", ["NUKE_FIXTURE_HOUSES": "slow"])
        XCTAssertTrue(text(app, "3 open lots").waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(text(app, "7 open lots").waitForExistence(timeout: 15), app.debugDescription)
    }

    func testAFailedSecondReadLeavesBringATrailerIntact() {
        let app = launch("live", ["NUKE_FIXTURE_HOUSES": "fail"])
        XCTAssertTrue(text(app, "Totals cover Bring a Trailer only").waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(text(app, "3 open lots").exists)
        shot("houses-failed-live")
    }

    func testAFailedFirstReadStillShowsTheOtherHouses() {
        let app = launch("live", ["NUKE_FIXTURE_BAT": "fail"])
        XCTAssertTrue(text(app, "Totals cover the other houses shown").waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(text(app, "£41,500").exists)
    }

    func testExploreShowsTheOtherHousesLots() {
        let app = launch("feed")
        for _ in 0..<12 where !text(app, "£41,500").exists { app.swipeUp() }
        XCTAssertTrue(text(app, "£41,500").exists, app.debugDescription)
        shot("two-houses-feed")
    }

    func testMapCountsTheOtherHousesLots() {
        let app = launch("live")
        XCTAssertTrue(text(app, "7 open lots").waitForExistence(timeout: 30), app.debugDescription)
        app.buttons["Map"].firstMatch.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        shot("two-houses-map")
    }
}
