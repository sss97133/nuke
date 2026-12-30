import XCTest

/// Technical UI fixtures only: every request stays on fixture.nuke.invalid.
final class NavigationUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// Scrolls the list until `element` is on screen; the activity feed above the garage rows can be tall.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication, swipes: Int = 8) -> Bool {
        for _ in 0..<swipes {
            if element.waitForExistence(timeout: 2) && element.isHittable { return true }
            app.swipeUp()
        }
        return element.exists && element.isHittable
    }

    private func openJourneyDay(_ mode: String, analysis: String = "") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES"]
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "navigation-garage", "NUKE_FIXTURE_DAY_MODE": mode, "NUKE_FIXTURE_ANALYSIS_MODE": analysis]
        app.launch()
        let garage = app.tabBars.buttons["Garage"].firstMatch
        waitForForegroundAndElement(app, garage)
        garage.tap()
        let search = app.searchFields.firstMatch
        waitForForegroundAndElement(app, search, retap: garage)
        search.tap(); search.typeText("1973 Coupe\n")
        let vehicle = app.staticTexts["1973 Fixture Coupe"].firstMatch
        waitForForegroundAndElement(app, vehicle)
        vehicle.tap()
        // The barcode now sits below the hero. Wait for its asynchronous read
        // before scrolling, otherwise the first swipe passes its new position.
        let timeline = app.buttons["vehicle.history-barcode"]
        waitForForegroundAndElement(app, timeline)
        XCTAssertTrue(waitForHittable(timeline)); timeline.tap()
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar.current; f.timeZone = TimeZone.current
        // Only populated, in-range days have the button trait. An inactive
        // future square must not count as successful day navigation.
        let day = app.buttons["timeline.day.\(f.string(from: Date()))"]
        waitForForegroundAndElement(app, day, retap: timeline)
        day.tap()
        return app
    }

    func testAnalysisFailureRetriesOnExactPhotoAndReturnsToSameDay() {
        let app = openJourneyDay("analysis", analysis: "failure")
        let photo = app.buttons["day.photo.00000000-0000-4000-8000-00000000e001"]
        XCTAssertTrue(photo.waitForExistence(timeout: 10)); photo.tap()
        XCTAssertTrue(app.staticTexts["evidence.analysis.error"].waitForExistence(timeout: 10), app.debugDescription.replacingOccurrences(of: "\n", with: " | "))
        XCTAssertFalse(app.staticTexts["Analysis pending"].exists)
        XCTAssertFalse(app.staticTexts["evidence.analysis.empty"].exists)
        app.buttons["evidence.analysis.retry"].tap()
        XCTAssertTrue(app.staticTexts["Fixture analysis for exact photo"].waitForExistence(timeout: 10), app.debugDescription.replacingOccurrences(of: "\n", with: " | "))
        XCTAssertFalse(app.staticTexts["evidence.analysis.error"].exists)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        app.buttons["Done"].firstMatch.tap()
        let back = app.navigationBars.buttons["Garage"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5)); back.tap()
        XCTAssertTrue((app.searchFields.firstMatch.value as? String)?.contains("1973 Coupe") == true)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testSuccessfulEmptyAnalysisDoesNotClaimPendingOrFailure() {
        let app = openJourneyDay("analysis", analysis: "empty")
        let photo = app.buttons["day.photo.00000000-0000-4000-8000-00000000e001"]
        XCTAssertTrue(photo.waitForExistence(timeout: 10)); photo.tap()
        XCTAssertTrue(app.staticTexts["evidence.analysis.empty"].waitForExistence(timeout: 10), app.debugDescription.replacingOccurrences(of: "\n", with: " | "))
        XCTAssertFalse(app.staticTexts["evidence.analysis.error"].exists)
        XCTAssertFalse(app.buttons["evidence.analysis.retry"].exists)
        XCTAssertFalse(app.staticTexts["Analysis pending"].exists)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    private func checkAccountPhotos(_ status: String, label: String, explanation: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES"]
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "navigation-garage", "NUKE_FIXTURE_PHOTOS_STATUS": status]
        app.launch()
        let profile = app.buttons["nuke.profile"].firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 12)); profile.tap()
        let account = app.buttons["Account"].firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 5)); account.tap()
        // On a slow simulator the first tap can land before the Profile sheet settles and the sheet never opens.
        let done = app.buttons["Done"].firstMatch
        if !done.waitForExistence(timeout: 5) { account.tap() }
        XCTAssertTrue(done.waitForExistence(timeout: 10), "the Account sheet must open")
        let grant = app.staticTexts["account.photos.status"]
        let detail = app.staticTexts["account.photos.explanation"]
        let settings = app.buttons["account.photos.settings"]
        // On SE the status can be hittable with just three points visible.
        // Scroll the complete section into view before asking for its lazy footer.
        for _ in 0..<8 {
            if grant.exists, detail.exists, settings.exists,
               grant.isHittable, detail.isHittable, settings.isHittable { break }
            let start = app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.76))
            start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)))
        }
        guard grant.exists, detail.exists, settings.exists else {
            return XCTFail("Missing Photos access section. " + app.debugDescription.replacingOccurrences(of: "\n", with: " | "))
        }
        XCTAssertEqual(grant.label, "Photos, \(label)")
        XCTAssertTrue(detail.label.contains(explanation), detail.label)
        XCTAssertTrue(grant.isHittable && settings.isHittable && detail.isHittable)
        let group = XCTAttachment(screenshot: app.screenshot())
        group.name = "account-photos-\(status)"; group.lifetime = .keepAlways; add(group)
        app.buttons["Done"].firstMatch.tap()
        let close = app.buttons["profile.close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        let photos = app.tabBars.buttons["Photos"].firstMatch
        XCTAssertTrue(photos.waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["Inbox"].exists)
        photos.tap()
        // The tab opens on the years; the camera roll is one tap away once the phone allows it.
        XCTAssertTrue(app.buttons[status == "off" ? "photos.access" : "photos.library"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["photos.options"].exists)
        XCTAssertEqual(app.buttons["photos.access"].exists, status == "off")
        XCTAssertEqual(app.buttons["photos.library"].exists, status != "off")
        if status != "off" {
            app.buttons["photos.library"].firstMatch.tap()
            XCTAssertTrue(app.buttons[status == "full" ? "photos.albums" : "photos.editSelection"].firstMatch.waitForExistence(timeout: 8))
        }
        XCTAssertEqual(app.buttons["photos.albums"].exists, status == "full")
        XCTAssertEqual(app.buttons["photos.editSelection"].exists, status == "limited")
        if status == "full" {
            app.buttons["photos.albums"].firstMatch.tap()
            XCTAssertTrue(app.navigationBars["Albums"].waitForExistence(timeout: 10), app.debugDescription)
            let details = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Reading details")).firstMatch
            XCTAssertTrue(details.waitForExistence(timeout: 10), app.debugDescription)
            app.navigationBars["Albums"].buttons["Done"].firstMatch.tap()
            XCTAssertTrue(app.tabBars.buttons["Garage"].firstMatch.waitForExistence(timeout: 8))
        }
        app.tabBars.buttons["Garage"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["1973 Fixture Coupe"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testAccountExplainsLimitedPhotosWithoutHidingGarage() {
        checkAccountPhotos("limited", label: "Limited access", explanation: "Albums require full access")
    }

    func testAccountExplainsPhotosOffWithoutHidingGarage() {
        checkAccountPhotos("off", label: "Off", explanation: "Photo access is off")
    }

    func testAccountShowsFullPhotosAccessAndLibrary() {
        checkAccountPhotos("full", label: "Full access", explanation: "photo library and albums are available")
    }

    func testDayPhotoFailureRetriesAndReturnsThroughSameDayToGarageSearch() {
        let app = openJourneyDay("failure")
        XCTAssertTrue(app.staticTexts["day.photos.error"].waitForExistence(timeout: 10),
                      "Expected a terminal photo-read error. Screen: \(app.debugDescription.replacingOccurrences(of: "\n", with: " | "))")
        XCTAssertFalse(app.staticTexts["day.photos.empty"].exists)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "none carry a capture date")).firstMatch.exists)
        app.buttons["day.photos.retry"].tap()
        let photo = app.buttons["day.photo.00000000-0000-4000-8000-00000000e001"]
        XCTAssertTrue(photo.waitForExistence(timeout: 10)); photo.tap()
        let evidence = app.descendants(matching: .any).matching(identifier: "day.evidence.00000000-0000-4000-8000-00000000e001").firstMatch
        XCTAssertTrue(evidence.waitForExistence(timeout: 5))
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 5), "evidence dismissal must return to its exact day")
        XCTAssertFalse(app.staticTexts["day.photos.error"].exists)
        app.buttons["Done"].firstMatch.tap()
        let back = app.navigationBars.buttons["Garage"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5)); back.tap()
        XCTAssertTrue((app.searchFields.firstMatch.value as? String)?.contains("1973 Coupe") == true)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testSuccessfulEmptyDayDoesNotInventMissingCaptureDates() {
        let app = openJourneyDay("empty")
        XCTAssertTrue(app.staticTexts["day.photos.empty"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["day.photos.error"].exists)
        XCTAssertFalse(app.buttons["day.photos.retry"].exists)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "none carry a capture date")).firstMatch.exists)
    }

    func testReturningFromEvidenceRechecksDayMembership() {
        let app = openJourneyDay("changed")
        let photo = app.buttons["day.photo.00000000-0000-4000-8000-00000000e001"]
        XCTAssertTrue(photo.waitForExistence(timeout: 10)); photo.tap()
        let evidence = app.descendants(matching: .any).matching(identifier: "day.evidence.00000000-0000-4000-8000-00000000e001").firstMatch
        XCTAssertTrue(evidence.waitForExistence(timeout: 5))
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["day.photos.empty"].waitForExistence(timeout: 10))
        XCTAssertFalse(photo.exists, "a source no longer returned for this day must not remain in its contact sheet")
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testEventOnlyDayDoesNotClaimWorkWasLogged() {
        let app = openJourneyDay("events")
        XCTAssertTrue(app.staticTexts["day.photos.empty"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["2 events recorded"].exists)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "work logged")).firstMatch.exists)
    }

    private func openSessions(_ app: XCUIApplication) {
        let tab = app.tabBars.buttons["Photos"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 12))
        tab.tap()
        let options = app.buttons["photos.options"].firstMatch
        XCTAssertTrue(options.waitForExistence(timeout: 10))
        options.tap()
        let organize = app.buttons["photos.organize"].firstMatch
        XCTAssertTrue(organize.waitForExistence(timeout: 5))
        organize.tap()
        let sessions = app.buttons["photos.sessions"].firstMatch
        XCTAssertTrue(sessions.waitForExistence(timeout: 10))
        sessions.tap()
    }

    func testSessionReviewDropsPreviousDayWhenNextAccountFails() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES"]
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "source-inspection", "NUKE_FIXTURE_SWITCH_ACCOUNT": "1"]
        app.launch()
        openSessions(app)
        let day = app.staticTexts["2026-10-31"].firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 10))
        app.buttons["fixture.switch-account"].tap()
        XCTAssertTrue(day.waitForNonExistence(timeout: 5))
        if !app.navigationBars["Confirm Sessions"].exists {
            openSessions(app)
        }
        XCTAssertTrue(app.staticTexts["Couldn't load your sessions. Retry."].waitForExistence(timeout: 5))
        XCTAssertFalse(day.exists, "The first account's day must not return alongside a failed read")
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testSessionReviewInspectsSourceWithoutSelectingOrFiling() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES"]
        app.launchEnvironment["NUKE_FIXTURE_SCENARIO"] = "source-inspection"
        // A decoded portrait extends beyond its clipped grid cell.
        app.launchEnvironment["NUKE_FIXTURE_SESSION_PORTRAIT"] = "1"
        app.launch()
        openSessions(app)
        let day = app.staticTexts["2026-10-31"].firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 10)); day.tap()
        let inspect = app.buttons["session.source.inspect.00000000-0000-4000-8000-00000000e001"]
        XCTAssertTrue(inspect.waitForExistence(timeout: 10)); inspect.tap()
        XCTAssertTrue(app.navigationBars["Source photo"].waitForExistence(timeout: 5))
        let portrait = XCTAttachment(screenshot: app.screenshot())
        portrait.name = "inspected-session-portrait"
        portrait.lifetime = .keepAlways
        add(portrait)
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["This reading remains unresolved."].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Retained interpretations · this read does not establish identity"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "session-source-inspection"; shot.lifetime = .keepAlways; add(shot)
        app.navigationBars.buttons["Which vehicle?"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["0 selected · 1 shown of 1 session photos"].waitForExistence(timeout: 5))
        app.buttons["Select displayed"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["1 selected · 1 shown of 1 session photos"].waitForExistence(timeout: 5))
        app.buttons["Clear selection"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["0 selected · 1 shown of 1 session photos"].waitForExistence(timeout: 5))
        let log = app.descendants(matching: .any)["fixture.writes"]
        XCTAssertTrue(log.waitForExistence(timeout: 5))
        XCTAssertEqual(log.label, "no writes", "Inspecting a source must not assert identity or file a photo")
    }

    func testSessionReviewKeepsConflictingLocalReadingsByteUnbound() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES"]
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "source-inspection", "NUKE_FIXTURE_NATIVE_REVIEW": "conflict"]
        app.launch()
        openSessions(app)
        let day = app.staticTexts["2026-10-31"].firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 10)); day.tap()
        let inspect = app.buttons["session.source.inspect.00000000-0000-4000-8000-00000000e001"]
        XCTAssertTrue(inspect.waitForExistence(timeout: 10)); inspect.tap()
        let local = app.staticTexts["Local native reading"]
        XCTAssertTrue(local.waitForExistence(timeout: 10))
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["Multiple identifier-shaped readings remain; none is selected."].exists)
        XCTAssertTrue(app.staticTexts["2S87R3N100001"].exists)
        XCTAssertTrue(app.staticTexts["2S87R3N100009"].exists)
        XCTAssertTrue(app.staticTexts["Earlier native reading"].exists)
        XCTAssertTrue(app.staticTexts["Native reading pass"].exists)
        XCTAssertTrue(app.staticTexts["This reading matches the current Photos source. Uploaded byte identity is not bound because its source hash is unavailable."].exists)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "local-native-reading-conflict"; shot.lifetime = .keepAlways; add(shot)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testSessionReviewShowsReadyBoundCloseupAsTextOnly() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES"]
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "source-inspection", "NUKE_FIXTURE_NATIVE_REVIEW": "nonvehicle"]
        app.launch()
        openSessions(app)
        let day = app.staticTexts["2026-10-31"].firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 10)); day.tap()
        let inspect = app.buttons["session.source.inspect.00000000-0000-4000-8000-00000000e001"]
        XCTAssertTrue(inspect.waitForExistence(timeout: 10)); inspect.tap()
        let local = app.staticTexts["Local native reading"]
        XCTAssertTrue(local.waitForExistence(timeout: 10))
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["Multiple identifier-shaped readings remain; none is selected."].exists)
        XCTAssertTrue(app.staticTexts["2S87R3N100001"].exists)
        XCTAssertTrue(app.staticTexts["2S87R3N100009"].exists)
        XCTAssertTrue(app.staticTexts["Earlier native reading"].exists)
        XCTAssertTrue(app.staticTexts["Native reading pass"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Classification unresolved · text only.")).firstMatch.exists)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "local-native-reading-closeup"; shot.lifetime = .keepAlways; add(shot)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testGarageTabFindsAZeroPhotoRecordAndOpensTheActualProfile() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES"]
        app.launchEnvironment["NUKE_FIXTURE_SCENARIO"] = "navigation-garage"
        app.launch()
        let garage = app.tabBars.buttons["Garage"].firstMatch
        XCTAssertTrue(garage.waitForExistence(timeout: 12), "finding your vehicles must not require hunting through Profile or granting full Photos access")
        garage.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("1973 Coupe\n")
        let row = app.staticTexts["1973 Fixture Coupe"].firstMatch
        XCTAssertTrue(reveal(row, in: app), "year and model must find the created record without photos or an ownership claim")
        row.tap()
        let profile = app.descendants(matching: .any).matching(identifier: "garage.vehicle.profile.00000000-0000-4000-8000-00000000c001").firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 10), "the primary row must open the actual vehicle profile")
        waitForVehicleIdentity(app, year: 1973, make: "Fixture", model: "Coupe")
        XCTAssertTrue(app.staticTexts["No photos available on this profile"].waitForExistence(timeout: 5), "a successful empty gallery must explain why uploaded photos may not appear here yet")
        XCTAssertFalse(app.staticTexts["Couldn't load photos"].exists, "an empty gallery is a successful read, not a load failure")
        XCTAssertFalse(app.buttons["Open the vehicle profile"].exists, "the Garage must not insert a jobs screen before the profile")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "zero-photo-vehicle-profile"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let back = app.navigationBars.buttons["Garage"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue((search.value as? String)?.contains("1973 Coupe") == true, "returning must retain the Garage search")
    }

    func testLaborFoldStatesAreVisibleOnTheVehicleProfile() {
        for mode in ["pending", "stale"] {
            let app = XCUIApplication()
            app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES"]
            app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "navigation-garage", "NUKE_FIXTURE_LABOR_STATE": mode]
            app.launch()
            let garage = app.tabBars.buttons["Garage"].firstMatch
            XCTAssertTrue(garage.waitForExistence(timeout: 12)); garage.tap()
            let vehicle = app.staticTexts["1973 Fixture Coupe"].firstMatch
            XCTAssertTrue(vehicle.waitForExistence(timeout: 10)); vehicle.tap()
            let status = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", mode == "pending" ? "has not been calculated yet" : "An update is needed")).firstMatch
            XCTAssertTrue(reveal(status, in: app, swipes: 20), app.debugDescription)
            if mode == "stale" {
                XCTAssertTrue(status.label.contains("Last calculated"))
                let engine = app.buttons.containing(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "engine", "8 h to 16 h")).firstMatch
                XCTAssertTrue(reveal(engine, in: app), app.debugDescription)
                engine.tap()
                XCTAssertTrue(app.staticTexts["labor-source-unavailable-engine"].waitForExistence(timeout: 5))
                let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "labor-stale-source-unavailable"; shot.lifetime = .keepAlways; add(shot)
            } else {
                XCTAssertFalse(app.staticTexts["0 of 0 segments with hours"].exists)
            }
            XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
            app.terminate()
        }
    }

    func testVehicleWorkShortcutReachesLaborAndReturns() {
        for mode in ["stale", "empty"] {
            let app = XCUIApplication()
            app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES"]
            app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "navigation-garage", "NUKE_FIXTURE_LABOR_STATE": mode,
                                     "NUKE_FIXTURE_WORK_SHORTCUT": "1", "NUKE_FIXTURE_SWITCH_ACCOUNT": "1"]
            app.launch()
            let garage = app.tabBars.buttons["Garage"].firstMatch
            XCTAssertTrue(garage.waitForExistence(timeout: 12)); garage.tap()
            let vehicle = app.staticTexts["1973 Fixture Coupe"].firstMatch
            XCTAssertTrue(vehicle.waitForExistence(timeout: 10)); vehicle.tap()
            let shortcut = app.buttons["vehicle.work-labor"].firstMatch
            guard reveal(shortcut, in: app, swipes: 5) else { XCTFail("Work shortcut not reachable before the gallery"); return }
            shortcut.tap()
            XCTAssertTrue(app.navigationBars["Work & labor"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["1973 FIXTURE COUPE"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["No work orders shown for this vehicle."].waitForExistence(timeout: 10))
            if mode == "stale" {
                XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "An update is needed")).firstMatch.waitForExistence(timeout: 10))
                let engine = app.buttons.containing(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "engine", "8 h to 16 h")).firstMatch
                guard reveal(engine, in: app) else { XCTFail("Labor engine row unavailable"); return }
                engine.tap()
                XCTAssertTrue(app.staticTexts["labor-source-unavailable-engine"].waitForExistence(timeout: 5))
            } else {
                XCTAssertTrue(app.staticTexts["labor.empty"].waitForExistence(timeout: 10))
            }
            let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "vehicle-work-shortcut-\(mode)"; shot.lifetime = .keepAlways; add(shot)
            if mode == "stale" {
                app.buttons["fixture.switch-account"].tap()
                let market = app.tabBars.buttons["Market"].firstMatch
                XCTAssertTrue(market.waitForExistence(timeout: 10), app.debugDescription)
                XCTAssertTrue(market.wait(for: \.isSelected, toEqual: true, timeout: 8), app.debugDescription)
                XCTAssertFalse(app.navigationBars["Work & labor"].exists)
                XCTAssertFalse(app.staticTexts["labor-source-unavailable-engine"].exists)
            } else {
                app.navigationBars["Work & labor"].buttons.firstMatch.tap()
                XCTAssertTrue(app.buttons["vehicle.work-labor"].waitForExistence(timeout: 5))
            }
            XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
            app.terminate()
        }
    }

    /// The garage cards (garage-cards fixture): newest activity first under year headings, the undated car last,
    /// the price only from the profile's masthead Claim, the log book read from the card's menu, and no writes.
    func testGarageCardsOrderByActivityAndOpenTheLogBook() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES"]
        app.launchEnvironment["NUKE_FIXTURE_SCENARIO"] = "garage-cards"
        app.launch()
        let garage = app.tabBars.buttons["Garage"].firstMatch
        XCTAssertTrue(garage.waitForExistence(timeout: 12)); garage.tap()
        let saved = app.buttons["garage.saved"].firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["garage.jobs"].exists)
        XCTAssertFalse(app.buttons["photos.organize"].exists)
        let pending = app.descendants(matching: .any).matching(identifier: "garage.identityPending").firstMatch
        XCTAssertTrue(pending.waitForExistence(timeout: 5), "an account-stated vehicle with no identity shows its row")
        XCTAssertFalse(app.staticTexts["Photos with no vehicle"].firstMatch.exists)
        // The name is one accessible identity, whether it renders as text or reference artwork.
        let first = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "1973 Fixture Coupe Formula")).firstMatch
        // The list is lazy: a card not yet drawn is further down; one that is drawn must sit below both rows.
        if first.exists {
            XCTAssertGreaterThan(first.frame.minY, saved.frame.maxY, "Saved cars are reachable before the first card")
            XCTAssertGreaterThan(first.frame.minY, pending.frame.maxY, "Identity pending precedes the first card")
        }
        let rows = XCTAttachment(screenshot: app.screenshot()); rows.name = "garage-utility-rows"; rows.lifetime = .keepAlways; add(rows)
        XCTAssertTrue(reveal(first, in: app))
        XCTAssertTrue(app.buttons["Last recorded sale, $41,500"].waitForExistence(timeout: 10), "the masthead's recorded sale is the card's price")
        for value in ["$99,999", "$45,000"] {
            XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", value)).firstMatch.exists,
                           "current_value never reaches a card")
        }
        // The first drag loads the reel (cover first, then the others once each); the pager counts them.
        let photo = app.descendants(matching: .any).matching(identifier: "garage.card.photo.00000000-0000-4000-8000-00000000c101").firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        // The utility rows sit above the cards, so bring the whole photo between the bars before paging it.
        let screen = app.windows.firstMatch.frame
        for _ in 0..<8 where !(photo.frame.minY > screen.minY + 120 && photo.frame.maxY < screen.maxY - 100) {
            let down = photo.frame.minY <= screen.minY + 120
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: down ? 0.35 : 0.6))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: down ? 0.55 : 0.4)))
        }
        // Across most of the photo and slowly: it is 136 points wide, and a busy machine drops a flick that short.
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: photo.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(app.staticTexts["2 / 3"].waitForExistence(timeout: 8), "one swipe lands on the second photo")
        let top = XCTAttachment(screenshot: app.screenshot()); top.name = "garage-cards-top"; top.lifetime = .keepAlways; add(top)
        // The two recent cars are 2 and 40 days old (UTC), so early in a year they fall under two headings.
        let year: (Int) -> String = { daysAgo in
            var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(secondsFromGMT: 0)!
            return String(c.component(.year, from: Date().addingTimeInterval(-Double(daysAgo) * 86_400)))
        }
        let recent = year(2) == year(40) ? ["\(year(2)) · 2"] : ["\(year(2)) · 1", "\(year(40)) · 1"]
        let headings = recent + ["2024 · 1", "2023 · 1", "No dated activity · 1"]
        var seen: [String] = []
        for _ in 0..<14 {
            for h in headings where !seen.contains(h) && app.staticTexts[h].exists { seen.append(h) }
            if seen.count == headings.count { break }
            app.swipeUp()
        }
        XCTAssertEqual(seen, headings, "one list in date order, the undated car last")
        let bottom = XCTAttachment(screenshot: app.screenshot()); bottom.name = "garage-cards-bottom"; bottom.lifetime = .keepAlways; add(bottom)
        for _ in 0..<14 where !(first.exists && first.isHittable) { app.swipeDown() }
        // Back at the top the card can sit mostly under the tab bar; bring its photo between the bars, as above,
        // then hold the photo so the press lands on the card itself.
        for _ in 0..<8 where !(photo.exists && photo.frame.minY > screen.minY + 120 && photo.frame.maxY < screen.maxY - 100) {
            let down = photo.exists && photo.frame.minY <= screen.minY + 120
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: down ? 0.35 : 0.6))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: down ? 0.55 : 0.4)))
        }
        let log = app.buttons["Log book"].firstMatch
        photo.press(forDuration: 1.2)
        if !log.waitForExistence(timeout: 5) { photo.press(forDuration: 1.5) }
        XCTAssertTrue(log.waitForExistence(timeout: 5)); log.tap()
        XCTAssertTrue(app.staticTexts["Fixture note: rear end rebuilt over the winter."].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["2026-11-18 · owner · recollection"].waitForExistence(timeout: 5))
        let sheet = XCTAttachment(screenshot: app.screenshot()); sheet.name = "garage-log-book"; sheet.lifetime = .keepAlways; add(sheet)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        let profile = app.descendants(matching: .any).matching(identifier: "garage.vehicle.profile.00000000-0000-4000-8000-00000000c101").firstMatch
        // The VIN keeps its own tap (copy). The record line opens the profile.
        let vin = app.buttons["Copy VIN FX87X3N100001"].firstMatch
        let record = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Mar 2021")).firstMatch
        for _ in 0..<6 where !(vin.exists && vin.isHittable && record.isHittable) {
            let list = app.collectionViews.firstMatch
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                .press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        }
        XCTAssertTrue(vin.isHittable, "the owned card's VIN. " + app.debugDescription.components(separatedBy: "\n")
            .filter { $0.contains("VIN") || $0.contains("Mar 2021") || $0.contains("FX87") }.joined(separator: " | "))
        vin.tap()
        XCTAssertFalse(profile.waitForExistence(timeout: 2), "copying the VIN does not open the profile")
        XCTAssertTrue(record.isHittable, "the owned card's record line"); record.tap()
        XCTAssertTrue(profile.waitForExistence(timeout: 10), "a card opens the actual vehicle profile")
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes", "reading the garage and its log book writes nothing")
    }

    func testConflictingTokenKeepsBothSourcesAndOpensCitedPhoto() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor"]
        app.launchEnvironment = [
            "NUKE_FIXTURE_SCENARIO": "navigation-garage", "NUKE_FIXTURE_TOKEN_CONFLICT": "1",
            "NUKE_DEBUG_VEHICLE_ID": "00000000-0000-4000-8000-00000000c001",
        ]
        app.launch()
        let token = app.buttons["header-token-trim"].firstMatch
        for _ in 0..<10 where !token.isHittable { app.swipeUp() }
        XCTAssertTrue(token.isHittable)
        token.tap()
        let witness = app.buttons["token-witness-photo"].firstMatch
        XCTAssertTrue(witness.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Sport"].exists)
        XCTAssertTrue(app.staticTexts["Base"].exists)
        XCTAssertTrue(app.staticTexts["Dealer listing"].exists)
        witness.tap()
        let close = app.buttons["Close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(witness.waitForExistence(timeout: 5))
    }

    func testSellerSourceSheetShowsConfigurationLimits() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor"]
        app.launchEnvironment["NUKE_FIXTURE_SCENARIO"] = "navigation-garage"
        app.launchEnvironment["NUKE_DEBUG_VEHICLE_ID"] = "00000000-0000-4000-8000-00000000c001"
        app.launch()
        let engine = app.staticTexts["350 V8 Crate"].firstMatch
        XCTAssertTrue(engine.waitForExistence(timeout: 15))
        engine.tap()
        XCTAssertTrue(app.staticTexts["What this establishes"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["claim.source-name"].label, "Dealer seller listing")
        XCTAssertFalse(app.staticTexts["dealer_microdata_v2"].exists)
        app.swipeUp()
        for (label, expected) in [("Claim basis", "Seller Claim"), ("Factory configuration", "Unknown"), ("Current configuration", "Unknown")] {
            let row = app.descendants(matching: .any).matching(identifier: "claim.qualification.\(label)").firstMatch
            XCTAssertTrue(row.exists)
            let accessibleText = row.label + " " + (row.value as? String ?? "")
            XCTAssertTrue(accessibleText.contains(expected), "\(label) must retain \(expected): \(accessibleText)")
        }
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testCarsShowsPeopleWithoutRequiringVehicleResults() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor"]
        app.launchEnvironment["NUKE_FIXTURE_SCENARIO"] = "navigation-actors"
        app.launchEnvironment["NUKE_DEBUG_SCREEN"] = "explore"
        app.launchEnvironment["NUKE_DEBUG_EXPLORE_QUERY"] = "fixture person"
        app.launch()
        let person = app.staticTexts["Fixture Person"].firstMatch
        XCTAssertTrue(person.waitForExistence(timeout: 12), "a people-only search was incorrectly hidden by the vehicle empty state")
        XCTAssertFalse(app.staticTexts["No matches"].exists)
        person.tap()
        let back = app.navigationBars.buttons["Cars"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 10), app.debugDescription)
        let identity = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "@fixtureperson")).firstMatch
        XCTAssertTrue(identity.waitForExistence(timeout: 8), app.debugDescription)
        back.tap()
        XCTAssertTrue(person.waitForExistence(timeout: 5), "returning must preserve the search results")
    }

    private func openGaragePhotoEntry(_ mode: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES"]
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "garage-cards", "NUKE_FIXTURE_GARAGE_ACTIVITY": mode]
        app.launch()
        let garage = app.tabBars.buttons["Garage"].firstMatch
        XCTAssertTrue(garage.waitForExistence(timeout: 12))
        garage.tap()
        let activity = app.buttons["garage.activity"].firstMatch
        XCTAssertTrue(activity.waitForExistence(timeout: 10))
        activity.tap()
        let entry = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'garage.activity.photos:'")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 12))
        XCTAssertTrue(entry.label.hasPrefix("2 new photos on 1973 Fixture Coupe"))
        entry.tap()
        return app
    }

    func testGaragePhotoActivityOpensThosePhotosAndReturnsWithoutWriting() {
        let app = openGaragePhotoEntry("available")
        let photo = app.images["gallery.loaded-image"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 12))
        let position = app.staticTexts["gallery.position"].firstMatch
        XCTAssertEqual(position.label, "1 of 2")
        app.swipeLeft()
        let retry = app.buttons["gallery.retry"].firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: 8), "a broken photo must stop loading")
        XCTAssertEqual(position.label, "2 of 2")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(retry.waitForExistence(timeout: 10), "resume on the same frame after rechecking the group")
        XCTAssertEqual(position.label, "2 of 2")
        retry.tap()
        XCTAssertTrue(retry.waitForExistence(timeout: 8))
        app.swipeRight()
        XCTAssertTrue(photo.waitForExistence(timeout: 8))
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Activity"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'garage.activity.photos:'")).firstMatch.exists)
        let car = app.buttons["garage.activity.car.00000000-0000-4000-8000-00000000c101"].firstMatch
        XCTAssertTrue(car.waitForExistence(timeout: 8))
        car.tap()
        let profile = app.descendants(matching: .any)["garage.activity.profile.00000000-0000-4000-8000-00000000c101"]
        XCTAssertTrue(profile.waitForExistence(timeout: 10))
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testGaragePhotoActivityDoesNotShowAWithdrawnImage() {
        let app = openGaragePhotoEntry("withdrawn")
        XCTAssertTrue(app.staticTexts["Photos unavailable"].firstMatch.waitForExistence(timeout: 12))
        XCTAssertFalse(app.images["gallery.loaded-image"].exists)
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Activity"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    private func openUnresolvedGarageStatement(_ mode: String = "") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES"]
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "garage-cards", "NUKE_FIXTURE_GARAGE_SOURCE": mode]
        app.launch()
        let garage = app.tabBars.buttons["Garage"].firstMatch
        waitForForegroundAndElement(app, garage)
        garage.tap()
        let pending = app.descendants(matching: .any).matching(identifier: "garage.identityPending").firstMatch
        XCTAssertTrue(reveal(pending, in: app), app.debugDescription); pending.tap()
        let source = app.descendants(matching: .any).matching(identifier: "garage.unresolved.00000000-0000-4000-8000-00000000d301").firstMatch
        XCTAssertTrue(reveal(source, in: app), app.debugDescription); source.tap()
        return app
    }

    func testUnresolvedGarageStatementShowsItsCurrentSourceAndReturns() {
        let app = openUnresolvedGarageStatement()
        let text = app.staticTexts["garage.statement.source"]
        XCTAssertTrue(text.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(text.label, "Fixture: I have a shared interest in this pickup.")
        XCTAssertTrue(app.staticTexts["Stated relationship: shared interest"].exists)
        XCTAssertTrue(app.staticTexts["No identified vehicle is linked to this statement."].exists)
        let sessions = app.buttons["Review photo sessions"].firstMatch
        XCTAssertTrue(reveal(sessions, in: app))
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "garage-unresolved-statement"; shot.lifetime = .keepAlways; add(shot)
        sessions.tap()
        XCTAssertTrue(app.navigationBars["Confirm Sessions"].waitForExistence(timeout: 10))
        app.navigationBars.buttons["Vehicle statement"].firstMatch.tap()
        XCTAssertTrue(text.waitForExistence(timeout: 10))
        app.navigationBars.buttons["Garage"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Fixture pending pickup"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testUnresolvedGarageStatementRechecksWithdrawalAndRetriesFailure() {
        for mode in ["withdrawn", "failure"] {
            let app = openUnresolvedGarageStatement(mode)
            if mode == "withdrawn" {
                XCTAssertTrue(app.staticTexts["This statement wasn't returned in the current Garage read."].waitForExistence(timeout: 10))
                XCTAssertFalse(app.staticTexts["garage.statement.source"].exists)
            } else {
                let retry = app.buttons["Retry"].firstMatch
                XCTAssertTrue(retry.waitForExistence(timeout: 10), app.debugDescription)
                XCTAssertFalse(app.staticTexts["This statement wasn't returned in the current Garage read."].exists)
                retry.tap()
                XCTAssertTrue(app.staticTexts["garage.statement.source"].waitForExistence(timeout: 10), app.debugDescription)
            }
            XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
            app.terminate()
        }
    }

    func testUnresolvedGarageStatementRechecksAfterPhotoReview() {
        let app = openUnresolvedGarageStatement("withdrawn_on_return")
        XCTAssertTrue(app.staticTexts["garage.statement.source"].waitForExistence(timeout: 10))
        let sessions = app.buttons["Review photo sessions"].firstMatch
        XCTAssertTrue(reveal(sessions, in: app)); sessions.tap()
        XCTAssertTrue(app.navigationBars["Confirm Sessions"].waitForExistence(timeout: 10))
        app.navigationBars.buttons["Vehicle statement"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["This statement wasn't returned in the current Garage read."].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.staticTexts["garage.statement.source"].exists)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    /// The first-launch opener (rooted directly; fixture launches skip it in the real root so every other test
    /// still opens on what it expects). One page: the input and every way in are on it at once, and a link the
    /// search door has no car for says so instead of opening anything.
    func testWelcomeIsOnePageWithOneInputAndTheWaysIn() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor"]
        app.launchEnvironment["NUKE_FIXTURE_SCENARIO"] = "navigation-actors"
        app.launchEnvironment["NUKE_DEBUG_SCREEN"] = "welcome"
        app.launch()
        let input = app.textFields["welcome.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertEqual(app.buttons["welcome.lookAround"].label, "View market")
        XCTAssertTrue(app.buttons["welcome.email"].exists)
        XCTAssertTrue(app.buttons["welcome.apple"].exists || app.buttons["Sign in with Apple"].exists)
        XCTAssertFalse(app.buttons["welcome.next"].exists, "no carousel")
        XCTAssertFalse(app.buttons["welcome.skip"].exists, "no carousel")
        input.tap()
        input.typeText("https://bringatrailer.com/listing/not-on-nuke/\n")
        XCTAssertTrue(app.staticTexts["That car isn't on Nuke yet. Sign in to add it."].waitForExistence(timeout: 10), app.debugDescription)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "welcome-one-page"; shot.lifetime = .keepAlways; add(shot)
    }
}

extension NavigationUITests {
    func testGarageWorkOnlySquareOpensAnEntryWithoutInventingHours() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES"]
        app.launchEnvironment["NUKE_FIXTURE_SCENARIO"] = "garage-cards"
        app.launch()
        let garage = app.tabBars.buttons["Garage"].firstMatch
        XCTAssertTrue(garage.waitForExistence(timeout: 12))
        garage.tap()
        let id = "00000000-0000-4000-8000-00000000c101"
        let days = app.buttons["garage.timeline." + id].firstMatch
        XCTAssertTrue(reveal(days, in: app))
        days.tap()
        XCTAssertTrue(app.navigationBars["Recorded days"].waitForExistence(timeout: 8))
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'garage.day.' AND label CONTAINS '1 work entry' AND NOT label CONTAINS 'photo' AND NOT label CONTAINS 'document'")).firstMatch
        guard row.waitForExistence(timeout: 8) else { return XCTFail("Missing work-only row") }
        let day = String(row.identifier.dropFirst("garage.day.".count))
        let square = app.buttons["timeline.day." + day].firstMatch
        guard square.waitForExistence(timeout: 8), square.isHittable else { return XCTFail("Missing work square for " + day) }
        let calendar = XCTAttachment(screenshot: app.screenshot())
        calendar.name = "work-only-calendar"; calendar.lifetime = .keepAlways; add(calendar)
        // The invisible square was still hittable. Verify its actual center
        // belongs to the green heat ramp in either appearance.
        let capture = square.screenshot()
        let mark = XCTAttachment(screenshot: capture)
        mark.name = "work-only-square"; mark.lifetime = .keepAlways; add(mark)
        guard let image = capture.image.cgImage,
              let center = image.cropping(to: CGRect(x: image.width / 2, y: image.height / 2, width: 1, height: 1))
        else { return XCTFail("Missing work square pixels") }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return XCTFail("Cannot inspect the day color") }
        context.draw(center, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertGreaterThan(Int(pixel[1]) - Int(pixel[0]), 20, "Work day has no visible heat")
        square.tap()
        XCTAssertTrue(app.staticTexts["ENTRIES"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["1"].exists)
        XCTAssertFalse(app.staticTexts["HOURS"].exists)
        XCTAssertFalse(app.staticTexts["SPEND"].exists)
        let detail = XCTAttachment(screenshot: app.screenshot())
        detail.name = "work-only-day"; detail.lifetime = .keepAlways; add(detail)
    }

    func testGarageOpensRecordedDaysAndLogBookWithoutOpeningProfile() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-ignitionComplete", "YES"]
        app.launchEnvironment["NUKE_FIXTURE_SCENARIO"] = "garage-cards"
        app.launch()
        let garage = app.tabBars.buttons["Garage"].firstMatch
        XCTAssertTrue(garage.waitForExistence(timeout: 12))
        garage.tap()
        let id = "00000000-0000-4000-8000-00000000c101"
        let days = app.buttons["garage.timeline." + id].firstMatch
        let log = app.buttons["garage.logbook." + id].firstMatch
        XCTAssertTrue(reveal(days, in: app))
        days.tap()
        XCTAssertTrue(app.navigationBars["Recorded days"].waitForExistence(timeout: 8))
        let twoDocuments = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'garage.day.' AND label CONTAINS '2 documents'")).firstMatch
        XCTAssertTrue(reveal(twoDocuments, in: app))
        twoDocuments.tap()
        XCTAssertTrue(app.staticTexts["2 documents recorded"].waitForExistence(timeout: 8))
        let line = app.buttons["garage.document.00000000-0000-4000-8000-00000000a191"]
        XCTAssertTrue(line.waitForExistence(timeout: 10))
        line.tap()
        XCTAssertTrue(app.staticTexts["Differential bearing kit"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Pinion seal"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(line.waitForExistence(timeout: 8))
        app.buttons["garage.document.00000000-0000-4000-8000-00000000a192"].tap()
        XCTAssertTrue(app.staticTexts["Pinion seal"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Differential bearing kit"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(line.waitForExistence(timeout: 8))
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Recorded days"].waitForExistence(timeout: 8))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(log.waitForExistence(timeout: 8))
        log.tap()
        XCTAssertTrue(app.staticTexts["Fixture note: rear end rebuilt over the winter."].waitForExistence(timeout: 10))
        let draft = app.descendants(matching: .any)["garage.log.text"]
        XCTAssertFalse(draft.exists)
        app.buttons["garage.log.add"].tap()
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["garage.log.save"].isEnabled)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(days.waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["garage.vehicle.profile." + id].exists)
    }
}
