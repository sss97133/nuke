import XCTest

/// A reader can browse the island by kind and open any place, whatever day it is.
final class IslandPlacesTests: XCTestCase {
    private let app = XCUIApplication()

    private func launch(_ screen: String? = nil) {
        continueAfterFailure = false
        app.launchEnvironment["LOFFICIEL_GUIDE_TEST"] = "1"
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = "2026-12-24"
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-24"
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
        XCTAssertTrue(app.descendants(matching: .any)["place.coming"].firstMatch.exists)
        capture("page " + name)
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
    func testTheGuideLeadsToShopping() {
        launch()
        let names = app.descendants(matching: .any)["guide.names"].firstMatch
        reach(names)
        capture("guide names")
        let shop = app.buttons["kind.shop"].firstMatch
        reach(shop)
        capture("guide kinds")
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
        hotel.tap()
        sleep(3)
        capture("map hotels")
        app.buttons["map.kind.shop"].firstMatch.tap()
        sleep(3)
        XCTAssertTrue(app.buttons["map.kind.shop"].firstMatch.isSelected)
        capture("map shops")
        app.buttons["map.kind.events"].firstMatch.tap()
        XCTAssertTrue(app.buttons["map.kind.events"].firstMatch.isSelected)
    }
}
