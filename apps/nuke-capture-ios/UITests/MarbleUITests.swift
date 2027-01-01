import XCTest

/// The marble over the app: it goes where it is dragged, stays on the screen when thrown, and opens on a tap.
final class MarbleUITests: XCTestCase {
    func testItIsDraggedThrownAndOpened() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor", "-exploreMode", "YES",
                               "-explore.signals.upload", "NO", "-marble.x", "1.0", "-marble.y", "0.6"]
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "live-two-houses", "NUKE_FIXTURE_WEEK": "1", "NUKE_FIXTURE_DAY": "closed", "NUKE_DEBUG_MARBLE": "1"]
        app.launch()
        let marble = app.descendants(matching: .any)["nuke.marble"].firstMatch
        waitForForegroundAndElement(app, marble)

        let start = marble.frame, grip = marble.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
        grip.press(forDuration: 0.1, thenDragTo: grip.withOffset(.init(dx: -180, dy: -120)), withVelocity: .slow, thenHoldForDuration: 0.5)
        XCTAssertLessThan(marble.frame.midX, start.midX - 100)
        XCTAssertLessThan(marble.frame.midY, start.midY - 60)

        marble.swipeRight(velocity: .fast)
        sleep(2)
        XCTAssertTrue(app.frame.contains(marble.frame), "\(marble.frame)")

        XCTAssertFalse(app.buttons["Done"].exists, "a throw is not a tap")

        marble.tap()
        XCTAssertTrue(app.staticTexts["Sign in from your profile and you can ask it anything."].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        XCTAssertTrue(waitForHittable(marble))
    }
}
