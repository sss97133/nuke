import XCTest

/// A finger on the card up close, with the pages in a sheet as the app stacks them under Account.
final class GlassCardTouchTests: XCTestCase {
    private func at(_ app: XCUIApplication, _ x: Double, _ y: Double) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
    }

    override func setUp() { continueAfterFailure = false }

    func testADragTurnsTheCardAndTheEdgeStillGoesBack() {
        let app = XCUIApplication()
        app.launchEnvironment = ["BENCH": "sheet"]
        app.launch()
        let card = app.descendants(matching: .any)["glass.card"].firstMatch, hint = app.staticTexts["Drag to turn it. Double-tap to look closer."]
        XCTAssertTrue(card.waitForExistence(timeout: 60))
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(hint.waitForExistence(timeout: 20))

        at(app, 0.2, 0.45).press(forDuration: 0.05, thenDragTo: at(app, 0.85, 0.45), withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertFalse(hint.waitForNonExistence(timeout: 2), "a drag to the right went back instead of turning the card")
        // Thrown, not carried: a sheet that got this drag would close.
        at(app, 0.5, 0.35).press(forDuration: 0.05, thenDragTo: at(app, 0.5, 0.8), withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertFalse(hint.waitForNonExistence(timeout: 2), "a drag down closed the sheet instead of turning the card")

        let before = app.screenshot().pngRepresentation
        at(app, 0.35, 0.35).doubleTap()
        sleep(2)
        XCTAssertNotEqual(app.screenshot().pngRepresentation, before, "a double tap did not look closer")

        // A busy simulator can lose a swipe, so there is a second one. A card that held the edge would stop both.
        var swipes = 0, back = false
        while swipes < 2, !back {
            swipes += 1
            at(app, 0, 0.5).press(forDuration: 0.05, thenDragTo: at(app, 0.95, 0.5))
            back = hint.waitForNonExistence(timeout: 10)
        }
        print("BENCH went back: \(back), swipes: \(swipes)")
        XCTAssertTrue(back, "a swipe from the edge did not go back")
        XCTAssertTrue(card.waitForExistence(timeout: 10))
    }
}
