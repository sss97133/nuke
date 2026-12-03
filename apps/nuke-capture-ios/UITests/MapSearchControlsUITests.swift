import XCTest

final class MapSearchControlsUITests: XCTestCase {
    func testZIPSelectionKeepsDateControlsAndPhotoMatchesAvailable() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_DEBUG_EXPLORE_MODE": "map",
                                 "NUKE_FIXTURE_SCENARIO": "zip-search-controls"]
        app.launch()
        let field = app.searchFields.firstMatch
        waitForForegroundAndElement(app, field)
        field.tap()
        field.typeText("89005\n")
        XCTAssertTrue(app.staticTexts["ZIP 89005"].waitForExistence(timeout: 10))
        let dates = app.buttons["Last 7 days"].firstMatch
        XCTAssertTrue(dates.isEnabled)
        dates.tap()
        XCTAssertTrue(app.navigationBars["Auction dates"].waitForExistence(timeout: 8))
        app.buttons["Cancel"].tap()

        field.tap()
        field.buttons.firstMatch.tap()
        field.typeText("1984 K10\n")
        let photoMatch = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@",
                                                          "K10 Scottsdale", "Located by photos")).firstMatch
        XCTAssertTrue(photoMatch.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["No matching auction close in this window."].exists)
        XCTAssertTrue(app.staticTexts["Also recorded in ZIP 89005"].exists)
        app.buttons["All recorded dates in ZIP 89005"].tap()
        XCTAssertTrue(app.staticTexts["All recorded dates"].waitForExistence(timeout: 10))
        XCTAssertTrue(photoMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Also recorded in ZIP 89005"].exists)
    }
}
