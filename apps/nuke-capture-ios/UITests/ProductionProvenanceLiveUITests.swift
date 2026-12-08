import XCTest

final class ProductionProvenanceLiveUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testCitedCorvetteTotalOpensItsOriginalSourceAndReturns() throws {
        guard ProcessInfo.processInfo.environment["NUKE_UI_LIVE_PRODUCTION"] == "1" else {
            throw XCTSkip("Opt in to the read-only public production acceptance test")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment = [
            "NUKE_DEBUG_COHORT": "1963|Chevrolet|Corvette",
            "NUKE_DEBUG_PRODUCTION_ONLY": "1"
        ]
        app.launch()

        let open = app.buttons["Inspect production"]
        XCTAssertTrue(open.waitForExistence(timeout: 45), app.debugDescription)
        open.tap()
        XCTAssertTrue(app.navigationBars["Production"].waitForExistence(timeout: 10), app.debugDescription)

        let built = app.staticTexts.matching(identifier: "21,513 built")
        XCTAssertTrue(built.firstMatch.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertEqual(built.count, 1, "The two agreeing references should present one year total")
        let original = app.descendants(matching: .any)["production.citation.6479994a-86d4-47d9-8541-2469c8034e5e"]
        let second = app.descendants(matching: .any)["production.citation.9778a011-bfe1-4b30-af17-80c9b3c722f3"]
        XCTAssertTrue(original.exists && second.exists, app.debugDescription)
        let evidence = XCTAttachment(screenshot: app.screenshot())
        evidence.name = "1963 Corvette production with two agreeing references"
        evidence.lifetime = .keepAlways
        add(evidence)

        XCTAssertTrue(original.isHittable, app.debugDescription)
        original.tap()
        let browser = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        XCTAssertTrue(browser.wait(for: .runningForeground, timeout: 15))
        let openedSource = XCTAttachment(screenshot: browser.screenshot())
        openedSource.name = "Original production source in Safari"
        openedSource.lifetime = .keepAlways
        add(openedSource)
        let sourceLocation = XCTAttachment(string: browser.debugDescription)
        sourceLocation.name = "Original production source browser location"
        sourceLocation.lifetime = .keepAlways
        add(sourceLocation)
        app.activate()
        XCTAssertTrue(second.waitForExistence(timeout: 10), app.debugDescription)
        app.navigationBars["Production"].buttons["Done"].tap()
        XCTAssertTrue(open.waitForExistence(timeout: 10), app.debugDescription)
    }
}
