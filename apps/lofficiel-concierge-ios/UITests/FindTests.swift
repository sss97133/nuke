import XCTest

/// A guest finds a table, a villa, a beach or a taxi, and can call or go there from its page.
/// The tests read whatever the island's lists hold: the beaches, the practical places and the
/// numbers come with the copies shipped in the app, and a test that needs one skips without it.
final class FindTests: XCTestCase {
    private let app = XCUIApplication()

    /// A phone started a moment ago reaches no server at all for its first minutes. These tests read the island's lists, so
    /// they wait until it does.
    override class func setUp() {
        super.setUp()
        let request = URLRequest(url: URL(string: "https://qkgaybvrernstplzjaam.supabase.co/rest/v1/")!,
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        let end = Date.now.addingTimeInterval(360)
        var reached = false
        while !reached, Date.now < end {
            let answered = DispatchSemaphore(value: 0)
            URLSession.shared.dataTask(with: request) { _, response, _ in
                reached = response != nil
                answered.signal()
            }.resume()
            answered.wait()
            if !reached { Thread.sleep(forTimeInterval: 2) }
        }
    }

    /// `live` runs the app as a guest has it: the lists are read from the server, not from what the phone kept.
    private func launch(_ screen: String = "search", live: Bool = false, today: String = "2026-12-24") {
        continueAfterFailure = false
        if !live { app.launchEnvironment["LOFFICIEL_GUIDE_TEST"] = "1" }
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = today
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = today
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
        app.alongTheStrip(to: element)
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

    /// The Shopping page opens on windows, and a window on that shop's own pieces.
    func testAShopWindowOpensItsShelf() throws {
        launch(live: true)
        let row = app.buttons["kind.shop"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        reach(row)
        row.tap()
        XCTAssertTrue(app.navigationBars["Shopping"].waitForExistence(timeout: 6))
        let window = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'window.'")).firstMatch
        try XCTSkipUnless(window.waitForExistence(timeout: 15), "No shop has a picture")
        sleep(4)
        capture("shop windows")
        let name = window.label
        window.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[\\d,]+ pieces · as of .+")).firstMatch.waitForExistence(timeout: 45))
        XCTAssertTrue(app.staticTexts[name].firstMatch.exists, name)
        sleep(3)
        capture("the shelf behind the window")
    }

    /// A shop opens on its pieces, and a piece on the request for it.
    func testAShopOpensItsPieces() {
        openShelf(of: "Vilebrequin", titled: "Shop")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[\\d,]+ pieces · as of .+")).firstMatch.waitForExistence(timeout: 45))
        sleep(4)
        capture("shop")
        // The shop sets its own order (new pieces first), so the swimwear can sit a few rows down the shelf.
        let piece = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'trunks' OR label CONTAINS[c] 'swim'")).firstMatch
        for _ in 0..<12 where !piece.waitForExistence(timeout: 2) { app.swipeUp() }
        reach(piece)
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

    func testABeachTakesNoRequest() {
        // The beaches are read from the database, so without the network a new phone has none and the test would never run.
        launch(live: true)
        let beaches = app.buttons["kind.beach"].firstMatch
        XCTAssertTrue(beaches.waitForExistence(timeout: 30), "No beach was read")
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

    /// A beach is seen in a photo that names its author, or from above when nobody has a free one, with what is near it and
    /// the villas free behind it. The count in that row is the list's count.
    func testABeachLeadsOn() throws {
        // The beaches are read from the database, so without the network a new phone has none and the test would never run.
        launch(live: true)
        let beaches = app.buttons["kind.beach"].firstMatch
        XCTAssertTrue(beaches.waitForExistence(timeout: 30), "No beach was read")
        reach(beaches)
        beaches.tap()
        let flamands = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'place.beach:' AND label CONTAINS 'Flamands'")).firstMatch
        XCTAssertTrue(flamands.waitForExistence(timeout: 5))
        reach(flamands)
        flamands.tap()
        XCTAssertTrue(title().waitForExistence(timeout: 5))
        let photo = app.descendants(matching: .any)["place.photos"].firstMatch
        XCTAssertTrue(photo.exists || app.descendants(matching: .any)["place.above"].firstMatch.exists)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'wikimedia'")).count, 0, "The credit is a server, not a person")
        if photo.exists { XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Photo' AND label CONTAINS 'CC BY'")).firstMatch.exists) }
        sleep(6)
        capture("a beach")
        let near = buttons("place.near.").firstMatch
        reach(near)
        capture("near the beach")
        for _ in 0..<4 { app.swipeDown() }
        let villas = app.buttons["place.villas"].firstMatch
        try XCTSkipUnless(villas.waitForExistence(timeout: 15), "No villa calendar could be read")
        reach(villas)
        let said = try XCTUnwrap(villas.label.split(separator: ",").compactMap { Int($0.split(separator: " ").first ?? "") }.first, villas.label)
        villas.tap()
        XCTAssertTrue(app.navigationBars["Villas"].waitForExistence(timeout: 5))
        let free = app.staticTexts["villas.free"].firstMatch
        XCTAssertTrue(free.waitForExistence(timeout: 15))
        XCTAssertTrue(free.label.hasPrefix("\(said) villa"), "\(said) on the beach's page, here: \(free.label)")
        XCTAssertTrue(app.staticTexts["villas.stay"].firstMatch.label.contains("Flamands"))
        capture("villas behind the beach")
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
        let tapped = stay.label
        bars.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: bars.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)))
        let slid = stay.label, one = count()
        XCTAssertTrue(slid.hasPrefix("The night of "), slid)
        XCTAssertNotEqual(slid, tapped, "The slide moved nothing")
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

    /// The list's stay goes with the guest onto the map, the dots are the same count, and a green dot opens that villa for
    /// that night.
    func testVillasFreeOnTheMap() throws {
        launch()
        let row = app.buttons["kind.villas"].firstMatch
        try XCTSkipUnless(row.waitForExistence(timeout: 15), "No villa calendar could be read")
        reach(row)
        row.tap()
        let free = app.staticTexts["villas.free"].firstMatch, stay = app.staticTexts["villas.stay"].firstMatch
        let bars = app.descendants(matching: .any)["villas.arrival"].firstMatch
        XCTAssertTrue(free.waitForExistence(timeout: 15))
        func slide(to part: Double) { bars.coordinate(withNormalizedOffset: CGVector(dx: part, dy: 0.5)).tap() }
        slide(to: 0.2)
        let chosen = stay.label, count = free.label
        XCTAssertTrue(chosen.hasPrefix("The night of "), chosen)
        app.buttons["browse.map"].firstMatch.tap()

        XCTAssertTrue(app.buttons["map.kind.villa"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["map.kind.villa"].firstMatch.isSelected)
        XCTAssertTrue(free.waitForExistence(timeout: 8))
        XCTAssertEqual(stay.label, chosen)
        XCTAssertEqual(free.label, count)
        let dots = app.descendants(matching: .any)["map.villas"].firstMatch
        XCTAssertTrue(dots.waitForExistence(timeout: 12))
        XCTAssertTrue((dots.value as? String ?? "").hasPrefix(count.prefix { $0.isNumber } + " free of "), dots.value as? String ?? "")
        sleep(4)
        capture("villas on the map in January")
        slide(to: 0.01)
        XCTAssertTrue(stay.label.hasPrefix("Tonight"), stay.label)
        capture("villas on the map tonight")
        slide(to: 0.2)
        XCTAssertEqual(stay.label, chosen)

        // Dots that touch come apart first, so a second or third tap can be needed.
        let close = app.buttons["dossier.close"].firstMatch
        for _ in 0..<4 where !close.exists {
            guard let dot = greenDot(in: dots.frame) else { return XCTFail("No green dot in the picture, looked in \(dots.frame)") }
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: dot.x, dy: dot.y)).tap()
            _ = close.waitForExistence(timeout: 3)
            if !close.exists { capture("closer") }
        }
        XCTAssertTrue(close.exists)
        let state = app.buttons["dossier.state"].firstMatch
        XCTAssertTrue(state.waitForExistence(timeout: 12))
        XCTAssertTrue(state.label.hasPrefix("Marked free"), state.label)
        XCTAssertFalse(state.label.contains("tonight"), state.label)
        capture("the villa under the dot")
        close.tap()
        XCTAssertTrue(app.staticTexts["villas.seen"].firstMatch.exists || free.exists)
        XCTAssertEqual(stay.label, chosen)
        capture("back on the map")
    }

    /// A car is found by its week: the list counts those free, its own page prints the same price for the same week, and a week
    /// that isn't on sale says so. The request carries the car's first day and is not sent.
    func testCarsForAWeek() throws {
        launch()
        let row = app.buttons["kind.cars"].firstMatch
        try XCTSkipUnless(row.waitForExistence(timeout: 20), "No agency's weeks could be read")
        reach(row)
        row.tap()
        let free = app.staticTexts["cars.free"].firstMatch, week = app.staticTexts["cars.week"].firstMatch
        XCTAssertTrue(free.waitForExistence(timeout: 15))
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'cars.row.' AND label CONTAINS '€'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue((Int(free.label.prefix { $0.isNumber }) ?? 0) > 0, free.label)
        capture("cars free for a week")
        func euros(_ text: String) -> Double? {
            text.range(of: #"€[0-9,.]+"#, options: .regularExpression).flatMap { Double(text[$0].filter { $0.isNumber || $0 == "." }) }
        }
        let prices = rows.allElementsBoundByIndex.prefix(5).compactMap { euros($0.label) }
        XCTAssertFalse(prices.isEmpty)
        XCTAssertEqual(prices, prices.sorted(), "the lowest price comes first")

        let span = week.label
        rows.firstMatch.tap()
        let price = app.staticTexts["car.price"].firstMatch
        XCTAssertTrue(price.waitForExistence(timeout: 8))
        XCTAssertEqual(euros(price.label), prices.first, price.label)
        XCTAssertEqual(app.staticTexts["car.week"].firstMatch.label, span)
        capture("one car and its weeks")
        app.buttons["request.commit"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["request.days"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.descendants(matching: .any)["request.guests"].firstMatch.exists)
        capture("asking for a car, not sent")
        app.buttons["request.close"].firstMatch.tap()

        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(free.waitForExistence(timeout: 8))
        let bars = app.descendants(matching: .any)["cars.weeks"].firstMatch
        bars.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.5)).tap()
        capture("the first week the agencies publish")
        // The list opened on the first week with a free car. When that is a later week, one tap leads back to it.
        if week.label != span {
            XCTAssertTrue(free.label.hasPrefix("No cars"), free.label)
            if app.staticTexts["cars.shut"].firstMatch.exists {
                // The house can still ask for a car in a week the agencies don't sell online.
                let shut = buttons("cars.row.").firstMatch
                reach(shut)
                shut.tap()
                XCTAssertTrue(price.waitForExistence(timeout: 8))
                XCTAssertEqual(price.label, "Closed online")
                XCTAssertTrue(app.buttons["request.commit"].firstMatch.exists)
                capture("a car in a week that is closed online")
                app.navigationBars.buttons.firstMatch.tap()
                let next = app.buttons["cars.next"].firstMatch
                for _ in 0..<6 where !(next.exists && next.isHittable) { app.swipeDown() }
                next.tap()
                XCTAssertEqual(week.label, span)
            }
        }
    }

    /// A search finds every car by the list's own name, each with its first free week, and a found car is a result.
    func testASearchFindsRentalCars() throws {
        launch()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        field.tap()
        field.typeText("rental cars")
        let found = buttons("search.car.")
        try XCTSkipUnless(found.firstMatch.waitForExistence(timeout: 20), "No agency's weeks could be read")
        XCTAssertGreaterThan(found.count, 1)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'No Results'")).firstMatch.exists)
        capture("a search for rental cars")
    }

    /// A car is picked up on the first day, so on a Sunday the week that began on Saturday is over for the list.
    func testAWeekThatHasBegunIsNotForHire() throws {
        let island = TimeZone(identifier: "America/St_Barthelemy")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = island
        // The Sunday of the week after next: its Saturday is among the weeks the agencies publish.
        let saturday = calendar.nextDate(after: Date().addingTimeInterval(7 * 86_400), matching: DateComponents(weekday: 7), matchingPolicy: .nextTime)!
        let sunday = calendar.date(byAdding: .day, value: 1, to: saturday)!
        let key = DateFormatter()
        key.calendar = calendar; key.timeZone = island; key.locale = Locale(identifier: "en_US_POSIX"); key.dateFormat = "yyyy-MM-dd"
        launch("cars", today: key.string(from: sunday))
        let week = app.staticTexts["cars.week"].firstMatch
        try XCTSkipUnless(week.waitForExistence(timeout: 25), "No agency's weeks could be read")
        key.dateFormat = "d MMM"
        XCTAssertFalse(week.label.contains(key.string(from: saturday) + " –"), week.label)
        XCTAssertTrue(week.label.hasPrefix("Sat " + key.string(from: calendar.date(byAdding: .day, value: 7, to: saturday)!)), week.label)
        capture("rental cars on a Sunday")
    }

    /// The lowest price comes first when asked, it is the first price on that villa's page for the night, and a budget leaves
    /// out what costs more.
    func testWhatANightCosts() throws {
        launch()
        let row = app.buttons["kind.villas"].firstMatch
        try XCTSkipUnless(row.waitForExistence(timeout: 15), "No villa calendar could be read")
        reach(row)
        row.tap()
        let free = app.staticTexts["villas.free"].firstMatch, stay = app.staticTexts["villas.stay"].firstMatch
        XCTAssertTrue(free.waitForExistence(timeout: 15))
        app.descendants(matching: .any)["villas.arrival"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
        let priced = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'villas.row.' AND label CONTAINS ' a night'"))
        try XCTSkipUnless(priced.firstMatch.waitForExistence(timeout: 10), "No villa price could be read")
        capture("villas with their price")
        func dollars(_ text: String) -> Int? {
            text.range(of: #"\$[0-9,]+"#, options: .regularExpression).flatMap { Int(text[$0].filter(\.isNumber)) }
        }
        func narrow(_ words: String...) {
            app.buttons["villas.filter"].firstMatch.tap()
            for word in words {
                let choice = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", word)).firstMatch
                XCTAssertTrue(choice.waitForExistence(timeout: 4), word)
                choice.tap()
            }
        }
        narrow("Lowest price first")
        XCTAssertTrue(app.staticTexts["LOWEST PRICE FIRST"].firstMatch.waitForExistence(timeout: 4) || priced.firstMatch.exists)
        let prices = priced.allElementsBoundByIndex.prefix(5).compactMap { dollars($0.label) }
        XCTAssertGreaterThan(prices.count, 1)
        XCTAssertEqual(prices, prices.sorted())
        capture("lowest price first")

        reach(priced.firstMatch)
        priced.firstMatch.tap()
        let rates = app.descendants(matching: .any)["dossier.rates"].firstMatch
        XCTAssertTrue(rates.waitForExistence(timeout: 45))
        reach(rates)
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'rate.'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertEqual(dollars(first.label), prices.first, first.label)
        capture("the same price on its page")
        app.buttons["dossier.close"].firstMatch.tap()

        XCTAssertTrue(free.waitForExistence(timeout: 5))
        let every = Int(free.label.prefix { $0.isNumber }) ?? 0
        narrow("Price a night", "Up to $2,000")
        XCTAssertTrue(stay.label.contains("up to $2,000 a night"), stay.label)
        XCTAssertLessThan(Int(free.label.prefix { $0.isNumber }) ?? 0, every)
        for each in priced.allElementsBoundByIndex.prefix(5) { XCTAssertLessThanOrEqual(dollars(each.label) ?? .max, 2000, each.label) }
        capture("villas up to 2,000 dollars")
    }

    /// The middle of a free villa's dot in part of the screen, found in the picture as a guest finds it.
    private func greenDot(in area: CGRect) -> CGPoint? {
        guard let cg = UIImage(data: XCUIScreen.main.screenshot().pngRepresentation)?.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        guard let data = context.data else { return nil }
        let scale = CGFloat(cg.width) / app.windows.firstMatch.frame.width
        let pixels = data.bindMemory(to: UInt8.self, capacity: cg.width * cg.height * 4)
        // The frame is the part of the map in sight; keep a finger's width off its edges.
        let part = area.insetBy(dx: 24, dy: 24)
        for y in stride(from: Int(part.minY * scale), to: Int(part.maxY * scale), by: 2) {
            var run = 0
            for x in Int(part.minX * scale)..<Int(part.maxX * scale) {
                let i = (y * cg.width + x) * 4
                let green = pixels[i] < 90 && pixels[i + 1] > 180 && pixels[i + 2] < 120
                if green { run += 1; continue }
                if run >= 10 { return CGPoint(x: (CGFloat(x) - CGFloat(run) / 2) / scale, y: CGFloat(y) / scale + 2) }
                run = 0
            }
        }
        return nil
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

extension XCUIApplication {
    /// The kinds run sideways under the guide's cover. In very large type they are rows further down.
    func alongTheStrip(to element: XCUIElement) {
        let strip = scrollViews["kinds.strip"].firstMatch
        guard element.exists, element.identifier.hasPrefix("kind."), strip.exists else { return }
        // Asking whether something far off the screen can be tapped is itself a failure, so this goes by where it stands.
        for _ in 0..<8 where element.frame.midX > frame.maxX - 30 { strip.swipeLeft() }
    }
}
