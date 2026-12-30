import XCTest

/// The App Store pictures: the app as a guest has it, on live data. Nothing is staged and nothing is sent.
/// They run on a 6.9-inch simulator with TEST_RUNNER_STORE_SHOTS=1, and every other run skips them.
final class StoreShots: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["STORE_SHOTS"] != nil, "Only for the App Store page")
        continueAfterFailure = false
    }

    private func open(_ environment: [String: String] = [:]) {
        app.launchEnvironment = environment
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
    }
    private func keep(_ name: String, after seconds: TimeInterval = 6) {
        Thread.sleep(forTimeInterval: seconds)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
    /// Drags the page until `element` stands at that part of the screen, near the top below the bar.
    private func raise(_ element: XCUIElement, to part: Double = 0.2) {
        let window = app.windows.firstMatch.frame, goal = window.height * part
        for _ in 0..<12 {
            let y = element.exists ? element.frame.minY : window.height
            guard y > goal + 24 else { return }
            let step = min(window.height * 0.45, max(40, y - goal))
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -step)), withVelocity: .slow, thenHoldForDuration: 0.2)
        }
    }

    func test1VillasByNight() {
        open(["LOFFICIEL_DEBUG_SCREEN": "map"])
        let chip = app.buttons["map.kind.villa"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 60))   // the first launch on a new phone reads every list
        chip.tap()
        let bars = app.descendants(matching: .any)["villas.arrival"].firstMatch
        XCTAssertTrue(bars.waitForExistence(timeout: 20))
        bars.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).tap()
        keep("1 villas by night", after: 9)
    }

    /// TEST_RUNNER_STORE_NIGHT=2027-01-09 opens the villa on a night it is free. Without it the page is about tonight.
    func test2AVillaIn3DAndItsPrices() {
        let night = ProcessInfo.processInfo.environment["STORE_NIGHT"].map { "?night=" + $0 } ?? ""
        open()
        app.open(URL(string: "https://lofficiel-concierge.vercel.app/island/villa/sbh-lurin-nirvana" + night)!)
        XCTAssertTrue(app.descendants(matching: .any)["villa.model"].firstMatch.waitForExistence(timeout: 60))
        keep("2 a villa in 3D", after: 12)
        let rate = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'rate.'")).firstMatch
        raise(rate, to: 0.4)   // the request button stands whole above the prices
        keep("3 the price a night")
    }

    func test4TonightOnTheIsland() {
        open()
        keep("4 tonight", after: 10)
        app.swipeUp(velocity: .slow)
        keep("4b tonight, below")
    }

    func test5AYachtAndItsYear() {
        open(["LOFFICIEL_DEBUG_SCREEN": "yachts"])
        let yacht = app.buttons["yachts.profile"].firstMatch
        XCTAssertTrue(yacht.waitForExistence(timeout: 20))
        keep("5 yachts", after: 8)
        yacht.tap()
        XCTAssertTrue(app.descendants(matching: .any)["vessel.signal"].firstMatch.waitForExistence(timeout: 10))
        keep("5b a yacht", after: 10)
        raise(app.descendants(matching: .any)["vessel.year"].firstMatch)
        keep("5c a yacht's year")
    }

    func test6TheMagazine() {
        open(["LOFFICIEL_DEBUG_SCREEN": "magazine"])
        keep("6 the magazine", after: 10)
        let issue = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'issue.'")).firstMatch
        guard issue.waitForExistence(timeout: 10) else { return }
        issue.tap()
        keep("6b an issue", after: 12)
        app.swipeLeft()
        app.swipeLeft()
        keep("6c a spread", after: 8)
    }

    func test8RentalCars() {
        open(["LOFFICIEL_DEBUG_SCREEN": "cars"])
        XCTAssertTrue(app.staticTexts["cars.free"].firstMatch.waitForExistence(timeout: 30))
        keep("8 rental cars")
    }

    func test7ShopWindows() {
        open(["LOFFICIEL_DEBUG_SCREEN": "search"])
        let shops = app.buttons["kind.shop"].firstMatch
        XCTAssertTrue(shops.waitForExistence(timeout: 20))
        for _ in 0..<6 where !shops.isHittable { app.swipeUp() }
        shops.tap()
        keep("7 shopping", after: 10)
    }
}
