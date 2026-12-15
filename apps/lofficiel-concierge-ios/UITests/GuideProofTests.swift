import XCTest

/// The booking boundary is separate. These checks finish on review and never send.
final class GuideProofTests: XCTestCase {
    private let app = XCUIApplication()
    private let black = "super-black-coffee@2026-12-28"
    private let peggy = "super-peggy-gou@2026-12-31"

    override func setUp() {
        continueAfterFailure = false
        app.launchEnvironment["LOFFICIEL_GUIDE_TEST"] = "1"
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-28"
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
    }

    private func tap(_ id: String) {
        let button = app.buttons[id].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), id)
        if !button.isHittable { app.swipeUp() }
        button.tap()
    }

    func testTasteChangesRecommendationForSamePair() {
        tap("guide.consult")
        tap("consult.people-Increment")
        tap("consult.people-Increment")
        tap("taste.music")
        tap("taste.deep")
        tap("consult.results")
        tap("consult.compare")
        tap("compare." + black)
        tap("compare." + peggy)
        tap("compare.apply")
        let first = app.buttons["match." + black].firstMatch
        let second = app.buttons["match." + peggy].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 4))
        XCTAssertLessThan(first.frame.minY,second.frame.minY)
        tap("consult.edit")
        tap("taste.deep")
        tap("taste.disco")
        tap("consult.results")
        XCTAssertTrue(second.waitForExistence(timeout: 4))
        XCTAssertLessThan(second.frame.minY,first.frame.minY)
        XCTAssertTrue(app.buttons["All matches"].exists)
        tap("match." + peggy)
        tap("event.ask")
        tap("enquiry.review")
        let summary = app.staticTexts["enquiry.summary"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 4))
        XCTAssertTrue(summary.label.contains("Peggy Gou"))
        XCTAssertTrue(summary.label.contains("4 guests"))
        XCTAssertTrue(app.buttons["enquiry.send"].exists)
    }

    func testReadingRoomCanCloseWhileBottomDrawerIsVisible() {
        app.tabBars.buttons["Magazine"].firstMatch.tap()
        tap("issue.lofficiel-stbarth-02")
        tap("reader.close")
        XCTAssertTrue(app.buttons["issue.lofficiel-stbarth-02"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["reader.close"].firstMatch.waitForNonExistence(timeout: 4))
    }
}
