import XCTest

/// A reader can browse the island by kind and open any place, whatever day it is.
final class IslandPlacesTests: XCTestCase {
    private let app = XCUIApplication()

    private func launch(_ screen: String? = nil, today: String = "2026-12-24") {
        continueAfterFailure = false
        app.launchEnvironment["LOFFICIEL_GUIDE_TEST"] = "1"
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = today
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = today
        if let screen { app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = screen }
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
    }
    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
    private func reach(_ element: XCUIElement) {
        app.alongTheStrip(to: element)
        for _ in 0..<9 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable, element.debugDescription)
    }
    private func open(_ name: String) {
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        field.tap()
        field.typeText(name)
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'place.' AND label CONTAINS[c] %@", name)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6), name)
        capture("search " + name)
        row.tap()
        XCTAssertTrue(app.staticTexts["place.title"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["place.title"].firstMatch.label.localizedCaseInsensitiveContains(name))
        // The section stands only over dates of its own.
        let dates = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'place.event.'"))
        XCTAssertEqual(app.descendants(matching: .any)["place.coming"].firstMatch.exists, dates.count > 0)
        capture("page " + name)
    }

    /// Opens the request form on a page and closes it again. The house is closed in these
    /// tests, so the form may only offer to save. The button is read, never tapped.
    private func form(on name: String, asks fields: [String], not others: [String]) {
        launch("search")
        open(name)
        let ask = app.buttons["request.commit"].firstMatch
        reach(ask)
        XCTAssertTrue(app.staticTexts["request.house"].firstMatch.waitForExistence(timeout: 4))
        ask.tap()
        let close = app.buttons["request.close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 6))
        let all = app.descendants(matching: .any)
        for id in fields + ["request.note"] { XCTAssertTrue(all[id].firstMatch.exists, id) }
        for id in others { XCTAssertFalse(all[id].firstMatch.exists, id) }
        let button = app.buttons["request.send"].firstMatch
        XCTAssertEqual(button.label, "Save on this phone")
        XCTAssertEqual(button.isEnabled, !fields.isEmpty)
        capture("request " + name)
        close.tap()
        XCTAssertTrue(ask.waitForExistence(timeout: 6))
    }

    func testAHotelAsksForTheStay() {
        form(on: "Eden Rock", asks: ["request.from", "request.nights", "request.guests"], not: ["request.time"])
    }
    func testARestaurantAsksForTheTable() {
        form(on: "Nikki Beach", asks: ["request.from", "request.time", "request.guests"], not: ["request.nights"])
    }
    func testAShopAsksForOneLine() {
        form(on: "Bulgari", asks: [], not: ["request.from", "request.time", "request.nights", "request.guests"])
    }
    func testEdenRockHasAPage() { launch("search"); open("Eden Rock") }
    func testBulgariHasAPage() { launch("search"); open("Bulgari") }
    func testNikkiBeachListsItsDates() {
        launch("search")
        open("Nikki Beach")
        let dated = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'place.event.'"))
        reach(dated.firstMatch)
        capture("nikki dates")
    }
    func testTheGuideNamesTheWeek() {
        launch()
        let names = app.descendants(matching: .any)["guide.names"].firstMatch
        reach(names)
        capture("guide names")
        let special = app.buttons["guide.special"].firstMatch
        reach(special)
        special.tap()
        XCTAssertTrue(app.navigationBars["Special events"].waitForExistence(timeout: 5))
    }
    /// The page a friend is sent on the web opens the same page here.
    func testAPageIsSentAndALinkOpensIt() {
        launch("search")
        open("Eden Rock")
        let share = app.buttons["page.share"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 5))
        share.tap()
        let sheet = app.descendants(matching: .any)["ActivityListView"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 12))
        capture("send a page")
        app.open(URL(string: "https://lofficiel-concierge.vercel.app/island/place/beach:colombier")!)
        let title = app.staticTexts["place.title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 12))
        XCTAssertEqual(title.label, "Colombier Beach")
        capture("a link opened")
        // An address nobody has a page for opens the app where it always opens.
        app.open(URL(string: "https://lofficiel-concierge.vercel.app/island/place/beach:no-such-beach")!)
        XCTAssertTrue(app.buttons["kind.villas"].firstMatch.waitForExistence(timeout: 12))
        XCTAssertFalse(title.exists)
    }
    /// A link that comes while something lies over the guide closes it and shows its own page.
    func testALinkIsNeverHiddenBehindWhatIsOpen() throws {
        app.launchEnvironment["LOFFICIEL_DEBUG_LINK"] = "24 https://lofficiel-concierge.vercel.app/island/place/beach:colombier"
        launch("magazine")
        let issue = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'issue.'")).firstMatch
        try XCTSkipUnless(issue.waitForExistence(timeout: 12), "The magazine could not be read")
        issue.tap()
        XCTAssertTrue(app.descendants(matching: .any)["reader.close"].firstMatch.waitForExistence(timeout: 10))
        let place = app.staticTexts["place.title"].firstMatch
        XCTAssertTrue(place.waitForExistence(timeout: 30))
        XCTAssertEqual(place.label, "Colombier Beach")
        // The page is there before the reader has slid away.
        XCTAssertTrue(place.wait(for: \.isHittable, toEqual: true, timeout: 6))
        capture("a link over the reader")

        // One villa's page over the map, then a link to another villa.
        app.launchEnvironment["LOFFICIEL_DEBUG_LINK"] = "40 https://lofficiel-concierge.vercel.app/island/villa/sbh-lurin-nirvana"
        launch("map")
        let villas = app.buttons["map.kind.villa"].firstMatch
        XCTAssertTrue(villas.waitForExistence(timeout: 20))
        villas.tap()
        app.buttons["map.scope"].firstMatch.tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'villas.row.' AND NOT identifier CONTAINS 'nirvana'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 12))
        row.tap()
        let villa = app.staticTexts["dossier.title"].firstMatch
        XCTAssertTrue(villa.waitForExistence(timeout: 10))
        let first = villa.label
        let other = app.staticTexts.matching(NSPredicate(format: "identifier == 'dossier.title' AND label CONTAINS 'Nirvana'")).firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 45), first)
        capture("a link over a villa on the map")
    }
    /// From a villa to a restaurant near it, and on to the next one: the villa's page makes way.
    func testAPlaceNearAVillaLeadsOn() throws {
        launch("villas")
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'villas.row.'")).firstMatch
        try XCTSkipUnless(row.waitForExistence(timeout: 20), "No villa calendar could be read")
        row.tap()
        let near = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'dossier.near.'")).firstMatch
        XCTAssertTrue(app.staticTexts["dossier.title"].firstMatch.waitForExistence(timeout: 10))
        for _ in 0..<14 where !(near.exists && near.isHittable) { app.swipeUp() }
        near.tap()
        let place = app.staticTexts["place.title"].firstMatch
        XCTAssertTrue(place.waitForExistence(timeout: 8))
        let next = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'place.near.'")).firstMatch
        for _ in 0..<10 where !(next.exists && next.isHittable) { app.swipeUp() }
        let name = next.label
        next.tap()
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.buttons["dossier.close"].firstMatch)
        wait(for: [gone], timeout: 10)
        XCTAssertTrue(place.waitForExistence(timeout: 8))
        XCTAssertTrue(name.contains(place.label), name + " / " + place.label)
        XCTAssertTrue(place.isHittable)
        capture("the next place, without the villa over it")
    }
    /// The villas around a beach are a look of their own: the first page and the guest's own list stay on their night.
    func testVillasAroundAPlaceLeaveTheGuestsStay() throws {
        app.launchEnvironment["LOFFICIEL_DEBUG_LINK"] = "12 https://lofficiel-concierge.vercel.app/island/place/beach:flamands"
        // The calendars start on the day itself, so the guide is on it too.
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX"); day.timeZone = TimeZone(identifier: "America/St_Barthelemy"); day.dateFormat = "yyyy-MM-dd"
        launch(today: day.string(from: .now))
        let tile = app.buttons["kind.villas"].firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 12))
        let read = expectation(for: NSPredicate(format: "label CONTAINS 'free tonight'"), evaluatedWith: tile)
        guard XCTWaiter.wait(for: [read], timeout: 10) == .completed else { throw XCTSkip("No villa calendar could be read") }
        let tonight = tile.label
        let place = app.staticTexts["place.title"].firstMatch
        XCTAssertTrue(place.waitForExistence(timeout: 25))
        XCTAssertEqual(place.label, "Flamands Beach")
        let villas = app.buttons["place.villas"].firstMatch
        XCTAssertTrue(villas.waitForExistence(timeout: 10))
        for _ in 0..<8 where !villas.isHittable { app.swipeUp() }
        capture("villas around a beach, the way in")
        villas.tap()
        let stay = app.staticTexts["villas.stay"].firstMatch
        XCTAssertTrue(stay.waitForExistence(timeout: 8))
        XCTAssertTrue(stay.label.contains("Flamands"), stay.label)
        capture("villas around a beach")
        for _ in 0..<2 { app.navigationBars.buttons.element(boundBy: 0).tap() }
        XCTAssertTrue(tile.waitForExistence(timeout: 8))
        XCTAssertEqual(tile.label, tonight)
        tile.tap()
        XCTAssertTrue(stay.waitForExistence(timeout: 8))
        XCTAssertFalse(stay.label.contains("Flamands"), stay.label)
        capture("the guest's own list")
    }
    func testTheGuideLeadsToShopping() {
        launch()
        let shop = app.buttons["kind.shop"].firstMatch
        XCTAssertTrue(shop.waitForExistence(timeout: 6))
        capture("guide kinds")
        reach(shop)
        capture("guide kinds further along")
        shop.tap()
        XCTAssertTrue(app.navigationBars["Shopping"].waitForExistence(timeout: 5))
        capture("shopping")
        app.buttons["browse.map"].firstMatch.tap()
        XCTAssertTrue(app.buttons["map.kind.shop"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["map.kind.shop"].firstMatch.isSelected)
        sleep(3)
        capture("map shopping")
    }
    func testAnEventLeadsToItsPlace() {
        app.launchEnvironment["LOFFICIEL_GUIDE_EVENT"] = "abyss-eve@2026-12-24"
        launch("detail")
        let link = app.buttons["event.place"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 8))
        reach(link)
        capture("event place link")
        link.tap()
        XCTAssertTrue(app.staticTexts["place.title"].firstMatch.waitForExistence(timeout: 5))
        capture("page from event")
    }
    func testTheMapSwitchesKinds() {
        launch("map")
        let hotel = app.buttons["map.kind.hotel"].firstMatch
        XCTAssertTrue(hotel.waitForExistence(timeout: 8))
        sleep(2)
        capture("map events")
        slide(to: hotel)
        hotel.tap()
        sleep(3)
        XCTAssertTrue(hotel.isSelected)
        capture("map hotels")
        let shop = app.buttons["map.kind.shop"].firstMatch
        slide(to: shop)
        shop.tap()
        sleep(3)
        XCTAssertTrue(shop.isSelected)
        capture("map shops")
        let events = app.buttons["map.kind.events"].firstMatch
        slide(to: events)
        events.tap()
        XCTAssertTrue(events.isSelected)
    }
    /// The villas on the map don't wait for another screen to read them.
    func testANewPhoneFindsVillasOnTheMap() {
        app.launchEnvironment["LOFFICIEL_DEBUG_NEW_PHONE"] = "1"
        launch("map")
        let villas = app.buttons["map.kind.villa"].firstMatch
        XCTAssertTrue(villas.waitForExistence(timeout: 40))
        villas.tap()
        XCTAssertTrue(app.staticTexts["villas.free"].firstMatch.waitForExistence(timeout: 20))
        capture("villas on a new phone's map")
    }
    /// The kinds sit in a row wider than the phone.
    private func slide(to chip: XCUIElement) {
        let screen = app.windows.firstMatch.frame
        for _ in 0..<6 where chip.frame.minX < screen.minX || chip.frame.maxX > screen.maxX {
            let row = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: screen.midX, dy: chip.frame.midY))
            row.press(forDuration: 0.05, thenDragTo: row.withOffset(CGVector(dx: chip.frame.maxX > screen.maxX ? -150 : 150, dy: 0)))
        }
    }
}
