import XCTest

/// Setting up an account, one question at a time, against the fixture backend (AccountPathFixtures).
final class AccountPathsUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// No mode: the fixture answers as a server without the reader does.
    private func launch(_ mode: String?) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "profile", "NUKE_FIXTURE_SCENARIO": "navigation-garage", "NUKE_FIXTURE_AGENTS": "new"]
        app.launchEnvironment["NUKE_FIXTURE_PATHS"] = mode
        app.launch()
        let no = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Don’t Allow"]
        if no.waitForExistence(timeout: 3) { no.tap() }
        return app
    }

    private func keep(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name; shot.lifetime = .keepAlways
        add(shot)
    }

    private func question(_ words: String, _ app: XCUIApplication, line: UInt = #line) {
        let shown = app.staticTexts.matching(NSPredicate(format: "identifier == 'account.question' AND label == %@", words)).firstMatch
        XCTAssertTrue(shown.waitForExistence(timeout: 12), "not asked: \(words)\n\(app.debugDescription)", line: line)
        // Asked where it is read: under the bar, not scrolled away by the answer before it.
        let bar = app.navigationBars.firstMatch.frame.maxY
        let end = Date().addingTimeInterval(5)
        while !(shown.exists && shown.frame.minY > bar && shown.frame.maxY < app.frame.maxY), Date() < end { usleep(200_000) }
        XCTAssertTrue(shown.exists && shown.frame.minY > bar && shown.frame.maxY < app.frame.maxY, "out of sight: \(words)", line: line)
    }

    private func row(_ way: String, _ says: String, _ app: XCUIApplication, line: UInt = #line) {
        let row = app.buttons["account.way.\(way)"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 12), app.debugDescription, line: line)
        XCTAssertTrue(row.label.contains(says), "\(way) says \(row.label), not \(says)", line: line)
    }

    func testANewPersonAnswersOneQuestionAtATime() {
        let app = launch("new")
        question("Which car is yours?", app)
        keep("1 car", app)
        let car = app.textFields["startCar.input"].firstMatch
        car.tap()
        car.typeText("1972 BMW 2002\n")
        XCTAssertTrue(app.buttons["startCar.pick"].waitForExistence(timeout: 10), app.debugDescription)
        keep("2 its photos", app)
        app.buttons["startCar.done"].tap()

        question("Which auction name is yours?", app)
        let name = app.textFields["auctionName.input"].firstMatch
        name.tap()
        name.typeText("roadster")
        let mine = app.buttons["auctionName.claim.20000000-0000-4000-8000-000000000601"].firstMatch
        XCTAssertTrue(mine.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Bring a Trailer · 2 listed · 1 won · 4 bids and comments"].exists, app.debugDescription)
        let keys = app.keyboards.firstMatch
        if keys.exists { XCTAssertLessThan(mine.frame.maxY, keys.frame.minY, "the first name is under the keyboard") }
        keep("3 names", app)
        mine.tap()
        let yes = app.buttons["Yes, it's me"].firstMatch
        XCTAssertTrue(yes.waitForExistence(timeout: 5), app.debugDescription)
        keep("4 is it you", app)
        yes.tap()

        question("Which photos show your cars?", app)
        keep("5 photos", app)
        app.buttons["account.photos.\(carID)"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["1972 BMW 2002"].waitForExistence(timeout: 8), app.debugDescription)
        app.buttons["startCar.done"].tap()
        app.buttons["account.skip"].firstMatch.tap()

        question("Do you use Claude or ChatGPT?", app)
        XCTAssertTrue(app.buttons["agent.connect.claude"].firstMatch.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(app.buttons.matching(identifier: "agent.connect.claude").count, 1, "offered twice")
        keep("6 assistant", app)
        app.buttons["account.skip"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["account.question"].waitForNonExistence(timeout: 8), "nothing is left to ask")
        XCTAssertTrue(app.buttons["agent.connect.claude"].firstMatch.waitForExistence(timeout: 8), "the profile's own row is back")
        keep("7 done", app)

        // Everything said is on the account sheet, and a name can be taken back there.
        app.buttons["Account"].firstMatch.tap()
        row("car", "1 car", app)
        row("auction_name", "Waiting", app)
        row("photos", "Skipped", app)
        row("assistant", "Skipped", app)
        keep("8 account", app)
        app.buttons["account.way.auction_name"].firstMatch.tap()
        let back = app.buttons["account.takeBack.20000000-0000-4000-8000-000000000601"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 8), app.debugDescription)
        keep("9 auction name", app)
        back.tap()
        XCTAssertTrue(app.staticTexts["The name leaves your account. You can enter it again."].waitForExistence(timeout: 8), app.debugDescription)
        keep("10 take back", app)
        app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", "Take back", back.identifier)).firstMatch.tap()
        XCTAssertTrue(back.waitForNonExistence(timeout: 8), app.debugDescription)
        app.navigationBars["Auction name"].buttons.firstMatch.tap()
        row("auction_name", "None yet", app)
        app.buttons["Done"].firstMatch.tap()
        question("Which auction name is yours?", app)
    }

    /// The id my_account_paths gives the car in the sample.
    private let carID = "c4b6a384-f5fd-46f7-9fb5-1f80a22b89b6"

    func testAnAssistantThatRanOutIsAskedAboutFirst() {
        let app = launch("ended")
        question("Your assistant's access ran out. Connect it again?", app)
        XCTAssertTrue(app.buttons["agent.connect.claude"].firstMatch.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(app.buttons["agent.connect.chatgpt"].exists, "only the one that ran out")
        keep("ran out", app)
    }

    func testAServerWithoutTheListDrawsNothing() {
        let app = launch(nil)
        XCTAssertTrue(app.buttons["profile.research"].firstMatch.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.staticTexts["account.question"].waitForExistence(timeout: 4), app.debugDescription)
        app.buttons["Account"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Sign Out"].firstMatch.waitForExistence(timeout: 8) || app.navigationBars["Account"].exists, app.debugDescription)
        XCTAssertFalse(app.buttons["account.way.car"].exists)
        keep("no list", app)
    }
}
