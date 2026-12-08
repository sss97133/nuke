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

    func testWorkWitnessShowsExactPerformedComparisonAndHidesOnAccountSwitch() {
        let app = launch("research-work")
        openMap(app)
        let fields = app.buttons["research.fields.overview"]
        XCTAssertTrue(fields.waitForExistence(timeout: 12))
        fields.tap()
        XCTAssertTrue(app.buttons["research.panel.seller"].label.contains("1 topic"))
        let topic = app.buttons["research.topic.Fixture.Coupe"]
        XCTAssertTrue(topic.label.contains("5 events"))
        topic.tap()
        XCTAssertTrue(app.buttons["research.panel.seller"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["research.panel.seller"].label.contains("1973 Fixture Coupe"))
        let work = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Work on these vehicles")).firstMatch
        XCTAssertTrue(work.waitForExistence(timeout: 12))
        let detail = XCTAttachment(screenshot: app.screenshot())
        detail.name = "Card field and work on the same topic"; detail.lifetime = .keepAlways; add(detail)
        work.tap()
        let requested = app.buttons["research.work.source.00000000-0000-4000-8000-00000000e904"]
        for _ in 0..<6 where !requested.isHittable { app.swipeUp() }
        XCTAssertTrue(requested.isHittable)
        requested.tap()
        XCTAssertTrue(app.staticTexts["Corroborating evidence against the requested specification"].waitForExistence(timeout: 12))
        func contains(_ text: String) -> Bool {
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@", text, text)).firstMatch.exists
        }
        let top = XCTAttachment(screenshot: app.screenshot())
        top.name = "Work witness and requested field"; top.lifetime = .keepAlways; add(top)
        XCTAssertTrue(contains("2023-04-18"))
        XCTAssertTrue(contains("TIG welding"))
        let source = app.descendants(matching: .any)["research.work.web.counterpart"].firstMatch
        for _ in 0..<4 where !source.isHittable { app.swipeUp() }
        XCTAssertTrue(source.isHittable)
        XCTAssertTrue(app.staticTexts["Different process"].exists)
        XCTAssertTrue(app.staticTexts["Different material"].exists)
        XCTAssertTrue(contains("MIG welding"))
        let screen = XCTAttachment(screenshot: app.screenshot())
        screen.name = "Requested and performed job fields"; screen.lifetime = .keepAlways; add(screen)
        app.buttons["fixture.switch-account"].tap()
        XCTAssertTrue(app.staticTexts["Sign in to see your work evidence"].waitForExistence(timeout: 10))
        XCTAssertFalse(source.exists)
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
