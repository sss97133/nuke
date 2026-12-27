import XCTest

/// Use the actual signed-in tab, with in-process fixture readers only.
final class WorkConsoleUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testWorkFiltersReachTheRecordAndReturnWithoutASignature() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES"]
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "navigation-garage", "NUKE_FIXTURE_PHOTOS_STATUS": "off"]
        app.launch()
        let tab = app.tabBars.buttons["Work"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 20), app.debugDescription)
        tab.tap()
        let review = app.buttons["work.filter.review"]
        let jobs = app.buttons["work.filter.jobs"]
        let inbox = app.buttons["work.filter.inbox"]
        XCTAssertTrue(review.waitForExistence(timeout: 10), app.debugDescription)
        review.tap()
        let day = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'work.review.work_session'")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(review.isSelected)
        XCTAssertFalse(app.buttons["work.jobs.more"].exists)
        day.tap()
        XCTAssertTrue(app.navigationBars["Confirm work day"].waitForExistence(timeout: 10))
        app.buttons["Cancel"].firstMatch.tap()
        jobs.tap()
        XCTAssertTrue(app.buttons["work.jobs.more"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(jobs.isSelected)
        XCTAssertFalse(day.exists)
        inbox.tap()
        XCTAssertTrue(app.buttons["Accept"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(day.exists)
        inbox.tap()
        XCTAssertTrue(day.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(inbox.isSelected)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].firstMatch.label, "no writes")
    }
}
