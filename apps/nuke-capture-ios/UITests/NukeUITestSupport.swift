import XCTest

extension XCTestCase {
    /// Wait until the app is in the foreground, then until `element` exists.
    /// A slow simulator can still be launching or have missed an idle
    /// notification; never accept a different value.
    func waitForForegroundAndElement(_ app: XCUIApplication, _ element: XCUIElement, timeout: TimeInterval = 60) {
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: timeout), app.debugDescription)
        XCTAssertTrue(element.waitForExistence(timeout: timeout), app.debugDescription)
    }

    func waitForForeground(_ app: XCUIApplication, timeout: TimeInterval = 60) {
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: timeout), app.debugDescription)
    }

    /// After a tap, wait for `element`. If it is missing and `control` is still
    /// visible, retap once, then wait up to `timeout`.
    func waitForForegroundAndElement(_ app: XCUIApplication, _ element: XCUIElement, retap control: XCUIElement, timeout: TimeInterval = 60) {
        if !element.waitForExistence(timeout: 10), control.exists, control.isHittable {
            control.tap()
        }
        waitForForegroundAndElement(app, element, timeout: timeout)
    }

    /// Wait until `element` is hittable. A feed that is still laying out its first card reports a present button as
    /// not hittable for a moment; swiping then pages past it.
    @discardableResult
    func waitForHittable(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"), object: element)
        return XCTWaiter().wait(for: [hittable], timeout: timeout) == .completed
    }
}
