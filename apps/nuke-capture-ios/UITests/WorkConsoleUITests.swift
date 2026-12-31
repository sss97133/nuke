import XCTest

/// Use the actual signed-in tab, with in-process fixture readers only.
final class WorkConsoleUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testReviewMessagesAndJobsKeepTheirOwnPlaceWithoutActing() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES"]
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "navigation-garage", "NUKE_FIXTURE_PHOTOS_STATUS": "off"]
        app.launch()
        let tab = app.tabBars.buttons["Inbox"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 20), app.debugDescription)
        tab.tap()
        let review = app.buttons["inbox.review"].firstMatch
        let messages = app.buttons["inbox.messages"].firstMatch
        let day = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'work.review.work_session'")).firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(messages.exists)
        XCTAssertTrue(app.buttons["inbox.updates"].exists)
        let visible = NSPredicate(format: "label CONTAINS %@", "Could you look at the exhaust hangers next week?")
        let preview = XCTNSPredicateExpectation(predicate: visible, object: messages)
        XCTAssertEqual(XCTWaiter.wait(for: [preview], timeout: 10), .completed, app.debugDescription)
        XCTAssertFalse(review.label.contains("of 7 here"))
        XCTAssertFalse((tab.value as? String) == "7", "a partial work-day queue is not an unread count")
        XCTAssertFalse(day.exists)
        XCTAssertFalse(app.buttons["work.jobs.more"].exists)
        XCTAssertFalse(app.buttons["Accept"].exists)
        review.tap()
        XCTAssertTrue(day.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertFalse(app.buttons["work.jobs.more"].exists)
        day.tap()
        XCTAssertTrue(app.navigationBars["Confirm work day"].waitForExistence(timeout: 10))
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(day.waitForExistence(timeout: 5))
        app.navigationBars.buttons["Inbox"].firstMatch.tap()
        messages.tap()
        let accept = app.buttons["Accept"].firstMatch
        XCTAssertTrue(accept.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(day.exists)

        app.tabBars.buttons["Garage"].tap()
        let jobs = app.buttons["garage.jobs"].firstMatch
        XCTAssertTrue(jobs.waitForExistence(timeout: 10))
        jobs.tap()
        let more = app.buttons["work.jobs.more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(day.exists)
        tab.tap()
        XCTAssertTrue(accept.waitForExistence(timeout: 8), "return to the open conversation list")
        app.tabBars.buttons["Garage"].tap()
        XCTAssertTrue(more.waitForExistence(timeout: 8), "return to the same jobs list")
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].firstMatch.label, "no writes")
    }
}
