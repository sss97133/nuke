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

    /// A short drag inside the pane: a swipe flings the overview past whole cards.
    private func nudge(_ pane: XCUIElement, up: Bool = true) {
        let from = pane.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.8 : 0.35))
        let to = pane.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.35 : 0.8))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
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
        for id in ["timeline", "organizations", "ownership", "contribution"] {
            XCTAssertTrue(app.buttons["vehicle-data-edge.\(id)"].waitForExistence(timeout: 10), "edge tile \(id): \(app.debugDescription)")
        }
        for _ in 0..<6 where !(contribution.isHittable && contribution.frame.maxY < pane.frame.maxY) { nudge(pane) }
        XCTAssertTrue(contribution.isHittable, app.debugDescription)
        shot("data-pane-edges")

        let sellers = app.staticTexts["Who sells cars like it"].firstMatch
        for _ in 0..<10 where !(sellers.exists && sellers.frame.maxY < pane.frame.maxY) { nudge(pane) }
        XCTAssertTrue(sellers.exists, app.debugDescription)
        XCTAssertTrue(any(app, "vehicle-data-coverage").exists)
        shot("data-pane-cohort")

        for _ in 0..<10 where !(contribution.isHittable && contribution.frame.minY > pane.frame.minY + 44) { nudge(pane, up: false) }
        contribution.tap()
        let title = app.staticTexts["vehicle-data-pane.title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertTrue(waitUntil { title.label == "Ownership and contribution" }, "pane title: \(title.label)")
        XCTAssertTrue(any(app, "vehicle-data-ownership").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(any(app, "vehicle-data-contribution").exists)
        XCTAssertTrue(app.staticTexts["Owners are counted, never named."].exists)
        XCTAssertTrue(app.staticTexts["50 people · 116 comments"].exists, app.debugDescription)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'fixture_'")).count, 0,
                       "commenters are counted, never named")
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
