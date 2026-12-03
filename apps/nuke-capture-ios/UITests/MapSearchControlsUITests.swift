import XCTest

final class MapSearchControlsUITests: XCTestCase {
    func testMapSwitcherOpensEveryExploreDestination() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_DEBUG_EXPLORE_MODE": "map"]
        app.launch()
        let switcher = app.buttons["explore.map.sections"]
        waitForForegroundAndElement(app, switcher)
        for title in ["Browse", "Trends", "Auctions", "For sale"] {
            switcher.tap()
            let selected = app.buttons["Map"].firstMatch
            XCTAssertTrue(selected.isSelected)
            app.buttons[title].firstMatch.tap()
            let picker = app.segmentedControls.firstMatch
            XCTAssertTrue(picker.waitForExistence(timeout: 8))
            XCTAssertTrue(picker.buttons[title].isSelected)
            picker.buttons["Map"].tap()
            XCTAssertTrue(switcher.waitForExistence(timeout: 8))
        }
    }

    func testZIPSelectionKeepsDateControlsAndPhotoMatchesAvailable() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_DEBUG_EXPLORE_MODE": "map",
                                 "NUKE_FIXTURE_SCENARIO": "zip-search-controls"]
        app.launch()
        waitForForegroundAndElement(app, app.buttons["explore.map.sections"])
        let field = openMapSearch(app)
        field.typeText("89005\n")
        let scope = app.buttons["explore.map.scope"]
        XCTAssertTrue(scope.waitForExistence(timeout: 10))
        XCTAssertTrue(scope.label.contains("ZIP 89005"), scope.label)
        app.buttons["explore.map.filters"].tap()
        let dates = app.buttons["Last 7 days"].firstMatch
        XCTAssertTrue(dates.isEnabled)
        dates.tap()
        XCTAssertTrue(app.navigationBars["Auction dates"].waitForExistence(timeout: 8))
        app.buttons["Cancel"].tap()

        openMapSearch(app)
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
        app.buttons["explore.search.zipMap"].tap()
        XCTAssertTrue(scope.waitForExistence(timeout: 8))
        XCTAssertTrue(scope.label.contains("ZIP 89005"), scope.label)
        app.buttons["Search results"].tap()
        XCTAssertTrue(photoMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["All recorded dates"].exists)
        XCTAssertEqual(openMapSearch(app).value as? String, "1984 K10")
    }
    func testAreaReadAndLaterPageCanRetryWithoutLosingMatchingCards() {
        let app = openAreaReport("zip-area-retry")
        let retry = app.buttons["Try again"]
        XCTAssertTrue(retry.waitForExistence(timeout: 12), app.debugDescription)
        retry.tap()
        let truck = app.buttons["map.report.vehicle.00000000-0000-4000-8000-000000000101"]
        XCTAssertTrue(truck.waitForExistence(timeout: 10))
        XCTAssertTrue(truck.label.contains("Auction close"))
        app.buttons["More vehicles"].tap()
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        XCTAssertTrue(truck.isHittable)
        retry.tap()
        let bronco = app.buttons["map.report.vehicle.00000000-0000-4000-8000-000000000102"]
        XCTAssertTrue(bronco.waitForExistence(timeout: 10))
        app.buttons["map.report.make"].tap()
        app.buttons["Ford"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No matching auction closes in this window."].waitForExistence(timeout: 10))
        XCTAssertFalse(truck.exists)
        XCTAssertFalse(bronco.exists)
        XCTAssertTrue(app.buttons["map.report.make"].label.contains("Ford"))
        app.navigationBars["ZIP 89005"].buttons["Done"].tap()
        XCTAssertTrue(app.buttons["explore.map.scope"].label.contains("0 vehicles"))
    }

    func testEmptyAuctionWindowCanOpenAllDatesAndAreaActivity() {
        let app = openAreaReport("zip-area-empty")
        XCTAssertTrue(app.staticTexts["No matching auction closes in this window."].waitForExistence(timeout: 10))
        app.buttons["Show all recorded dates"].tap()
        let photo = app.buttons["map.report.vehicle.00000000-0000-4000-8000-000000000103"]
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        XCTAssertTrue(photo.label.contains("Located by photos"))
        XCTAssertFalse(photo.label.contains("Auction close"))
        app.buttons["Area activity"].tap()
        XCTAssertTrue(app.navigationBars["Area activity"].waitForExistence(timeout: 8))
        app.navigationBars["Area activity"].buttons["BackButton"].tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        app.buttons["map.report.dates"].tap()
        app.buttons["Last 7 days"].tap()
        XCTAssertTrue(app.staticTexts["No matching auction closes in this window."].waitForExistence(timeout: 10))
    }

    private func openAreaReport(_ scenario: String) -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_DEBUG_EXPLORE_MODE": "map",
                                 "NUKE_FIXTURE_SCENARIO": scenario]
        app.launch()
        waitForForegroundAndElement(app, app.buttons["explore.map.sections"])
        openMapSearch(app).typeText("89005\n")
        let scope = app.buttons["explore.map.scope"]
        XCTAssertTrue(scope.waitForExistence(timeout: 10))
        scope.tap()
        XCTAssertTrue(app.navigationBars["ZIP 89005"].waitForExistence(timeout: 10))
        return app
    }

    @discardableResult
    private func openMapSearch(_ app: XCUIApplication) -> XCUIElement {
        let field = app.searchFields.firstMatch
        if !field.exists {
            let entry = app.buttons["Search"].firstMatch
            XCTAssertTrue(entry.waitForExistence(timeout: 10), app.debugDescription)
            entry.tap()
        }
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        return field
    }

}
