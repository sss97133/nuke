import XCTest

/// All requests and writes in these tests stay in the in-process fixture backend.
final class BrowseDiscussionUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func open(persona: String = "visitor", native: String = "", source: String = "", post: String = "",
                      switchAccount: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", persona]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_FIXTURE_SCENARIO": "social-browse",
                                 "NUKE_FIXTURE_DISCUSSION_NATIVE": native, "NUKE_FIXTURE_DISCUSSION_SOURCE": source,
                                 "NUKE_FIXTURE_DISCUSSION_POST": post, "NUKE_FIXTURE_SWITCH_ACCOUNT": switchAccount ? "1" : "0"]
        app.launch()
        let comments = app.buttons["Comments"].firstMatch
        waitForForegroundAndElement(app, comments)
        waitForHittable(comments)
        for _ in 0..<4 where !comments.isHittable { app.swipeUp(); waitForHittable(comments, timeout: 2) }
        XCTAssertTrue(comments.isHittable); comments.tap()
        waitForForegroundAndElement(app, app.navigationBars["Discussion"], retap: comments)
        return app
    }

    func testFeedOpensExactListingDiscussionAndReturns() {
        let app = open()
        let row = app.buttons["listing-discussion-00000000-0000-4000-8000-00000000b101"]
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.staticTexts["Must never be shown."].exists)
        XCTAssertFalse(app.staticTexts["Duplicate event must never be shown."].exists)
        row.tap()
        XCTAssertTrue(app.staticTexts["The original wheels are included."].waitForExistence(timeout: 5))
        let sourceLink = app.descendants(matching: .any)["listing-discussion-source-link"].firstMatch
        XCTAssertTrue(sourceLink.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(sourceLink.isHittable)
        app.navigationBars.buttons["Discussion"].tap()
        app.segmentedControls.buttons["Nuke"].tap()
        XCTAssertTrue(app.staticTexts["A real Nuke fixture comment."].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Comments"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testExactAuctionHasItsOwnScopeWhileNukeKeepsTheOriginalVehicle() {
        let app = open(source: "separate-auction")
        let marker = app.descendants(matching: .any)["listing-discussion-auction"].firstMatch
        XCTAssertTrue(marker.waitForExistence(timeout: 10), app.debugDescription)
        let row = app.buttons["listing-discussion-00000000-0000-4000-8000-00000000b071"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["listing-discussion-00000000-0000-4000-8000-00000000b072"].exists)
        if !row.isHittable { app.swipeUp() }
        row.tap()
        XCTAssertTrue(app.staticTexts["Are the original wheels included?"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["listing-discussion-source-link"].firstMatch.exists)
        app.navigationBars.buttons["BackButton"].firstMatch.tap()
        app.segmentedControls.buttons["Nuke"].tap()
        XCTAssertTrue(app.staticTexts["A real Nuke fixture comment."].waitForExistence(timeout: 5))
        XCTAssertFalse(marker.exists)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].firstMatch.label, "no writes")
    }

    func testRelistAtAnotherTimeDoesNotFillAnEmptyDiscussion() {
        let app = open(source: "relisted")
        let source = app.descendants(matching: .any)["listing-discussion-open-source"].firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["listing-discussion-auction"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Are the original wheels included?"].exists)
    }

    func testAnUnavailableAuctionReadDoesNotClaimTheDiscussionIsEmpty() {
        let app = open(source: "auction-failed")
        XCTAssertTrue(app.buttons["Retry listing discussion"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.staticTexts["No matching listing entries were returned."].exists)
        XCTAssertFalse(app.descendants(matching: .any)["listing-discussion-auction"].firstMatch.exists)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].firstMatch.label, "no writes")
    }

    func testOlderListingEntriesCanRetryWithoutLosingTheFirstPage() {
        let app = open(source: "pages-fail-once")
        XCTAssertTrue(app.staticTexts["Retained entry 1"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.staticTexts["Retained entry 31"].exists)
        let more = app.buttons["Load older entries"]
        for _ in 0..<14 where !more.isHittable { app.swipeUp() }
        XCTAssertTrue(more.isHittable, app.debugDescription); more.tap()
        let retry = app.buttons["Retry older entries"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Retained entry 30"].exists)
        retry.tap()
        XCTAssertTrue(app.staticTexts["Retained entry 31"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.staticTexts["Retained entry 33"].exists, "Another listing is never mixed into this discussion")
        XCTAssertFalse(app.buttons["Load older entries"].exists)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testClassifiedOpensNukeDiscussionFirstAndKeepsSourceTab() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_FIXTURE_SCENARIO": "social-browse",
                                 "NUKE_FIXTURE_CLASSIFIED_SOCIAL": "1"]
        app.launch()
        let comments = app.buttons["Comments"].firstMatch
        waitForForegroundAndElement(app, comments)
        comments.tap()
        waitForForegroundAndElement(app, app.navigationBars["Discussion"], retap: comments)
        XCTAssertTrue(app.staticTexts["A real Nuke fixture comment."].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.staticTexts["Retained classified source entry."].exists)
        app.segmentedControls.buttons["Listing"].tap()
        XCTAssertTrue(app.staticTexts["Retained classified source entry."].waitForExistence(timeout: 10), app.debugDescription)
        app.segmentedControls.buttons["Nuke"].tap()
        XCTAssertTrue(app.staticTexts["A real Nuke fixture comment."].waitForExistence(timeout: 10))
        app.buttons["Done"].tap()
        XCTAssertTrue(comments.waitForExistence(timeout: 10))
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testFailedReadsAreNotPresentedAsEmptyThreads() {
        let app = open(native: "failure", source: "failure")
        XCTAssertTrue(app.staticTexts["Couldn't load the listing discussion."].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Retry listing discussion"].exists)
        app.segmentedControls.buttons["Nuke"].tap()
        XCTAssertTrue(app.staticTexts["Couldn't load Nuke comments."].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["No Nuke comments yet."].exists)
        XCTAssertFalse(app.staticTexts["No matching listing entries were returned."].exists)
        XCTAssertTrue(app.buttons["Retry Nuke comments"].exists)
    }

    func testARefusedPostKeepsTheDraft() {
        let app = open(persona: "client", native: "empty", post: "refused")
        app.segmentedControls.buttons["Nuke"].tap()
        XCTAssertTrue(app.staticTexts["No Nuke comments yet."].waitForExistence(timeout: 10))
        let field = app.textFields["discussion-composer"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 5))
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        field.typeText("My fixture thought")
        app.buttons["Post Nuke comment"].tap()
        XCTAssertTrue(app.staticTexts["Nuke didn't accept that comment. Your draft is still here."].waitForExistence(timeout: 10))
        XCTAssertEqual(field.value as? String, "My fixture thought")
        XCTAssertFalse(app.staticTexts["Posted to Nuke."].exists)
    }

    func testAcknowledgedPostClearsDraft() {
        let app = open(persona: "client", native: "empty")
        let field = app.textFields["discussion-composer"]
        XCTAssertTrue(field.waitForExistence(timeout: 10)); field.tap(); field.typeText("Another fixture thought")
        app.buttons["Post Nuke comment"].tap()
        XCTAssertTrue(app.staticTexts["Posted to Nuke."].waitForExistence(timeout: 10))
        XCTAssertNotEqual(field.value as? String, "Another fixture thought")
    }

    func testMissingReceiptKeepsDraftAndDoesNotClaimSuccess() {
        let app = open(persona: "client", native: "empty", post: "uncertain")
        let field = app.textFields["discussion-composer"]
        XCTAssertTrue(field.waitForExistence(timeout: 10)); field.tap(); field.typeText("Check this fixture thought")
        app.buttons["Post Nuke comment"].tap()
        XCTAssertTrue(app.staticTexts["We couldn't confirm the comment was posted. Check the discussion before retrying; your draft is still here."].waitForExistence(timeout: 10))
        XCTAssertEqual(field.value as? String, "Check this fixture thought")
        XCTAssertFalse(app.staticTexts["Posted to Nuke."].exists)
    }

    func testClosingAndReopeningKeepsTheUnsentDraft() {
        let app = open(persona: "client", native: "empty")
        let field = app.textFields["discussion-composer"]
        XCTAssertTrue(field.waitForExistence(timeout: 10)); field.tap(); field.typeText("An unfinished fixture thought")
        app.buttons["Done"].tap()
        let comments = app.buttons["Comments"].firstMatch
        XCTAssertTrue(comments.waitForExistence(timeout: 5)); comments.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertEqual(field.value as? String, "An unfinished fixture thought")
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testReopeningAfterAccountSwitchDoesNotShowTheOtherAccountsDraft() {
        let app = open(persona: "client", native: "empty", switchAccount: true)
        let field = app.textFields["discussion-composer"]
        XCTAssertTrue(field.waitForExistence(timeout: 10)); field.tap(); field.typeText("First account draft")
        app.buttons["Done"].tap()
        let switchAccount = app.buttons["fixture.switch-account"]
        switchAccount.tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "00000000-0000-4000-8000-0000000000d3"), object: switchAccount)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 10), .completed)
        let comments = app.buttons["Comments"].firstMatch
        XCTAssertTrue(comments.waitForExistence(timeout: 5)); comments.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertNotEqual(field.value as? String, "First account draft")
        field.tap(); field.typeText("Second account draft")
        app.buttons["Done"].tap()
        XCTAssertTrue(comments.waitForExistence(timeout: 5)); comments.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertEqual(field.value as? String, "Second account draft")
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }
}
