import XCTest

/// The listing's claims printed on a feed card (card_frame_zones seller, title, cylinders): each is its own zone, and a
/// tap opens the zone panel with the value, the rule and the listing it came from.
final class CardClaimsUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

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
