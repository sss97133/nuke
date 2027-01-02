import XCTest

/// The one orb: dragged, thrown, opened by a tap or two fingers, kept in the header.
final class MarbleUITests: XCTestCase {
    func testItIsDraggedThrownAndOpened() {
        continueAfterFailure = false
        let app = launched(["-marble.docked", "NO", "-marble.x", "1.0", "-marble.y", "0.6"])
        let marble = app.descendants(matching: .any)["nuke.marble"].firstMatch
        waitForForegroundAndElement(app, marble)

        let start = marble.frame, grip = marble.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
        grip.press(forDuration: 0.1, thenDragTo: grip.withOffset(.init(dx: -180, dy: -120)), withVelocity: .slow, thenHoldForDuration: 0.5)
        XCTAssertLessThan(marble.frame.midX, start.midX - 100)
        XCTAssertLessThan(marble.frame.midY, start.midY - 60)

        marble.swipeRight(velocity: .fast)
        sleep(2)
        XCTAssertTrue(app.frame.contains(marble.frame), "\(marble.frame)")

        XCTAssertFalse(app.buttons["orb.close"].exists, "a throw is not a tap")

        marble.tap()
        XCTAssertTrue(waitForHittable(app.buttons["orb.key.b"]), "its keys are inside it")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "the phone's keyboard stays away")
        for k in ["b", "r", "o", "n", "x"] { app.buttons["orb.key.\(k)"].tap() }
        app.buttons["orb.key.delete"].tap()
        XCTAssertEqual(app.staticTexts["orb.words"].label, "bron")
        app.buttons["orb.close"].tap()
        XCTAssertTrue(waitForHittable(marble))
    }

    func testItIsKeptInTheHeaderPulledOutAndPutBack() {
        continueAfterFailure = false
        let app = launched(["-marble.docked", "YES"])
        let kept = app.descendants(matching: .any)["nuke.orb.kept"].firstMatch, loose = app.descendants(matching: .any)["nuke.marble"].firstMatch
        waitForForegroundAndElement(app, kept)
        XCTAssertFalse(loose.exists, "there is one orb")

        let home = kept.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
        home.press(forDuration: 0.1, thenDragTo: home.withOffset(.init(dx: 160, dy: 340)), withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(loose.waitForExistence(timeout: 5))
        if app.buttons["orb.close"].exists { app.buttons["orb.close"].tap(); XCTAssertTrue(waitForHittable(loose)) }

        loose.pinch(withScale: 4, velocity: 3)
        XCTAssertTrue(waitForHittable(app.buttons["orb.tools"]), "two fingers open it")
        app.buttons["orb.tools"].tap(); app.buttons["orb.tool.cars"].tap()
        XCTAssertTrue(app.navigationBars["Cars"].waitForExistence(timeout: 5), "its tools move the app")
        app.buttons["orb.close"].tap(); sleep(3)
        XCTAssertTrue(loose.exists && loose.isHittable, "pulled out by hand, closing it leaves it out")

        loose.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).press(forDuration: 0.1, thenDragTo: home, withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(loose.waitForNonExistence(timeout: 5), "let go near the header it goes back in")
        home.press(forDuration: 0.1, thenDragTo: home.withOffset(.init(dx: 160, dy: 340)), withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(loose.waitForExistence(timeout: 5)); home.tap()
        XCTAssertTrue(loose.waitForNonExistence(timeout: 5), "its empty place calls it home")

        kept.tap(); XCTAssertTrue(waitForHittable(app.buttons["orb.close"])); app.buttons["orb.close"].tap()
        XCTAssertTrue(waitForHittable(kept) && loose.waitForNonExistence(timeout: 5), "opened in the header, it closes into the header")
        kept.tap(); XCTAssertTrue(waitForHittable(app.buttons["orb.tools"])); app.buttons["orb.tools"].tap(); app.buttons["nuke.profile"].tap()
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: 5), "the person's own page is one of its tools")
    }

    func testHeldOverACarItTakesThatCarAndTypedWordsFindCars() {
        continueAfterFailure = false
        let app = launched(["-marble.docked", "NO", "-marble.x", "0.9", "-marble.y", "0.4"])
        let marble = app.descendants(matching: .any)["nuke.marble"].firstMatch, lot = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'market.lot.'")).firstMatch
        waitForForegroundAndElement(app, marble); XCTAssertTrue(lot.waitForExistence(timeout: 10))
        marble.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).press(forDuration: 0.1, thenDragTo: lot.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 1.5)
        XCTAssertTrue(waitForHittable(app.buttons["orb.tool.open"]), "let go over a car it opens with that car's tools")
        XCTAssertTrue(app.staticTexts["1989 Porsche 911"].exists)
        XCTAssertTrue(app.staticTexts["The ad doesn't mention rust."].waitForExistence(timeout: 5), "it says what is kept on the car")
        app.buttons["orb.tool.seller"].tap(); XCTAssertTrue(waitForHittable(app.buttons["orb.toSeller"]), "the question is read before it is taken along")
        app.buttons["Back"].firstMatch.tap(); XCTAssertTrue(waitForHittable(app.buttons["orb.tool.ask"]))
        app.buttons["orb.tool.ask"].tap(); XCTAssertTrue(waitForHittable(app.buttons["orb.key.b"]))
        for k in ["b", "r", "o", "n", "c", "o"] { app.buttons["orb.key.\(k)"].tap() }
        app.buttons["orb.send"].tap()
        XCTAssertTrue(app.navigationBars["Cars"].waitForExistence(timeout: 5)); XCTAssertEqual(app.staticTexts["orb.words"].exists, false)
    }

    /// With the orb in the header and beside it, two fingers on the cars still change how many there are across.
    func testAwayFromItTwoFingersAreThePages() {
        for (place, docked) in [("kept", "YES"), ("loose", "NO")] {
            let app = launched(["-marble.docked", docked, "-marble.x", "0.95", "-marble.y", "0.9"])
            let cars = app.tabBars.buttons["Cars"]; waitForForegroundAndElement(app, cars); cars.tap()
            let card = app.descendants(matching: .any)["explore-card-pager"].firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 15), place)
            card.pinch(withScale: 0.4, velocity: -2)
            XCTAssertTrue(app.descendants(matching: .any)["browse-grid-card"].firstMatch.waitForExistence(timeout: 8), "\(place): the grid's own pinch")
            XCTAssertFalse(app.buttons["orb.tools"].exists, "\(place): the orb stayed as it was")
            app.tabBars.buttons["Market"].tap(); XCTAssertTrue(app.navigationBars["Market"].waitForExistence(timeout: 5), place)
        }
    }

    private func launched(_ more: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor", "-exploreMode", "YES", "-explore.signals.upload", "NO"] + more
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "live-two-houses", "NUKE_FIXTURE_WEEK": "1", "NUKE_FIXTURE_DAY": "closed", "NUKE_DEBUG_MARBLE": "1"]
        app.launch(); return app
    }
}
