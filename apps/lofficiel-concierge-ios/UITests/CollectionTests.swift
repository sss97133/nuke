import XCTest

/// A guest finds a piece without knowing its shop, collects it, sees what it all comes to, and asks the house for it.
/// The shelves are the live ones. The house is closed in these tests, so nothing can be sent.
final class CollectionTests: XCTestCase {
    private let app = XCUIApplication()

    private func launch(_ screen: String, live: Bool = false) {
        continueAfterFailure = false
        if !live { app.launchEnvironment["LOFFICIEL_GUIDE_TEST"] = "1" }
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = "2026-12-31"
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-31"
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = screen
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
    }
    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
    /// The label changes a moment after the tap.
    private func reads(_ element: XCUIElement, _ start: String) -> Bool {
        let change = expectation(for: NSPredicate(format: "label BEGINSWITH %@", start), evaluatedWith: element)
        return XCTWaiter.wait(for: [change], timeout: 5) == .completed
    }
    private func all(_ prefix: String) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
    }
    private func search(_ words: String) {
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText(words)
        let card = all("piece.card.").firstMatch
        // The app asks the shops twice by itself, thirteen seconds in all; then it offers to ask again.
        if !card.waitForExistence(timeout: 16) {
            let again = app.buttons["pieces.retry"].firstMatch
            // Short drags: a full swipe goes past it.
            for _ in 0..<10 where !(again.exists && again.isHittable) {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.32)),
                           withVelocity: .slow, thenHoldForDuration: 0.1)
            }
            if again.exists { again.tap() }
        }
        XCTAssertTrue(card.waitForExistence(timeout: 12), words)
    }
    private func reach(_ element: XCUIElement) {
        for _ in 0..<9 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable, element.debugDescription)
    }

    func testFromAWordToOneRequest() {
        launch("search")
        search("caftan")
        // The keyboard covers the foot of the page; the search key puts it away.
        if app.keyboards.buttons["Search"].firstMatch.exists { app.keyboards.buttons["Search"].firstMatch.tap() }
        capture("pieces found")
        let more = app.buttons["pieces.more"].firstMatch
        reach(more)
        more.tap()
        let saves = all("piece.save.")
        for n in 0..<3 {
            reach(saves.element(boundBy: n))
            saves.element(boundBy: n).tap()
            XCTAssertTrue(saves.element(boundBy: n).label.hasPrefix("Remove"), saves.element(boundBy: n).label)
        }
        // The piece's own page knows that it is collected.
        let card = all("piece.card.").element(boundBy: 0)
        reach(card)
        card.tap()
        let collect = app.buttons["piece.collect"].firstMatch
        XCTAssertTrue(collect.waitForExistence(timeout: 8))
        XCTAssertEqual(collect.label, "In your collection")
        sleep(3)
        capture("a piece")
        app.swipeDown(velocity: .fast)
        if collect.exists { app.swipeDown(velocity: .fast) }
        XCTAssertTrue(collect.waitForNonExistence(timeout: 6))

        // The search closes first, then its page.
        let done = app.buttons.matching(NSPredicate(format: "label IN {'Close', 'close', 'Cancel'}")).firstMatch
        if done.waitForExistence(timeout: 3) { done.tap() }
        let back = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        let plans = app.tabBars.buttons["Plans"].firstMatch
        XCTAssertTrue(plans.waitForExistence(timeout: 6))
        plans.tap()
        let row = app.buttons["plans.collection"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        reach(row)
        XCTAssertTrue(row.label.contains("3 pieces"), row.label)
        capture("plans")
        row.tap()

        let total = app.staticTexts["collection.total"].firstMatch
        XCTAssertTrue(total.waitForExistence(timeout: 8))
        // Money that is not euros is turned into euros at a day's rate, and the sum says so.
        let foreign = all("piece.card.").matching(NSPredicate(format: "label CONTAINS '$' OR label CONTAINS '£'")).count > 0
        let priced = NSPredicate(format: foreign ? "label BEGINSWITH 'About €'" : "label BEGINSWITH '€'")
        expectation(for: priced, evaluatedWith: total)
        waitForExpectations(timeout: 15)
        sleep(2)
        capture("the collection")

        app.buttons["collection.request"].firstMatch.tap()
        let send = app.buttons["collection.send"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 8))
        XCTAssertEqual(send.label, "Save on this phone")
        // A piece can be left out, and the house is asked for the rest.
        let pieces = app.switches.matching(NSPredicate(format: "label CONTAINS '€' OR label CONTAINS '$' OR label CONTAINS 'request'"))
        XCTAssertGreaterThanOrEqual(pieces.count, 3)
        capture("the request")
        send.tap()
        let result = app.staticTexts["request.result"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        XCTAssertEqual(result.label, "Not sent yet")
        capture("kept on the phone")
        app.buttons["request.remove"].firstMatch.tap()
    }

    func testAShopsShelfCollects() {
        // The shop windows are read from the island; a phone that never opened the app has none kept.
        launch("shopping", live: true)
        let window = all("window.").firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 20))
        window.tap()
        let save = all("piece.save.").firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 45))
        sleep(3)
        // Kept on the phone by a run that stopped halfway.
        if save.label.hasPrefix("Remove") { save.tap(); XCTAssertTrue(reads(save, "Add"), save.label) }
        save.tap()
        XCTAssertTrue(reads(save, "Remove"), save.label)
        capture("a shop's shelf")
        save.tap()
        XCTAssertTrue(reads(save, "Add"), save.label)
    }

    func testAnEmptyCollectionLeadsToTheShops() {
        launch("plans")
        let row = app.buttons["plans.collection"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        reach(row)
        capture("plans, nothing collected")
        row.tap()
        XCTAssertTrue(app.navigationBars["Shopping"].waitForExistence(timeout: 6))
    }

    /// What is on tonight comes before what is for sale.
    func testTheProgrammeStandsBeforeThePieces() {
        launch("search")
        search("black")
        if app.keyboards.buttons["Search"].firstMatch.exists { app.keyboards.buttons["Search"].firstMatch.tap() }
        let event = all("find.").firstMatch
        XCTAssertTrue(event.exists)
        XCTAssertLessThan(event.frame.minY, all("piece.card.").firstMatch.frame.minY)
        capture("a word with both")
    }

    func testWordsNobodySells() {
        launch("search")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("zzqx")
        XCTAssertTrue(app.staticTexts["No Results for “zzqx”"].waitForExistence(timeout: 30))
        XCTAssertEqual(all("piece.card.").count, 0)
    }
}
