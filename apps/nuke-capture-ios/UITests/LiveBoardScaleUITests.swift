import XCTest

/// Scrolls the Live board and Explore on a generated board and leaves the frame gaps in a file. Runs only when asked:
///   TEST_RUNNER_NUKE_SCALE_DIR=/some/dir TEST_RUNNER_NUKE_SCALE_HOUSE_LOTS=1900 xcodebuild test -only-testing:…
final class LiveBoardScaleUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false; XCUIDevice.shared.orientation = .portrait }

    func testLiveBoardScroll() throws { try scroll(mode: "live") }
    func testExploreScroll() throws { try scroll(mode: "feed") }

    private func scroll(mode: String) throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["NUKE_SCALE_DIR"] else { throw XCTSkip("NUKE_SCALE_DIR is not set") }
        let houses = env["NUKE_SCALE_HOUSE_LOTS"] ?? "0"
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor",
                               "-explore.tuning.v1", "reset", "-explore.preferences.v1", "reset",
                               "-explore.signals.upload", "NO"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "app", "NUKE_DEBUG_EXPLORE_MODE": mode,
                                 "NUKE_FIXTURE_SCENARIO": "live-scale", "NUKE_FIXTURE_HOUSE_LOTS": houses,
                                 "NUKE_FIXTURE_FRAME_LOG": "\(dir)/\(mode)-\(houses)-\(env["NUKE_SCALE_RUN"] ?? "1").json"]
        app.launch()
        waitForForeground(app)
        let first = app.staticTexts.matching(NSPredicate(format: "label CONTAINS ' lot ' OR label CONTAINS 'Bid' OR label CONTAINS 'bid'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 30), app.debugDescription)
        // Long enough for a second read to land before the finger does.
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        shot("\(mode)-\(houses)-top")
        let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.75))
        let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.25))
        for _ in 0..<20 { lower.press(forDuration: 0.02, thenDragTo: upper, withVelocity: .fast, thenHoldForDuration: 0) }
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        shot("\(mode)-\(houses)-scrolled")
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name; a.lifetime = .keepAlways
        add(a)
    }
}
