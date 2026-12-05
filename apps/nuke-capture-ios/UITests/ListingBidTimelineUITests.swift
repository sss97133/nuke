import XCTest

final class ListingBidTimelineUITests: XCTestCase {
    private func assertSourceControl(_ app: XCUIApplication) {
        // SwiftUI exposes Link as a link on some iOS versions and a button on others.
        let source = app.descendants(matching: .any)["listing-bid-source"].firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue([XCUIElement.ElementType.link, .button].contains(source.elementType), app.debugDescription)
        XCTAssertTrue(source.isHittable, app.debugDescription)
    }

    private func open(_ mode: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor",
                               "-explore.tuning.v1", "reset", "-explore.preferences.v1", "reset",
                               "-explore.signals.upload", "NO"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_FIXTURE_SCENARIO": "social-browse",
                                 "NUKE_FIXTURE_BID_TIMELINE": mode]
        app.launch()
        let comments = app.buttons["Comments"].firstMatch
        XCTAssertTrue(comments.waitForExistence(timeout: 20), app.debugDescription)
        waitForHittable(comments); comments.tap()
        waitForForegroundAndElement(app, app.navigationBars["Discussion"], retap: comments)
        return app
    }

    func testRealRecordMarksSelectTheirSourceAndQualifyCoverage() {
        let app = open("present")
        XCTAssertTrue(app.staticTexts["2 linked of 3 · partial capture"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Currency unknown"].exists)
        let first = app.buttons["listing-bid-00000000-0000-4000-8000-00000000b301"]
        XCTAssertTrue(first.waitForExistence(timeout: 5), app.debugDescription); first.tap()
        XCTAssertTrue(app.staticTexts["2,500"].exists, app.debugDescription)
        assertSourceControl(app)
        XCTAssertFalse(app.buttons["listing-bid-00000000-0000-4000-8000-00000000b302"].exists)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testWrongVehicleReceiptDoesNotRenderPoints() {
        let app = open("wrong-vehicle")
        XCTAssertTrue(app.staticTexts["Couldn't load this listing's retained bids."].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.buttons["listing-bid-00000000-0000-4000-8000-00000000b301"].exists)
    }

    func testRecordedCurrencyIsQualifiedAsTheCurrentLotClaim() {
        let app = open("currency")
        XCTAssertTrue(app.staticTexts["USD · current listing claim"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["USD 3,500"].exists, app.debugDescription)
    }

    func testManyBidsStartAtTheSelectedLatestPoint() {
        let app = open("many")
        let latest = app.buttons["listing-bid-00000000-0000-4000-8000-00000000b312"]
        XCTAssertTrue(latest.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(latest.isHittable, app.debugDescription)
        XCTAssertTrue(app.staticTexts["1,800"].exists, app.debugDescription)
        assertSourceControl(app)
    }
}
