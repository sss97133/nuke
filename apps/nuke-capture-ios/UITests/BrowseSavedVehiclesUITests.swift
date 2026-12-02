import XCTest

final class BrowseSavedVehiclesUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func openCard(_ persona: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", persona]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_FIXTURE_SCENARIO": "saved-vehicles"]
        app.launch()
        let save = app.buttons["Save to collection"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 20))
        for _ in 0..<4 where !save.isHittable { app.swipeUp() }
        XCTAssertTrue(save.isHittable)
        save.tap()
        return app
    }

    func testUnconfirmedSaveRetriesIntoOneVehicleAndCanBeRemoved() {
        let app = openCard("client")
        let retry = app.buttons["Retry save"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["View saved vehicles"].exists)
        retry.tap()
        let view = app.buttons["View saved vehicles"]
        XCTAssertTrue(view.waitForExistence(timeout: 10))
        view.tap()
        let vehicle = app.buttons["saved.vehicle.00000000-0000-4000-8000-00000000c001"]
        XCTAssertTrue(vehicle.waitForExistence(timeout: 10))
        XCTAssertTrue(vehicle.label.contains("Fixture Coupe"))
        vehicle.press(forDuration: 1.2)
        app.buttons["Remove from saved vehicles"].tap()
        XCTAssertTrue(app.staticTexts["No saved vehicles"].waitForExistence(timeout: 10))
        XCTAssertFalse(vehicle.exists)
        app.navigationBars["Saved vehicles"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["Save to collection"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["View saved vehicles"].exists)
    }

    func testPushedVehicleInCalendarSheetPresentsSave() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "app", "NUKE_DEBUG_DESTINATION": "auctions",
                                 "NUKE_FIXTURE_SCENARIO": "saved-vehicles"]
        app.launch()
        func tap(_ button: XCUIElement) {
            for _ in 0..<5 {
                if button.waitForExistence(timeout: 2), button.isHittable { break }
                app.swipeUp()
            }
            XCTAssertTrue(button.isHittable, app.debugDescription)
            button.tap()
        }
        tap(app.buttons["Calendar"].firstMatch)
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Fixture sale")).firstMatch)
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "1973 Fixture Coupe")).firstMatch)
        tap(app.navigationBars.buttons["Save to collection"].firstMatch)
        XCTAssertTrue(app.buttons["Sign in to save"].waitForExistence(timeout: 10))
    }

    func testSignedOutSaveOffersSignInForThisVehicle() {
        let app = openCard("visitor")
        XCTAssertTrue(app.buttons["Sign in to save"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["View saved vehicles"].exists)
        app.buttons["Done"].tap()
        let log = app.descendants(matching: .any)["fixture.writes"]
        XCTAssertTrue(log.waitForExistence(timeout: 5))
        XCTAssertEqual(log.label, "no writes")
    }
}
