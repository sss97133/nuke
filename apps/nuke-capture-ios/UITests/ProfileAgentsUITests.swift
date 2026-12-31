import XCTest

/// The Agents section on the account's own profile, against the fixture backend (AgentFixtures).
final class ProfileAgentsUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// No mode: the fixture answers as a server without the reader does.
    private func launch(_ mode: String?) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "profile", "NUKE_FIXTURE_SCENARIO": "navigation-garage"]
        app.launchEnvironment["NUKE_FIXTURE_AGENTS"] = mode
        app.launch()
        // A fresh simulator asks for the photo library over the profile.
        let no = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Don’t Allow"]
        if no.waitForExistence(timeout: 3) { no.tap() }
        return app
    }

    private func reach(_ element: XCUIElement, in app: XCUIApplication, swipes: Int = 6) {
        _ = element.waitForExistence(timeout: 12)
        // A row with a sliver on screen is hittable, but a tap lands on its middle: that has to be on screen too.
        let bottom = app.windows.firstMatch.frame.maxY - 40
        for _ in 0..<swipes where !(element.exists && element.isHittable && element.frame.midY < bottom) {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(waitForHittable(element), app.debugDescription)
    }

    private func keep(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name; shot.lifetime = .keepAlways
        add(shot)
    }

    private func text(_ words: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", words, words)).firstMatch
    }

    /// Row → page → a day, a range, a photo with what was said, the car, and Disconnect only after its confirmation.
    func testAnAgentsRowOpensWhatItUsedAndMade() {
        let app = launch("1")
        keep("Profile, first screen", app)
        let claude = app.buttons["profile.agent.claude"].firstMatch
        reach(claude, in: app)
        XCTAssertTrue(claude.label.contains("48 photos read · 3 facts on 1 car"), claude.label)
        XCTAssertTrue(claude.label.contains("Plan limit hit today"), claude.label)
        let code = app.buttons["profile.agent.api"].firstMatch
        reach(code, in: app)
        XCTAssertTrue(code.label.contains("18 of 20 photo reads finished in 30 days"), code.label)
        XCTAssertTrue(app.staticTexts["2 of 5 agents connected"].exists, app.debugDescription)
        keep("Profile with Agents", app)
        claude.tap()

        let reads = app.staticTexts["agent.reads"].firstMatch
        waitForForegroundAndElement(app, reads)
        XCTAssertTrue(reads.label.contains("photo reads finished"), reads.label)
        for words in ["On your plan", "On demand", "The rest", "attempts priced", "Nothing was billed for reads on your plan"] {
            XCTAssertTrue(text(words, in: app).exists, words)
        }
        keep("Agent page", app)
        let month = reads.label
        app.buttons["90 days"].firstMatch.tap()
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND label != %@", month), object: reads)
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 10), .completed, "90 days states its own total and dates")
        keep("Agent page, 90 days", app)

        app.swipeUp(velocity: .slow)
        let first = app.buttons["agent.photo.20000000-0000-4000-8000-000000001001"].firstMatch
        reach(first, in: app)
        keep("Agent photos", app)
        first.tap()
        XCTAssertTrue(text("The engine bay of a fixture car.", in: app).waitForExistence(timeout: 10), app.debugDescription)
        keep("A photo and what the agent said", app)
        XCTAssertTrue(text("Surface rust", in: app).exists, "the same photo's deep read sits with its first read: \(app.debugDescription)")
        XCTAssertTrue(app.buttons["1973 Fixture Coupe"].exists, "the photo names the car it opens")
        XCTAssertFalse(text("Another reader", in: app).exists)
        app.buttons["Done"].firstMatch.tap()
        app.buttons["agent.photo.20000000-0000-4000-8000-000000001002"].firstMatch.tap()
        XCTAssertTrue(text("Not on a car yet", in: app).waitForExistence(timeout: 10), app.debugDescription)
        keep("A photo on no car yet", app)
        app.buttons["Done"].firstMatch.tap()
        app.buttons["agent.photo.20000000-0000-4000-8000-000000001003"].firstMatch.tap()
        XCTAssertTrue(text("No answers recorded for this read.", in: app).waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(text("Another reader", in: app).exists, "its own read, or that it has none: never another reader's")
        keep("A read with no answers", app)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertFalse(app.buttons["agent.photo.20000000-0000-4000-8000-000000001004"].exists, "an id whose row stays back draws no tile")

        let car = app.buttons["agent.car.00000000-0000-4000-8000-00000000c001"].firstMatch
        reach(car, in: app)
        car.tap()
        XCTAssertTrue(app.staticTexts["350 V8 Crate"].firstMatch.waitForExistence(timeout: 15), "the car's own page")
        app.navigationBars.buttons.firstMatch.tap()

        let disconnect = app.buttons.matching(NSPredicate(format: "label == %@", "Disconnect")).firstMatch
        reach(disconnect, in: app, swipes: 8)
        keep("Sign-ins", app)
        let header = text("Sign-ins · 2", in: app)
        let writes = app.descendants(matching: .any)["fixture.writes"]
        XCTAssertTrue(header.exists, app.debugDescription)
        disconnect.tap()
        XCTAssertTrue(text("This ends the sign-in last seen ", in: app).waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(text("m ago. What it filed stays.", in: app).exists)
        XCTAssertFalse(writes.label.contains("disconnect_assistant"), "asking ends nothing")
        keep("Disconnect confirmation", app)
        // The question's own button is the one that can be tapped; the rows behind it can't.
        app.buttons.matching(NSPredicate(format: "label == %@", "Disconnect")).allElementsBoundByIndex.first { $0.isHittable }?.tap()
        XCTAssertTrue(header.waitForNonExistence(timeout: 10), "one sign-in ended, the other stays")
        XCTAssertTrue(text("That sign-in has ended.", in: app).waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(disconnect.waitForExistence(timeout: 5))
        XCTAssertEqual(writes.label.components(separatedBy: "disconnect_assistant").count, 2, "the writer ran once: \(writes.label)")
    }

    /// No photo reads in the range is said for the range, and the plan's own page is still one tap away.
    func testAnAgentWithNoReadsStillOpensItsPlan() {
        let app = launch("1")
        let chatgpt = app.buttons["profile.agent.chatgpt"].firstMatch
        reach(chatgpt, in: app)
        XCTAssertTrue(chatgpt.label.contains("No photo reads recorded in 30 days"), chatgpt.label)
        chatgpt.tap()
        let plan = app.buttons["What's left on your plan"].firstMatch
        waitForForegroundAndElement(app, plan)
        app.buttons["7 days"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No photo reads recorded in 7 days"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(plan.exists)
        keep("Agent page, no reads", app)
    }

    /// The request to end a sign-in fails: the sign-in stays, and the page says so.
    func testAFailedDisconnectSaysItIsStillConnected() {
        let app = launch("stuck")
        let claude = app.buttons["profile.agent.claude"].firstMatch
        reach(claude, in: app)
        claude.tap()
        let disconnect = app.buttons.matching(NSPredicate(format: "label == %@", "Disconnect")).firstMatch
        reach(disconnect, in: app, swipes: 12)
        disconnect.tap()
        XCTAssertTrue(text("What it filed stays.", in: app).waitForExistence(timeout: 5))
        app.buttons.matching(NSPredicate(format: "label == %@", "Disconnect")).allElementsBoundByIndex.first { $0.isHittable }?.tap()
        XCTAssertTrue(text("It is still connected: the request failed.", in: app).waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(text("Sign-ins · 2", in: app).exists)
        keep("Disconnect failed", app)
    }

    /// An account no agent has touched gets one row of names; a platform that takes no address in its link gets the steps.
    func testAnUnusedAgentConnectsFromOneRow() {
        let app = launch("new")
        let chatgpt = app.buttons["agent.connect.chatgpt"].firstMatch
        reach(chatgpt, in: app)
        XCTAssertFalse(app.buttons["profile.agent.claude"].exists, "nothing recorded, so no row and no zero")
        XCTAssertTrue(app.buttons["agent.connect.claude"].exists && app.buttons["agent.connect.grok"].exists)
        keep("Profile with no agent yet", app)
        chatgpt.tap()
        let copy = app.buttons["agent.copy"].firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["https://nuke.ag/mcp"].exists)
        XCTAssertTrue(text("Press the plus", in: app).exists && app.buttons["agent.open"].exists)
        keep("Connect sheet", app)
        copy.tap()
        XCTAssertEqual(copy.label, "Copied")
    }

    /// A failed read is said, with a way to ask again. It never looks like an account with no agents.
    func testAFailedReadIsNeitherEmptyNorZero() {
        let app = launch("down")
        let header = app.staticTexts["Agents"].firstMatch
        reach(header, in: app)
        app.swipeUp(velocity: .slow)
        keep("Profile, agents not loaded", app)
        XCTAssertTrue(app.buttons["Try again"].firstMatch.exists, app.debugDescription)
        XCTAssertFalse(app.buttons["agent.connect.claude"].exists || app.buttons["profile.agent.claude"].exists)
    }

    /// Refused from the first read: the profile's one sign-in message, and nothing beside it.
    func testARefusedReadIsTheProfilesOneSignInMessage() {
        let app = launch("denied")
        reach(text("Sign in to see your garage", in: app), in: app)
        keep("Profile, read refused", app)
        XCTAssertFalse(app.staticTexts["Agents"].exists || app.buttons["Try again"].exists, app.debugDescription)
    }

    /// The session can't be renewed once the profile is up: what is on screen stays, and the agent's page says why the rest won't load.
    func testALapsedSessionKeepsWhatIsOnScreen() {
        let app = launch("lapsed")
        let claude = app.buttons["profile.agent.claude"].firstMatch
        reach(claude, in: app)
        XCUIDevice.shared.press(.home)
        app.activate()
        waitForForegroundAndElement(app, claude)
        XCTAssertFalse(text("Sign in to see your garage", in: app).waitForExistence(timeout: 4), "a refused refresh is not a signed-out profile")
        XCTAssertTrue(claude.exists)
        claude.tap()
        XCTAssertTrue(text("Your session has ended", in: app).waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(app.staticTexts["agent.reads"].firstMatch.exists, "the month already read stays")
        keep("Agent page, session ended", app)
    }

    func testAServerWithoutTheReaderShowsNoSection() {
        let app = launch(nil)
        reach(app.staticTexts["Builder history"].firstMatch, in: app)
        XCTAssertFalse(app.staticTexts["Agents"].firstMatch.waitForExistence(timeout: 2))
    }

    /// Off and on again from the profile, with whose plan it uses beside it; a change the server refuses goes back.
    func testPhotoReadingIsSwitchedFromTheProfile() {
        var app = launch("1")
        var row = app.switches["profile.photoReading"].firstMatch
        reachClear(row, in: app)
        XCTAssertEqual(row.value as? String, "1")
        XCTAssertTrue(text("Uses your Claude plan · 43 reads, 1.24M tokens today", in: app).exists, app.debugDescription)
        keep("Photo reading, on", app)
        flip(row)
        XCTAssertTrue(text("Off since Dec 16 · 28 photos waiting", in: app).waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(row.value as? String, "0")
        keep("Photo reading, off", app)
        flip(row)
        XCTAssertTrue(text("Uses your Claude plan", in: app).waitForExistence(timeout: 10))
        app.terminate()

        app = launch("stuck")
        row = app.switches["profile.photoReading"].firstMatch
        reachClear(row, in: app)
        flip(row)
        XCTAssertTrue(text("Not changed: the request failed.", in: app).waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(row.value as? String, "1", "it still says what the server has")
    }

    /// Hittable is not enough for a tap at the edge: the search field floats over the bottom of the list.
    private func reachClear(_ row: XCUIElement, in app: XCUIApplication) {
        reach(row, in: app)
        if row.frame.maxY > app.windows.firstMatch.frame.maxY - 160 { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(waitForHittable(row), app.debugDescription)
    }

    /// The row is the whole element; its control is at the trailing edge.
    private func flip(_ row: XCUIElement) { row.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
}
