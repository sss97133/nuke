import XCTest

/// The backend is entirely in-process; these tests do not follow a real vehicle.
final class BrowseFollowUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func open(initial: String = "", read: String = "", write: String = "", switchAccount: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_FIXTURE_SCENARIO": "social-follow",
                                 "NUKE_FIXTURE_FOLLOW_INITIAL": initial, "NUKE_FIXTURE_FOLLOW_READ": read,
                                 "NUKE_FIXTURE_FOLLOW_WRITE": write, "NUKE_FIXTURE_SWITCH_ACCOUNT": switchAccount ? "1" : "0"]
        app.launch()
        let follow = app.buttons["Follow"].firstMatch
        waitForForegroundAndElement(app, follow)
        waitForHittable(follow)
        for _ in 0..<4 where !follow.isHittable { app.swipeUp(); waitForHittable(follow, timeout: 2) }
        XCTAssertTrue(follow.isHittable)
        return app
    }

    private func log(_ app: XCUIApplication) -> String { app.descendants(matching: .any)["fixture.writes"].label }

    /// After a follow action, retap the same control if the expected label has not
    /// appeared yet and the previous button is still on screen.
    private func waitForFollowButton(_ app: XCUIApplication, _ title: String, retap: XCUIElement? = nil) {
        let button = app.buttons[title].firstMatch
        if let retap, !button.waitForExistence(timeout: 10), retap.exists, retap.isHittable {
            retap.tap()
        }
        waitForForegroundAndElement(app, button)
    }

    func testFailedReadNeverTogglesAndRetryOnlyChecks() {
        let app = open(read: "failure")
        app.buttons["Follow"].firstMatch.tap()
        let check = app.buttons["Check follow"].firstMatch
        waitForForegroundAndElement(app, check)
        XCTAssertTrue(app.staticTexts["Couldn't check follow status. Tap Check follow to try again."].exists)
        XCTAssertEqual(log(app), "no writes")
        check.tap()
        waitForForegroundAndElement(app, app.staticTexts["Couldn't check follow status. Tap Check follow to try again."])
        XCTAssertEqual(log(app), "no writes")
    }

    func testAnExistingFollowIsShownBeforeThePersonCanUnfollow() {
        let app = open(initial: "following")
        let follow = app.buttons["Follow"].firstMatch
        follow.tap()
        waitForFollowButton(app, "Following", retap: follow)
        XCTAssertEqual(log(app), "no writes")
        let following = app.buttons["Following"].firstMatch
        following.tap()
        waitForFollowButton(app, "Follow", retap: following)
        XCTAssertEqual(log(app).components(separatedBy: "\n").count, 1)
        XCTAssertTrue(log(app).contains("record_interaction"))
    }

    func testUnconfirmedToggleRequiresAReadOnlyCheck() {
        let app = open(write: "uncertain")
        app.buttons["Follow"].firstMatch.tap()
        let check = app.buttons["Check follow"].firstMatch
        waitForForegroundAndElement(app, check)
        XCTAssertTrue(app.staticTexts["Couldn't confirm the follow change. Tap Check follow to see its current status."].exists)
        let before = log(app)
        XCTAssertTrue(before.contains("record_interaction"))
        check.tap()
        waitForFollowButton(app, "Following", retap: check)
        XCTAssertEqual(log(app), before)
    }

    func testRefusedToggleDoesNotClaimSuccess() {
        let app = open(write: "refused")
        app.buttons["Follow"].firstMatch.tap()
        waitForForegroundAndElement(app, app.staticTexts["Nuke didn't change follow. Try again."])
        XCTAssertTrue(app.buttons["Follow"].firstMatch.exists)
        XCTAssertFalse(app.buttons["Following"].exists)
        XCTAssertTrue(log(app).contains("record_interaction"))
    }

    func testAccountSwitchDropsThePreviousFollowState() {
        let app = open(initial: "following", switchAccount: true)
        let follow = app.buttons["Follow"].firstMatch
        follow.tap()
        waitForFollowButton(app, "Following", retap: follow)
        XCTAssertEqual(log(app), "no writes")
        let switchAccount = app.buttons["fixture.switch-account"]
        switchAccount.tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "00000000-0000-4000-8000-0000000000d3"), object: switchAccount)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 10), .completed)
        let again = app.buttons["Follow"].firstMatch
        waitForForegroundAndElement(app, again)
        again.tap()
        waitForFollowButton(app, "Following", retap: again)
        XCTAssertTrue(log(app).contains("record_interaction"))
    }
}
