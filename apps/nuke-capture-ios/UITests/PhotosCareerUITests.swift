import XCTest

/// Photos opens on the years. Everything here is the invented library in CareerFixtures; no writer leaves the fixture host.
final class PhotosCareerUITests: XCTestCase {
    /// The invented library's last year. It ends on a day of its own, so nothing here changes with the calendar.
    private let year = 2026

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

    /// The line under a row, by its words.
    private func line(_ words: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR label ENDSWITH %@", words, words)).firstMatch
    }

    /// A reason in the open menu; what it doesn't do can stand under its name.
    private func reason(_ words: String, _ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", words)).firstMatch
    }

    private func says(_ words: String, _ app: XCUIApplication) -> Bool {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch.exists
    }

    /// The writers the fixture host received, as one JSON object a line.
    private func writes(_ app: XCUIApplication) -> [(rpc: String, args: [String: Any])] {
        any("fixture.writes", app).label.split(separator: "\n").compactMap { line in
            guard let row = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let rpc = row["rpc"] as? String else { return nil }
            return (rpc, row["args"] as? [String: Any] ?? [:])
        }
    }

    /// What was sent after the first `seen` writes. A tap returns before its call does, so it is waited for.
    private func write(after seen: Int, _ app: XCUIApplication) throws -> (rpc: String, args: [String: Any]) {
        let end = Date().addingTimeInterval(10)
        while writes(app).count <= seen, Date() < end { Thread.sleep(forTimeInterval: 0.25) }
        let all = writes(app)
        XCTAssertGreaterThan(all.count, seen, "nothing was sent")
        return try XCTUnwrap(all.last)
    }

    func testEveryYearShowsAtOnceAndTheCameraRollIsOneTapAway() {
        let app = launch("career")
        XCTAssertTrue(any("career.year.\(year)", app).waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["career.total"].exists)
        keep("1-years", app)
        for ago in 1...8 { XCTAssertTrue(any("career.year.\(year - ago)", app).exists, "\(year - ago)") }
        for id in ["0", "1", "2", "elsewhere", "unknown"] { XCTAssertTrue(app.buttons["career.place.\(id)"].exists, "no \(id) in the legend") }
        XCTAssertFalse(says("be read this time", app), "the work days come in two pages, and both were read")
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
        keep("4-cars", app)
        right.tap()
        XCTAssertTrue(any("career.done.\(key)", app).waitForExistence(timeout: 10), app.debugDescription)
        keep("5-right", app)
        let sent = try write(after: 0, app)
        XCTAssertEqual(sent.rpc, "confirm_work_sessions_bulk")
        XCTAssertEqual(sent.args["p_confirm"] as? Bool, true)
        let ids = try XCTUnwrap(sent.args["p_session_ids"] as? [String])
        XCTAssertFalse(ids.isEmpty)
        XCTAssertEqual(Set(ids).count, ids.count, "each record once, though it can stand on two of the days")
        XCTAssertFalse(ids.contains("00000000-0000-4000-8000-ffffffffffff"), "another person's day")

        var seen = writes(app).count
        app.buttons["career.undo.\(key)"].firstMatch.tap()
        XCTAssertTrue(app.buttons["career.right.\(key)"].firstMatch.waitForExistence(timeout: 10))
        let back = try write(after: seen, app)
        XCTAssertEqual(back.args["p_confirm"] as? Bool, false)
        XCTAssertEqual(Set(back.args["p_session_ids"] as? [String] ?? []), Set(ids))

        // Not right: the reason goes to the server, the days stop counting where they stood, and Undo puts them back.
        let counted = row.label, wrong = any("career.wrong.\(key)", app)
        wrong.tap()
        let another = reason("Another car", app)
        XCTAssertTrue(another.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(says("The photos stay with this car", app), app.debugDescription)
        keep("6-reasons", app)
        seen = writes(app).count
        another.tap()
        XCTAssertTrue(app.buttons["career.undo.\(key)"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(line("Another car", app).waitForExistence(timeout: 10), "it no longer says that it stays on this phone: \(app.debugDescription)")
        XCTAssertNotEqual(row.label, counted)
        keep("7-not-right", app)
        let refused = try write(after: seen, app)
        XCTAssertEqual(refused.rpc, "refuse_work_sessions")
        XCTAssertEqual(refused.args["p_reason"] as? String, "car")
        XCTAssertTrue(refused.args["p_said_at"] is NSNull, "said and sent at once: the server's clock decides")
        let all = refused.args["p_session_ids"] as? [String] ?? []
        XCTAssertTrue(Set(all).isSuperset(of: ids))
        XCTAssertEqual(Set(all).count, all.count)
        seen = writes(app).count
        app.buttons["career.undo.\(key)"].firstMatch.tap()
        XCTAssertTrue(app.buttons["career.right.\(key)"].firstMatch.waitForExistence(timeout: 10))
        let taken = try write(after: seen, app)
        XCTAssertTrue(taken.args["p_reason"] is NSNull, "\(taken)")
        XCTAssertEqual(Set(taken.args["p_session_ids"] as? [String] ?? []), Set(all))
        XCTAssertEqual(row.label, counted)
    }

    /// Said to a server that can't take it: kept on this phone, still there after the app is closed and after a call that
    /// failed, and sent by itself once the server can.
    func testNotRightWaitsOnThePhoneUntilTheServerTakesIt() throws {
        func open(_ scenario: String) -> XCUIApplication {
            let app = launch(scenario), row = any("career.year.\(year - 1)", app)
            XCTAssertTrue(row.waitForExistence(timeout: 15), app.debugDescription)
            row.tap()
            _ = first("career.car.", app)
            return app
        }
        var app = open("career-old")
        let mark = first("career.wrong.", app), key = String(mark.identifier.dropFirst("career.wrong.".count))
        mark.tap()
        XCTAssertTrue(reason("Not a work day", app).waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(says("Stays on this phone", app), app.debugDescription)
        reason("Not a work day", app).tap()
        XCTAssertTrue(line("Not a work day · stays on this phone", app).waitForExistence(timeout: 5), app.debugDescription)
        keep("11-kept-on-the-phone", app)
        XCTAssertEqual(any("fixture.writes", app).label, "no writes")
        app.terminate()

        app = open("career-refusal-fails")
        XCTAssertEqual(try write(after: 0, app).rpc, "refuse_work_sessions")
        XCTAssertTrue(line("Not a work day · stays on this phone", app).waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["career.undo.\(key)"].firstMatch.exists, "and nothing spins: \(app.debugDescription)")
        app.terminate()

        app = open("career")
        XCTAssertTrue(line("Not a work day", app).waitForExistence(timeout: 10), app.debugDescription)
        let sent = try write(after: 0, app)
        XCTAssertEqual(writes(app).map(\.rpc), ["refuse_work_sessions"], "once")
        XCTAssertEqual(sent.args["p_reason"] as? String, "work")
        XCTAssertNotNil(sent.args["p_said_at"] as? String, "it waited, so it brings the time of the tap")
        app.buttons["career.undo.\(key)"].firstMatch.tap()
        XCTAssertTrue(any("career.wrong.\(key)", app).waitForExistence(timeout: 10))
        XCTAssertTrue(try write(after: 1, app).args["p_reason"] is NSNull)
        app.terminate()

        app = open("career-old")
        XCTAssertFalse(line("Not a work day · stays on this phone", app).exists, "nothing is left on the phone")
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
        let sent = try write(after: 0, app)
        XCTAssertEqual(sent.rpc, "record_library_place_name")
        XCTAssertEqual(sent.args["p_place_id"] as? String, place)
        XCTAssertEqual(sent.args["p_name"] as? String, "North Fixture")
        XCTAssertTrue(any("career.stay.\(place)", app).label.contains("North Fixture"), any("career.stay.\(place)", app).label)

        first("career.car.", app).tap()
        let one = first("career.right.", app)
        XCTAssertTrue(any("career.readings", app).exists, "the words under the days say where they come from")
        XCTAssertTrue(any("career.reading", app).exists)
        keep("9-car-days", app)
        let key = String(one.identifier.dropFirst("career.right.".count)), seen = writes(app).count
        one.tap()
        XCTAssertLessThanOrEqual((try write(after: seen, app).args["p_session_ids"] as? [String])?.count ?? 99, 4, "one day at a time here")
        XCTAssertTrue(any("career.done.\(key)", app).waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["career.undo.\(key)"].firstMatch.exists)
        XCTAssertTrue(any("career.wrong.\(key)", app).exists, "a day called right can still be called wrong")
        keep("9a-right", app)
        // A day opens the photos of its own hours, and its row says how many that will be.
        let days = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'career.workday.'"))
        XCTAssertTrue(days.matching(NSPredicate(format: "label CONTAINS ' photo'")).firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        for n in 0..<4 {
            let words = days.element(boundBy: n).label
            let said = try XCTUnwrap(words.firstMatch(of: #/(\d+ photos?)/#)?.1, "no number: \(words)")
            days.element(boundBy: n).tap()
            XCTAssertTrue(app.staticTexts["\(said) shown"].waitForExistence(timeout: 8), "\(words): \(app.debugDescription)")
            if n == 0 { keep("9b-its-photos", app) }
            app.buttons["Done"].firstMatch.tap()
        }
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // A day square opens that day.
        let half = any("career.days.\(year - 1).1", app)
        for _ in 0..<6 where !half.isHittable { app.swipeDown(velocity: .slow) }
        half.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Done"].firstMatch.waitForExistence(timeout: 8), app.debugDescription)
        keep("10-a-day", app)
        app.buttons["Done"].firstMatch.tap()

        // Work on a car this account can't open: its photos are asked for by the id the work names.
        half.coordinate(withNormalizedOffset: CGVector(dx: 0.554, dy: 0.5)).tap()
        func work(_ car: Int) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "career.workday.00000000-0000-4000-8000-0000000fc0\(car).")).firstMatch
        }
        XCTAssertTrue(work(23).waitForExistence(timeout: 8), app.debugDescription)
        work(23).tap()
        XCTAssertTrue(line(" shown", app).waitForExistence(timeout: 8), app.debugDescription)
        keep("10b-a-car-that-cannot-be-opened", app)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(line(" shown", app).waitForNonExistence(timeout: 8), app.debugDescription)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(work(23).waitForNonExistence(timeout: 8), app.debugDescription)

        // The day after, two cars of a merge the server doesn't follow. Each has its row, and the photos of the one lie on
        // the other: they are shown, with the car they are under.
        half.coordinate(withNormalizedOffset: CGVector(dx: 0.554, dy: 0.646)).tap()
        // The sheet at its full height, so every car of that day has its row on screen.
        let top = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'career.workday.'")).firstMatch
        XCTAssertTrue(top.waitForExistence(timeout: 8), app.debugDescription)
        top.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)))
        let counted = NSPredicate(format: "identifier BEGINSWITH 'career.workday.00000000-0000-4000-8000-0000000fc005.' AND label CONTAINS ' photo'")
        XCTAssertTrue(app.buttons.matching(counted).firstMatch.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(work(24).waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(work(24).label.contains(" photo"), "a number its car can't show: \(work(24).label)")
        keep("10c-two-cars-of-a-wrong-merge", app)
        work(24).tap()
        XCTAssertTrue(app.staticTexts["day.photos.note"].firstMatch.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.staticTexts["day.photos.note"].firstMatch.label.hasPrefix("Filed under "), app.debugDescription)
        XCTAssertTrue(line(" shown", app).exists, app.debugDescription)
        keep("10d-photos-filed-on-another-car", app)
    }

    /// The server's record runs over midnight at the place, so an answer can be about the next day too. It is said before
    /// anything is sent, both days go together, and Undo brings both back.
    func testNotRightNamesTheOtherDayItClears() throws {
        let app = launch("career")
        let row = any("career.year.\(year - 1)", app)
        XCTAssertTrue(row.waitForExistence(timeout: 15), app.debugDescription)
        row.tap()
        first("career.car.", app).tap()
        _ = first("career.workday.", app)
        let marks = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'career.wrong.' AND label CONTAINS ', with ' AND NOT label CONTAINS ' and '"))
        for _ in 0..<12 where !(marks.firstMatch.exists && marks.firstMatch.isHittable) { app.swipeUp(velocity: .slow) }
        let mark = marks.firstMatch
        XCTAssertTrue(mark.isHittable, app.debugDescription)
        let key = String(mark.identifier.dropFirst("career.wrong.".count))
        let other = try XCTUnwrap(mark.label.components(separatedBy: ", with ").last)
        mark.tap()
        // The other day opens the title, where it is never cut.
        let title = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Also clears \(other)")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(says("The photos stay with this car", app), app.debugDescription)
        XCTAssertEqual(any("fixture.writes", app).label, "no writes")
        keep("12-also-clears", app)
        reason("Not a work day", app).tap()
        XCTAssertTrue(app.buttons["career.undo.\(key)"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        let undone = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'career.undo.'"))
        XCTAssertEqual(undone.count, 2, app.debugDescription)
        keep("12b-both-days", app)
        let sent = try XCTUnwrap(try write(after: 0, app).args["p_session_ids"] as? [String])
        XCTAssertEqual(Set(sent).count, sent.count)
        app.buttons["career.undo.\(key)"].firstMatch.tap()
        XCTAssertTrue(any("career.wrong.\(key)", app).waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(undone.count, 0, app.debugDescription)
        let back = try write(after: 1, app)
        XCTAssertEqual(Set(back.args["p_session_ids"] as? [String] ?? []), Set(sent))
        XCTAssertTrue(back.args["p_reason"] is NSNull)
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
        // Without an index of the library there is no map to wait for, so nothing says that one is being made.
        let none = launch("career-no-index")
        XCTAssertTrue(any("career.year.\(year)", none).waitForExistence(timeout: 20), none.debugDescription)
        XCTAssertFalse(any("career.notBuilt", none).exists, none.debugDescription)
        keep("state-career-no-index", none)
        none.terminate()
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
        let year = Calendar(identifier: .gregorian).component(.year, from: Date())
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES"]
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "career-files", "NUKE_FIXTURE_CAREER_DIR": files, "NUKE_FIXTURE_PHOTOS_STATUS": "full"]
        app.launch()
        app.tabBars.buttons["Photos"].firstMatch.tap()
        XCTAssertTrue(any("career.year.\(year)", app).waitForExistence(timeout: 30), app.debugDescription)
        keep("real-years", app)
        let numbers = XCTAttachment(string: ([app.staticTexts["career.total"].label] + (0..<10).map { any("career.year.\(year - $0)", app).label }).joined(separator: "\n"))
        numbers.name = "real-numbers"; numbers.lifetime = .keepAlways; add(numbers)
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
            if ago == 2 {
                first("career.car.", app).tap()
                _ = first("career.workday.", app)
                keep("real-car-days", app)
                for _ in 0..<14 where !any("career.reading", app).exists { app.swipeUp(velocity: .slow) }
                keep("real-car-days-lower", app)
                app.navigationBars.buttons.element(boundBy: 0).tap()
            }
            for _ in 0..<12 where !row.isHittable { app.swipeDown(velocity: .fast) }
            if ago == 2 {
                any("career.days.\(year - ago).1", app).coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: 0.5)).tap()
                XCTAssertTrue(app.buttons["Done"].firstMatch.waitForExistence(timeout: 8), app.debugDescription)
                Thread.sleep(forTimeInterval: 2)
                keep("real-day", app)
                app.buttons["Done"].firstMatch.tap()
            }
            row.tap()
        }
        XCTAssertEqual(any("fixture.writes", app).label, "no writes")
    }

    func testEveryTypeSizeHoldsTheYearsAndAnOpenYear() {
        for (name, type) in [("usual", nil), ("largest", "UICTContentSizeCategoryAccessibilityXXXL"), ("xxxl", "UICTContentSizeCategoryXXXL")] as [(String, String?)] {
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
            first("career.car.", app).tap()
            _ = first("career.right.", app)
            keep("look-\(name)-days", app)
            app.terminate()
        }
    }
}
