import XCTest

/// The regular tab route. The two-house fixture has no history or individual tape,
/// so a useful quiet opening and an inspectable close must survive those missing reads.
final class MarketDayUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func open(week: Bool = false, excluded: Bool = false, highs: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor",
                               "-exploreMode", "YES", "-explore.signals.upload", "NO"]
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "live-two-houses"]
        if week { app.launchEnvironment["NUKE_FIXTURE_WEEK"] = "1" }
        if highs { app.launchEnvironment["NUKE_FIXTURE_HIGHS"] = "1" }
        app.launchEnvironment["NUKE_FIXTURE_ASKS"] = "1"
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

    func testObservedHighHasItsOwnClockAndDoesNotInflateIndividualBids() {
        let app = open(week: true, highs: true)
        let high = app.buttons["market.evidence.test-jaguar-high"].firstMatch
        let bid = app.buttons["market.evidence.test-porsche-bid"].firstMatch
        XCTAssertTrue(high.waitForExistence(timeout: 10))
        XCTAssertTrue(bid.exists)
        app.buttons["market.highs"].firstMatch.tap()
        XCTAssertTrue(high.exists)
        XCTAssertFalse(bid.exists)
        let lot = app.buttons["market.lot.00000000-0000-4000-9000-000000000001"].firstMatch
        XCTAssertTrue(lot.label.contains("+£500"), lot.label)
        high.tap()
        XCTAssertTrue(app.navigationBars["Observed high"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["High observed"].exists)
        for label in ["Previous high, £41,000", "Recorded high, £41,500", "Bids at reading, 56"] {
            XCTAssertTrue(app.staticTexts[label].exists, label)
        }
        XCTAssertFalse(app.staticTexts["Bid placed"].exists)
        app.buttons["Done"].firstMatch.tap()
        app.buttons["market.bids"].firstMatch.tap()
        XCTAssertTrue(bid.waitForExistence(timeout: 6))
        XCTAssertFalse(high.exists)
    }

    func testCarsAndMarketAreIndependentDestinations() {
        let app = open()
        app.tabBars.buttons["Cars"].firstMatch.tap()
        let map = app.buttons["cars.map"].firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 10), app.debugDescription)
        map.tap()
        XCTAssertTrue(app.navigationBars["Map"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Market"].firstMatch.tap()
        XCTAssertTrue(app.buttons["market.closing"].waitForExistence(timeout: 12))
        app.buttons["market.asks"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Asking prices"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Cars"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Map"].waitForExistence(timeout: 10))
        app.navigationBars["Map"].buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(map.waitForExistence(timeout: 8))
        app.tabBars.buttons["Market"].firstMatch.tap()
        let back = app.navigationBars["Asking prices"].buttons["BackButton"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 8))
        back.tap()
        XCTAssertTrue(app.buttons["market.closing"].waitForExistence(timeout: 10))
    }

    func testAskingPriceAndSourceNarrowOnlyTheRowsAndAFailureCannotRelabelThem() {
        let app = open()
        app.buttons["market.asks"].firstMatch.tap()
        let ebay = app.buttons["asks.source.ebay"].firstMatch
        let cheap = app.buttons["asks.tier.under_5k"].firstMatch
        let first = app.buttons["asks.listing.ask-0"].firstMatch
        let matches = app.descendants(matching: .any)["asks.matches"].firstMatch
        XCTAssertTrue(cheap.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(matches.label, "3 matches")
        cheap.tap()
        XCTAssertTrue(matches.wait(for: \.label, toEqual: "2 matches", timeout: 8))
        ebay.tap()
        XCTAssertTrue(matches.wait(for: \.label, toEqual: "1 match", timeout: 8))
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(ebay.isSelected && cheap.isSelected)
        XCTAssertTrue((cheap.value as? String)?.contains("2 listings") == true)
        app.buttons["asks.tier.5k_15k"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Retry"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(first.exists)
        XCTAssertFalse(matches.exists)
        app.buttons["asks.clearSource"].firstMatch.tap()
        XCTAssertTrue(app.buttons["asks.listing.ask-2"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(first.exists)
        app.buttons["24h"].firstMatch.tap()
        XCTAssertTrue(matches.wait(for: \.label, toEqual: "0 matches", timeout: 8))
        XCTAssertTrue(app.staticTexts["No listings returned for this selection."].exists)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].firstMatch.label, "no writes")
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
