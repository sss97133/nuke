import XCTest

final class CardProductionEvidenceUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func open(_ car: String, frame: String, retry: Bool = false) -> (XCUIApplication, XCUIElement) {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client",
                               "-explore.tuning.v1", "reset", "-explore.preferences.v1", "reset"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_FIXTURE_PRODUCTION_VEHICLE": car,
                                 "NUKE_DEBUG_CARD_FRAME": "rule"]
        if retry { app.launchEnvironment["NUKE_FIXTURE_PRODUCTION_RETRY"] = "1" }
        app.launch()
        let card = app.descendants(matching: .any)["trading-card-\(frame)"].firstMatch
        let door = card.buttons["card-zone-set"].firstMatch
        XCTAssertTrue(door.waitForExistence(timeout: 15), app.debugDescription)
        return (app, door)
    }

    private func screenshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func reveal(_ link: XCUIElement, in panel: XCUIElement) {
        let scroll = panel.scrollViews.firstMatch
        XCTAssertTrue(scroll.exists, panel.debugDescription)
        for _ in 0..<8 where !link.isHittable {
            let below = link.frame.midY >= scroll.frame.midY
            let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: below ? 0.78 : 0.3))
            let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: below ? 0.42 : 0.66))
            start.press(forDuration: 0.12, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
    }

    func testGTIsUnratedWithBothCobraCountsRetainedAsReferences() {
        let (app, door) = open("gt", frame: "battle")
        XCTAssertFalse(door.label.contains("Rare"))
        screenshot(app, "1993 Mustang GT face")
        door.tap()
        let panel = app.descendants(matching: .any)["card-zone-panel"].firstMatch
        XCTAssertTrue(panel.staticTexts["Production rarity unrated"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(panel.staticTexts["GT 2dr Convertible"].exists)
        let street = panel.staticTexts["Reported count · 4,993"]
        let racing = panel.staticTexts["Reported count · 107"]
        XCTAssertTrue(street.exists)
        XCTAssertTrue(racing.exists)
        XCTAssertFalse(panel.staticTexts["Ultra · 107 built"].exists)
        let source = panel.descendants(matching: .any)["production-source-3cf3a927-b19e-44d8-9239-bca99527a414"]
        XCTAssertTrue(source.waitForExistence(timeout: 3), panel.debugDescription)
        reveal(source, in: panel)
        XCTAssertTrue(source.isHittable)
        screenshot(app, "GT reference scope and source")
        let racingSource = panel.descendants(matching: .any)["production-source-9a01bd81-de78-4caa-88be-36da2519b7b7"]
        reveal(racingSource, in: panel)
        XCTAssertTrue(racingSource.isHittable, panel.debugDescription)
        XCTAssertTrue(panel.staticTexts["SVT Cobra R only, 1993 model year (Fox body, all Vibrant Red)"].exists)
        screenshot(app, "GT 107 reference and source")
    }

    func testCobraRWearsUltraFor107AndOpensTheCitedScope() {
        let (app, door) = open("cobra", frame: "tech")
        let marked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Ultra"), object: door)
        XCTAssertEqual(XCTWaiter.wait(for: [marked], timeout: 10), .completed, door.label)
        screenshot(app, "1993 SVT Cobra R face")
        door.tap()
        let panel = app.descendants(matching: .any)["card-zone-panel"].firstMatch
        XCTAssertTrue(panel.staticTexts["Ultra · 107 built"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(panel.staticTexts["SVT Cobra R only, 1993 model year (Fox body, all Vibrant Red)"].exists)
        let source = panel.descendants(matching: .any)["production-source-9a01bd81-de78-4caa-88be-36da2519b7b7"]
        XCTAssertTrue(source.waitForExistence(timeout: 3), panel.debugDescription)
        XCTAssertTrue(source.isHittable, panel.debugDescription)
        XCTAssertTrue(source.label.contains("en.wikipedia.org"))
        screenshot(app, "Cobra R 107 scope and source")
        let references = panel.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Reference counts")).firstMatch
        XCTAssertTrue(references.exists)
        references.tap()
        XCTAssertTrue(panel.staticTexts["Reported count · 4,993"].exists)
    }

    func testFailedReadCanRetryWithoutChangingTheVehicle() {
        let (app, door) = open("gt", frame: "battle", retry: true)
        door.tap()
        let panel = app.descendants(matching: .any)["card-zone-panel"].firstMatch
        let retry = panel.buttons["Try again"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        retry.tap()
        XCTAssertTrue(panel.staticTexts["Production rarity unrated"].waitForExistence(timeout: 8))
        XCTAssertTrue(panel.staticTexts["Reported count · 107"].exists)
    }
}
