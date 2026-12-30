import XCTest

/// A guest finds a table, a villa, a beach or a taxi, and can call or go there from its page.
/// The tests read whatever the island's lists hold: the beaches, the practical places and the
/// numbers come with the copies shipped in the app, and a test that needs one skips without it.
final class FindTests: XCTestCase {
    private let app = XCUIApplication()

    /// `live` runs the app as a guest has it: the lists are read from the server, not from what the phone kept.
    private func launch(_ screen: String = "search", live: Bool = false) {
        continueAfterFailure = false
        if !live { app.launchEnvironment["LOFFICIEL_GUIDE_TEST"] = "1" }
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

    private func openShelf(of name: String, titled title: String) {
        launch(live: true)
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        field.tap()
        field.typeText(name)
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'place.' AND label CONTAINS[c] %@", name)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        row.tap()
        XCTAssertTrue(self.title().waitForExistence(timeout: 6))
        let shelf = app.buttons["place.shelf"].firstMatch
        XCTAssertTrue(shelf.waitForExistence(timeout: 15), "No way to open what this place offers")
        reach(shelf)
        XCTAssertTrue(shelf.label.hasPrefix(title), shelf.label)
        XCTAssertNotNil(shelf.label.range(of: "As of [A-Z0-9]", options: .regularExpression), shelf.label)
        capture(name + " page")
        shelf.tap()
    }

    /// A menu reads by section, whole, and says how old it is. A dish isn't something to order here.
    func testARestaurantOpensItsMenu() {
        openShelf(of: "Bagatelle", titled: "Menu")
        let menu = app.descendants(matching: .any)["shelf.menu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "\\d+ on the menu · as of .+")).firstMatch.waitForExistence(timeout: 6))
        capture("menu")
        XCTAssertFalse(app.buttons["Request this piece"].exists)
        app.swipeUp()
        capture("menu below")
    }

    /// A shop opens on its pieces, and a piece on the request for it.
    func testAShopOpensItsPieces() {
        openShelf(of: "Vilebrequin", titled: "Shop")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[\\d,]+ pieces · as of .+")).firstMatch.waitForExistence(timeout: 12))
        sleep(4)
        capture("shop")
        let piece = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'trunks' OR label CONTAINS[c] 'swim'")).firstMatch
        XCTAssertTrue(piece.waitForExistence(timeout: 6))
        piece.tap()
        XCTAssertTrue(app.buttons["Request this piece"].waitForExistence(timeout: 6))
        sleep(3)
        capture("piece")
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

    /// The number, the bars and the rows are one count, and the page a row opens is about the chosen night.
    func testVillasFreeForAStay() throws {
        launch()
        let row = app.buttons["kind.villas"].firstMatch
        try XCTSkipUnless(row.waitForExistence(timeout: 15), "No villa calendar could be read")
        reach(row)
        let said = row.label
        row.tap()
        XCTAssertTrue(app.navigationBars["Villas"].waitForExistence(timeout: 5))
        let free = app.staticTexts["villas.free"].firstMatch, stay = app.staticTexts["villas.stay"].firstMatch
        XCTAssertTrue(free.waitForExistence(timeout: 15))
        func count() -> Int { free.label.hasPrefix("No ") ? 0 : Int(free.label.prefix { $0.isNumber }) ?? -1 }
        XCTAssertTrue(stay.label.hasPrefix("Tonight"), stay.label)
        if said.contains("free tonight") { XCTAssertTrue(said.contains("\(count()) free tonight"), said + " / " + free.label) }
        capture("villas tonight")

        let first = stay.label, bars = app.descendants(matching: .any)["villas.arrival"].firstMatch
        bars.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5)).tap()
        XCTAssertNotEqual(stay.label, first)
        XCTAssertGreaterThan(count(), 0, stay.label)
        XCTAssertTrue((bars.value as? String ?? "").contains("\(count()) villas free"), bars.value as? String ?? "")

        // Sliding goes on from there, and a longer stay never has more villas.
        bars.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: bars.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)))
        let slid = stay.label, one = count()
        XCTAssertTrue(slid.hasPrefix("The night of "), slid)
        app.segmentedControls["villas.nights"].buttons["7"].tap()
        XCTAssertLessThanOrEqual(count(), one)
        XCTAssertGreaterThan(count(), 0, stay.label)
        capture("villas for a week in January")

        let villa = buttons("villas.row.").firstMatch
        reach(villa)
        villa.tap()
        XCTAssertTrue(app.buttons["dossier.close"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(app.descendants(matching: .any)["dossier.nights"].firstMatch.waitForExistence(timeout: 10))
        // The page is about the chosen night, not tonight.
        let state = app.buttons["dossier.state"].firstMatch
        XCTAssertTrue(state.label.hasPrefix("Marked free"), state.label)
        XCTAssertFalse(state.label.contains("tonight"), state.label)
        capture("villa page")
        app.swipeUp()
        capture("villa nights and rates")
        app.buttons["dossier.close"].firstMatch.tap()
        XCTAssertTrue(free.waitForExistence(timeout: 5))
    }

    /// The yacht list is a page here and a sheet over the map; both open the same yacht.
    func testYachtsHaveAPage() throws {
        launch()
        let row = app.buttons["kind.yachts"].firstMatch
        try XCTSkipUnless(row.waitForExistence(timeout: 15), "No yacht signal could be read")
        reach(row)
        row.tap()
        XCTAssertTrue(app.navigationBars["Yachts"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Done"].exists)
        let yacht = app.buttons.matching(NSPredicate(format: "identifier IN {'yachts.profile', 'yachts.row'}")).firstMatch
        XCTAssertTrue(yacht.waitForExistence(timeout: 10))
        capture("yachts")
        yacht.tap()
        XCTAssertTrue(app.descendants(matching: .any)["vessel.signal"].firstMatch.waitForExistence(timeout: 6))
        capture("yacht page")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Yachts"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Search"].waitForExistence(timeout: 5))
    }
}
