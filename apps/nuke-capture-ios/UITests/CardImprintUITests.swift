import XCTest

final class CardImprintUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func open(_ frame: String, compact: Bool = false, copy: String? = nil, changed: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "cards", "NUKE_FIXTURE_IMPRINT": "1", "NUKE_DEBUG_CARD_FRAME": frame]
        app.launchEnvironment["NUKE_FIXTURE_PRINT_COPY"] = copy
        if changed { app.launchEnvironment["NUKE_FIXTURE_CHANGED_PRINT"] = "1" }
        if compact { app.launchEnvironment["NUKE_FIXTURE_CARD_WIDTH"] = "compact" }
        app.launch()
        return app
    }

    private func proof(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testExploreFeedOpensThePublisherCreditWithoutAnEdition() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_FIXTURE_SCENARIO": "social-browse",
                                 "NUKE_FIXTURE_CARD_CLAIMS": "1", "NUKE_DEBUG_CARD_FRAME": "battle"]
        app.launch()
        let mark = app.buttons["card-zone-imprint"].firstMatch
        XCTAssertTrue(mark.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(mark.label.contains("Digital design"))
        mark.tap()
        let panel = app.descendants(matching: .any)["card-zone-panel"].firstMatch
        XCTAssertTrue(panel.staticTexts["Card design © 2026 NUKE LTD"].waitForExistence(timeout: 8))
        XCTAssertFalse(panel.buttons["Issue receipt"].exists)
    }

    func testCreatureDesignCredit() { verifyDigitalDesign("creature") }
    func testBattleDesignCredit() { verifyDigitalDesign("battle") }
    func testStagesDesignCredit() { verifyDigitalDesign("stages") }
    func testTechDesignCredit() { verifyDigitalDesign("tech") }
    func testHouseDesignCredit() { verifyDigitalDesign("house") }
    func testArcaneDesignCredit() { verifyDigitalDesign("arcane") }

    private func verifyDigitalDesign(_ frame: String) {
        let app = open(frame)
        let card = app.descendants(matching: .any)["trading-card-\(frame)"].firstMatch
        let mark = card.buttons["card-zone-imprint"].firstMatch
        XCTAssertTrue(mark.waitForExistence(timeout: 10))
        XCTAssertTrue(mark.label.contains("Digital design"))
        XCTAssertTrue(mark.label.contains("Card design © 2026 NUKE LTD"))
        proof(app, "\(frame) digital design")
        mark.tap()
        let panel = card.descendants(matching: .any)["card-zone-panel"].firstMatch
        XCTAssertTrue(panel.staticTexts["Card design © 2026 NUKE LTD"].waitForExistence(timeout: 8))
        XCTAssertTrue(panel.buttons["Published design"].waitForExistence(timeout: 5), panel.debugDescription)
        XCTAssertFalse(panel.buttons["Issue receipt"].exists)
        if frame == "house" { proof(app, "House design provenance") }
    }

    func testChangedArchiveWithholdsTheEditionArtwork() {
        let app = open("stages", copy: "00000000-0000-4000-8000-00000000f021", changed: true)
        let mark = app.buttons["card-zone-imprint"].firstMatch
        XCTAssertTrue(mark.waitForExistence(timeout: 10))
        mark.tap()
        let view = app.buttons["View issued artwork"]
        XCTAssertTrue(view.waitForExistence(timeout: 8))
        view.tap()
        XCTAssertTrue(app.staticTexts["The image differs from the issuer’s archived fingerprint."].waitForExistence(timeout: 8))
        XCTAssertFalse(app.images["Verified issued artwork"].exists)
    }

    func testAnExactIssuedCopyOpensItsReceiptWhileTheSameCopyOnAnotherFrameStaysDigital() {
        let id = "00000000-0000-4000-8000-00000000f021"
        let app = open("stages", copy: id)
        let mark = app.buttons["card-zone-imprint"].firstMatch
        XCTAssertTrue(mark.waitForExistence(timeout: 10))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Linked print"), object: mark)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
        XCTAssertFalse(mark.label.contains("First edition"))
        proof(app, "Digital face with linked issue fixture")
        mark.tap()
        let panel = app.descendants(matching: .any)["card-zone-panel"].firstMatch
        XCTAssertTrue(panel.staticTexts["Run A · #7/25"].waitForExistence(timeout: 6))
        panel.buttons["View issued artwork"].tap()
        XCTAssertTrue(app.staticTexts["First edition · #7/25"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.images["Verified issued artwork"].exists)
        app.buttons["Done"].tap()
        let source = panel.buttons["Issue receipt"]
        XCTAssertTrue(source.exists)
        for _ in 0..<3 where !source.isHittable { panel.swipeUp() }
        XCTAssertTrue(source.isHittable)
        proof(app, "Documented physical issue panel fixture")
        app.terminate()
        let other = open("house", compact: true, copy: id)
        let digital = other.buttons["card-zone-imprint"].firstMatch
        XCTAssertTrue(digital.waitForExistence(timeout: 10))
        XCTAssertTrue(digital.label.contains("Digital design"))
        proof(other, "Compact House digital design")
        digital.tap()
        let compactPanel = other.descendants(matching: .any)["card-zone-panel"].firstMatch
        XCTAssertTrue(compactPanel.buttons["Published design"].waitForExistence(timeout: 6))
        XCTAssertTrue(compactPanel.staticTexts["Card design © 2026 NUKE LTD"].exists)
        XCTAssertFalse(compactPanel.buttons["Issue receipt"].exists)
    }
}
