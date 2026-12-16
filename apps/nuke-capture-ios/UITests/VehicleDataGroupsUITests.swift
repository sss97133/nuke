import XCTest

/// The split's data side draws the Postgres groups behind the car (vehicle_graph_edges, cohort_sellers,
/// vehicle_cohort_field_coverage) and opens a group as a page in the pane, never a sheet. Read-only local
/// fixtures. Needs a regular-width scene: a large phone turned on its side (the iPhone Pro Max class).
final class VehicleDataGroupsUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false; XCUIDevice.shared.orientation = .portrait }
    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name; a.lifetime = .keepAlways; add(a)
    }

    func testGroupsDrawAndOpenInThePane() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor"]
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "navigation-garage",
                                 "NUKE_DEBUG_VEHICLE_ID": "00000000-0000-4000-8000-00000000c001",
                                 "NUKE_DEBUG_ORIENTATION": "landscape"]
        app.launch()
        waitForForeground(app)
        let pane = any(app, "vehicle-data-pane")
        guard pane.waitForExistence(timeout: 25) else {
            throw XCTSkip("no regular-width split on this device in landscape (needs a Pro Max class phone or iPad)")
        }

        let keys = any(app, "vehicle-data-keys")
        XCTAssertTrue(keys.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Bring a Trailer"].firstMatch.exists, "the keys strip's legend names the source")
        shot("data-pane-keys")

        let contribution = app.buttons["vehicle-data-edge.contribution"].firstMatch
        let ownership = app.buttons["vehicle-data-edge.ownership"].firstMatch
        for _ in 0..<4 where !(contribution.exists && contribution.isHittable) { pane.swipeUp() }
        XCTAssertTrue(contribution.isHittable, app.debugDescription)
        XCTAssertTrue(ownership.exists, "ownership is its own tile, beside contribution")
        shot("data-pane-edges")

        for _ in 0..<6 where !any(app, "vehicle-data-sellers").exists { pane.swipeUp() }
        XCTAssertTrue(any(app, "vehicle-data-sellers").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(any(app, "vehicle-data-coverage").exists)
        shot("data-pane-cohort")

        for _ in 0..<4 where !(contribution.exists && contribution.isHittable) { pane.swipeDown() }
        contribution.tap()
        let title = app.staticTexts["vehicle-data-pane.title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertTrue(waitUntil { title.label == "Ownership and contribution" }, "pane title: \(title.label)")
        XCTAssertTrue(any(app, "vehicle-data-ownership").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(any(app, "vehicle-data-contribution").exists)
        XCTAssertTrue(app.staticTexts["Owners are counted, never named."].exists)
        XCTAssertEqual(app.sheets.count, 0, "a group opens in the pane, not a sheet")
        shot("data-pane-people")
    }

    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return condition()
    }
}
