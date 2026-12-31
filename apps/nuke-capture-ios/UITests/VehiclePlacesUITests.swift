import XCTest

/// The car page's before and after, against the fixture backend (PlaceFixtures).
final class VehiclePlacesUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func keep(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }
    private func text(_ words: String, _ app: XCUIApplication) -> XCUIElement { app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", words)).firstMatch }
    private func reach(_ element: XCUIElement, _ app: XCUIApplication) {
        for _ in 0..<24 where !(element.exists && element.isHittable && element.frame.maxY < app.frame.maxY - 90) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(waitForHittable(element), app.debugDescription)
    }

    /// The two frames say what they show and when; one tap opens both to swipe between; a place without a new part says so.
    func testBeforeAndAfterOnTheCarsPage() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES"]
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "navigation-garage", "NUKE_FIXTURE_PLACES": "1",
                                 "NUKE_DEBUG_VEHICLE_ID": "00000000-0000-4000-8000-00000000c001"]
        app.launch(); waitForForeground(app)
        let before = app.buttons["vehicle.place.exterior.rocker.driver.before"], after = app.buttons["vehicle.place.exterior.rocker.driver.after"]
        reach(after, app); keep("Before and after", app)
        XCTAssertEqual(before.label, "Rocker panel, driver side, before, Rust-through, Jul 18, 2021")
        XCTAssertEqual(after.label, "Rocker panel, driver side, after, Body panel replaced, Jul 23, 2021")
        XCTAssertLessThan(before.frame.maxX, after.frame.minX, "the two stand side by side")
        XCTAssertEqual(before.frame.minY, after.frame.minY, accuracy: 1)

        after.tap()
        XCTAssertTrue(text("July 23, 2021", app).waitForExistence(timeout: 10), app.debugDescription); keep("After, whole", app)
        app.swipeRight()
        XCTAssertTrue(text("July 18, 2021", app).waitForExistence(timeout: 10), app.debugDescription); keep("Before, one swipe away", app)
        app.buttons["Close"].firstMatch.tap()

        let floor = app.buttons["vehicle.place.interior.floor.driver"]
        reach(floor, app); keep("Seen again, and not seen replaced", app)
        XCTAssertTrue(text("Rust-through seen again May 3, 2024", app).exists, app.debugDescription)
        XCTAssertTrue(floor.label.contains("Rust-through, last seen Jul 18, 2021") && floor.label.contains("Not seen replaced"), floor.label)
        floor.tap()
        XCTAssertTrue(text("July 18, 2021", app).waitForExistence(timeout: 10), app.debugDescription)
        // From a photograph to its analysis, over the page and back on it.
        app.buttons["Analysis"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Done"].firstMatch.waitForExistence(timeout: 15) || app.buttons["Close"].firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        keep("Its analysis", app)
    }
}
