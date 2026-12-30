// PhoneNoticesUITests.swift — where notices are asked for, where they are switched, and where a tapped one leads.
// NUKE_FIXTURE_NOTICES stands in for iOS and the server: Apple's own question never comes up and nothing is sent.

import XCTest

final class PhoneNoticesUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() { continueAfterFailure = false }

    /// Someone who answers for a house, with a guest's request in the Inbox.
    private func launch(_ script: String) {
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "provider", "-ignitionComplete", "YES"]
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "guest-request", "NUKE_FIXTURE_NOTICES": script]
        app.launch()
        waitForForegroundAndElement(app, app.tabBars.buttons["Inbox"].firstMatch)
    }

    private func shot(_ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name; picture.lifetime = .keepAlways; add(picture)
    }

    /// The Inbox's question, shown there and nowhere before it.
    private func question() -> XCUIElement {
        let yes = app.buttons["inbox.notices.on"].firstMatch
        XCTAssertFalse(yes.exists)
        let inbox = app.tabBars.buttons["Inbox"].firstMatch
        inbox.tap()
        waitForForegroundAndElement(app, yes, retap: inbox)
        XCTAssertTrue(waitForHittable(yes))
        return yes
    }

    private func openAccount() {
        app.tabBars.buttons["Market"].firstMatch.tap()
        let profile = app.buttons["nuke.profile"].firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 12)); profile.tap()
        let account = app.buttons["Account"].firstMatch, done = app.buttons["Done"].firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 5)); account.tap()
        waitForForegroundAndElement(app, done, retap: account)
    }

    /// The switch in Account with its line, both on screen.
    private func accountSwitch() -> (row: XCUIElement, line: XCUIElement) {
        let row = app.switches["account.notices"].firstMatch, line = app.staticTexts["account.notices.explanation"].firstMatch
        for _ in 0..<10 where !(row.exists && line.exists && row.isHittable && line.isHittable) {
            app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.72))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)))
        }
        XCTAssertTrue(row.exists && line.exists, app.debugDescription)
        return (row, line)
    }

    private func flip(_ row: XCUIElement, to value: String) {
        row.coordinate(withNormalizedOffset: .init(dx: 0.92, dy: 0.5)).tap()
        let flipped = expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: row)
        wait(for: [flipped], timeout: 5)
    }

    func testTheInboxAsksAndAccountHoldsTheSwitch() {
        launch("allow")
        let yes = question()
        shot("notices-1-question")
        yes.tap()
        let state = app.staticTexts["inbox.notices.state"].firstMatch
        XCTAssertTrue(state.waitForExistence(timeout: 5))
        XCTAssertTrue(state.label.hasPrefix("Notices are on."), state.label)
        XCTAssertFalse(yes.exists)
        shot("notices-2-on")
        openAccount()
        let (row, line) = accountSwitch()
        XCTAssertEqual(row.value as? String, "1")
        XCTAssertTrue(line.label.contains("never the message"), line.label)
        shot("notices-3-account")
        flip(row, to: "0")
        app.buttons["Done"].firstMatch.tap()
        let close = app.buttons["profile.close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5)); close.tap()
        app.tabBars.buttons["Inbox"].firstMatch.tap()
        XCTAssertTrue(app.buttons["inbox.messages"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(state.exists, "the Inbox no longer says they are on")
        XCTAssertFalse(yes.exists, "and it doesn't ask again")
    }

    func testARefusalPointsToIPhoneSettings() {
        launch("refuse")
        question().tap()
        let state = app.staticTexts["inbox.notices.state"].firstMatch
        XCTAssertTrue(state.waitForExistence(timeout: 5))
        XCTAssertEqual(state.label, "Notices are off for Nuke in iPhone Settings.")
        shot("notices-4-refused")
        openAccount()
        let (row, line) = accountSwitch()
        XCTAssertEqual(row.value as? String, "0")
        XCTAssertEqual(line.label, "Notices are off for Nuke in iPhone Settings.")
        XCTAssertTrue(app.buttons["account.notices.settings"].firstMatch.exists)
        shot("notices-5-account-refused")
    }

    /// The notice opened the app: its conversation is the first thing on screen, the Inbox is behind it.
    func testATappedNoticeOpensItsConversationInTheInbox() {
        launch("tap")
        XCTAssertTrue(app.navigationBars["Conversation"].waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(app.staticTexts["A sea view matters most."].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.tabBars.buttons["Inbox"].firstMatch.isSelected)
        shot("notices-6-opened")
        app.navigationBars.buttons["Inbox"].firstMatch.tap()
        XCTAssertTrue(app.buttons["inbox.updates"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["inbox.notices.on"].exists)
        // Opening it marked that one row read, once, and wrote nothing else.
        let writes = app.descendants(matching: .any)["fixture.writes"].firstMatch
        wait(for: [expectation(for: NSPredicate(format: "label CONTAINS 'mark_notification_read'"), evaluatedWith: writes)], timeout: 10)
        XCTAssertEqual(writes.label.split(separator: "\n").count, 1, writes.label)
        XCTAssertTrue(writes.label.contains("00000000-0000-4000-8000-00000000f001"), writes.label)
    }

    /// Tapped from the lock screen while a sheet was open: the conversation comes over it, and closing leads back to it.
    func testATappedNoticeComesOverAnOpenSheet() {
        launch("tap-later")
        let profile = app.buttons["nuke.profile"].firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 12)); profile.tap()
        let close = app.buttons["profile.close"].firstMatch
        waitForForegroundAndElement(app, close, retap: profile)
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 15) || app.state == .runningBackgroundSuspended)
        app.activate()
        waitForForegroundAndElement(app, app.staticTexts["A sea view matters most."].firstMatch, timeout: 20)
        shot("notices-7-over-a-sheet")
        app.buttons["arrival.done"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Conversation"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(waitForHittable(close))
    }
}
