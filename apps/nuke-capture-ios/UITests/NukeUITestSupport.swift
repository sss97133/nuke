import XCTest

extension XCTestCase {
    /// Wait until the app is in the foreground, then until `element` exists.
    /// A slow simulator can still be launching or have missed an idle
    /// notification; never accept a different value.
    func waitForForegroundAndElement(_ app: XCUIApplication, _ element: XCUIElement, timeout: TimeInterval = 60) {
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: timeout), app.debugDescription)
        XCTAssertTrue(element.waitForExistence(timeout: timeout), app.debugDescription)
    }
}
