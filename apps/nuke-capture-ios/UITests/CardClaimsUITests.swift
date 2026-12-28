import XCTest

/// The listing's claims printed on a feed card (card_frame_zones seller, title, cylinders): each is its own zone, and a
/// tap opens the zone panel with the value, the rule and the listing it came from.
final class CardClaimsUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func exploreWithResearch(enabled: Bool = true, automaticPanel: Bool = false, frame: String = "battle") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES",
                               "-explore.signals.upload", enabled ? "YES" : "NO"]
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "social-browse", "NUKE_FIXTURE_CARD_CLAIMS": "1",
                                 "NUKE_FIXTURE_RESEARCH_PANELS": "1", "NUKE_DEBUG_CARD_FRAME": frame]
        if frame == "house" { app.launchEnvironment["NUKE_FIXTURE_CLASSIFIED_SOCIAL"] = "1" }
        if automaticPanel { app.launchEnvironment["NUKE_DEBUG_CARD_ZONE"] = "seller" }
        app.launch()
        let explore = app.tabBars.buttons["Explore"].firstMatch
        XCTAssertTrue(explore.waitForExistence(timeout: 15))
        explore.tap()
        // Start on the ordinary signed-in Market screen and take the visible path to a feed card.
        let browse = app.buttons["market.browse"].firstMatch
        XCTAssertTrue(browse.waitForExistence(timeout: 12), app.debugDescription)
        browse.tap()
        return app
    }

    private func openResearch(_ app: XCUIApplication) {
        app.tabBars.buttons["Profile"].tap()
        let entry = app.buttons["profile.research"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 12), app.debugDescription)
        for _ in 0..<4 where !entry.isHittable { app.swipeUp() }
        entry.tap()
    }

    func testActualSellerPanelFlowsIntoThisPersonsResearch() throws {
        let app = exploreWithResearch()
        let seller = app.buttons["card-zone-seller"].firstMatch
        XCTAssertTrue(seller.waitForExistence(timeout: 20), app.debugDescription)
        let log = app.descendants(matching: .any)["fixture.writes"].firstMatch
        XCTAssertFalse(log.label.contains("zone_panel_open"))
        seller.tap()
        let panel = app.descendants(matching: .any)["card-zone-panel"].firstMatch
        XCTAssertTrue(panel.staticTexts["Dealer"].waitForExistence(timeout: 8))
        let recorded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "zone_panel_open"), object: log)
        XCTAssertEqual(XCTWaiter.wait(for: [recorded], timeout: 12), .completed, log.label)
        let calls = log.label.components(separatedBy: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        let args = calls.filter { $0["rpc"] as? String == "record_my_research_signals" }.compactMap { $0["args"] as? [String: Any] }
        let events = args.flatMap { $0["p_events"] as? [[String: Any]] ?? [] }.filter { $0["kind"] as? String == "zone_panel_open" }
        XCTAssertEqual(events.count, 1)
        let event = try XCTUnwrap(events.first)
        XCTAssertEqual(event["frame_key"] as? String, "battle")
        XCTAssertEqual(event["zone_key"] as? String, "seller")
        XCTAssertEqual(event["datum_key"] as? String, "seller_type")
        let vehicle = try XCTUnwrap(event["vehicle_id"] as? String)
        XCTAssertNotNil(UUID(uuidString: vehicle))
        XCTAssertNil(event["value"])

        openResearch(app)
        let overview = app.buttons["research.fields.overview"].firstMatch
        XCTAssertTrue(overview.waitForExistence(timeout: 10))
        overview.tap()
        XCTAssertTrue(app.buttons["research.panel.seller"].firstMatch.waitForExistence(timeout: 8))
        overview.tap()
        let topic = app.buttons["research.topic.Fixture.Coupe"].firstMatch
        XCTAssertTrue(topic.waitForExistence(timeout: 12))
        topic.tap()
        XCTAssertTrue(app.buttons["research.vehicle.\(vehicle)"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["research.panel.seller"].label.contains("Last opened on Fixture vehicle"))
        XCTAssertTrue(app.staticTexts["Opened seller panel · Battle"].exists, app.debugDescription)
        XCTAssertTrue(app.staticTexts["Seller Type"].exists, app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Card panels opened")
        ).firstMatch.exists)
        let proof = XCTAttachment(screenshot: app.screenshot())
        proof.name = "Personal research after opening the seller panel"
        proof.lifetime = .keepAlways
        add(proof)
    }

    func testPinnedFrameIsRecordedInsteadOfTheFramesRecommendation() {
        // The fixture's vehicle_card_face recommends battle. This card is actually printed as house.
        let app = exploreWithResearch(frame: "house")
        let house = app.descendants(matching: .any)["trading-card-house"].firstMatch
        let seller = house.buttons["card-zone-seller"].firstMatch
        XCTAssertTrue(seller.waitForExistence(timeout: 20), app.debugDescription)
        seller.tap()
        let log = app.descendants(matching: .any)["fixture.writes"].firstMatch
        let recorded = XCTNSPredicateExpectation(predicate: NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@ AND label CONTAINS %@",
            #""kind":"zone_panel_open""#, #""frame_key":"house""#, #""datum_key":"seller_type""#
        ), object: log)
        XCTAssertEqual(XCTWaiter.wait(for: [recorded], timeout: 10), .completed)
    }

    func testProgrammaticPanelCreatesNoResearch() {
        let app = exploreWithResearch(automaticPanel: true)
        let panel = app.descendants(matching: .any)["card-zone-panel"].firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 20), app.debugDescription)
        openResearch(app)
        XCTAssertTrue(app.staticTexts["No research recorded"].waitForExistence(timeout: 10))
    }

    func testDisabledResearchKeepsAnExplicitPanelOnThePhone() {
        let app = exploreWithResearch(enabled: false)
        let seller = app.buttons["card-zone-seller"].firstMatch
        XCTAssertTrue(seller.waitForExistence(timeout: 20))
        seller.tap()
        XCTAssertTrue(app.descendants(matching: .any)["card-zone-panel"].firstMatch.waitForExistence(timeout: 8))
        openResearch(app)
        XCTAssertTrue(app.staticTexts["No research recorded"].waitForExistence(timeout: 10))
    }

    func testSellerClaimOpensItsZonePanel() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_FIXTURE_SCENARIO": "social-browse",
                                 "NUKE_FIXTURE_CARD_CLAIMS": "1"]
        app.launch()
        let seller = app.buttons["card-zone-seller"].firstMatch
        XCTAssertTrue(seller.waitForExistence(timeout: 25), app.debugDescription)
        // Title is the fifth spec, past the four the battle frame prints, so it takes a cell as a claim; engine and
        // miles keep theirs, drive and transmission give way.
        XCTAssertTrue(app.buttons["card-zone-title"].firstMatch.exists, app.debugDescription)
        XCTAssertTrue(app.buttons["MILES, 90,330"].firstMatch.exists, app.debugDescription)
        XCTAssertFalse(app.buttons["DRIVE, RWD"].firstMatch.exists, app.debugDescription)
        XCTAssertTrue(seller.label.localizedCaseInsensitiveContains("Seller report"), app.debugDescription)
        revealPopupCardControl(seller, in: app)
        XCTAssertTrue(seller.isHittable, app.debugDescription)
        seller.tap()
        let panel = app.descendants(matching: .any)["card-zone-panel"].firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(panel.staticTexts["Dealer"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(panel.staticTexts["Seller"].exists, app.debugDescription)
        XCTAssertFalse(panel.staticTexts["Trainer / owner line"].exists, app.debugDescription)
        XCTAssertTrue(panel.staticTexts["Seller's claim"].exists, app.debugDescription)
        XCTAssertFalse(panel.staticTexts["Seller's claim · trust 0.50"].exists, app.debugDescription)
        XCTAssertTrue(panel.staticTexts["Retained listing report · match to this listing unconfirmed"].exists, app.debugDescription)
        for _ in 0..<4 {
            if panel.buttons["Open the listing"].isHittable { break }
            panel.scrollViews.firstMatch.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(panel.buttons["Open the listing"].isHittable, app.debugDescription)
        XCTAssertFalse(panel.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "vehicle_card_claims")).firstMatch.exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Seller evidence popup"
        attachment.lifetime = .keepAlways
        add(attachment)
        panel.buttons["Close"].tap()
        XCTAssertTrue(seller.waitForExistence(timeout: 5), app.debugDescription)
    }
}
