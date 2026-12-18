import XCTest

/// Photo days reads the library on the phone and sends nothing, for a person whose library stays on their phone. Against
/// the fixture backend (whose session has no LibraryPhotoGuard, so a forgotten gate shows), three checks write to
/// `fixture.writes`, which must not change from the moment Photo days is opened ("no writes" from Profile; from the
/// StartCar row, only the one photo picked for the car before it):
///   - the photo-id tripwire (FixtureURLProtocol): any request naming a library photo;
///   - window 1 (PhotoDaysWire): any request while Photo days is on screen;
///   - window 2 (PhotoDaysWire): from the grant to the end, any request carrying a library photo's time with its place,
///     or a coordinate pair, compared with what the screen read (also as SyncEngine.coarse() rounds it).
/// Not covered: the background upload session, BGTask launches, and anything outside the fixture session.
final class PhotoDaysGuestUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name; shot.lifetime = .keepAlways
        add(shot)
    }

    private func guest() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client"]
        // At least 100 photos with a time and a place, seeded if the library has fewer (a CI runner's may be empty).
        app.launchEnvironment = ["NUKE_FIXTURE_GUEST": "1", "NUKE_FIXTURE_SCENARIO": "navigation-garage",
                                 "NUKE_DEBUG_SEED_LOCATED": "100"]
        // Asked again each run, whatever an earlier test answered. The answer must come from allowFullAccess(within:):
        // left to XCTest, its default interruption handler taps Don't Allow.
        app.resetAuthorizationStatus(for: .photos)
        // The prompt comes whenever the library is first touched (timing varies), so also answer it as an interruption.
        addUIInterruptionMonitor(withDescription: "Photos access") { [weak self] alert in
            let full = alert.descendants(matching: .any)["Allow Full Access"].firstMatch
            guard full.waitForExistence(timeout: 5) else { return false }
            full.tap(); self?.answered = true
            return true
        }
        app.launch()
        return app
    }

    /// The Photos prompt is a staged springboard alert whose buttons arrive after it does; XCTest's default interruption
    /// handler taps its deny button, so answer it here first, by waiting for it.
    private var answered = false
    @discardableResult
    private func allowFullAccess(within seconds: TimeInterval) -> Bool {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alert = springboard.alerts["kTCCServicePhotos-staged-alert"]
        guard alert.waitForExistence(timeout: seconds) else { return false }
        let full = alert.descendants(matching: .any)["Allow Full Access"].firstMatch
        guard full.waitForExistence(timeout: 10) else { return false }
        keep("photos-prompt")
        full.tap(); answered = true
        return alert.waitForNonExistence(timeout: 10)
    }

    /// On Photo days: allow full access, wait for the counts, open a day and close it, leave, then background and
    /// foreground the app and check every window.
    private func walkPhotoDays(_ app: XCUIApplication, _ name: String, writesBefore: String = "no writes", back: () -> Void) {
        allowFullAccess(within: 15)  // asked here unless the tabs asked first (see the Profile test)
        let counted = app.staticTexts["Photos counted"]
        XCTAssertTrue(counted.waitForExistence(timeout: 120), "answered the Photos prompt: \(answered); \(app.debugDescription)")
        let located = Int(app.descendants(matching: .any)["photodays.located"].label) ?? 0
        XCTAssertGreaterThanOrEqual(located, 100, "the no-send check needs photos with a time and a place to look for")
        keep("\(name)-1-counts")

        // A year row fully on screen, below the navigation bar (a tap near the top would hit Back).
        let years = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'photodays.year.'"))
        var year: XCUIElement?
        for _ in 0..<6 {
            year = years.allElementsBoundByIndex.first { $0.isHittable && $0.frame.minY > 160 && $0.frame.maxY < app.frame.maxY - 120 }
            if year != nil { break }
            app.swipeUp()
        }
        guard let year else { return XCTFail("no year row on screen: \(app.debugDescription)") }
        // A finger on the squares: the nearest photographed day within three days opens, so walk the row until one does.
        // The sheet hides the row from the query, so aim from the row's frame taken once.
        let done = app.buttons["Done"]
        let frame = year.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        tapping: for fy in [0.5, 0.2, 0.8] {
            for step in 1...19 {
                origin.withOffset(CGVector(dx: frame.minX + frame.width * Double(step) * 0.05,
                                           dy: frame.minY + frame.height * fy)).tap()
                if done.waitForExistence(timeout: 3) { break tapping }
            }
        }
        XCTAssertTrue(done.exists, "a tap on the squares opens its day: \(app.debugDescription)")
        keep("\(name)-2-day")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 10))

        back()
        XCUIDevice.shared.press(.home)
        app.activate()
        // Long enough for the foreground pass and the album pass that waits three seconds.
        XCTAssertFalse(app.wait(for: .notRunning, timeout: 12))
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, writesBefore)
        keep("\(name)-3-after")
    }

    func testPhotoDaysFromProfileSendsNothing() {
        let app = guest()
        let skip = app.buttons["startCar.skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 20), app.debugDescription)
        skip.tap()
        // A by-hand guest is asked for Photos as the tabs open, before any Photo days (LibraryStore.shared's init fetches
        // the library and registers a change observer). Grant it there; window 2 runs from launch, so it still covers
        // everything sent from that grant on.
        allowFullAccess(within: 10)
        let profile = app.tabBars.buttons["Profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 10), app.debugDescription)
        profile.tap()
        let row = app.buttons["profile.photodays"]
        var n = 0
        while !(row.exists && row.isHittable), n < 12 { app.swipeUp(); n += 1 }
        XCTAssertTrue(row.isHittable, app.debugDescription)
        row.tap()
        walkPhotoDays(app, "profile") { app.navigationBars.buttons.firstMatch.tap() }
    }

    func testPhotoDaysFromStartCarSendsNothing() {
        let app = guest()
        let input = app.textFields["startCar.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 20), app.debugDescription)
        input.tap()
        input.typeText("1995 Land Rover Defender\n")
        let row = app.buttons["startCar.photoDays"]
        XCTAssertFalse(row.waitForExistence(timeout: 4), "the row waits for a photo on the car")
        XCTAssertTrue(app.buttons["startCar.pick"].waitForExistence(timeout: 8), app.debugDescription)
        // A photo on the car: the fixture files whatever is picked. Apple's picker runs in its own process and shows
        // no elements to the test, so pick by place: a photo in the left column, then the check mark at the top right.
        app.buttons["startCar.pick"].tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 10), app.debugDescription)
        sleep(5)  // a tap before the grid settles selects nothing
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.17, dy: 0.46)).press(forDuration: 0.08)
        sleep(2)
        keep("startcar-0-picked")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.905, dy: 0.153)).press(forDuration: 0.08)
        let found = row.waitForExistence(timeout: 30)
        if !found { keep("startcar-0-norow") }
        XCTAssertTrue(found, app.debugDescription)
        keep("startcar-0-row")
        // The pick sent one photo, as it should; nothing may be added to that from here on.
        let picked = app.descendants(matching: .any)["fixture.writes"].label
        XCTAssertTrue(picked.contains("file_my_photos") && !picked.contains("PHOTO DAYS") && !picked.contains("LIBRARY PHOTO"), picked)
        row.tap()
        walkPhotoDays(app, "startcar", writesBefore: picked) { app.navigationBars.buttons.firstMatch.tap() }
    }
}
