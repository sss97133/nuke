import XCTest

/// Offline projections of the Dec 13 board. Substitute local keys, image endpoints
/// and relative clocks so the refresh and expiration rules continue to run.
final class ExploreFindsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func launch(grid: Bool = false, switchable: Bool = false, missingCases: Bool = false) throws -> XCUIApplication {
        let app = XCUIApplication()
        let now = Date()
        let stamp = now.addingTimeInterval(-3600).formatted(.iso8601)
        func row(_ n: Int, _ year: Int, _ make: String, _ model: String, _ price: Int,
                 ebay: Bool = false, claim: String? = nil) -> [String: Any] {
            var fields: [String: Any] = [
                "event_id": String(format: "00000000-0000-4000-9000-%012d", n), "vehicle_id": String(format: "00000000-0000-4000-8000-%012d", n),
                "source": ebay ? "ebay_motors" : "craigslist", "year": year, "make": make, "model": model,
                "asking_price": price, "image": "https://fixture.nuke.invalid/\(n).jpg",
                "url": ebay ? "https://www.ebay.com/itm/\(n)" : "https://www.craigslist.org/view/d/fixture/\(n)",
                "witnessed_at": stamp, "live_until": now.addingTimeInterval(3600).formatted(.iso8601),
                "first_seen_at": now.addingTimeInterval(-3600 - Double(n)).formatted(.iso8601)
            ]
            if ebay { fields["observation_id"] = String(format: "00000000-0000-4000-8001-%012d", n) }
            fields["seller_type"] = claim
            return fields
        }
        func board(_ rows: [[String: Any]], next: [String: String]? = nil) throws -> String {
            var fields: [String: Any] = ["as_of": now.formatted(.iso8601), "population": [:], "rows": rows]
            fields["next"] = next
            let data = try JSONSerialization.data(withJSONObject: fields)
            return String(decoding: data, as: UTF8.self)
        }
        let ordinary = [
            row(1, 1976, "Chevrolet", "K10", 13000), row(2, 2012, "Cadillac", "CTS", 5900),
            row(3, 2017, "Jeep", "Wrangler Unlimited", 16500), row(4, 2018, "Hyundai", "Sonata SE", 3900),
            row(5, 2022, "Land Rover", "Range Rover Sport", 33000), row(6, 1966, "Ford", "Mustang", 37000),
            row(7, 1983, "Lincoln", "Continental Mark VI", 17500), row(8, 2004, "Toyota", "Sienna", 4682)
        ]
        var lead = row(9, 1972, "Chevrolet", "Corvette", 5500)
        func slice(_ year: Int, _ n: Int, _ below: Int, _ q1: Int, _ median: Int, _ q3: Int) -> [String: Any] {
            ["year_from": year, "year_to": year, "thin": false, "as_of": stamp,
             "n": n, "at_or_below": below, "p25": q1, "p50": median, "p75": q3]
        }
        lead["low_ask_until"] = now.addingTimeInterval(600).formatted(.iso8601)
        lead["position"] = ["family": "Corvette", "family_id": "00000000-0000-4000-8000-000000000099",
                            "basis": "asked", "asked": slice(1972, 22, 0, 18125, 25000, 29100),
                            "sold": slice(1972, 294, 1, 27000, 34100, 46200)]
        var another = row(13, 1987, "Chevrolet", "El Camino", 3500)
        another["source"] = "facebook_marketplace"
        another["url"] = "https://www.facebook.com/marketplace/item/13/"
        another["low_ask_until"] = lead["low_ask_until"]
        another["position"] = ["family": "El Camino", "family_id": "00000000-0000-4000-8000-000000000098",
                               "basis": "asked", "asked": slice(1987, 20, 1, 7375, 12125, 17250),
                               "sold": slice(1987, 59, 1, 9900, 16500, 20575)]
        let sellers = [row(10, 2025, "Ford", "Mustang", 22780, ebay: true, claim: "dealer"),
                       row(11, 1991, "Ford", "Bronco", 19000, ebay: true),
                       row(12, 1990, "Ford", "Bronco", 17500, ebay: true, claim: "private seller")]
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor",
                               "-explore.preferences.v1", "reset", "-explore.signals.upload", "YES"]
        app.launchEnvironment = [
            "NUKE_DEBUG_SCREEN": "app", "NUKE_DEBUG_EXPLORE_MODE": "feed", "NUKE_DEBUG_CARD_FRAME": "house",
            "NUKE_FIXTURE_SCENARIO": "browse-finds",
            "FINDS_CABINETS": #"[{"cabinet":5,"cabinet_label":"Commons","live":0,"asks":8,"live_ids":[]}]"#,
            "FINDS_ORDINARY": try board(ordinary), "FINDS_LEADS": try board([lead, another]),
            "FINDS_PRIVATE": try board(sellers),
            "FINDS_REFRESHED": try board([row(14, 1989, "Ford", "Bronco", 23000, ebay: true, claim: "private seller")])
        ]
        // Exercise the server cursor after a full screen of rows without eligible photos.
        // Each page must still request only private sellers, even on a pull to refresh.
        let first = (100..<200).map { n -> [String: Any] in
            var item = row(n, 1989, "Ford", "Bronco", 23000, ebay: true, claim: "private seller")
            item.removeValue(forKey: "image")
            return item
        }
        app.launchEnvironment["FINDS_FIRST"] = try board(first, next: ["id": "00000000-0000-4000-9000-000000000199", "listed_at": stamp])
        if grid { app.launchArguments += ["-exploreBrowseColumns", "2"] }
        if missingCases { app.launchEnvironment["FINDS_RETRY"] = "1" }
        if switchable { app.launchEnvironment["NUKE_FIXTURE_SWITCH_ACCOUNT"] = "1" }
        app.launch()
        waitForForeground(app)
        return app
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testMissingCasesLeaveTheActualCarsAndAVisibleRetry() throws {
        let app = try launch(missingCases: true)
        let retry = app.buttons["browse.cases.retry"].firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.buttons["Comments"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.descendants(matching: .any)["cabinet-plate-5"].exists)
        XCTAssertTrue(retry.isHittable)
        let price = app.buttons.matching(NSPredicate(format: "label CONTAINS '13,000' OR label CONTAINS '13k'")).firstMatch
        XCTAssertTrue(price.isHittable)
        let y = price.frame.midY
        shot(app, "missing-cases")
        retry.tap()
        let menu = app.buttons["cabinet-plate-any"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertFalse(retry.exists)
        XCTAssertTrue(price.isHittable)
        XCTAssertEqual(price.frame.midY, y, accuracy: 3)
        menu.tap()
        let commons = app.buttons["cabinet-5"].firstMatch
        XCTAssertTrue(commons.waitForExistence(timeout: 5))
        commons.tap()
        XCTAssertTrue(app.descendants(matching: .any)["cabinet-plate-5"].firstMatch.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(app.buttons["Comments"].firstMatch.exists)
        shot(app, "recovered-cases")
    }

    func testOpeningPriceAddsAnUpcomingCardWithoutTuning() throws {
        let app = try launch()
        let price = app.buttons.matching(NSPredicate(format: "label CONTAINS '13,000' OR label CONTAINS '13k'")).firstMatch
        XCTAssertTrue(price.waitForExistence(timeout: 20), app.debugDescription)
        let suggestion = app.descendants(matching: .any)["browse-suggestion"].firstMatch
        XCTAssertFalse(suggestion.exists)
        // The first case heading consumes space even before a
        // person applies a filter. The tab bar must leave the actions usable.
        let tabs = app.tabBars.firstMatch
        let comments = app.buttons["Comments"].firstMatch
        XCTAssertTrue(comments.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["cabinet-plate-5"].firstMatch.exists)
        XCTAssertTrue(tabs.exists && comments.isHittable)
        XCTAssertLessThanOrEqual(comments.frame.maxY, tabs.frame.minY + 1,
                                 "Comments at \(comments.frame) under tabs at \(tabs.frame)")
        let y = price.frame.midY
        shot(app, "before-opening")
        price.tap()
        let done = app.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 8), app.debugDescription)
        done.tap()
        XCTAssertTrue(price.waitForExistence(timeout: 5))
        XCTAssertEqual(price.frame.midY, y, accuracy: 3)
        app.swipeUp()
        let low = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Low ask'")).firstMatch
        XCTAssertTrue(low.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(suggestion.exists)
        XCTAssertTrue(suggestion.label.contains("More Chevrolet"))
        for _ in 0..<4 where !low.isHittable { app.swipeUp() }
        XCTAssertTrue(low.isHittable)
        if suggestion.frame.minY < 70 {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 150)), withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        shot(app, "after-opening")
        low.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '294 recorded sales'")).firstMatch.waitForExistence(timeout: 6), app.debugDescription)
        shot(app, "price-evidence")
        done.tap()
        let next = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '1987 Chevrolet El Camino'")).firstMatch
        for _ in 0..<9 where !next.exists || !next.isHittable { app.swipeUp() }
        XCTAssertTrue(next.exists && next.isHittable, app.debugDescription)
        shot(app, "second-suggestion")
    }

    func testGridProfileOpenPreservesFirstRowAndSwitchDropsInterest() throws {
        let app = try launch(grid: true, switchable: true)
        let cards = app.descendants(matching: .any).matching(identifier: "browse-grid-card")
        let first = cards.element(boundBy: 0), second = cards.element(boundBy: 1)
        XCTAssertTrue(first.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertEqual(first.label, "1976 Chevrolet K10")
        let firstRow = [first.label, second.label]
        let label = app.descendants(matching: .any)["browse-suggestion"].firstMatch
        XCTAssertFalse(label.exists)
        first.tap()
        let back = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 10), app.debugDescription)
        back.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual([first.label, second.label], firstRow)
        let offer = cards.matching(NSPredicate(format: "label == '1972 Chevrolet Corvette'")).firstMatch
        for _ in 0..<4 where !offer.exists || !offer.isHittable { app.swipeUp() }
        XCTAssertTrue(offer.exists && offer.isHittable, app.debugDescription)
        XCTAssertTrue(label.exists)
        shot(app, "grid-suggestion")
        let switcher = app.buttons["fixture.switch-account"]
        switcher.tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "00000000-0000-4000-8000-0000000000d3"), object: switcher)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 10), .completed)
        XCTAssertTrue(first.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual([first.label, second.label], firstRow)
        XCTAssertFalse(label.exists)
        XCTAssertFalse(offer.exists)
    }

    func testPrivateSellersAndReturnToCabinets() throws {
        let app = try launch()
        let filter = app.buttons["Tune Browse"].firstMatch
        XCTAssertTrue(filter.waitForExistence(timeout: 20))
        filter.tap()
        let toggle = app.switches["eBay private sellers"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 6), app.debugDescription)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "1")
        shot(app, "preference")
        app.buttons["Apply"].tap()
        let chip = app.buttons["Remove eBay private sellers filter"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 10), app.debugDescription)
        let bronco = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '1990 Ford Bronco'")).firstMatch
        XCTAssertTrue(bronco.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["cabinet-plate-5"].exists)
        for excluded in ["1991 Ford Bronco", "2025 Ford Mustang", "1976 Chevrolet K10"] {
            XCTAssertFalse(app.staticTexts[excluded].exists)
        }
        shot(app, "private-seller")
        // Pull the outer feed beside the card. The photo has a separate pager.
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.24))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.86))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.4)
        let refreshed = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '1989 Ford Bronco'")).firstMatch
        XCTAssertTrue(refreshed.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(bronco.exists)
        shot(app, "private-refreshed")
        chip.tap()
        XCTAssertTrue(app.descendants(matching: .any)["cabinet-plate-5"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(refreshed.exists)
    }
}
