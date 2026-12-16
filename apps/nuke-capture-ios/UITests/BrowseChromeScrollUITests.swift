import XCTest

/// Browse rolls Explore's top bar and the tab bar away while scrolling down the cards and brings them back on the
/// way up (ExploreChromeScroll). Read-only local fixtures.
final class BrowseChromeScrollUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false; XCUIDevice.shared.orientation = .portrait }

    func testBarsRollAwayOnScrollDownAndReturnOnScrollUp() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor",
                               "-explore.tuning.v1", "reset", "-explore.preferences.v1", "reset",
                               "-explore.signals.upload", "NO"]
        // "app" roots on the tab view directly: a fresh simulator would otherwise open on Welcome.
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "app", "NUKE_DEBUG_EXPLORE_MODE": "feed",
                                 "NUKE_FIXTURE_SCENARIO": "browse-paging"]
        app.launch()
        waitForForeground(app)
        XCTAssertTrue(app.staticTexts["Fixture page 0"].waitForExistence(timeout: 20), app.debugDescription)

        let sections = app.buttons["explore.sections"]
        let tab = app.tabBars.buttons["Explore"]
        XCTAssertTrue(sections.waitForExistence(timeout: 5) && sections.isHittable, app.debugDescription)
        XCTAssertTrue(tab.exists && tab.isHittable, app.debugDescription)
        shot(app, "1-top")

        // Both fixture cards should be present before moving. Drag in the gutter, clear of the
        // photo pager, and hold before lifting so the short feed cannot coast into the bottom.
        let later = app.staticTexts["Fixture page 80"]
        XCTAssertTrue(later.waitForExistence(timeout: 15), app.debugDescription)
        let initialY = later.frame.minY
        let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.65))
        let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.41))
        lower.press(forDuration: 0.05, thenDragTo: upper, withVelocity: .slow, thenHoldForDuration: 0.5)
        let scrolledY = later.frame.minY
        XCTAssertLessThan(scrolledY, initialY - 60, "Browse did not scroll past the top band")
        // A slow CI simulator can drop the held drag's scroll from the bars' reading. If the top bar is still
        // shown, drag down once more from the same gutter and apply the same assertion; the bar must still roll away.
        let hidAfterFirstDrag = waitUntil { !(sections.exists && sections.isHittable) }
        if !hidAfterFirstDrag {
            lower.press(forDuration: 0.05, thenDragTo: upper, withVelocity: .slow, thenHoldForDuration: 0.5)
        }
        XCTAssertTrue(waitUntil { !(sections.exists && sections.isHittable) }, "top bar stayed after scrolling down")
        XCTAssertTrue(waitUntil { !(tab.exists && tab.isHittable) }, "tab bar stayed after scrolling down")
        shot(app, "2-scrolled-down")

        app.swipeDown()
        XCTAssertTrue(waitUntil { later.frame.minY > scrolledY }, "Browse did not move back up")
        XCTAssertTrue(waitUntil { sections.exists && sections.isHittable }, "top bar did not come back on scroll up")
        XCTAssertTrue(waitUntil { tab.exists && tab.isHittable }, "tab bar did not come back on scroll up")
        shot(app, "3-scrolled-up")
    }

    private func waitUntil(_ timeout: TimeInterval = 3, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return condition()
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
}
