import XCTest

/// A guest finds a table, a villa, a beach or a taxi, and can call or go there from its page.
/// The tests read whatever the island's lists hold: the beaches, the practical places and the
/// numbers come with the copies shipped in the app, and a test that needs one skips without it.
final class FindTests: XCTestCase {
    private let app = XCUIApplication()

    private func launch(_ screen: String = "search") {
        continueAfterFailure = false
        app.launchEnvironment["LOFFICIEL_GUIDE_TEST"] = "1"
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = "2026-12-24"
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-24"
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
    private func reach(_ element: XCUIElement) {
        for _ in 0..<12 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable, element.debugDescription)
    }
    private func buttons(_ prefix: String) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
    }
    private func title() -> XCUIElement { app.staticTexts["place.title"].firstMatch }

    /// The request comes first, then the ways to get there, each big enough for a thumb.
    func testAPlacePageLeadsThere() {
        launch()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        field.tap()
        field.typeText("Eden Rock")
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'place.' AND label CONTAINS[c] 'Eden Rock'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        row.tap()
        XCTAssertTrue(title().waitForExistence(timeout: 6))
        let ask = app.buttons["request.commit"].firstMatch, route = app.buttons["place.directions"].firstMatch
        XCTAssertTrue(ask.exists)
        XCTAssertTrue(route.exists)
        XCTAssertLessThan(ask.frame.minY, route.frame.minY)
        for id in ["place.call", "place.directions", "place.map", "place.instagram", "place.site"] {
            let link = app.buttons[id].firstMatch
            guard link.exists else { continue }
            XCTAssertGreaterThanOrEqual(link.frame.height, 44, id)
            XCTAssertFalse(link.label.contains("↗"), id)
        }
        let call = app.buttons["place.call"].firstMatch
        if call.exists { XCTAssertNotNil(call.label.rangeOfCharacter(from: .decimalDigits), call.label) }
        capture("place page")
    }

    /// The page says when the restaurants were read, and never that a table is there now.
    func testTonightsTables() throws {
        launch()
        let tables = app.buttons["kind.tables"].firstMatch
        try XCTSkipUnless(tables.waitForExistence(timeout: 10), "No restaurant was read for tonight")
        reach(tables)
        tables.tap()
        XCTAssertTrue(app.navigationBars["Tables tonight"].waitForExistence(timeout: 5))
        let checked = app.staticTexts["tables.checked"].firstMatch
        XCTAssertTrue(checked.waitForExistence(timeout: 8))
        XCTAssertTrue(checked.label.hasPrefix("Checked "), checked.label)
        let groups = ["Had a table when checked", "By request", "Full when checked"]
        XCTAssertTrue(groups.contains { app.staticTexts[$0.uppercased()].firstMatch.exists })
        for word in ["Recheck", "sevenrooms", "zenchef", "Table available"] {
            XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", word)).firstMatch.exists, word)
        }
        capture("tables tonight")
        buttons("tables.row.").firstMatch.tap()
        XCTAssertTrue(title().waitForExistence(timeout: 5))
        reach(app.staticTexts["place.tables"].firstMatch)
        capture("tables on the place page")
    }

    /// A few openings stand above the restaurants, or none do when nothing was open.
    func testEatAndDrinkLeadsToTonightsTables() throws {
        launch()
        let kind = app.buttons["kind.restaurant"].firstMatch
        XCTAssertTrue(kind.waitForExistence(timeout: 6))
        reach(kind)
        kind.tap()
        XCTAssertTrue(app.navigationBars["Eat & drink"].waitForExistence(timeout: 5))
        let all = app.buttons["browse.tables"].firstMatch
        try XCTSkipUnless(all.waitForExistence(timeout: 8), "No restaurant had a table when checked")
        XCTAssertLessThanOrEqual(buttons("tables.row.").count, 5)
        capture("eat and drink")
        reach(all)
        all.tap()
        XCTAssertTrue(app.navigationBars["Tables tonight"].waitForExistence(timeout: 5))
    }

    func testABeachTakesNoRequest() throws {
        launch()
        let beaches = app.buttons["kind.beach"].firstMatch
        try XCTSkipUnless(beaches.waitForExistence(timeout: 6), "No beach in the app's lists")
        reach(beaches)
        beaches.tap()
        XCTAssertTrue(app.navigationBars["Beaches"].waitForExistence(timeout: 5))
        capture("beaches")
        buttons("place.beach:").firstMatch.tap()
        XCTAssertTrue(title().waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["request.commit"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["place.coming"].firstMatch.exists)
        capture("beach page")
    }
}
