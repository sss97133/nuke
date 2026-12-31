import XCTest

/// Inbox, Review: "Whose car was it?", answered one car after the other against the fixture backend (WhoseCarFixtures).
final class WhoseCarUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func keep(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "NUKE-" + name; shot.lifetime = .keepAlways
        add(shot)
    }

    private func car(_ name: String, _ app: XCUIApplication, line: UInt = #line) {
        let shown = app.staticTexts.matching(NSPredicate(format: "identifier == 'whose.car' AND label == %@", name)).firstMatch
        XCTAssertTrue(shown.waitForExistence(timeout: 12), "not asked about \(name)\n\(app.debugDescription)", line: line)
    }

    private func saved(_ text: String, _ app: XCUIApplication, line: UInt = #line) {
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'whose.saved' AND label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 12), "not saved: \(text)\n\(app.debugDescription)", line: line)
    }

    func testEachAnswerBringsTheNextCar() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES"]
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "whose-car", "NUKE_FIXTURE_PHOTOS_STATUS": "off"]
        app.launch()
        let tab = app.tabBars.buttons["Inbox"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 20), app.debugDescription)
        tab.tap()
        let review = app.buttons["inbox.review"].firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 10), app.debugDescription)
        let asked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS 'Whose car was it?' AND label CONTAINS '1969 Ford Bronco' AND label CONTAINS '3 cars'"), object: review)
        XCTAssertEqual(XCTWaiter.wait(for: [asked], timeout: 10), .completed, review.label)
        keep("whoseInbox", app)
        review.tap()

        car("1969 Ford Bronco", app)
        XCTAssertFalse(app.staticTexts["No signatures waiting"].exists)
        for choice in ["whose.mine", "whose.notMine", "whose.changed", "whose.unknown"] {
            XCTAssertTrue(waitForHittable(app.buttons[choice].firstMatch), "\(choice) is out of reach")
        }
        keep("whoseAsked", app)
        app.buttons["whose.notMine"].firstMatch.tap()
        saved("1969 Ford Bronco: not yours. 54 sessions settled.", app)
        car("1985 Toyota Pickup", app)
        keep("whoseNext", app)

        app.buttons["whose.takeBack"].firstMatch.tap()
        car("1969 Ford Bronco", app)
        app.buttons["whose.mine"].firstMatch.tap()
        car("1985 Toyota Pickup", app)

        // A day has to be picked before it can be saved.
        app.buttons["whose.changed"].firstMatch.tap()
        let save = app.buttons["whose.save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(save.isEnabled)
        keep("whoseChanged", app)
        app.buttons["Cancel"].firstMatch.tap()
        app.buttons["whose.mine"].firstMatch.tap()

        car("1932 Ford Roadster", app)
        XCTAssertFalse(app.buttons["whose.changed"].exists, "one day of work can't have two owners")
        app.buttons["whose.unknown"].firstMatch.tap()
        saved("1932 Ford Roadster: you don't know.", app)
        XCTAssertTrue(app.staticTexts["whose.done"].waitForExistence(timeout: 10))
        keep("whoseDone", app)
    }
}
