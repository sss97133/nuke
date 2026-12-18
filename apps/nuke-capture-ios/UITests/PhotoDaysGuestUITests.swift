import XCTest

/// Photo days reads the library on the phone and sends nothing, for a person whose library stays on their phone. Against
/// the fixture backend (whose session has no LibraryPhotoGuard, so a forgotten gate shows), three checks write to
/// `fixture.writes`, which must not change from the moment Photo days is opened ("no writes" from Profile; from the
/// StartCar row, only the one photo picked for the car before it):
///   - the photo-id tripwire (FixtureURLProtocol): any request naming a library photo;
///   - window 1 (PhotoDaysWire): any request while Photo days is on screen;
///   - window 2 (PhotoDaysWire): from launch to the end, any request carrying a library photo's time with its place,
///     or a coordinate pair, compared with what the screen read (also as SyncEngine.coarse() rounds it).
/// The Photos prompt is answered three ways: full access (the walk, from Profile and from StartCar), one picked photo
/// (limited) and refused; each test reads the grant back from `photodays.access`.
/// Not covered: the background upload session, BGTask launches, and anything outside the fixture session.
final class PhotoDaysGuestUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name; shot.lifetime = .keepAlways
        add(shot)
    }

    /// The button this test presses on the Photos prompt: "Allow Full Access", "Select Photos" (then one photo) or
    /// "Don’t Allow" (Apple's typographic apostrophe).
    private var answer = "Allow Full Access"

    private func guest(answer: String = "Allow Full Access") -> XCUIApplication {
        self.answer = answer
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client"]
        // At least 100 photos with a time and a place, seeded if the library has fewer (a CI runner's may be empty).
        app.launchEnvironment = ["NUKE_FIXTURE_GUEST": "1", "NUKE_FIXTURE_SCENARIO": "navigation-garage",
                                 "NUKE_DEBUG_SEED_LOCATED": "100"]
        // Asked again each run, whatever an earlier test answered. The answer must come from this test: left to XCTest,
        // its default interruption handler taps Don't Allow at the next tap, and a check after that tap would pass on a
        // refused library. So every test reads the grant back from `photodays.access`.
        app.resetAuthorizationStatus(for: .photos)
        // Since #5153 nothing asks a guest for the library until Photo days opens and asks. The prompt is answered as an
        // interruption too, in case anything earlier ever asks again.
        addUIInterruptionMonitor(withDescription: "Photos access") { [weak self] alert in
            guard let self else { return false }
            let button = alert.descendants(matching: .any)[self.answer].firstMatch
            guard button.waitForExistence(timeout: 5) else { return false }
            button.tap(); self.answered = true
            if self.answer == "Select Photos" { self.pickOne(app) }
            return true
        }
        app.launch()
        return app
    }

    /// The Photos prompt is a staged springboard alert whose buttons arrive after it does. Waits for it and presses
    /// `answer`; no prompt (answered earlier) is fine.
    private var answered = false
    private func answerPhotos(_ app: XCUIApplication, within seconds: TimeInterval) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alert = springboard.alerts["kTCCServicePhotos-staged-alert"]
        guard alert.waitForExistence(timeout: seconds) else { return }
        let button = alert.descendants(matching: .any)[answer].firstMatch
        guard button.waitForExistence(timeout: 10) else { return }
        keep("photos-prompt")
        button.tap(); answered = true
        if answer == "Select Photos" { pickOne(app) }
        _ = alert.waitForNonExistence(timeout: 10)
    }

    /// Apple's picker runs in its own process and shows the test no elements: pick by place, a photo in the left column,
    /// then the check mark at the top right. A tap before the grid settles selects nothing.
    private func pickOne(_ app: XCUIApplication) {
        sleep(5)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.17, dy: 0.46)).press(forDuration: 0.08)
        sleep(2)
        keep("picked")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.905, dy: 0.153)).press(forDuration: 0.08)
    }

    /// Profile → Photo days, from the StartCar page.
    private func openFromProfile(_ app: XCUIApplication) {
        let skip = app.buttons["startCar.skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 20), app.debugDescription)
        skip.tap()
        let profile = app.tabBars.buttons["Profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 10), app.debugDescription)
        profile.tap()
        // Showing Profile and its Photo days row asks nothing; opening Photo days is the person asking (#5153).
        let prompt = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        XCTAssertFalse(prompt.waitForExistence(timeout: 8), "asked for the library when Profile opened: \(prompt.label)")
        XCTAssertEqual(app.descendants(matching: .any)["fixture.photos"].label, "undecided")
        keep("profile-not-asked")
        let row = app.buttons["profile.photodays"]
        var n = 0
        while !(row.exists && row.isHittable), n < 12 { app.swipeUp(); n += 1 }
        XCTAssertTrue(row.isHittable, app.debugDescription)
        // The row on screen still asked nothing; a prompt answered by the monitor while scrolling would show here.
        XCTAssertEqual(app.descendants(matching: .any)["fixture.photos"].label, "undecided")
        row.tap()
        answerPhotos(app, within: 15)  // Photo days asks; nothing before it does (#5153)
    }

    /// Back, Home, back to the app; it is still running, and nothing was added to the writes since `writesBefore`.
    private func leave(_ app: XCUIApplication, _ name: String, writesBefore: String, back: () -> Void) {
        back()
        XCUIDevice.shared.press(.home)
        app.activate()
        // Long enough for the foreground pass and the album pass that waits three seconds.
        XCTAssertFalse(app.wait(for: .notRunning, timeout: 12))
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, writesBefore)
        keep("\(name)-3-after")
    }

    private func access(_ app: XCUIApplication) -> String {
        app.descendants(matching: .any)["photodays.access"].label
    }

    /// One line in the CI console (ios-build.yml keeps lines starting "PhotoDaysCI:"): the grant as read back, how many
    /// photos with a time and a place the check compared against, and how many of them the seeder added on this run.
    private func report(_ app: XCUIApplication, _ name: String) {
        let element = { (id: String) in app.descendants(matching: .any)[id].label }
        print("PhotoDaysCI: \(name) access=\(element("photodays.access")) located=\(element("photodays.located")) seeded=\(element("photodays.seeded"))")
    }

    /// On Photo days: allow full access, wait for the counts, open a day and close it, leave, then background and
    /// foreground the app and check every window.
    private func walkPhotoDays(_ app: XCUIApplication, _ name: String, writesBefore: String = "no writes", back: () -> Void) {
        let counted = app.staticTexts["Photos counted"]
        XCTAssertTrue(counted.waitForExistence(timeout: 120), "answered the Photos prompt: \(answered); \(app.debugDescription)")
        report(app, name)
        XCTAssertEqual(access(app), "authorized", "the walk ran on a full grant")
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

        leave(app, name, writesBefore: writesBefore) { back() }
    }

    func testPhotoDaysFromProfileSendsNothing() {
        let app = guest()
        openFromProfile(app)
        walkPhotoDays(app, "profile") { app.navigationBars.buttons.firstMatch.tap() }
    }

    /// Refused: the screen shows Photos off with a way to Settings, reads nothing and sends nothing.
    func testPhotoDaysRefusedSendsNothing() {
        let app = guest(answer: "Don\u{2019}t Allow")
        openFromProfile(app)
        XCTAssertTrue(app.buttons["Open Settings"].waitForExistence(timeout: 20), "answered: \(answered); \(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["Photo days are read from your library on this phone. Nothing is sent."].exists)
        report(app, "refused")
        XCTAssertEqual(access(app), "denied")
        XCTAssertTrue(app.staticTexts["Photos, Off"].exists, app.debugDescription)
        keep("refused-1-off")
        sleep(5)  // the screen stays up a while: window 1 is open
        leave(app, "refused", writesBefore: "no writes") { app.navigationBars.buttons.firstMatch.tap() }
    }

    /// Limited: the screen counts only the picked photos and says so, and sends nothing. The pick is a tap by place in
    /// Apple's picker; when it lands nothing, the screen must say nothing was picked, not that the phone is empty.
    func testPhotoDaysLimitedSendsNothing() {
        let app = guest(answer: "Select Photos")
        openFromProfile(app)
        let counted = app.staticTexts["Photos counted"], nonePicked = app.staticTexts["No photos picked for Nuke yet."]
        let shown = NSPredicate { _, _ in counted.exists || nonePicked.exists }
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: shown, object: nil)], timeout: 60), .completed,
                       "answered: \(answered); \(app.debugDescription)")
        report(app, "limited")
        XCTAssertEqual(access(app), "limited")
        XCTAssertFalse(app.staticTexts["No photos on this phone yet."].exists)
        let outcome = XCTAttachment(string: counted.exists ? "one photo picked and counted" : "nothing picked")
        outcome.name = "limited-outcome"; outcome.lifetime = .keepAlways
        add(outcome)
        let note = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Only the photos you picked for Nuke are counted.'"))
        XCTAssertTrue(note.firstMatch.exists, app.debugDescription)  // the footer's last sentence
        keep("limited-1-counts")
        sleep(5)
        leave(app, "limited", writesBefore: "no writes") { app.navigationBars.buttons.firstMatch.tap() }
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
        // A photo on the car: the fixture files whatever is picked.
        app.buttons["startCar.pick"].tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 10), app.debugDescription)
        pickOne(app)
        let found = row.waitForExistence(timeout: 30)
        if !found { keep("startcar-0-norow") }
        XCTAssertTrue(found, app.debugDescription)
        keep("startcar-0-row")
        // The pick sent one photo, as it should; nothing may be added to that from here on.
        let picked = app.descendants(matching: .any)["fixture.writes"].label
        XCTAssertTrue(picked.contains("file_my_photos") && !picked.contains("PHOTO DAYS") && !picked.contains("LIBRARY PHOTO"), picked)
        row.tap()
        answerPhotos(app, within: 15)  // no tabs on this path: Photo days asks
        walkPhotoDays(app, "startcar", writesBefore: picked) { app.navigationBars.buttons.firstMatch.tap() }
    }
}
