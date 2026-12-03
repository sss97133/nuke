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
        XCTAssertTrue(app.staticTexts["Fixture grille study"].waitForExistence(timeout: 8))
        let exterior = app.buttons["workingConcept.exterior"]
        XCTAssertTrue(exterior.waitForExistence(timeout: 8))
        exterior.tap()
        XCTAssertTrue(app.navigationBars["Exterior concept"].waitForExistence(timeout: 8))
        app.buttons["Done"].tap()
        app.buttons["workingConcept.pamphlet"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["workingConcept.pages"].waitForExistence(timeout: 8))
        app.navigationBars["Build pamphlet"].buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["workingConcept.diagram"].exists)
        XCTAssertTrue(app.staticTexts["Compare the two grille profiles."].exists)
        XCTAssertFalse(app.links["Manage working concept"].exists)
        app.navigationBars["Build concept"].buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["vehicleWorkingConceptLink"].waitForExistence(timeout: 8))
    }

    func testGuestCannotReadRevisionWithdrawnSinceCardLoaded() {
        let app = openProfile("working-concept-withdrawn")
        XCTAssertTrue(app.staticTexts["This revision is no longer public."].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Compare the two grille profiles."].exists)
    }
}
