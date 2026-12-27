import XCTest

/// The regular tab route. The two-house fixture has no history or individual tape,
/// so a useful quiet opening and an inspectable close must survive those missing reads.
final class MarketDayUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func open() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor",
                               "-exploreMode", "YES", "-explore.signals.upload", "NO"]
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "live-two-houses"]
        app.launch()
        waitForForegroundAndElement(app, app.buttons["market.closing"])
        return app
    }

    func testOpeningWithBoardOnlyStillFindsAnAuctionAndReturnsToIt() {
        let app = open()
        let lot = app.buttons["market.lot.00000000-0000-4000-9000-000000000001"].firstMatch
        XCTAssertTrue(lot.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(lot.label.contains("£41,500"), lot.label)
        XCTAssertTrue(app.buttons["market.closing"].isSelected)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].firstMatch.label, "no writes")
        app.buttons["market.evidence.00000000-0000-4000-9000-000000000001"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["market.original"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Done"].firstMatch.tap()
        lot.tap()
        let back = app.buttons["BackButton"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 15))
        back.tap()
        XCTAssertTrue(lot.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["market.closing"].isSelected)
    }

    func testEarlierBrowseDestinationRemainsReachableFromMarket() {
        let app = open()
        app.buttons["market.browse"].firstMatch.tap()
        let sections = app.buttons["explore.sections"].firstMatch
        XCTAssertTrue(sections.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(sections.label.contains("Browse"), sections.label)
        sections.tap()
        app.buttons["Market"].firstMatch.tap()
        XCTAssertTrue(app.buttons["market.closing"].waitForExistence(timeout: 12))
    }
}
