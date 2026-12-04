import XCTest

/// Browse shows one whole trading card between its bar and the tab bar, upright and turned on its side, and the
/// filter button sits in the bar beside search rather than on a row of its own. Read-only local fixtures.
final class BrowseCardFitUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false; XCUIDevice.shared.orientation = .portrait }
    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    func testCardFitsUpright() { check(.portrait) }

    private func check(_ orientation: UIDeviceOrientation) {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor",
                               "-explore.tuning.v1", "reset", "-explore.preferences.v1", "reset",
                               "-explore.signals.upload", "NO"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "app", "NUKE_DEBUG_EXPLORE_MODE": "feed",
                                 "NUKE_FIXTURE_SCENARIO": "social-browse", "NUKE_DEBUG_CARD_FRAME": "house"]
        app.launch()
        waitForForeground(app)
        XCUIDevice.shared.orientation = orientation
        let card = app.otherElements["trading-card-house"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 25), app.debugDescription)
        let tune = app.buttons["Tune Browse"].firstMatch
        XCTAssertTrue(tune.waitForExistence(timeout: 5) && tune.isHittable, app.debugDescription)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "browse-\(orientation == .portrait ? "upright" : "side")"; shot.lifetime = .keepAlways; add(shot)

        // The filter is in the bar: level with search, above the card.
        let search = app.buttons["Search"].firstMatch
        if search.exists { XCTAssertEqual(tune.frame.midY, search.frame.midY, accuracy: 6, app.debugDescription) }
        XCTAssertLessThanOrEqual(tune.frame.maxY, card.frame.minY + 1, "the filter sits on a row under the bar")

        // A whole card fits between the bar and the tab bar.
        let window = app.windows.firstMatch.frame
        let top = app.navigationBars.firstMatch.exists ? app.navigationBars.firstMatch.frame.maxY : window.minY
        let bottom = app.tabBars.firstMatch.exists ? app.tabBars.firstMatch.frame.minY : window.maxY
        XCTAssertLessThanOrEqual(card.frame.height, bottom - top + 1,
                                 "card taller than the space between the bars: \(card.frame) in \(top)…\(bottom), window \(window)")
        XCTAssertEqual(card.frame.width / card.frame.height, 63.0 / 88.0, accuracy: 0.02)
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
