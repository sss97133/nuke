import XCTest

extension XCTestCase {
    /// The loaded hero states its year, make and model as one element per title word (`vehicle.title.token.<token>`),
    /// each a door to that token's line items when the read carries them, a plain word otherwise.
    /// Verify the complete expected identity, independent of its text/wordmark children.
    func waitForVehicleIdentity(_ app: XCUIApplication, year: Int, make: String, model: String) {
        let tokens = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "vehicle.title.token."))
        waitForForegroundAndElement(app, tokens.firstMatch)
        func words(_ value: String) -> String {
            value.split { !$0.isLetter && !$0.isNumber }.map { $0.lowercased() }.joined(separator: " ")
        }
        let stated = tokens.allElementsBoundByIndex.map(\.label).joined(separator: " ")
        XCTAssertEqual(words(stated), words("\(year) \(make) \(model)"),
                       "The profile must load the expected vehicle identity, not merely mount a destination")
    }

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
    /// Polled, not a `hittable` predicate: XCTest records "Failed to determine hittability" as a test failure when
    /// the element leaves the tree mid-check (BrowseDiscussionUITests, #4414 CI, 2026-12-03), so ask only once it exists.
    @discardableResult
    func waitForHittable(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if element.exists, !element.frame.isEmpty, element.isHittable { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        } while Date() < deadline
        return false
    }
}
