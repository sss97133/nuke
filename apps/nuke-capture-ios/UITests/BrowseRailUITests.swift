import XCTest

/// Both art-window rail layouts share the pager gesture without skipping photos or tapping an action. The actions
/// sit in the perimeter off the card (2026-12-04), never over the art.
final class BrowseRailUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false; XCUIDevice.shared.orientation = .portrait }

    func testBrowseLongPressPreview() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-explore.signals.upload", "NO"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_FIXTURE_SCENARIO": "social-browse",
                                 "NUKE_DEBUG_CARD_FRAME": "house"]
        app.launch()
        let card = app.otherElements["trading-card-house"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 25))
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Show more like this"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testVerticalRailSwipeKeepsSecondPhotoAndAccountIsolation() { checkRail(frame: "house", vertical: true) }
    func testHorizontalRailSwipeKeepsSecondPhotoAndAccountIsolation() { checkRail(frame: "creature", vertical: false) }

    private func checkRail(frame: String, vertical: Bool) {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-explore.signals.upload", "NO"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_FIXTURE_SCENARIO": "social-browse",
                                 "NUKE_FIXTURE_REEL_ACCOUNT": "1", "NUKE_FIXTURE_SWITCH_ACCOUNT": "1",
                                 "NUKE_DEBUG_CARD_FRAME": frame, "NUKE_FIXTURE_RAIL_SCROLL_CONTEXT": "1"]
        app.launch()
        let follow = app.buttons["Follow"].firstMatch
        XCTAssertTrue(follow.waitForExistence(timeout: 25), app.debugDescription)
        let save = app.buttons["Save to collection"].firstMatch
        let comments = app.buttons["Comments"].firstMatch
        // The actions sit off the art (beside the card, or a row beneath it); a status banner above the card can push that
        // row below the fold, so scroll the feed (from the trailing gutter, not the art, which pages photos) to reach it.
        // Only as far as the row needs (a held, slow drag has no momentum), so the art stays on screen for the strokes.
        // Decided by where the row sits, read again after each lift, never by `isHittable` at one instant: the search
        // bar lands on the screen's bottom edge after the feed, and a row that read as hittable just before it landed
        // was left under it.
        for _ in 0..<3 {
            let lift = max(save.frame.maxY, comments.frame.maxY) - (app.frame.maxY - 140)
            // Within 40 pt of that line the row is already clear of the search bar.
            if lift <= 40 { break }
            let from = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.width - 12, dy: app.frame.height * 0.75))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -lift)),
                       withVelocity: .slow, thenHoldForDuration: 0.5)
        }
        XCTAssertTrue(save.isHittable && comments.isHittable, app.debugDescription)
        // The card itself; its art window is the upper part of the face, where the photos page.
        let card = app.otherElements["trading-card-\(frame)"].firstMatch
        XCTAssertTrue(card.exists, app.debugDescription)
        for action in [save, comments, follow] {
            XCTAssertFalse(card.frame.intersects(action.frame), "Actions sit off the card: \(action.frame) over \(card.frame)")
        }
        func swipe(back: Bool = false) {
            // Start on the art's trailing side, where the page marks ride (its leading side for a stroke back).
            let pager = app.descendants(matching: .any)["explore-card-pager"].firstMatch
            let at = CGVector(dx: back ? 0.3 : 0.85, dy: 0.5)
            // One page per stroke, either way. The art pages with the system pager, which settles a stroke released at
            // rest on the nearer page and never moves more than one. So each stroke is a slow, held drag across 60% of
            // the art's width: past half even after the pan's 10 pt slop, whatever speed the lift-off is read at. A
            // short flick pages only when that speed reads as fast, which a loaded simulator does not do every time.
            let dx = pager.frame.width * 0.6 * (back ? 1 : -1)
            let startPoint = CGPoint(x: pager.frame.minX + pager.frame.width * at.dx, y: pager.frame.midY)
            let endPoint = CGPoint(x: startPoint.x + dx, y: startPoint.y)
            XCTAssertTrue(app.frame.contains(startPoint) && app.frame.contains(endPoint), "The rail stroke must stay inside the app window.")
            let start = pager.coordinate(withNormalizedOffset: at)
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: dx, dy: 0)),
                        withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        func noAction() {
            XCTAssertFalse(app.navigationBars["Your collection"].exists, app.debugDescription)
            XCTAssertFalse(app.navigationBars["Comments"].exists, app.debugDescription)
            XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes", app.debugDescription)
        }
        swipe()
        noAction()
        let source = app.staticTexts["explore-photo-source"]
        XCTAssertTrue(source.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(source.label, "Photo via eBay Motors · listing unconfirmed")
        XCTAssertTrue(app.staticTexts["2 / 9"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
        let counter = app.staticTexts["2 / 9"]
        for action in [save, comments, follow, app.buttons["Share"].firstMatch, app.buttons["Listing"].firstMatch] {
            XCTAssertFalse(counter.frame.intersects(action.frame), "The photo counter must remain clear of every rail action.")
        }
        shot(app, "one-swipe-second-photo-" + frame)
        // Each new stroke moves one page; a stroke back returns to the prior page inside the screen edge.
        swipe()
        noAction()
        XCTAssertTrue(app.staticTexts["3 / 9"].waitForExistence(timeout: 3), app.debugDescription)
        swipe(back: true)
        noAction()
        XCTAssertTrue(app.staticTexts["2 / 9"].waitForExistence(timeout: 3), app.debugDescription)

        let switchAccount = app.buttons["fixture.switch-account"]
        shot(app, "before-account-switch-" + frame)
        XCTAssertTrue(switchAccount.isHittable, app.debugDescription)
        switchAccount.tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "00000000-0000-4000-8000-0000000000d3"), object: switchAccount)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 10), .completed)
        XCTAssertFalse(source.exists, "The previous account's photo must clear immediately.")
        swipe()
        noAction()
        XCTAssertTrue(source.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(source.label, "Photo via Bring a Trailer · listing unconfirmed")
        XCTAssertTrue(app.staticTexts["2 / 9"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
        shot(app, "new-account-second-photo-" + frame)

        let name = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@ AND label CONTAINS[c] %@", "Fixture", "Coupe")).firstMatch
        let previousY = name.frame.minY
        let start = save.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        // The default flick can coast hundreds of points on a busy runner. End at rest
        // so the test measures the 120-point drag from Save, not the deceleration.
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -120)),
                    withVelocity: .slow, thenHoldForDuration: 0.5)
        noAction()
        XCTAssertLessThan(name.frame.minY, previousY - 40, "A vertical drag from an action must keep scrolling Browse")
        XCTAssertTrue(app.staticTexts["2 / 9"].exists, "A vertical drag must not page the photos")
        // A center drag can start inside the vertical photo collection. Return from the
        // details below the art instead, outside both the pager and the feed scrollbar.
        // Restoring the top bar can absorb part of a drag. Measure the actual remaining
        // travel after each lift. Never repeat the Save stroke or the paging assertions.
        for _ in 0..<3 {
            let remaining = previousY - name.frame.minY
            if remaining <= 3 { break }
            let art = app.descendants(matching: .any)["explore-card-pager"].firstMatch.frame
            let origin = CGPoint(x: app.frame.midX, y: art.maxY + 28)
            let distance = min(max(120, remaining + 120), app.frame.maxY - origin.y - 100)
            XCTAssertFalse(art.contains(origin))
            XCTAssertGreaterThan(distance, 40)
            let from = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: origin.x, dy: origin.y))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: distance)),
                       withVelocity: .slow, thenHoldForDuration: 0.5)
            XCTAssertTrue(app.staticTexts["2 / 9"].exists, "Returning must not page the art")
            noAction()
        }
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            name.frame.minY >= previousY - 3
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 5), .completed, app.debugDescription)
        XCTAssertGreaterThanOrEqual(name.frame.minY, previousY - 3, "Browse must return to the same card context")
        XCTAssertTrue(app.staticTexts["2 / 9"].exists)
        noAction()
        swipe()
        noAction()
        XCTAssertTrue(app.staticTexts["3 / 9"].waitForExistence(timeout: 3), app.debugDescription)
        swipe(back: true)
        noAction()
        XCTAssertTrue(app.staticTexts["2 / 9"].waitForExistence(timeout: 3), app.debugDescription)
        noAction()
        // A deliberate tap still invokes the real Save presenter after all those drags.
        save.tap()
        XCTAssertTrue(app.navigationBars["Your collection"].waitForExistence(timeout: 5), app.debugDescription)
        let wrote = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "insert user_vehicle_preferences"),
                                              object: app.descendants(matching: .any)["fixture.writes"])
        XCTAssertEqual(XCTWaiter.wait(for: [wrote], timeout: 5), .completed, app.debugDescription)
        app.buttons["Done"].tap()
        XCTAssertFalse(app.navigationBars["Your collection"].exists)
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
}
