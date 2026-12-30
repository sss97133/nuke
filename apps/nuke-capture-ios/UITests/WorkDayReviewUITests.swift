import XCTest

/// The app's RPC log belongs to the in-process fixture host. The fixture
/// refuses a single confirmation with HTTP success and a negative receipt.
final class WorkDayReviewUITests: XCTestCase {
    let app = XCUIApplication()
    private func id(_ n: Int) -> String { "00000000-0000-4000-8000-00000000d00\(n)" }

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "signdays", "NUKE_FIXTURE_SCENARIO": "day-review"]
        app.launch()
    }

    private func target(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func tap(_ key: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = target(key)
        XCTAssertTrue(button.waitForExistence(timeout: 12), app.debugDescription, file: file, line: line)
        button.tap()
    }

    private func keep(_ name: String) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "NUKE-" + name
        image.lifetime = .keepAlways
        add(image)
    }

    func testSkipSurvivesReopeningAndExcludesTheDayFromEachBatch() throws {
        if target("days.skipped").waitForExistence(timeout: 3) {
            tap("days.skipped")
            tap("days.restore." + id(1))
        }
        tap("days.open." + id(1))
        tap("days.skip." + id(1))
        XCTAssertTrue(target("days.skipped").waitForExistence(timeout: 8))
        XCTAssertFalse(target("days.open." + id(1)).exists)
        keep("daysSkipped")
        app.terminate()
        app.launch()
        tap("days.select")
        XCTAssertFalse(target("days.choose." + id(1)).exists)
        XCTAssertTrue(target("days.choose." + id(4)).waitForExistence(timeout: 8))
        tap("days.all")
        tap("days.review")
        XCTAssertFalse(target("days.confirming." + id(1)).exists)
        XCTAssertTrue(target("days.confirming." + id(4)).waitForExistence(timeout: 8))
        keep("daysGlobal")
        tap("days.cancel")
        tap("days.cancel")

        tap("days.open." + id(2))
        tap("days.vehicle." + id(2))
        XCTAssertFalse(target("days.choose." + id(1)).exists)
        XCTAssertFalse(target("days.choose." + id(4)).exists)
        tap("days.all")
        tap("days.review")
        XCTAssertTrue(target("days.confirming." + id(2)).waitForExistence(timeout: 8))
        XCTAssertTrue(target("days.confirming." + id(3)).exists)
        XCTAssertFalse(target("days.confirming." + id(1)).exists)
        XCTAssertFalse(target("days.confirming." + id(4)).exists)
        keep("daysCar")
        XCTAssertEqual(target("fixture.writes").label, "no writes")
        tap("days.commit")
        XCTAssertTrue(target("days.result").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(target("days.open." + id(4)).exists)
        XCTAssertFalse(target("days.open." + id(1)).exists)
        let log = target("fixture.writes").label
        let calls = log.components(separatedBy: "\n").compactMap {
            try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
        }
        XCTAssertEqual(calls.count, 1, log)
        XCTAssertEqual(calls.first?["rpc"] as? String, "confirm_work_sessions_bulk")
        let args = try XCTUnwrap(calls.first?["args"] as? [String: Any])
        XCTAssertEqual(args["p_session_ids"] as? [String], [id(2), id(3)])
        XCTAssertEqual(args["p_confirm"] as? Bool, true)

        tap("days.skipped")
        tap("days.restore." + id(1))
        XCTAssertTrue(target("days.open." + id(1)).waitForExistence(timeout: 8))
        XCTAssertFalse(target("days.skipped").exists)
    }

    func testSkipInInboxCarriesIntoDayReviewAndCanBeRestoredWithoutSigning() {
        if target("days.skipped").waitForExistence(timeout: 3) {
            tap("days.skipped")
            tap("days.restore." + id(1))
        }
        app.terminate()
        app.launchEnvironment["NUKE_DEBUG_SCREEN"] = "app"
        app.launchEnvironment["NUKE_DEBUG_DESTINATION"] = "inbox"
        app.launchEnvironment["NUKE_FIXTURE_PHOTOS_STATUS"] = "denied"
        app.launch()
        let row = "work.review.work_session" + id(1)
        tap("inbox.review")
        tap(row)
        let skip = target("review.skip." + id(1))
        XCTAssertTrue(skip.waitForExistence(timeout: 10), app.debugDescription)
        if !skip.isHittable { app.swipeUp() }
        keep("skipDay")
        tap("review.skip." + id(1))
        let skipped = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Skipped on this device")).firstMatch
        XCTAssertTrue(skipped.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(target(row).exists)
        XCTAssertTrue(target("work.review.work_session" + id(2)).exists)
        keep("skippedInReview")
        XCTAssertEqual(target("fixture.writes").label, "no writes")
        app.terminate()
        app.launch()
        XCTAssertTrue(target("inbox.review").waitForExistence(timeout: 10))
        tap("inbox.review")
        XCTAssertTrue(skipped.waitForExistence(timeout: 10))
        XCTAssertFalse(target(row).exists)
        tap("review.days")
        XCTAssertTrue(target("days.skipped").waitForExistence(timeout: 8))
        XCTAssertFalse(target("days.open." + id(1)).exists)
        XCTAssertTrue(target("days.open." + id(2)).exists)
        keep("skippedEverywhere")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(skipped.waitForExistence(timeout: 8))
        skipped.tap()
        tap("review.restore." + id(1))
        XCTAssertTrue(target(row).waitForExistence(timeout: 8), app.debugDescription)
        keep("restoredInReview")
        tap("review.days")
        XCTAssertTrue(target("days.open." + id(1)).waitForExistence(timeout: 10))
        XCTAssertFalse(target("days.skipped").exists)
        XCTAssertEqual(target("fixture.writes").label, "no writes")
    }

    func testRefusedSingleDayStaysPending() {
        tap("days.open." + id(4))
        let button = target("days.single." + id(4))
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        XCTAssertTrue(button.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        button.tap()
        let note = target("days.result")
        XCTAssertTrue(note.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(note.label.contains("No confirmation"), note.label)
        XCTAssertTrue(target("days.open." + id(4)).exists)
        keep("daysRefused")
    }
}
