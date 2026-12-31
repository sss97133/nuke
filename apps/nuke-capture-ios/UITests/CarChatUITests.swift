import XCTest

/// The chats about a car on its page, against the fixture backend (CarChatFixtures).
final class CarChatUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(_ mode: String?, page: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES"]
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "navigation-garage"]
        if page { app.launchEnvironment["NUKE_DEBUG_VEHICLE_ID"] = "00000000-0000-4000-8000-00000000c001" }
        app.launchEnvironment["NUKE_FIXTURE_CHATS"] = mode
        app.launch()
        waitForForeground(app)
        return app
    }
    private func keep(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }
    private func any(_ id: String, _ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    private func text(_ words: String, _ app: XCUIApplication) -> XCUIElement { app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", words)).firstMatch }
    private func reach(_ element: XCUIElement, _ app: XCUIApplication) {
        XCTAssertTrue(element.waitForExistence(timeout: 20), app.debugDescription)
        for _ in 0..<6 where !(element.isHittable && element.frame.midY < app.frame.maxY - 60) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(waitForHittable(element), app.debugDescription)
    }

    /// Write, see it taken and worked on, answer a question by a tap, open what an earlier chat made.
    func testWritingToTheAgentFromTheCarsPage() {
        let app = launch("1")
        reach(any("vehicle.chats.new", app), app); keep("Car page with chats", app)
        any("vehicle.chats.new", app).tap()
        let field = any("chat.field", app); XCTAssertTrue(field.waitForExistence(timeout: 10)); field.tap()
        field.typeText("Which speakers are drawn where?"); keep("Writing", app); any("chat.send", app).tap()
        XCTAssertTrue(any("chat.working", app).waitForExistence(timeout: 15), app.debugDescription); keep("Working", app)
        let choice = any("chat.choice.0", app); XCTAssertTrue(choice.waitForExistence(timeout: 20), app.debugDescription); keep("Asking", app); choice.tap()
        XCTAssertTrue(text("The eight speaker wires stay", app).waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(any("chat.choice.0", app).exists, "an answered question has no buttons left"); keep("Answered", app)

        app.navigationBars.buttons.firstMatch.tap()
        let earlier = any("vehicle.chat.00000000-0000-4000-8000-0000000ca701", app); reach(earlier, app); earlier.tap()
        XCTAssertTrue(any("chat.file", app).waitForExistence(timeout: 10)); XCTAssertTrue(any("chat.keep-working", app).exists); sleep(2); keep("Finished work with its sheet", app)
    }

    /// A chat held elsewhere opens as it was, and writing in it goes on in a new one that names it.
    func testAChatFromAnotherDoorGoesOnHere() {
        let app = launch("1")
        reach(any("vehicle.chats.all", app), app); any("vehicle.chats.all", app).tap()
        let old = any("chats.00000000-0000-4000-8000-0000000ca702", app); XCTAssertTrue(old.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(any("chats.touched", app).exists); keep("All chats", app); old.tap()
        XCTAssertTrue(text("cannot seal", app).waitForExistence(timeout: 10), app.debugDescription); keep("An older chat", app)
        let field = any("chat.field", app); field.tap(); field.typeText("Go on with the pump"); any("chat.send", app).tap()
        XCTAssertTrue(app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Goes on from")).firstMatch.waitForExistence(timeout: 15), app.debugDescription); keep("Going on from it", app)
    }

    func testAComputerThatSleepsIsNamed() {
        let app = launch("away")
        reach(any("vehicle.chats.new", app), app); any("vehicle.chats.new", app).tap()
        let field = any("chat.field", app); XCTAssertTrue(field.waitForExistence(timeout: 10)); field.tap(); field.typeText("Hello"); any("chat.send", app).tap()
        XCTAssertTrue(text("Workshop Mac hasn't answered since", app).waitForExistence(timeout: 15), app.debugDescription); keep("The computer sleeps", app)
    }

    /// "Ask this car's agent" on a garage card leads to the same chats, not to a second place to talk.
    func testTheGarageCardOpensTheSameChats() {
        let app = launch("1", page: false)
        let garage = app.tabBars.buttons["Garage"].firstMatch; XCTAssertTrue(garage.waitForExistence(timeout: 30)); garage.tap()
        let card = any("garage.vehicle.profile.00000000-0000-4000-8000-00000000c001", app); reach(card, app); card.press(forDuration: 1.2)
        let ask = app.buttons["Ask this car's agent"].firstMatch; XCTAssertTrue(ask.waitForExistence(timeout: 10), app.debugDescription); ask.tap()
        let old = any("chats.00000000-0000-4000-8000-0000000ca702", app); XCTAssertTrue(old.waitForExistence(timeout: 15), app.debugDescription); keep("From the garage", app)
        app.buttons["Done"].firstMatch.tap(); XCTAssertTrue(waitForHittable(garage))
    }

    /// Nobody else's page changes: without chats and without a computer there is no section at all.
    func testNoChatsNoSection() {
        let app = launch(nil)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "vehicle.title.token.")).firstMatch.waitForExistence(timeout: 30))
        sleep(3); XCTAssertFalse(any("vehicle.chats", app).exists)
    }
}
