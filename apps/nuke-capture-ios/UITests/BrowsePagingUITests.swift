import XCTest

/// Exercises the real Browse screen against deterministic, read-only local fixtures.
final class BrowsePagingUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false; XCUIDevice.shared.orientation = .portrait }

    private func open(_ scenario: String, analogs: String = "") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor",
                               "-explore.tuning.v1", "reset", "-explore.preferences.v1", "reset",
                               "-explore.signals.upload", "NO"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_FIXTURE_SCENARIO": scenario,
                                 "NUKE_FIXTURE_ANALOGS": analogs]
        app.launch()
        waitForForeground(app)
        return app
    }

    func testPreviouslyShownAuctionCanReturnWithoutResettingHistory() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor",
                               "-explore.signals.upload", "NO", "-exploreBrowseColumns", "1"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "app", "NUKE_DEBUG_DESTINATION": "cars",
                                 "NUKE_FIXTURE_SCENARIO": "social-browse", "NUKE_FIXTURE_PREVIOUSLY_SHOWN": "1"]
        app.launch()
        let include = app.buttons["browse.earlier"].firstMatch
        let remove = app.buttons["browse.unseenOnly"].firstMatch
        let comments = app.buttons["Comments"].firstMatch
        XCTAssertTrue(include.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(comments.exists)
        include.tap()
        XCTAssertTrue(comments.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()
        XCTAssertTrue(include.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(comments.exists)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].firstMatch.label, "no writes")
    }

    func testBrowseContinuesBeyondEightyReturnedListings() {
        let app = open("browse-paging")
        XCTAssertTrue(app.staticTexts["Fixture page 0"].waitForExistence(timeout: 20), app.debugDescription)
        let later = app.staticTexts["Fixture page 80"]
        for _ in 0..<4 where !later.exists { app.swipeUp() }
        XCTAssertTrue(later.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertLessThanOrEqual(app.staticTexts.matching(identifier: "Fixture page 0").count, 1)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testClassifiedOffsetCeilingShowsLimitInsteadOfRepeatingPages() {
        let app = open("browse-paging-ceiling")
        XCTAssertTrue(app.staticTexts["Fixture page 0"].waitForExistence(timeout: 20), app.debugDescription)
        let limit = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "browsing limit for classified listings")).firstMatch
        for _ in 0..<3 where !limit.exists { app.swipeUp() }
        XCTAssertTrue(limit.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(app.buttons["Search more"].exists)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testPartialPageAtCeilingIsARealEnd() {
        let app = open("browse-paging-partial-ceiling")
        XCTAssertTrue(app.staticTexts["Fixture page 0"].waitForExistence(timeout: 20), app.debugDescription)
        let end = app.staticTexts["End of unseen listings, in the order they were added to Nuke. Pull down to refresh."]
        for _ in 0..<3 where !end.exists { app.swipeUp() }
        XCTAssertTrue(end.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "browsing limit for classified listings")).firstMatch.exists)
    }

    func testEmptyPartialFeedKeepsFailureAndLimitVisible() {
        let app = open("browse-paging-live-failed-ceiling")
        XCTAssertTrue(app.staticTexts["Some cars couldn't load"].waitForExistence(timeout: 20), app.debugDescription)
        let limit = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "browsing limit for classified listings")).firstMatch
        XCTAssertTrue(limit.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(app.buttons["Search more"].exists)
    }

    func testAuctionPriceOpensItsEvidenceAndReturns() {
        let app = open("social-browse")
        let price = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Current bid")).firstMatch
        XCTAssertTrue(price.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(price.isHittable); price.tap()
        XCTAssertTrue(app.navigationBars["Price details"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["No fresh projection was returned for this lot"].exists, app.debugDescription)
        XCTAssertFalse(app.navigationBars["Why this range"].exists)
        XCTAssertFalse(app.staticTexts["A projection from comparable finished lots. It is not a guarantee."].exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Fixture Coupe"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testComparableReadFailureIsRetryableAndNotReportedAsNoRecords() {
        let app = open("social-browse", analogs: "failure")
        let price = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Current bid")).firstMatch
        XCTAssertTrue(price.waitForExistence(timeout: 20), app.debugDescription); price.tap()
        XCTAssertTrue(app.staticTexts["Couldn't load price context."].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(app.staticTexts["comparable-read-failure"].label, "No network connection.")
        XCTAssertFalse(app.staticTexts["No comparable lots were returned for this one."].exists)
        let retry = app.buttons["Retry price context"]
        for _ in 0..<3 where !retry.isHittable { app.swipeUp() }
        XCTAssertTrue(retry.isHittable, app.debugDescription); retry.tap()
        XCTAssertTrue(app.staticTexts["No comparable lots were returned for this one."].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testBrowseSearchesPastPagesWithoutDisplayableCars() {
        let app = open("browse-paging-empty")
        XCTAssertTrue(app.staticTexts["Fixture page 80"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(app.staticTexts["No cars to show yet"].exists)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testSparseResultsOfferAnotherBoundedSearch() {
        let app = open("browse-paging-deep")
        XCTAssertTrue(app.staticTexts["More listings to check"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(app.staticTexts["No cars to show yet"].exists)
        app.buttons["Search more"].tap()
        XCTAssertTrue(app.staticTexts["Fixture page 240"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testExistingCardsOfferAnotherBoundedSearch() {
        let app = open("browse-paging-deep-visible")
        XCTAssertTrue(app.staticTexts["Fixture page 0"].waitForExistence(timeout: 20), app.debugDescription)
        let more = app.buttons["Search more"]
        XCTAssertTrue(more.waitForExistence(timeout: 15), app.debugDescription)
        for _ in 0..<4 {
            // The bottom search toolbar can finish appearing after the card.
            // Keep the actual button above it, even if an early hit test says yes.
            let toolbar = app.toolbars.firstMatch
            let clearOfToolbar = !toolbar.exists || more.frame.maxY < toolbar.frame.minY
            if clearOfToolbar && waitForHittable(more, timeout: 1) { break }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(waitForHittable(more), app.debugDescription); more.tap()
        XCTAssertTrue(app.staticTexts["Fixture page 240"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testEmptyFeedCanRetryAFailedLaterPage() {
        let app = open("browse-paging-fail-more")
        XCTAssertTrue(app.staticTexts["Couldn't load more cars"].waitForExistence(timeout: 20), app.debugDescription)
        app.buttons["Try again"].tap()
        XCTAssertTrue(app.staticTexts["Fixture page 80"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testCachedAuctionsContinueWhenClassifiedPageFails() {
        let app = open("browse-paging-auction-failure")
        XCTAssertTrue(app.staticTexts["Fixture auction 0"].waitForExistence(timeout: 20), app.debugDescription)
        let later = app.staticTexts["Fixture auction 40"]
        for _ in 0..<4 where !later.exists { app.swipeUp() }
        XCTAssertTrue(later.waitForExistence(timeout: 15), app.debugDescription)
        let retry = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Couldn't load more classified listings")).firstMatch
        for _ in 0..<3 where !retry.exists { app.swipeUp() }
        XCTAssertTrue(retry.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testEmptyPartialFeedCanContinueLookingForClassifieds() {
        let app = open("browse-paging-live-failed-deep")
        XCTAssertTrue(app.staticTexts["Some cars couldn't load"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Auction listings couldn't load.")).firstMatch.exists)
        let more = app.buttons["Search more"]
        XCTAssertTrue(more.exists, app.debugDescription); more.tap()
        XCTAssertTrue(app.staticTexts["Fixture page 240"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Auction listings couldn't load."].exists)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testEmptyPartialFeedCanRetryAFailedClassifiedPage() {
        let app = open("browse-paging-live-failed-more")
        XCTAssertTrue(app.staticTexts["Some cars couldn't load"].waitForExistence(timeout: 20), app.debugDescription)
        let retry = app.buttons["Retry more"]
        XCTAssertTrue(retry.exists, app.debugDescription); retry.tap()
        XCTAssertTrue(app.staticTexts["Fixture page 80"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testClosingRefreshKeepsMissingLotRecoverableAndRestoresIt() {
        let app = open("browse-closing-refresh")
        let closing = app.staticTexts["Fixture closing"]
        XCTAssertTrue(closing.waitForExistence(timeout: 20), app.debugDescription)
        let unavailable = app.staticTexts["Status unavailable"]
        XCTAssertTrue(unavailable.waitForExistence(timeout: 45), app.debugDescription)
        XCTAssertTrue(closing.exists, app.debugDescription)
        let recorded = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Bid on record")).firstMatch
        XCTAssertTrue(recorded.exists, app.debugDescription)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Bid on record")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Fixture extended"].exists, app.debugDescription)
        XCTAssertTrue(unavailable.waitForNonExistence(timeout: 35), app.debugDescription)
        XCTAssertTrue(closing.exists, app.debugDescription)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testClockDoesNotClaimClosureAtTheRecordedEnd() {
        let app = open("browse-closing-refresh")
        let clock = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Time left")).firstMatch
        XCTAssertTrue(clock.waitForExistence(timeout: 20), app.debugDescription); clock.tap()
        XCTAssertTrue(app.navigationBars["Auction clock"].waitForExistence(timeout: 10), app.debugDescription)
        let closing = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@ AND label CONTAINS[c] %@", "remaining", "closing")).firstMatch
        XCTAssertTrue(closing.waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testOpenClockReflectsAnExtendedAuction() {
        let app = open("browse-clock-extended")
        let clock = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Time left")).firstMatch
        XCTAssertTrue(clock.waitForExistence(timeout: 20), app.debugDescription); clock.tap()
        XCTAssertTrue(app.navigationBars["Auction clock"].waitForExistence(timeout: 10), app.debugDescription)
        let closing = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@ AND label CONTAINS[c] %@", "remaining", "closing")).firstMatch
        XCTAssertTrue(closing.waitForExistence(timeout: 25), app.debugDescription)
        let resumed = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@ AND label CONTAINS %@", "remaining", "1m")).firstMatch
        XCTAssertTrue(resumed.waitForExistence(timeout: 35), app.debugDescription)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testOpenClockRecoversAfterMissingBoardThenExtension() {
        let app = open("browse-clock-missing-then-extended")
        let clock = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Time left")).firstMatch
        XCTAssertTrue(clock.waitForExistence(timeout: 20), app.debugDescription); clock.tap()
        XCTAssertTrue(app.navigationBars["Auction clock"].waitForExistence(timeout: 10), app.debugDescription)
        let unavailable = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "status unavailable")).firstMatch
        // "Status unavailable" lasts only one board re-read (about 20 s). On a slow CI simulator a single
        // accessibility query can stall longer than that (PR #5102, run 49830650457: 27 s), and the sheet is then
        // only seen recovered. If the text was missed, the fixture's marker must show that the clock sheet did
        // show "Status unavailable" (it latches when that header appears).
        if !unavailable.waitForExistence(timeout: 40) {
            XCTAssertEqual(app.descendants(matching: .any)["fixture.clock-unavailable"].label, "clock unavailable shown", app.debugDescription)
        }
        let resumed = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@ AND label CONTAINS %@", "remaining", "1m")).firstMatch
        XCTAssertTrue(resumed.waitForExistence(timeout: 35), app.debugDescription)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testOpenPriceDetailsReflectMissingBoardThenRecovery() {
        let app = open("browse-clock-missing-then-extended")
        let price = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Current bid")).firstMatch
        XCTAssertTrue(price.waitForExistence(timeout: 20), app.debugDescription); price.tap()
        XCTAssertTrue(app.navigationBars["Price details"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Auction status unavailable"].waitForExistence(timeout: 40), app.debugDescription)
        XCTAssertTrue(app.staticTexts["No fresh projection was returned for this lot"].waitForExistence(timeout: 35), app.debugDescription)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testBidAgeAdvancesWhileTheCardStaysOnScreen() {
        let app = open("browse-clock-freshness")
        let bid = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Bid on record")).firstMatch
        XCTAssertTrue(bid.waitForExistence(timeout: 20), app.debugDescription)
        let initial = bid.label
        let aged = NSPredicate(format: "label CONTAINS %@ AND label != %@", "Bid on record", initial)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: aged, object: bid)], timeout: 70), .completed,
                       app.debugDescription)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testCountdownChangesToSecondTicksAtTheHourBoundary() {
        let app = open("browse-clock-boundary")
        let clock = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Time left")).firstMatch
        XCTAssertTrue(clock.waitForExistence(timeout: 20), app.debugDescription)
        let seconds = NSPredicate(format: "value MATCHES %@", "59:[0-9]{2}")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: seconds, object: clock)], timeout: 20), .completed,
                       app.debugDescription)
        let first = clock.value as? String ?? ""
        let changed = NSPredicate(format: "value != %@ AND value MATCHES %@", first, "59:[0-9]{2}")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: changed, object: clock)], timeout: 5), .completed,
                       app.debugDescription)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }
}
