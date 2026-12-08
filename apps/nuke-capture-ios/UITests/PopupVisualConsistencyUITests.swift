import XCTest

final class PopupVisualConsistencyUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testListingSourceAndClockKeepTheirSubjectAndReturn() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_FIXTURE_SCENARIO": "social-browse",
                                 "NUKE_FIXTURE_CARD_CLAIMS": "1"]
        app.launch()
        let source = app.buttons["card-zone-source"].firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 25), app.debugDescription)
        revealPopupCardControl(source, in: app)
        XCTAssertTrue(waitForHittable(source), app.debugDescription)
        source.tap()
        XCTAssertTrue(app.navigationBars["Listing source"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Coupe"].exists, app.debugDescription)
        reveal(app.buttons["source.open-listing"], in: app.scrollViews["source.content"])
        XCTAssertTrue(app.buttons["source.open-listing"].isHittable, app.debugDescription)
        XCTAssertFalse(app.staticTexts["vehicle_pulse"].exists)
        capture(app, "Listing source")
        app.buttons["Done"].firstMatch.tap()
        let clock = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Time left,")).firstMatch
        XCTAssertTrue(clock.waitForExistence(timeout: 10), app.debugDescription)
        revealPopupCardControl(clock, in: app)
        XCTAssertTrue(waitForHittable(clock), app.debugDescription)
        clock.tap()
        XCTAssertTrue(app.navigationBars["Auction clock"].waitForExistence(timeout: 10), app.debugDescription)
        // A vehicle-level bid counter must not be presented as this listing's count.
        XCTAssertTrue(app.staticTexts["Unavailable for this listing"].exists, app.debugDescription)
        // SwiftUI Link is exposed as a Link on iOS 27 and a Button on iOS 26.
        let auctionLink = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Open auction")).firstMatch
        XCTAssertTrue(auctionLink.exists, app.debugDescription)
        reveal(auctionLink, in: app.scrollViews["clock.content"])
        XCTAssertTrue(auctionLink.isHittable, app.debugDescription)
        capture(app, "Listing clock")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(source.waitForExistence(timeout: 10))
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    /// The app's actual reader and artwork bytes, never a fixture image or a seeded design claim.
    func testRealPeriodArtworkKeepsItsCitationsAndModelAction() throws {
        let env = ProcessInfo.processInfo.environment
        guard let id = env["NUKE_UI_ARTWORK_VEHICLE_ID"], UUID(uuidString: id) != nil,
              let make = env["NUKE_UI_ARTWORK_MAKE"], let model = env["NUKE_UI_ARTWORK_MODEL"] else {
            throw XCTSkip("Supply the real vehicle and structured make/model with cited period artwork")
        }
        let app = XCUIApplication()
        app.launchEnvironment = ["NUKE_DEBUG_VEHICLE_ID": id, "NUKE_DEBUG_PRESENT_VEHICLE": "1"]
        app.launch()
        let identity = app.buttons["vehicle.title.token.make"].firstMatch
        let modelToken = app.buttons["vehicle.title.token.model"].firstMatch
        XCTAssertTrue(identity.waitForExistence(timeout: 45), app.debugDescription)
        XCTAssertEqual(identity.label.lowercased(), make.lowercased())
        XCTAssertTrue(modelToken.label.localizedCaseInsensitiveContains(model))
        for token in [identity, modelToken] {
            let art = token.descendants(matching: .any)["vehicle-identity-reference-art"].firstMatch
            XCTAssertTrue(art.waitForExistence(timeout: 30), "Each cited make/model image must decode before visual acceptance")
        }
        capture(app, "Real period identity")
        identity.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Make artwork source"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["Model artwork source"].exists, app.debugDescription)
        capture(app, "Period identity citations")
        // Dismiss the native context menu without opening an external source.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.9)).tap()
        XCTAssertTrue(waitForHittable(identity), app.debugDescription)
        let cohort = app.buttons["vehicle.title.cohort"]
        XCTAssertTrue(waitForHittable(cohort), app.debugDescription)
        cohort.tap()
        XCTAssertTrue(app.descendants(matching: .any)["cohort.document"].firstMatch.waitForExistence(timeout: 15), app.debugDescription)
        capture(app, "Model destination")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(identity.waitForExistence(timeout: 15) && identity.isHittable, app.debugDescription)
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func reveal(_ element: XCUIElement, in scroll: XCUIElement) {
        for _ in 0..<4 {
            if element.isHittable { return }
            scroll.swipeUp(velocity: .slow)
        }
    }
}

/// Large text can put a card's lower controls below the initial viewport.
/// Scroll the feed gutter without paging the photo or invoking a card action.
func revealPopupCardControl(_ control: XCUIElement, in app: XCUIApplication) {
    for _ in 0..<4 {
        if control.exists && control.isHittable { return }
        let dy: CGFloat = control.frame.midY < 150 ? 240 : -240
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.65))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: dy)),
                    withVelocity: .slow, thenHoldForDuration: 0.1)
    }
}
