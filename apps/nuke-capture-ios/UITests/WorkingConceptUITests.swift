import XCTest

final class WorkingConceptUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func openProfile(_ scenario: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor"]
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": scenario, "NUKE_DEBUG_VEHICLE_ID": "00000000-0000-4000-8000-00000000c001"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        let link = app.buttons["vehicleWorkingConceptLink"]
        XCTAssertTrue(link.waitForExistence(timeout: 12), app.debugDescription)
        for _ in 0..<8 {
            if link.exists && link.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(link.exists && link.isHittable)
        link.tap()
        XCTAssertTrue(app.navigationBars["Build concept"].waitForExistence(timeout: 8))
        return app
    }

    func testGuestOpensPublishedRevisionAndReturnsToTheSameVehicle() {
        let app = openProfile("working-concept-published")
        let pages = app.descendants(matching: .any)["workingConcept.pages"]
        XCTAssertTrue(pages.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["workingConcept.exterior"].exists)
        XCTAssertTrue(app.staticTexts["Page 1 of 2"].exists)
        app.buttons["Next page"].tap()
        XCTAssertTrue(app.staticTexts["Page 2 of 2"].waitForExistence(timeout: 5))
        pages.pinch(withScale: 1.6, velocity: 1.1)
        app.buttons["workingConcept.details"].tap()
        XCTAssertTrue(app.staticTexts["Fixture grille study"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Compare the two grille profiles."].exists)
        XCTAssertFalse(app.links["Manage working concept"].exists)
        let exterior = app.buttons["workingConcept.exterior"]
        XCTAssertTrue(exterior.waitForExistence(timeout: 8))
        exterior.tap()
        XCTAssertTrue(app.navigationBars["Exterior concept"].waitForExistence(timeout: 8))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["workingConcept.diagram"].exists)
        app.navigationBars["Concept details"].buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Page 2 of 2"].waitForExistence(timeout: 5))
        app.buttons["Previous page"].tap()
        XCTAssertTrue(app.staticTexts["Page 1 of 2"].waitForExistence(timeout: 5))
        app.navigationBars["Build concept"].buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["vehicleWorkingConceptLink"].waitForExistence(timeout: 8))
    }

    func testTextOnlyRevisionOpensItsAccessibleBrief() {
        let app = openProfile("working-concept-text")
        XCTAssertTrue(app.staticTexts["Compare the two grille profiles."].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["workingConcept.details"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["workingConcept.pages"].exists)
    }

    func testGuestCannotReadRevisionWithdrawnSinceCardLoaded() {
        let app = openProfile("working-concept-withdrawn")
        XCTAssertTrue(app.staticTexts["This revision is no longer public."].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Compare the two grille profiles."].exists)
    }
}
