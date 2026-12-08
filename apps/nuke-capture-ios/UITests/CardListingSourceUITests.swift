import XCTest

final class CardListingSourceUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testSourceMarkOpensTheRecordedListingAtEachVenue() {
        let cases = [
            ("bat", "Bring a Trailer", "bringatrailer.com", "Vanquish", "Auction lot"),
            ("carsAndBids", "Cars & Bids", "carsandbids.com", "Camaro", "Auction lot"),
            ("gr", "GR Auto Gallery", "grautogallery.com", "Bel Air", "Classified listing")
        ]
        for (key, venue, host, model, record) in cases {
            XCTContext.runActivity(named: venue) { _ in
                let app = XCUIApplication()
                app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client",
                                       "-explore.tuning.v1", "reset", "-explore.preferences.v1", "reset",
                                       "-nuke.card.frame", "rule"]
                app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_FIXTURE_SCENARIO": "listing-venue",
                                         "NUKE_FIXTURE_LISTING_VENUE": key]
                app.launch()
                let source = app.buttons["card-zone-source"].firstMatch
                XCTAssertTrue(source.waitForExistence(timeout: 25), app.debugDescription)
                XCTAssertTrue(source.isHittable && source.label.contains(venue), source.label)
                capture(app, "\(key)-source-on-card")
                source.tap()
                XCTAssertTrue(app.navigationBars["Listing source"].waitForExistence(timeout: 10), app.debugDescription)
                let button = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Original listing")).firstMatch
                XCTAssertTrue(button.isHittable && button.label.contains(host), app.debugDescription)
                for text in [model, record] {
                    XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch.exists, app.debugDescription)
                }
                capture(app, "\(key)-linked-record")
                app.terminate()
            }
        }
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }
}
