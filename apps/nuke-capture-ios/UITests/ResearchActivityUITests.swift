import XCTest

final class ResearchActivityUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(_ scenario: String = "navigation-garage", persona: String = "client") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", persona]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "profile", "NUKE_FIXTURE_SCENARIO": scenario,
                                 "NUKE_FIXTURE_SWITCH_ACCOUNT": "1"]
        app.launch()
        return app
    }

    private func openMap(_ app: XCUIApplication) {
        let entry = app.buttons["profile.research"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 12))
        for _ in 0..<4 where !entry.isHittable { app.swipeUp() }
        XCTAssertTrue(entry.isHittable)
        entry.tap()
    }

    private func openTopic(_ app: XCUIApplication) {
        openMap(app)
        let topic = app.buttons["research.topic.Fixture.Coupe"].firstMatch
        XCTAssertTrue(topic.waitForExistence(timeout: 10))
        XCTAssertTrue(topic.label.contains("4 events"))
        topic.tap()
    }

    func testProfileShowsActualInteractionsAndOpensTheirVehicle() {
        let app = launch()
        openTopic(app)
        let vehicle = app.buttons["research.vehicle.00000000-0000-4000-8000-00000000c001"]
        XCTAssertTrue(vehicle.waitForExistence(timeout: 10))
        for title in ["Browsed photos", "Opened vehicle profile"] {
            let event = app.staticTexts[title]
            for _ in 0..<5 {
                if event.exists && event.isHittable { break }
                app.swipeUp(velocity: .slow)
            }
            XCTAssertTrue(event.exists && event.isHittable, app.debugDescription)
        }
        let proof = XCTAttachment(screenshot: app.screenshot())
        proof.name = "Readable research activity"
        proof.lifetime = .keepAlways
        add(proof)
        for _ in 0..<5 {
            if vehicle.exists && vehicle.isHittable { break }
            app.swipeDown(velocity: .slow)
        }
        XCTAssertTrue(vehicle.exists && vehicle.isHittable, app.debugDescription)
        vehicle.tap()
        XCTAssertTrue(app.staticTexts["350 V8 Crate"].firstMatch.waitForExistence(timeout: 15))
    }

    func testWorkRecordShowsDeclaredAndSupportedSkillsFromResearch() {
        let app = launch()
        openMap(app)
        let work = app.buttons["research.work"]
        XCTAssertTrue(work.waitForExistence(timeout: 10))
        work.tap()
        let expertise = app.staticTexts["Expertise"].firstMatch
        XCTAssertTrue(expertise.waitForExistence(timeout: 12))
        let basis = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "2 direct · 12 corroborating")).firstMatch
        for _ in 0..<5 where !basis.exists { app.swipeUp() }
        XCTAssertTrue(basis.exists)
        XCTAssertTrue(app.staticTexts["Hand-entered · basis unavailable"].firstMatch.exists)
        app.navigationBars["Skills & work"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["research.topic.Fixture.Coupe"].waitForExistence(timeout: 10))
    }

    func testAccountSwitchHidesVisibleResearch() {
        let app = launch()
        openTopic(app)
        XCTAssertTrue(app.staticTexts["Opened vehicle profile"].waitForExistence(timeout: 10))
        app.buttons["fixture.switch-account"].tap()
        XCTAssertTrue(app.staticTexts["Sign in to see your research"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Opened vehicle profile"].exists)
    }

    func testEmptyAndWrongAccountReceiptsHaveDistinctStates() {
        let app = launch("research-empty")
        openMap(app)
        XCTAssertTrue(app.staticTexts["No research recorded"].waitForExistence(timeout: 10))
        app.terminate()
        let wrong = launch("research-wrong-account")
        openMap(wrong)
        XCTAssertTrue(wrong.staticTexts["Couldn’t load research activity"].waitForExistence(timeout: 10))
        XCTAssertTrue(wrong.buttons["Try again"].exists)
        XCTAssertFalse(wrong.staticTexts["Fixture Coupe"].exists)
    }

    func testSignedOutProfileHasNoPrivateResearchDoor() {
        let app = launch(persona: "visitor")
        XCTAssertTrue(app.staticTexts["Find a profile"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["profile.research"].exists)
    }
}
