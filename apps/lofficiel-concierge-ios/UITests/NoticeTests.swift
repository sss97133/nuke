// NoticeTests.swift — the guest is asked once, under a request the house has, and a tapped notice opens that conversation.
// LOFFICIEL_TEST_NOTICES stands in for iOS and for the house: nothing is sent and Apple's own question never comes up.

import XCTest

final class NoticeTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() { continueAfterFailure = false }

    private func launch(_ script: String, unit: String? = nil) {
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment = ["LOFFICIEL_GUIDE_TEST": "1", "LOFFICIEL_TEST_DESK": "online", "LOFFICIEL_TEST_NOTICES": script]
        app.launchEnvironment["LOFFICIEL_DEBUG_UNIT"] = unit
        app.launch()
    }

    private func shot(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name; picture.lifetime = .keepAlways; add(picture)
    }

    private func reveal(_ item: XCUIElement) -> XCUIElement {
        let page = app.windows.firstMatch.frame.insetBy(dx: 0, dy: 90)
        for _ in 0..<9 {
            if item.waitForExistence(timeout: 1), page.contains(CGPoint(x: item.frame.midX, y: item.frame.midY)) { break }
            app.swipeUp()
        }
        XCTAssertTrue(item.isHittable, "\(item)")
        return item
    }

    /// Asks the house for a villa, up to its receipt. Nothing asks about notices before that.
    private func ask(_ script: String) -> XCUIElement {
        launch(script, unit: "sbh-lurin-nirvana")
        XCTAssertTrue(app.descendants(matching: .any)["dossier.nights"].firstMatch.waitForExistence(timeout: 35))
        let yes = app.buttons["notice.yes"].firstMatch
        XCTAssertFalse(yes.exists)
        reveal(app.buttons["request.commit"].firstMatch).tap()
        let send = reveal(app.buttons["request.send"].firstMatch)
        XCTAssertFalse(yes.exists)
        send.tap()
        XCTAssertTrue(app.staticTexts["request.result"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(yes.waitForExistence(timeout: 5))
        shot("Asked once, under the request")
        return yes
    }

    private var answer: XCUIElement { app.staticTexts["Eight o’clock is yours."].firstMatch }

    /// Guide preferences, reached from Plans once the open pages are closed.
    private func preferences() -> XCUIElement {
        app.buttons["request.close"].firstMatch.tap()
        let close = app.buttons["dossier.close"].firstMatch
        XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 6)); close.tap()
        let plans = app.tabBars.firstMatch.buttons["Plans"].firstMatch
        XCTAssertTrue(plans.wait(for: \.isHittable, toEqual: true, timeout: 6)); plans.tap()
        app.buttons["plans.preferences"].firstMatch.tap()
        return reveal(app.switches["choices.notices"].firstMatch)
    }

    func testTheGuestSaysYesUnderTheRequestAndCanSwitchItOff() {
        ask("allow").tap()
        XCTAssertTrue(app.staticTexts["notice.on"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["notice.yes"].exists)
        shot("Notices are on")
        let choice = preferences()
        XCTAssertEqual(choice.value as? String, "1")
        shot("The switch in Guide preferences")
        choice.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        wait(for: [expectation(for: NSPredicate(format: "value == '0'"), evaluatedWith: choice)], timeout: 5)
    }

    func testARefusalIsFinalAndPointsToIPhoneSettings() {
        ask("refuse").tap()
        XCTAssertTrue(app.staticTexts["notice.refused"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["notice.yes"].exists)
        shot("Notices are off in iPhone Settings")
        XCTAssertEqual(preferences().value as? String, "0")
        XCTAssertTrue(app.staticTexts["choices.notices.blocked"].firstMatch.exists)
    }

    /// The notice opened the app: its conversation is the first thing on screen, the guide is behind it.
    func testATappedNoticeOpensItsConversation() {
        launch("tap")
        XCTAssertTrue(app.navigationBars["Conversation"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Table for two"].firstMatch.exists)
        XCTAssertTrue(answer.waitForExistence(timeout: 15), "what the house wrote")
        shot("Opened by a notice")
        app.navigationBars["Conversation"].buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.tabBars.buttons["Guide"].firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 6))
    }

    /// Tapped from the lock screen while a page was open: the conversation comes over it, and closing leads back to it.
    func testATappedNoticeComesOverAnOpenPage() {
        launch("tap-later")
        let plans = app.tabBars.buttons["Plans"].firstMatch
        XCTAssertTrue(plans.waitForExistence(timeout: 15)); plans.tap()
        app.buttons["plans.preferences"].firstMatch.tap()
        let kept = app.switches["choices.personalise"].firstMatch
        XCTAssertTrue(kept.waitForExistence(timeout: 6))
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 15) || app.state == .runningBackgroundSuspended)
        app.activate()
        let conversation = app.navigationBars["Conversation"].firstMatch
        XCTAssertTrue(conversation.waitForExistence(timeout: 15))
        XCTAssertTrue(answer.waitForExistence(timeout: 15), "what the house wrote")
        shot("Over an open page")
        conversation.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(conversation.waitForNonExistence(timeout: 6))
        XCTAssertTrue(kept.wait(for: \.isHittable, toEqual: true, timeout: 6))
    }
}
