import XCTest

/// Browse shows one whole trading card between its bar and the tab bar, upright and turned on its side, and the
/// filter button sits in the bar in the same group as search rather than on a row of its own. Read-only local fixtures.
final class BrowseCardFitUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false; XCUIDevice.shared.orientation = .portrait }
    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    func testCardFitsUpright() { check(landscape: false) }
    func testCardFitsOnItsSide() { check(landscape: true) }

    private func check(landscape: Bool) {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor",
                               "-explore.tuning.v1", "reset", "-explore.preferences.v1", "reset",
                               "-explore.signals.upload", "NO"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "app", "NUKE_DEBUG_EXPLORE_MODE": "feed",
                                 "NUKE_FIXTURE_SCENARIO": "social-browse", "NUKE_DEBUG_CARD_FRAME": "house",
                                 "NUKE_DEBUG_ORIENTATION": landscape ? "landscape" : "portrait"]
        app.launch()
        waitForForeground(app)
        let card = app.otherElements["trading-card-house"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 25), app.debugDescription)
        let window = app.windows.firstMatch
        if landscape {
            XCTAssertTrue(waitUntil { window.frame.width > window.frame.height }, "the scene did not turn: \(window.frame)")
        }
        let tune = app.buttons["Tune Browse"].firstMatch
        XCTAssertTrue(tune.waitForExistence(timeout: 5) && tune.isHittable, app.debugDescription)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "browse-\(landscape ? "side" : "upright")"; shot.lifetime = .keepAlways; add(shot)

        // Search, density and filter share one row. Check each gap so a second row cannot pass.
        let search = app.buttons["Search"].firstMatch
        let density = app.buttons["browse-density"].firstMatch
        XCTAssertTrue(search.isHittable && density.isHittable)
        // Toolbar placement order varies by OS. Measure adjacent controls in screen order.
        let frames = [search.frame, density.frame, tune.frame].sorted { $0.minX < $1.minX }
        for (left, right) in zip(frames, frames.dropFirst()) {
            XCTAssertEqual(left.midY, right.midY, accuracy: 1)
            XCTAssertLessThanOrEqual(left.maxX, right.minX)
            XCTAssertLessThan(right.midX - left.midX, 80)
        }
        XCTAssertFalse(tune.frame.intersects(card.frame), "the filter sits on the card: \(tune.frame)")

        // A whole card fits between the bar and the tab bar.
        let screen = window.frame
        let top = app.navigationBars.firstMatch.exists ? app.navigationBars.firstMatch.frame.maxY : screen.minY
        let bottom = app.tabBars.firstMatch.exists ? app.tabBars.firstMatch.frame.minY : screen.maxY
        XCTAssertLessThanOrEqual(card.frame.height, bottom - top + 1,
                                 "card taller than the space between the bars: \(card.frame) in \(top)…\(bottom), window \(screen)")
        XCTAssertGreaterThanOrEqual(card.frame.minX, screen.minX - 1, "card cropped on the left: \(card.frame)")
        XCTAssertLessThanOrEqual(card.frame.maxX, screen.maxX + 1, "card cropped on the right: \(card.frame)")
        XCTAssertEqual(card.frame.width / card.frame.height, 63.0 / 88.0, accuracy: 0.02)
        // The actions sit off the card, in the perimeter.
        let save = app.buttons["Save to collection"].firstMatch
        if save.exists { XCTAssertFalse(card.frame.intersects(save.frame), "Save over the card: \(save.frame)") }
        // Never above life size (6.04 pt/mm × 63 mm on a 460 ppi, 3× phone), and pinned to the leading edge.
        XCTAssertLessThanOrEqual(card.frame.width, 381)
        // (A status column may sit on the leading side of a screen turned the other way, so measure by halves.)
        // A card that fills a phone's width has equal gaps; otherwise the space it leaves is on the trailing side.
        XCTAssertLessThanOrEqual(card.frame.minX - screen.minX, screen.maxX - card.frame.maxX + 1,
                                 "the card is not on the leading side: \(card.frame)")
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
