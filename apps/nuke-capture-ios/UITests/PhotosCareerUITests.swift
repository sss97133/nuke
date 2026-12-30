import XCTest

/// Photos opens on the years. Everything here is the invented library in CareerFixtures; no writer leaves the fixture host.
final class PhotosCareerUITests: XCTestCase {
    private var year: Int { Calendar(identifier: .gregorian).component(.year, from: Date()) }

    private func launch(_ scenario: String, photos: String = "full", type: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES"]
        if let type { app.launchArguments += ["-UIPreferredContentSizeCategoryName", type] }
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": scenario, "NUKE_FIXTURE_PHOTOS_STATUS": photos]
        app.launch()
        let tab = app.tabBars.buttons["Photos"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 30), app.debugDescription)
        tab.tap()
        return app
    }

    private func keep(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    private func any(_ id: String, _ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    /// First match by the start of its identifier, brought on screen.
    private func first(_ prefix: String, _ app: XCUIApplication) -> XCUIElement {
        let found = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix)).firstMatch
        for _ in 0..<8 where !(found.waitForExistence(timeout: 2) && found.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(found.isHittable, "\(prefix) is not on screen: \(app.debugDescription)")
        return found
    }

    /// The writers the fixture host received, as one JSON object a line.
    private func writes(_ app: XCUIApplication) -> [(rpc: String, args: [String: Any])] {
        any("fixture.writes", app).label.split(separator: "\n").compactMap { line in
            guard let row = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let rpc = row["rpc"] as? String else { return nil }
            return (rpc, row["args"] as? [String: Any] ?? [:])
        }
    }

    func testEveryYearShowsAtOnceAndTheCameraRollIsOneTapAway() {
        let app = launch("career")
        XCTAssertTrue(any("career.year.\(year)", app).waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["career.total"].exists)
        keep("1-years", app)
        for ago in 1...8 { XCTAssertTrue(any("career.year.\(year - ago)", app).exists, "\(year - ago)") }
        for id in ["0", "1", "2", "elsewhere", "unknown"] { XCTAssertTrue(app.buttons["career.place.\(id)"].exists, "no \(id) in the legend") }
        XCTAssertFalse(app.buttons["photos.albums"].exists)
        app.buttons["photos.library"].firstMatch.tap()
        XCTAssertTrue(app.buttons["photos.albums"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(any("career.year.\(year)", app).waitForExistence(timeout: 8))
        // One place: the numbers are about it too.
        let every = app.staticTexts["career.total"].label
        app.buttons["career.place.0"].firstMatch.tap()
        XCTAssertTrue(app.buttons["career.place.0"].firstMatch.isSelected)
        XCTAssertNotEqual(app.staticTexts["career.total"].label, every)
        keep("2-one-place", app)
        app.buttons["career.place.0"].firstMatch.tap()
        XCTAssertEqual(app.staticTexts["career.total"].label, every)
        // The sixteen thin years are one row, and open where they stand.
        first("career.earlier", app).tap()
        XCTAssertTrue(first("career.year.\(year - 25)", app).exists)
        keep("2b-the-oldest", app)
        XCTAssertEqual(any("fixture.writes", app).label, "no writes")
    }

    func testAYearOpensInPlaceAndItsWorkDaysCanBeAnswered() throws {
        let app = launch("career")
        let row = any("career.year.\(year - 1)", app)
        XCTAssertTrue(row.waitForExistence(timeout: 15), app.debugDescription)
        row.tap()
        XCTAssertTrue(any("career.days.\(year - 1).1", app).waitForExistence(timeout: 8))
        XCTAssertTrue(any("career.days.\(year - 1).2", app).exists)
        keep("3-open-year", app)
        // The last row comes up when it opens, and only one year is open.
        let low = any("career.year.\(year - 9)", app)
        for _ in 0..<6 where !low.isHittable { app.swipeUp(velocity: .slow) }
        low.tap()
        let days = any("career.days.\(year - 9).1", app)
        XCTAssertTrue(days.waitForExistence(timeout: 8))
        XCTAssertTrue(days.isHittable)
        XCTAssertFalse(any("career.days.\(year - 1).1", app).exists)
        keep("3b-last-year-open", app)
        for _ in 0..<6 where !row.isHittable { app.swipeDown(velocity: .slow) }
        row.tap()

        // Right: every open day of that car in that year, in one call, and only this person's own.
        let right = first("career.right.\(year - 1).", app), key = String(right.identifier.dropFirst("career.right.".count))
        let count = try XCTUnwrap(Int(right.label.dropFirst("Right: ".count).prefix { $0.isNumber }))
        keep("4-cars", app)
        right.tap()
        XCTAssertTrue(any("career.done.\(key)", app).waitForExistence(timeout: 10), app.debugDescription)
        keep("5-right", app)
        let sent = try XCTUnwrap(writes(app).last)
        XCTAssertEqual(sent.rpc, "confirm_work_sessions_bulk")
        XCTAssertEqual(sent.args["p_confirm"] as? Bool, true)
        let ids = try XCTUnwrap(sent.args["p_session_ids"] as? [String])
        XCTAssertGreaterThanOrEqual(ids.count, count)
        XCTAssertFalse(ids.contains("00000000-0000-4000-8000-ffffffffffff"), "another person's day")

        app.buttons["career.undo.\(key)"].firstMatch.tap()
        XCTAssertTrue(app.buttons["career.right.\(key)"].firstMatch.waitForExistence(timeout: 10))
        let back = try XCTUnwrap(writes(app).last)
        XCTAssertEqual(back.args["p_confirm"] as? Bool, false)
        XCTAssertEqual(Set(back.args["p_session_ids"] as? [String] ?? []), Set(ids))

        // Not right: nothing is sent, the reason shows, and Undo puts the days back.
        let sentSoFar = writes(app).count
        any("career.wrong.\(key)", app).tap()
        let reason = app.buttons["Another car"].firstMatch
        XCTAssertTrue(reason.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(any("Stays on this phone", app).exists, app.debugDescription)
        keep("6-reasons", app)
        reason.tap()
        XCTAssertTrue(app.staticTexts["career.reason"].firstMatch.waitForExistence(timeout: 5) || app.staticTexts["Another car"].exists, app.debugDescription)
        keep("7-not-right", app)
        XCTAssertEqual(writes(app).count, sentSoFar)
        app.buttons["career.undo.\(key)"].firstMatch.tap()
        XCTAssertTrue(app.buttons["career.right.\(key)"].firstMatch.waitForExistence(timeout: 5))
    }

    func testAPlaceIsNamedWhereItStandsAndSingleDaysOpen() throws {
        let app = launch("career")
        let row = any("career.year.\(year - 1)", app)
        XCTAssertTrue(row.waitForExistence(timeout: 15), app.debugDescription)
        row.tap()
        let pencil = first("career.name.", app), place = String(pencil.identifier.dropFirst("career.name.".count))
        pencil.tap()
        let field = app.textFields["career.name.field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), app.debugDescription)
        if let old = field.value as? String, !old.isEmpty { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count)) }
        field.typeText("North Fixture")
        keep("8-naming", app)
        app.buttons["career.name.save"].firstMatch.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 8), app.debugDescription)
        let sent = try XCTUnwrap(writes(app).last)
        XCTAssertEqual(sent.rpc, "record_library_place_name")
        XCTAssertEqual(sent.args["p_place_id"] as? String, place)
        XCTAssertEqual(sent.args["p_name"] as? String, "North Fixture")
        XCTAssertTrue(any("career.stay.\(place)", app).label.contains("North Fixture"), any("career.stay.\(place)", app).label)

        first("career.car.", app).tap()
        let one = first("career.right.", app)
        keep("9-car-days", app)
        one.tap()
        XCTAssertEqual((writes(app).last?.args["p_session_ids"] as? [String])?.count, 1, "one day at a time here")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // A day square opens that day.
        let half = any("career.days.\(year - 1).1", app)
        for _ in 0..<6 where !half.isHittable { app.swipeDown(velocity: .slow) }
        half.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Done"].firstMatch.waitForExistence(timeout: 8), app.debugDescription)
        keep("10-a-day", app)
    }

    func testEachStateSaysWhatItIs() {
        for (scenario, photos, id) in [("career-old", "full", "career.place.0"), ("career-stale", "full", "career.stale"), ("career-not-built", "full", "career.notBuilt"),
                                       ("career-fails", "full", "career.retry"), ("career", "off", "photos.access")] {
            let app = launch(scenario, photos: photos)
            XCTAssertTrue(any(id, app).waitForExistence(timeout: 20), "\(scenario) \(photos): \(app.debugDescription)")
            XCTAssertTrue(any("career.year.\(year)", app).waitForExistence(timeout: 10), "the years still stand: \(scenario) \(photos)")
            XCTAssertEqual(app.buttons["photos.library"].exists, photos != "off")
            keep("state-\(scenario)-\(photos)", app)
            app.terminate()
        }
        for photos in ["full", "off"] {
            let app = launch("career-empty", photos: photos)
            XCTAssertTrue(app.staticTexts["No photo days yet"].waitForExistence(timeout: 20), app.debugDescription)
            XCTAssertEqual(app.buttons["photos.access"].exists, photos == "off", app.debugDescription)
            XCTAssertFalse(app.staticTexts["career.total"].exists)
            keep("state-career-empty-\(photos)", app)
            app.terminate()
        }
    }

    /// An older server doesn't take names: no pencil.
    func testNamingIsNotOfferedWhenTheServerCannotTakeAName() {
        let app = launch("career-old")
        let row = any("career.year.\(year - 1)", app)
        XCTAssertTrue(row.waitForExistence(timeout: 15), app.debugDescription)
        row.tap()
        _ = first("career.stay.", app)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'career.name.'")).count, 0)
        keep("old-open", app)
    }

    /// A look at a real library from local, private files (`career-files`). Nothing is confirmed, named or kept in the repo.
    func testALocalLibraryWhenItsFilesAreGiven() throws {
        guard let files = ProcessInfo.processInfo.environment["NUKE_CAREER_DIR"], !files.isEmpty else { throw XCTSkip("No local library") }
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES"]
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "career-files", "NUKE_FIXTURE_CAREER_DIR": files, "NUKE_FIXTURE_PHOTOS_STATUS": "full"]
        app.launch()
        app.tabBars.buttons["Photos"].firstMatch.tap()
        XCTAssertTrue(any("career.year.\(year)", app).waitForExistence(timeout: 30), app.debugDescription)
        keep("real-years", app)
        app.buttons["career.place.0"].firstMatch.tap()
        keep("real-one-place", app)
        app.buttons["career.place.0"].firstMatch.tap()
        for ago in [0, 2, 7] {
            let row = any("career.year.\(year - ago)", app)
            for _ in 0..<10 where !row.isHittable { app.swipeUp(velocity: .slow) }
            row.tap()
            XCTAssertTrue(any("career.days.\(year - ago).1", app).waitForExistence(timeout: 8))
            keep("real-\(ago)-open", app)
            _ = first("career.car.", app)
            app.swipeUp(velocity: .slow)
            Thread.sleep(forTimeInterval: 4)   // the photos
            keep("real-\(ago)-cars", app)
            for _ in 0..<12 where !row.isHittable { app.swipeDown(velocity: .fast) }
            row.tap()
        }
        XCTAssertEqual(any("fixture.writes", app).label, "no writes")
    }

    func testEveryTypeSizeHoldsTheYearsAndAnOpenYear() {
        for (name, type) in [("usual", nil), ("large", "UICTContentSizeCategoryAccessibilityL"), ("xxxl", "UICTContentSizeCategoryXXXL")] as [(String, String?)] {
            let app = launch("career", type: type)
            let row = any("career.year.\(year - 1)", app)
            XCTAssertTrue(row.waitForExistence(timeout: 20), app.debugDescription)
            keep("look-\(name)", app)
            for _ in 0..<4 where !row.isHittable { app.swipeUp(velocity: .slow) }
            row.tap()
            XCTAssertTrue(any("career.days.\(year - 1).1", app).waitForExistence(timeout: 8))
            keep("look-\(name)-open", app)
            _ = first("career.right.", app)
            keep("look-\(name)-cars", app)
            app.terminate()
        }
    }
}
