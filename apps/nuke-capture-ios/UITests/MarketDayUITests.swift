import XCTest

/// The regular tab route. The two-house fixture has no history or individual tape,
/// so a useful quiet opening and an inspectable close must survive those missing reads.
final class MarketDayUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func open(week: Bool = false, excluded: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor",
                               "-exploreMode", "YES", "-explore.signals.upload", "NO"]
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "live-two-houses"]
        if week { app.launchEnvironment["NUKE_FIXTURE_WEEK"] = "1" }
        if excluded { app.launchEnvironment["NUKE_FIXTURE_HOUSES"] = "pcar-withheld" }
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

    func testWeekendComparisonReturnsToMarketWhenHistoryIsUnavailable() {
        // This fixture has a live board and deliberately lacks the historical reader.
        let app = open()
        let issue = app.buttons["weekend.open"].firstMatch
        XCTAssertTrue(issue.waitForExistence(timeout: 10))
        issue.tap()
        let retry = app.buttons["Try again"].firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any)["weekend.house"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["0 bids"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(issue.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["market.closing"].firstMatch.isSelected)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].firstMatch.label, "no writes")
    }

    func testChartHouseWithoutALiveListNeverShowsZeroClosingOrAnEmptyMakeDrill() {
        let app = open(week: true, excluded: true)
        let note = app.descendants(matching: .any)["market.excluded"].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 12))
        XCTAssertTrue(note.label.contains("PCarMarket"))
        let weekend = app.buttons["weekend.open"].firstMatch
        XCTAssertTrue(weekend.waitForExistence(timeout: 5))
        XCTAssertTrue(weekend.label.contains("Bring a Trailer"))
        app.buttons["market.house.pcarmarket"].firstMatch.tap()
        let unavailable = app.descendants(matching: .any)["market.noLots"].firstMatch
        XCTAssertTrue(unavailable.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["market.series.lots"].exists)
        XCTAssertFalse(weekend.exists)
        XCTAssertFalse(app.buttons["market.closing"].exists)
        XCTAssertFalse(app.buttons["market.byMake"].exists)
        XCTAssertFalse(app.buttons["market.evidence.test-porsche-bid"].exists)
        app.buttons["market.allHouses"].firstMatch.tap()
        XCTAssertTrue(app.buttons["market.closing"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["market.byMake"].exists)
        XCTAssertFalse(unavailable.exists)
        XCTAssertTrue(weekend.exists)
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

    func testScrubKeepsTimeAcrossHousesAndAllowsVerticalScroll() {
        let app = open(week: true)
        let chart = app.descendants(matching: .any)["market.series.plot"].firstMatch
        XCTAssertTrue(chart.waitForExistence(timeout: 12))
        let opening = chart.value as? String
        XCTAssertTrue(opening?.contains("Previous week") == true)
        let start = chart.coordinate(withNormalizedOffset: .init(dx: 0.12, dy: 0.5))
        start.press(forDuration: 0.3, thenDragTo: chart.coordinate(withNormalizedOffset: .init(dx: 0.44, dy: 0.5)))
        let latest = app.buttons["market.current"].firstMatch
        XCTAssertTrue(latest.waitForExistence(timeout: 8))
        XCTAssertNotEqual(chart.value as? String, opening)
        app.buttons["market.series.lots"].tap()
        XCTAssertTrue(chart.label.contains("Open lots"))
        app.buttons["market.series.compare"].tap()
        let compare = app.buttons["market.compare.pcarmarket"].firstMatch
        XCTAssertTrue(compare.waitForExistence(timeout: 8))
        compare.tap()
        let venue = app.buttons["market.house.pcarmarket"].firstMatch
        XCTAssertTrue(venue.waitForExistence(timeout: 8))
        XCTAssertTrue(venue.isSelected)
        XCTAssertTrue(app.buttons["market.evidence.test-porsche-bid"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["market.bids"].firstMatch.isSelected)
        XCTAssertTrue(latest.exists)
        latest.tap()
        XCTAssertTrue(app.buttons["market.series.info"].waitForExistence(timeout: 8))

        let y = chart.frame.minY
        let up = chart.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.65))
        up.press(forDuration: 0.15, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.05)))
        XCTAssertTrue(!chart.exists || !chart.isHittable || chart.frame.minY < y - 70)
        XCTAssertFalse(latest.exists)
        XCTAssertTrue(app.descendants(matching: .any)["market.history"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["market.retry"].exists)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].firstMatch.label, "no writes")
    }
}
