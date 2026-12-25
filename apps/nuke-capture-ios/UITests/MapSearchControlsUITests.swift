import XCTest

final class MapSearchControlsUITests: XCTestCase {
    func testNationalTruckSearchOpensStateCohortWithAnOriginalListing() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_DEBUG_EXPLORE_MODE": "map"]
        app.launch()
        let scope = app.buttons["explore.map.listings.scope"]
        waitForForegroundAndElement(app, scope)
        scope.tap()
        let state = app.buttons["listing.area.CO"]
        XCTAssertTrue(state.waitForExistence(timeout: 10), app.debugDescription)
        state.tap()
        let card = app.buttons["listing.vehicle.00000000-0000-4000-8000-00000000e275"]
        XCTAssertTrue(card.waitForExistence(timeout: 8), app.debugDescription)
        app.buttons["Done"].tap()
        openMapSearch(app).typeText("1975-76 GM trucks\n")
        XCTAssertTrue(app.staticTexts["GM · Trucks · 1975–1976"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.navigationBars["Colorado"].exists)
        XCTAssertTrue(card.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any)["listing.source.00000000-0000-4000-8000-00000000e275"].waitForExistence(timeout: 8), app.debugDescription)
        app.buttons["listing.bookmark.00000000-0000-4000-8000-00000000e275"].tap()
        XCTAssertTrue(app.buttons["Sign in to save"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["View saved vehicles"].exists)
    }

    func testMapBookmarkReturnsToTheSameTruckAndCanBeRemoved() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-explore.signals.upload", "YES"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_DEBUG_EXPLORE_MODE": "map", "NUKE_FIXTURE_SCENARIO": "map-bookmarks"]
        app.launch()
        waitForForegroundAndElement(app, app.buttons["explore.map.listings.scope"])
        openMapSearch(app).typeText("1975-76 GM trucks in Colorado\n")
        let id = "00000000-0000-4000-8000-00000000e275"
        let bookmark = app.buttons["listing.bookmark." + id]
        XCTAssertTrue(bookmark.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(bookmark.label.hasPrefix("Save "))
        bookmark.tap()
        func expectLabel(_ prefix: String) {
            let label = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH %@", prefix), object: bookmark)
            XCTAssertEqual(XCTWaiter.wait(for: [label], timeout: 10), .completed, app.debugDescription)
        }
        expectLabel("Unsave ")
        app.buttons["Saved vehicles"].tap()
        XCTAssertTrue(app.buttons["saved.vehicle." + id].waitForExistence(timeout: 10))
        app.navigationBars["Saved vehicles"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Colorado"].waitForExistence(timeout: 8))
        expectLabel("Unsave ")
        bookmark.tap(); expectLabel("Save ")
        app.buttons["Saved vehicles"].tap()
        XCTAssertTrue(app.staticTexts["No saved vehicles"].waitForExistence(timeout: 10))
        app.navigationBars["Saved vehicles"].buttons.element(boundBy: 0).tap()
        app.buttons["Done"].tap()
        let search = openMapSearch(app)
        if search.buttons.firstMatch.exists { search.buttons.firstMatch.tap() }
        search.typeText("I saw a 1975-76 GM truck last week in Colorado\n")
        XCTAssertTrue(app.buttons["listing.vehicle." + id].waitForExistence(timeout: 10), app.debugDescription)
        expectLabel("Save ")
    }

    func testSignedInWithSharingOffCanChoosePostedDatesWithoutReadingPersonalOpens() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-explore.signals.upload", "NO"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_DEBUG_EXPLORE_MODE": "map", "NUKE_FIXTURE_SCENARIO": "map-bookmarks"]
        app.launch()
        waitForForegroundAndElement(app, app.buttons["explore.map.listings.scope"])
        openMapSearch(app).typeText("I saw a 1975-76 GM truck last week in Colorado\n")
        let unavailable = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "We can't tell which vehicles you opened")).firstMatch
        XCTAssertTrue(unavailable.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Saved vehicles"].exists)
        XCTAssertFalse(app.switches["Remember map opens on this iPhone"].exists)
        let vehicle = app.buttons["listing.vehicle.00000000-0000-4000-8000-00000000e275"]
        XCTAssertFalse(vehicle.exists)
        app.buttons["Use posted dates"].tap()
        XCTAssertTrue(vehicle.waitForExistence(timeout: 10))
    }

    func testTimingRecordOpensProfileAndBackKeepsItsSelectedMeasureAndDay() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_DEBUG_EXPLORE_MODE": "map", "NUKE_FIXTURE_SCENARIO": "map-timing-record"]
        app.launch()
        waitForForegroundAndElement(app, app.buttons["explore.map.listings.scope"])
        openMapSearch(app).typeText("trucks in Colorado\n")
        app.buttons["Sale timing"].tap()
        let measure = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Measure,'")).firstMatch
        measure.tap()
        app.buttons["Share sold"].tap()
        let tuesday = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tue,'")).firstMatch
        XCTAssertTrue(tuesday.waitForExistence(timeout: 8))
        tuesday.tap()
        let vehicle = app.buttons["timing.vehicle.00000000-0000-4000-8000-00000000e275"]
        XCTAssertTrue(vehicle.waitForExistence(timeout: 8))
        vehicle.tap()
        let back = app.navigationBars.buttons["Sale timing"]
        XCTAssertTrue(back.waitForExistence(timeout: 8), app.debugDescription)
        back.tap()
        XCTAssertTrue(vehicle.waitForExistence(timeout: 8))
        XCTAssertTrue(measure.label.contains("Share sold"))
    }

    func testCountyOutlineReopensVehiclesWithNoRecordedZIP() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_DEBUG_EXPLORE_MODE": "map", "NUKE_FIXTURE_SCENARIO": "map-county-unrecorded"]
        app.launch()
        waitForForegroundAndElement(app, app.buttons["explore.map.listings.scope"])
        openMapSearch(app).typeText("trucks in Colorado\n")
        let counties = app.buttons["Counties"]
        XCTAssertTrue(counties.waitForExistence(timeout: 10))
        counties.tap()
        app.buttons["listing.area.08041"].tap()
        let zips = app.buttons["ZIP areas"]
        XCTAssertTrue(zips.waitForExistence(timeout: 10))
        zips.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'ZIP unrecorded'")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["ZIP unrecorded"].waitForExistence(timeout: 10))
        app.buttons["Done"].tap()
        let map = app.maps.firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 10))
        map.coordinate(withNormalizedOffset: .init(dx: 0.50, dy: 0.50)).tap()
        XCTAssertTrue(app.navigationBars["ZIP unrecorded"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["listing.vehicle.00000000-0000-4000-8000-00000000e275"].exists)
        app.buttons["Clear"].tap()
        XCTAssertTrue(app.navigationBars["ZIP unrecorded"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["listing.vehicle.00000000-0000-4000-8000-00000000e275"].waitForExistence(timeout: 8))
    }

    func testMapProfileOpenIsRememberedOnThisIPhoneWhenBrowseHistoryIsOffline() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client", "-explore.signals.upload", "YES"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_DEBUG_EXPLORE_MODE": "map",
                                 "NUKE_FIXTURE_SCENARIO": "map-bookmarks", "NUKE_FIXTURE_MAP_LOCAL_HISTORY_ONLY": "1"]
        let remembered = "I saw a 1975-76 GM truck in Colorado in the last 7 days"
        let id = "00000000-0000-4000-8000-00000000e275"
        let toggle = app.switches["Remember map opens on this iPhone"].firstMatch
        func search(_ text: String) {
            let field = openMapSearch(app)
            if field.buttons.firstMatch.exists { field.buttons.firstMatch.tap() }
            field.typeText(text + "\n")
        }
        app.launch()
        waitForForegroundAndElement(app, app.buttons["explore.map.listings.scope"])
        search(remembered)
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), app.debugDescription)
        func setHistory(_ enabled: Bool) {
            let wanted = enabled ? "1" : "0"
            // Suggestions can land after the rows and move the sheet to its large detent; a tap during that
            // slide lands beside the switch. Retry a tap the switch did not take; the value check below still decides.
            for _ in 0..<3 where toggle.value as? String != wanted {
                XCTAssertTrue(toggle.waitForExistence(timeout: 5), app.debugDescription)
                toggle.coordinate(withNormalizedOffset: .init(dx: 0.90, dy: 0.5)).tap()
                let took = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", wanted), object: toggle)
                if XCTWaiter.wait(for: [took], timeout: 3) == .completed { break }
            }
            let value = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", wanted), object: toggle)
            XCTAssertEqual(XCTWaiter.wait(for: [value], timeout: 8), .completed, app.debugDescription)
        }
        setHistory(false)
        setHistory(true)
        app.buttons["Done"].tap()
        search("1975-76 GM trucks in Colorado posted last week")
        let vehicle = app.buttons["listing.vehicle." + id]
        XCTAssertTrue(vehicle.waitForExistence(timeout: 10), app.debugDescription)
        vehicle.tap()
        XCTAssertTrue(app.navigationBars.buttons["Colorado"].waitForExistence(timeout: 8), app.debugDescription)
        app.terminate()
        app.launch()
        search(remembered)
        let local = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Map opens remembered on this iPhone'")).firstMatch
        XCTAssertTrue(local.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(vehicle.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["listing.bookmark." + id].label.hasPrefix("Save "))
        setHistory(false)
        let unavailable = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "We can't tell which vehicles you opened")).firstMatch
        XCTAssertTrue(unavailable.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(vehicle.exists)
    }

    func testZeroResultsAutomaticallyShowAnExplicitBorderingStateAndCanBeSaved() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_DEBUG_EXPLORE_MODE": "map",
                                 "NUKE_FIXTURE_SCENARIO": "map-bookmarks", "NUKE_FIXTURE_MAP_SUGGESTIONS": "1"]
        app.launch()
        waitForForegroundAndElement(app, app.buttons["explore.map.listings.scope"])
        openMapSearch(app).typeText("1975-76 GM trucks in Wyoming posted last week\n")
        let exact = app.staticTexts["No listed vehicles match these filters in Wyoming."]
        XCTAssertTrue(exact.waitForExistence(timeout: 10), app.debugDescription)
        let heading = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'Suggestions in Colorado'")).firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 10), app.debugDescription)
        let id = "00000000-0000-4000-8000-00000000e275"
        let bookmark = app.buttons["listing.bookmark." + id]
        XCTAssertTrue(bookmark.waitForExistence(timeout: 10), app.debugDescription)
        if !bookmark.isHittable {
            let list = app.collectionViews.firstMatch
            list.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.70))
                .press(forDuration: 0.1, thenDragTo: list.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.47)))
        }
        XCTAssertTrue(bookmark.isHittable, app.debugDescription)
        XCTAssertTrue(bookmark.label.hasPrefix("Save "))
        bookmark.tap()
        let saved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH 'Unsave '"), object: bookmark)
        XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 10), .completed)
        app.buttons["Saved vehicles"].tap()
        XCTAssertTrue(app.buttons["saved.vehicle." + id].waitForExistence(timeout: 10))
        app.navigationBars["Saved vehicles"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Wyoming"].waitForExistence(timeout: 10))
        let vehicle = app.buttons["listing.vehicle." + id]
        XCTAssertTrue(vehicle.waitForExistence(timeout: 10))
        vehicle.tap()
        let back = app.navigationBars.buttons["Wyoming"]
        XCTAssertTrue(back.waitForExistence(timeout: 10), app.debugDescription)
        back.tap()
        XCTAssertTrue(heading.waitForExistence(timeout: 10))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["explore.map.listings.scope"].label.contains("Wyoming, 0 listed vehicles"))
        let search = openMapSearch(app)
        if search.buttons.firstMatch.exists { search.buttons.firstMatch.tap() }
        search.typeText("1975-76 GM trucks in 81101 posted last week\n")
        XCTAssertTrue(app.navigationBars["ZIP 81101"].waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(app.staticTexts["No listed vehicles match these filters in ZIP 81101."].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Suggestions in Colorado"].waitForExistence(timeout: 10))

    }

    func testSellerListingsFromTypedZIPReturnToNationalListingMap() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_DEBUG_EXPLORE_MODE": "map",
                                 "NUKE_FIXTURE_SCENARIO": "zip-search-controls"]
        app.launch()
        waitForForegroundAndElement(app, app.buttons["explore.sections"])
        openMapSearch(app).typeText("89005\n")
        let filters = app.buttons["explore.map.filters"]
        XCTAssertTrue(filters.waitForExistence(timeout: 10))
        filters.tap()
        app.buttons["Seller listings in ZIP 89005"].tap()
        XCTAssertTrue(app.navigationBars["ZIP 89005"].waitForExistence(timeout: 10))
        app.buttons["All US states"].tap()
        XCTAssertTrue(app.navigationBars["United States"].waitForExistence(timeout: 10))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["explore.map.listings.scope"].waitForExistence(timeout: 10))
    }

    func testMapSwitcherOpensEveryExploreDestination() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_DEBUG_EXPLORE_MODE": "map"]
        app.launch()
        // One switcher in every section: the same menu, titled with the section it is on.
        let switcher = app.buttons["explore.sections"]
        waitForForegroundAndElement(app, switcher)
        for title in ["Browse", "Trends", "Auctions", "For sale"] {
            switcher.tap()
            let selected = app.buttons["Map"].firstMatch
            XCTAssertTrue(selected.isSelected)
            app.buttons[title].firstMatch.tap()
            XCTAssertTrue(switcher.waitForExistence(timeout: 8))
            XCTAssertTrue(switcher.label.hasSuffix(title), switcher.label)
            XCTAssertFalse(app.segmentedControls.firstMatch.exists, "no second row of section tabs")
            switcher.tap()
            app.buttons["Map"].firstMatch.tap()
            XCTAssertTrue(switcher.waitForExistence(timeout: 8))
            XCTAssertTrue(switcher.label.hasSuffix("Map"), switcher.label)
        }
    }

    func testZIPSelectionKeepsDateControlsAndPhotoMatchesAvailable() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_DEBUG_EXPLORE_MODE": "map",
                                 "NUKE_FIXTURE_SCENARIO": "zip-search-controls"]
        app.launch()
        waitForForegroundAndElement(app, app.buttons["explore.sections"])
        let field = openMapSearch(app)
        field.typeText("89005\n")
        let scope = app.buttons["explore.map.scope"]
        XCTAssertTrue(scope.waitForExistence(timeout: 10))
        XCTAssertTrue(scope.label.contains("ZIP 89005"), scope.label)
        app.buttons["explore.map.filters"].tap()
        let dates = app.buttons["Last 7 days"].firstMatch
        XCTAssertTrue(dates.isEnabled)
        dates.tap()
        XCTAssertTrue(app.navigationBars["Auction dates"].waitForExistence(timeout: 8))
        app.buttons["Cancel"].tap()

        openMapSearch(app)
        field.buttons.firstMatch.tap()
        field.typeText("1984 K10\n")
        let photoMatch = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@",
                                                          "K10 Scottsdale", "Located by photos")).firstMatch
        XCTAssertTrue(photoMatch.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["No matching auction close in this window."].exists)
        XCTAssertTrue(app.staticTexts["Also recorded in ZIP 89005"].exists)
        app.buttons["All recorded dates in ZIP 89005"].tap()
        XCTAssertTrue(app.staticTexts["All recorded dates"].waitForExistence(timeout: 10))
        XCTAssertTrue(photoMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Also recorded in ZIP 89005"].exists)
        let concept = app.buttons["workingConcept.card.00000000-0000-4000-8000-000000001984"]
        XCTAssertTrue(concept.isHittable)
        concept.tap()
        XCTAssertTrue(app.descendants(matching: .any)["workingConcept.pages"].waitForExistence(timeout: 8))
        app.navigationBars["Build concept"].buttons.firstMatch.tap()
        XCTAssertTrue(concept.waitForExistence(timeout: 8))
        app.buttons["explore.search.zipMap"].tap()
        XCTAssertTrue(scope.waitForExistence(timeout: 8))
        XCTAssertTrue(scope.label.contains("ZIP 89005"), scope.label)
        app.buttons["Search results"].tap()
        XCTAssertTrue(photoMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["All recorded dates"].exists)
        XCTAssertEqual(openMapSearch(app).value as? String, "1984 K10")
    }
    func testAreaReadAndLaterPageCanRetryWithoutLosingMatchingCards() {
        let app = openAreaReport("zip-area-retry")
        let retry = app.buttons["Try again"]
        XCTAssertTrue(retry.waitForExistence(timeout: 12), app.debugDescription)
        retry.tap()
        let truck = app.buttons["map.report.vehicle.00000000-0000-4000-8000-000000000101"]
        XCTAssertTrue(truck.waitForExistence(timeout: 10))
        XCTAssertTrue(truck.label.contains("Auction close"))
        app.buttons["More vehicles"].tap()
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        XCTAssertTrue(truck.isHittable)
        retry.tap()
        let bronco = app.buttons["map.report.vehicle.00000000-0000-4000-8000-000000000102"]
        XCTAssertTrue(bronco.waitForExistence(timeout: 10))
        app.buttons["map.report.make"].tap()
        app.buttons["Ford"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No matching auction closes in this window."].waitForExistence(timeout: 10))
        XCTAssertFalse(truck.exists)
        XCTAssertFalse(bronco.exists)
        XCTAssertTrue(app.buttons["map.report.make"].label.contains("Ford"))
        app.navigationBars["ZIP 89005"].buttons["Done"].tap()
        XCTAssertTrue(app.buttons["explore.map.scope"].label.contains("0 vehicles"))
    }

    func testEmptyAuctionWindowCanOpenAllDatesAndAreaActivity() {
        let app = openAreaReport("zip-area-empty")
        XCTAssertTrue(app.staticTexts["No matching auction closes in this window."].waitForExistence(timeout: 10))
        app.buttons["Show all recorded dates"].tap()
        let photo = app.buttons["map.report.vehicle.00000000-0000-4000-8000-000000000103"]
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        XCTAssertTrue(photo.label.contains("Located by photos"))
        XCTAssertFalse(photo.label.contains("Auction close"))
        app.buttons["workingConcept.card.00000000-0000-4000-8000-000000000103"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["workingConcept.pages"].waitForExistence(timeout: 8))
        app.navigationBars["Build concept"].buttons.firstMatch.tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 8))
        app.buttons["Area activity"].tap()
        XCTAssertTrue(app.navigationBars["Area activity"].waitForExistence(timeout: 8))
        // The page counts the area's sellers and never lists who they are.
        XCTAssertTrue(app.staticTexts["Where they were listed"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Top Bring a Trailer sellers"].exists)
        app.navigationBars["Area activity"].buttons["BackButton"].tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        app.buttons["map.report.dates"].tap()
        app.buttons["Last 7 days"].tap()
        XCTAssertTrue(app.staticTexts["No matching auction closes in this window."].waitForExistence(timeout: 10))
    }

    func testCustomAuctionDatesPersistAfterClosingEachCalendarAndReachTheReader() {
        let app = openAreaReport("zip-area-calendar")
        XCTAssertTrue(app.staticTexts["No matching auction closes in this window."].waitForExistence(timeout: 10))
        app.buttons["map.report.dates"].tap()
        moveCalendar(in: app, index: 0, earlierBy: 2)
        moveCalendar(in: app, index: 1, earlierBy: 1)
        app.buttons["Apply date range"].tap()
        let match = app.buttons["map.report.vehicle.00000000-0000-4000-8000-000000000101"]
        XCTAssertTrue(match.waitForExistence(timeout: 10), app.debugDescription)
    }

    private func moveCalendar(in app: XCUIApplication, index: Int, earlierBy days: Int) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "MMM d, yyyy"
        let button = app.buttons[index == 0 ? "map.dates.from" : "map.dates.through"]
        guard let value = button.value as? String, let current = formatter.date(from: value),
              let target = calendar.date(byAdding: .day, value: -days, to: current) else {
            return XCTFail("Could not read the native auction date")
        }
        let targetLabel = formatter.string(from: target)
        button.tap()
        formatter.dateFormat = "EEEE, MMMM d"
        let day = app.buttons[formatter.string(from: target)]
        if !calendar.isDate(current, equalTo: target, toGranularity: .month) {
            app.buttons["DatePicker.PreviousMonth"].tap()
            // The month page slides in; a tap before it stops lands on another day's cell.
            formatter.dateFormat = "MMMM yyyy"
            let month = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", formatter.string(from: target)),
                                                  object: app.buttons["Month"])
            XCTAssertEqual(XCTWaiter.wait(for: [month], timeout: 5), .completed, app.debugDescription)
            XCTAssertTrue(day.waitForExistence(timeout: 5), app.debugDescription)
            // The accessibility tree reports the new page before the slide finishes.
            usleep(800_000)
        }
        day.tap()
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", targetLabel), object: button)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 8), .completed, app.debugDescription)
        button.tap()
        XCTAssertFalse(app.buttons["DatePicker.PreviousMonth"].exists)
        XCTAssertEqual(button.value as? String, targetLabel)
    }

    private func openAreaReport(_ scenario: String) -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_DEBUG_EXPLORE_MODE": "map",
                                 "NUKE_FIXTURE_SCENARIO": scenario]
        app.launch()
        waitForForegroundAndElement(app, app.buttons["explore.sections"])
        openMapSearch(app).typeText("89005\n")
        let scope = app.buttons["explore.map.scope"]
        XCTAssertTrue(scope.waitForExistence(timeout: 10))
        scope.tap()
        XCTAssertTrue(app.navigationBars["ZIP 89005"].waitForExistence(timeout: 10))
        return app
    }

    @discardableResult
    private func openMapSearch(_ app: XCUIApplication) -> XCUIElement {
        let field = app.searchFields.firstMatch
        if !field.exists {
            let entry = app.buttons["Search"].firstMatch
            XCTAssertTrue(entry.waitForExistence(timeout: 10), app.debugDescription)
            entry.tap()
        }
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForHittable(field))
        field.tap()
        // The minimized toolbar can expose the field before it takes keyboard
        // focus. Retry just the focus tap once, before entering any text.
        let keyboard = app.keyboards.firstMatch
        if !keyboard.exists && !keyboard.waitForExistence(timeout: 4) {
            XCTAssertTrue(waitForHittable(field))
            field.tap()
            XCTAssertTrue(keyboard.waitForExistence(timeout: 6), "Map search never opened the keyboard")
        }
        return field
    }

}
