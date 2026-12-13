import XCTest

final class BrowsePhotoSourceUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testReelDoesNotSurviveAccountSwitch() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_FIXTURE_SCENARIO": "social-browse",
                                 "NUKE_FIXTURE_REEL_ACCOUNT": "1", "NUKE_FIXTURE_SWITCH_ACCOUNT": "1"]
        app.launch()
        XCTAssertTrue(app.buttons["Follow"].firstMatch.waitForExistence(timeout: 25), app.debugDescription)
        func swipe() {
            // On the card's photo pager, wherever the card's frame puts it.
            let pager = app.descendants(matching: .any)["explore-card-pager"].firstMatch
            let start = pager.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
            let end = pager.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        swipe()
        let source = app.staticTexts["explore-photo-source"]
        XCTAssertTrue(source.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(source.label, "Photo via eBay Motors · listing unconfirmed")
        let switchAccount = app.buttons["fixture.switch-account"]
        switchAccount.tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "00000000-0000-4000-8000-0000000000d3"), object: switchAccount)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 10), .completed)
        XCTAssertFalse(source.exists, "The first account's photo must be cleared immediately after switching.")
        swipe()
        XCTAssertTrue(source.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(source.label, "Photo via Bring a Trailer · listing unconfirmed")
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }
    func testDelayedReelFromPreviousAccountIsDiscarded() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_FIXTURE_SCENARIO": "social-browse",
                                 "NUKE_FIXTURE_REEL_ACCOUNT": "1", "NUKE_FIXTURE_REEL_DELAY": "1",
                                 "NUKE_FIXTURE_SWITCH_ACCOUNT": "1"]
        app.launch()
        XCTAssertTrue(app.buttons["Follow"].firstMatch.waitForExistence(timeout: 25), app.debugDescription)
        func swipe() {
            // On the card's photo pager, wherever the card's frame puts it.
            let pager = app.descendants(matching: .any)["explore-card-pager"].firstMatch
            let start = pager.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
            let end = pager.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        swipe()
        // A failed element predicate can spend the entire wait capturing its
        // debug hierarchy. Query the current overlay on each poll instead.
        func phase(_ label: String) -> XCTNSPredicateExpectation {
            XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                let progress = app.descendants(matching: .any)["fixture.reel-progress"]
                return progress.exists && progress.label == label
            }, object: nil)
        }
        let started = phase("a-started")
        XCTAssertEqual(XCTWaiter.wait(for: [started], timeout: 10), .completed, app.debugDescription)
        let switchAccount = app.buttons["fixture.switch-account"]
        switchAccount.tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "00000000-0000-4000-8000-0000000000d3"), object: switchAccount)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 10), .completed)
        let finished = phase("a-finished")
        XCTAssertEqual(XCTWaiter.wait(for: [finished], timeout: 12), .completed)
        let source = app.staticTexts["explore-photo-source"]
        XCTAssertFalse(source.exists, "The delayed first-account reel must not replace the current account's cover.")
        swipe()
        XCTAssertTrue(source.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(source.label, "Photo via Bring a Trailer · listing unconfirmed")
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

}
