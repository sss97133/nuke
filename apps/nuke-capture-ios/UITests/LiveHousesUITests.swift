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

    /// Both kinds of lot open the vehicle screen. The fixture has no vehicle behind either id, so what the screen
    /// then reads is not tested here.
    func testLotsFromEitherSourceOpenTheVehicleScreen() {
        for (house, bid) in [("other", "£41,500"), ("bat", "$8,919")] {
            let app = launch("live")
            XCTAssertTrue(text(app, "7 open lots").waitForExistence(timeout: 30), app.debugDescription)
            for _ in 0..<6 where !text(app, bid).isHittable { app.swipeUp() }
            let board = app.navigationBars["Auctions"].firstMatch
            XCTAssertTrue(board.exists)
            text(app, bid).tap()
            XCTAssertTrue(board.waitForNonExistence(timeout: 10), app.debugDescription)
            XCTAssertTrue(app.navigationBars.buttons["Auctions"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
            sleep(3)
            shot("opened-\(house)")
            app.navigationBars.buttons["Auctions"].firstMatch.tap()
            XCTAssertTrue(board.waitForExistence(timeout: 10))
            XCTAssertTrue(text(app, bid).waitForExistence(timeout: 8))
        }
    }

    func testALotWithoutAVehicleIdOpensNothing() {
        let app = launch("live", ["NUKE_FIXTURE_HOUSES": "bad-id"])
        XCTAssertTrue(text(app, "7 open lots").waitForExistence(timeout: 30), app.debugDescription)
        app.swipeUp()
        XCTAssertTrue(text(app, "£41,500").waitForExistence(timeout: 5), app.debugDescription)
        shot("no-vehicle-id")
        text(app, "£41,500").tap()
        let board = app.navigationBars["Auctions"].firstMatch
        XCTAssertFalse(board.waitForNonExistence(timeout: 3), "Malformed lot must leave the board in place")
        XCTAssertTrue(text(app, "£41,500").isHittable)
        app.swipeDown()
        XCTAssertTrue(text(app, "7 open lots").waitForExistence(timeout: 5))
    }

    func testBringATrailerShowsBeforeASlowSecondRead() {
        let app = launch("live", ["NUKE_FIXTURE_HOUSES": "slow"])
        // The first board stands alone for twenty seconds, so one slow look at the screen on CI cannot miss it.
        XCTAssertTrue(text(app, "3 open lots").waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(text(app, "7 open lots").waitForExistence(timeout: 40), app.debugDescription)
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
        let bid = text(app, "£41,500")
        let middle = app.windows.firstMatch.frame.insetBy(dx: 0, dy: 160)
        func onScreen() -> Bool { bid.exists && middle.contains(CGPoint(x: bid.frame.midX, y: bid.frame.midY)) }
        for _ in 0..<24 where !onScreen() {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
        }
        XCTAssertTrue(onScreen(), app.debugDescription)
        shot("two-houses-feed")
    }

    func testMapCountsTheOtherHousesLots() {
        let app = launch("live")
        XCTAssertTrue(text(app, "7 open lots").waitForExistence(timeout: 30), app.debugDescription)
        text(app, "Browse live auctions by make").tap()
        let jaguar = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH[c] %@", "Jaguar, 1 lots")).firstMatch
        XCTAssertTrue(jaguar.waitForExistence(timeout: 8), app.debugDescription)
        shot("two-houses-map")
    }
}
