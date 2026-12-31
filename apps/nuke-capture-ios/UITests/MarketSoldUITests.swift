import XCTest

/// Sold: pick a period, a bar or a box, and the total, the bars, the map and the cars are all that cut. The made-up sales
/// behind it are cut the way the database cuts them, so the page's parts are held against each other, not against a picture.
final class MarketSoldUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    /// The page opens on today; most of these tests are about a longer period.
    private func open(_ mode: String? = nil, at name: String = "1W") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor", "-exploreMode", "YES", "-explore.signals.upload", "NO"]
        app.launchEnvironment = ["NUKE_FIXTURE_SCENARIO": "live-two-houses", "NUKE_FIXTURE_WEEK": "1", "NUKE_FIXTURE_DAY": "closed"]
        if let mode { app.launchEnvironment["NUKE_FIXTURE_SLICE"] = mode }
        app.launch()
        waitForForegroundAndElement(app, app.buttons["market.sales"])
        app.buttons["market.sales"].firstMatch.tap()
        XCTAssertTrue(any(app, "sold.total").waitForExistence(timeout: 12))
        XCTAssertTrue(period(app, "Today").isSelected)
        guard name != "Today" else { return app }
        let today = settled(app, from: 0)
        period(app, name).tap()
        settled(app, from: today)
        return app
    }

    private var top: CGFloat?

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func period(_ app: XCUIApplication, _ name: String) -> XCUIElement { app.segmentedControls["sold.periods"].buttons[name] }

    /// "…, 1,204 cars …" → 1204.
    private func count(_ label: String) -> Int {
        guard let found = label.range(of: #"[\d,]+(?= cars?\b)"#, options: .regularExpression) else { return 0 }
        return Int(label[found].replacingOccurrences(of: ",", with: "")) ?? -1
    }

    private func total(_ app: XCUIApplication) -> Int { count(any(app, "sold.total").label) }

    /// The cars of every box that divides `whole`, added up from what the map says about itself.
    private func boxes(_ app: XCUIApplication, of whole: String) -> Int {
        any(app, "sold.map").buttons.matching(NSPredicate(format: "label ENDSWITH %@", " of " + whole)).allElementsBoundByIndex.map { count($0.label) }.reduce(0, +)
    }

    private func box(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        any(app, "sold.map").buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name + ", ")).firstMatch
    }

    /// Waits for the page to be about something else than `before`, then holds its parts against each other.
    @discardableResult private func settled(_ app: XCUIApplication, from before: Int, of whole: String = "all sales", line: UInt = #line) -> Int {
        let end = Date().addingTimeInterval(10)
        while total(app) == before, Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        let now = total(app)
        XCTAssertNotEqual(now, before, "nothing changed", line: line)
        XCTAssertEqual(boxes(app, of: whole), now, "the map is not about the cars above it", line: line)
        // The page keeps its place: once it rests, the total is where it was, right under the periods.
        func gap() -> CGFloat { any(app, "sold.total").frame.minY - app.segmentedControls["sold.periods"].frame.maxY }
        var at = gap(), next = at
        repeat { at = next; RunLoop.current.run(until: Date().addingTimeInterval(0.4)); next = gap() } while abs(next - at) > 0.5 && Date() < end
        if top == nil { top = next }
        XCTAssertEqual(next, top!, accuracy: 1, "the page moved", line: line)
        return now
    }

    func testTodayIsCutByTheHourAndByWhatHasNoTime() {
        let app = open(at: "Today")
        let day = settled(app, from: 0)
        XCTAssertTrue(any(app, "sold.total").label.contains("Dec 30"), any(app, "sold.total").label)
        keep(app, "sold-today")
        // The hour from 18:00 UTC, whatever that is on this phone's clock.
        any(app, "sold.bars").coordinate(withNormalizedOffset: .init(dx: 18.5 / 24, dy: 0.4)).tap()
        let hour = settled(app, from: day)
        XCTAssertEqual(hour, 4)
        XCTAssertFalse(box(app, "Packard").exists, "it sold at a hall that gives no time")
        keep(app, "sold-today-hour")
        app.buttons["sold.untimed"].tap()
        XCTAssertEqual(settled(app, from: hour), 3)
        XCTAssertTrue(box(app, "Packard").exists)
        XCTAssertTrue(any(app, "sold.total").label.contains("no time given"), any(app, "sold.total").label)
        keep(app, "sold-today-untimed")
        app.buttons["sold.whole"].tap()
        XCTAssertEqual(settled(app, from: 3), day)
        box(app, "Porsche").tap()
        XCTAssertLessThan(settled(app, from: day, of: "Porsche"), day)
        XCTAssertTrue(period(app, "Today").isSelected)
    }

    func testBeforeTheFirstSaleTodaySaysWhichDayItShows() {
        let app = open("early", at: "Today")
        XCTAssertGreaterThan(settled(app, from: 0), 0)
        let label = any(app, "sold.total").label
        XCTAssertTrue(label.contains("Dec 29") && label.contains("Nothing has sold yet today"), label)
        keep(app, "sold-today-early")
    }

    func testEveryPeriodChangesTheTotalAndTheMapTogether() {
        let app = open(at: "Today")
        var seen = settled(app, from: 0), all = [seen]
        XCTAssertTrue(box(app, "Packard").exists)
        for name in ["1W", "1M", "3M", "1Y", "5Y", "ALL"] {
            period(app, name).tap()
            seen = settled(app, from: seen)
            XCTAssertTrue(period(app, name).isSelected)
            if name == "1W" {
                XCTAssertTrue(any(app, "sold.total").label.contains("23") && any(app, "sold.total").label.contains("29"), any(app, "sold.total").label)
                XCTAssertFalse(box(app, "Packard").exists, "none sold that week")
            }
            XCTAssertGreaterThan(seen, all.last!)
            all.append(seen)
            keep(app, "sold-" + name.lowercased())
        }
        XCTAssertTrue(box(app, "Packard").exists, "a make last sold years ago is in All")
    }

    func testADayCutsEverythingAndWholeWeekBringsItBack() {
        let app = open()
        let week = settled(app, from: 0)
        any(app, "sold.bars").coordinate(withNormalizedOffset: .init(dx: 6.5 / 7, dy: 0.5)).tap()
        let day = settled(app, from: week)
        XCTAssertLessThan(day, week)
        XCTAssertTrue(any(app, "sold.total").label.contains("29"))
        keep(app, "sold-one-day")
        any(app, "sold.bars").coordinate(withNormalizedOffset: .init(dx: 6.5 / 7, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: any(app, "sold.bars").coordinate(withNormalizedOffset: .init(dx: 3.5 / 7, dy: 0.5)))
        let slid = settled(app, from: day)
        // To the right too: along the bars it reads the days, it does not close the page.
        any(app, "sold.bars").coordinate(withNormalizedOffset: .init(dx: 1.5 / 7, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: any(app, "sold.bars").coordinate(withNormalizedOffset: .init(dx: 4.5 / 7, dy: 0.5)))
        settled(app, from: slid)
        XCTAssertTrue(app.navigationBars["Sold"].exists)
        XCTAssertTrue(any(app, "sold.total").label.contains("27"), any(app, "sold.total").label)
        let sunday = total(app)
        app.buttons["sold.whole"].tap()
        XCTAssertEqual(settled(app, from: sunday), week)
    }

    func testAMakeKeepsThePeriodAndBackKeepsWhatWasPickedInside() {
        let app = open()
        let week = settled(app, from: 0), porsche = count(box(app, "Porsche").label)
        box(app, "Porsche").tap()
        XCTAssertEqual(settled(app, from: week, of: "Porsche"), porsche, "the make holds other cars than its box said")
        XCTAssertTrue(period(app, "1W").isSelected)
        XCTAssertTrue(app.navigationBars["Porsche"].exists)
        keep(app, "sold-porsche-1w")
        period(app, "1M").tap()
        let month = settled(app, from: porsche, of: "Porsche")
        XCTAssertGreaterThan(month, porsche)
        keep(app, "sold-porsche-1m")
        box(app, "911").tap()
        let family = settled(app, from: month, of: "Porsche 911")
        XCTAssertLessThan(family, month)
        XCTAssertTrue(app.navigationBars["Porsche 911"].exists)
        keep(app, "sold-911-1m")
        app.buttons["sold.up"].tap()
        XCTAssertEqual(settled(app, from: family, of: "Porsche"), month)
        // The edge of the screen goes up one box too, not off the page.
        app.coordinate(withNormalizedOffset: .init(dx: 0.0, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: 0.8, dy: 0.5)))
        XCTAssertGreaterThan(settled(app, from: month), month)
        XCTAssertTrue(period(app, "1M").isSelected, "back forgot the period")
        XCTAssertTrue(app.navigationBars["Sold"].exists)
        app.navigationBars.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(app.buttons["market.verdict"].waitForExistence(timeout: 8))
    }

    func testTheCarsAreOfTheCutAndOneOpens() {
        let app = open()
        settled(app, from: 0)
        box(app, "Porsche").tap()
        XCTAssertTrue(app.navigationBars["Porsche"].waitForExistence(timeout: 6))
        let middle = any(app, "sold.middle")
        for _ in 0..<3 where !(middle.exists && middle.isHittable) { app.swipeUp() }
        XCTAssertTrue(middle.waitForExistence(timeout: 6))
        XCTAssertTrue(middle.label.contains("$"), middle.label)
        let cars = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'sold.car.'"))
        XCTAssertTrue(cars.firstMatch.waitForExistence(timeout: 6))
        for car in cars.allElementsBoundByIndex { XCTAssertTrue(car.label.contains("Porsche"), car.label) }
        keep(app, "sold-cars")
        cars.firstMatch.tap()
        XCTAssertTrue(app.navigationBars.buttons["BackButton"].waitForExistence(timeout: 10))
        app.navigationBars.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Porsche"].waitForExistence(timeout: 8))
        XCTAssertTrue(cars.firstMatch.exists)
    }

    func testAPeriodThatCannotBeReadIsNotClaimed() {
        let app = open("fail-1y")
        let week = settled(app, from: 0)
        period(app, "1Y").tap()
        XCTAssertTrue(any(app, "sold.failure").waitForExistence(timeout: 10))
        XCTAssertTrue(period(app, "1W").wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertEqual(total(app), week)
        XCTAssertEqual(boxes(app, of: "all sales"), week)
    }
}
