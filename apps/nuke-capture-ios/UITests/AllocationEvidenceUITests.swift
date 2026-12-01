import XCTest

final class AllocationEvidenceUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// The app may still be launching, or a slow simulator can miss an idle
    /// notification while navigating. Wait for the process to reach the
    /// foreground, then for the expected element — never a different value.
    private func waitForForegroundAndElement(_ app: XCUIApplication, _ element: XCUIElement, timeout: TimeInterval = 60) {
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: timeout), app.debugDescription)
        XCTAssertTrue(element.waitForExistence(timeout: timeout), app.debugDescription)
    }

    private func open(withheld: Bool = false, legacyWithheld: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client"]
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": legacyWithheld ? "financial-evidence-withheld" : "financial-qualification",
                                 "NUKE_DEBUG_VEHICLE_ID": "00000000-0000-4000-8000-00000000c001",
                                 "NUKE_FIXTURE_ALLOCATION_SOURCE_WITHHELD": withheld ? "1" : "0"]
        app.launch()
        waitForForegroundAndElement(app, app.staticTexts["1973 FIXTURE COUPE"].firstMatch)
        let door = app.buttons["vehicle-book-allocations"]
        for _ in 0..<22 {
            if door.exists && door.isHittable { break }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)).press(forDuration: 0.05,
                thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
        }
        XCTAssertTrue(door.exists && door.isHittable); door.tap()
        let record = app.buttons["allocation-record-00000000-0000-4000-8000-00000000a201-1"]
        waitForForegroundAndElement(app, record)
        record.tap()
        let amount = app.staticTexts["9007199254740993.000001 USD"].firstMatch
        // A missed or unsettled tap can leave the Book allocations list on
        // screen. Retap the same record if it is still visible, then wait.
        if !amount.waitForExistence(timeout: 10) && record.exists && record.isHittable {
            record.tap()
        }
        waitForForegroundAndElement(app, amount)
        let bank = app.buttons["Current bank source"]
        waitForForegroundAndElement(app, bank)
        bank.tap()
        return app
    }
    private func noWrites(_ app: XCUIApplication) {
        let log = app.descendants(matching: .any)["fixture.writes"]
        XCTAssertTrue(log.waitForExistence(timeout: 5)); XCTAssertEqual(log.label, "no writes")
    }
    func testAllocationOpensExactRevisedBankSourceUsingItsOwnUnit() {
        let app = open()
        waitForForegroundAndElement(app, app.staticTexts["42.123456 EUR"].firstMatch)
        XCTAssertFalse(app.staticTexts["42.123456 USD"].exists)
        XCTAssertFalse(app.staticTexts["9007199254740993.000001 USD"].exists)
        XCTAssertFalse(app.staticTexts["allocation-source-reference"].exists)
        let image = XCTAttachment(screenshot: app.screenshot()); image.name = "allocation-current-bank-source"; image.lifetime = .keepAlways; add(image)
        app.buttons["Record references"].tap()
        waitForForegroundAndElement(app, app.staticTexts["allocation-source-reference"])
        XCTAssertTrue(app.staticTexts["Identifiers only; these references do not open source files."].exists)
        noWrites(app)
    }
    func testWithheldExactSourceNeverSubstitutesAllocationOrLegacyEvidence() {
        let app = open(withheld: true)
        let unavailable = app.staticTexts["Allocation detail unavailable"].firstMatch
        waitForForegroundAndElement(app, unavailable)
        let disappeared = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: unavailable)
        disappeared.isInverted = true
        wait(for: [disappeared], timeout: 3)
        XCTAssertFalse(app.staticTexts["42.123456 EUR"].exists)
        XCTAssertFalse(app.staticTexts["9007199254740993.000001 USD"].exists)
        app.navigationBars.buttons["Allocation record"].firstMatch.tap()
        // Returning revalidates the canonical allocation independently. Its current
        // attributed amount may still be readable when the separate source is withheld.
        waitForForegroundAndElement(app, app.staticTexts["9007199254740993.000001 USD"].firstMatch)
        XCTAssertFalse(app.staticTexts["42.123456 EUR"].exists)
        noWrites(app)
    }
    func testCanonicalEntryWorksWhenLegacyAuditAndOwnerFlagAreWithheld() {
        let app = open(legacyWithheld: true)
        waitForForegroundAndElement(app, app.staticTexts["42.123456 EUR"].firstMatch)
        noWrites(app)
    }
}
