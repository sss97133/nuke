import XCTest
import UIKit

/// The booking boundary is separate. These checks finish on review and never send.
final class GuideProofTests: XCTestCase {
    private let app = XCUIApplication()
    private let black = "super-black-coffee@2026-12-28"
    private let peggy = "super-peggy-gou@2026-12-31"

    override func setUp() {
        continueAfterFailure = false
        app.launchEnvironment["LOFFICIEL_GUIDE_TEST"] = "1"
        app.launchEnvironment["LOFFICIEL_TEST_DESK"] = "online"
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-28"
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
    }

    private func tap(_ id: String) {
        precondition(id != "enquiry.send")
        let button = app.buttons[id].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), id)
        // SwiftUI reports content underneath a pinned action bar as hittable.
        // Bring the source link above the bar before interacting with it.
        let ask = app.buttons["event.ask"].firstMatch
        if !button.isHittable || id == "event.evidence" && ask.exists && button.frame.maxY >= ask.frame.minY - 16 {
            app.swipeUp()
        }
        if id == "event.evidence" && ask.exists {
            XCTAssertLessThan(button.frame.midY,ask.frame.minY)
        }
        button.tap()
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testEveningPulseAndEarlierToday() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-15"
        app.launchEnvironment["LOFFICIEL_GUIDE_TIME"] = "19:36"
        app.launch()
        let earlier = app.buttons["guide.row.camellia@2026-12-15"].firstMatch
        let beefbar = app.buttons["guide.row.beefbar@2026-12-15"].firstMatch
        XCTAssertTrue(beefbar.waitForExistence(timeout:4))
        XCTAssertFalse(earlier.exists)
        capture("What is on at 19.36")
        tap("guide.pulse")
        XCTAssertTrue(app.staticTexts["St Barth, 19:36"].firstMatch.waitForExistence(timeout:4))
        XCTAssertTrue(app.buttons["pulse.row.ti-cabaret@2026-12-15"].firstMatch.exists)
        capture("Pulse next and published hours")
        tap("pulse.row.beefbar@2026-12-15")
        XCTAssertTrue(app.staticTexts["event.state"].firstMatch.waitForExistence(timeout:4))
        let plate = app.staticTexts["Croque Sando"].firstMatch
        app.swipeUp()
        XCTAssertTrue(plate.waitForExistence(timeout:4))
        XCTAssertTrue(app.staticTexts["€25"].firstMatch.exists)
        XCTAssertTrue(app.descendants(matching:.any)["event.menu"].firstMatch.exists)
        capture("Menu and prices")
        tap("Close event")
        let history = app.buttons.matching(NSPredicate(format:"label BEGINSWITH 'Earlier today'")).firstMatch
        for _ in 0..<4 {
            if history.exists && history.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(history.isHittable)
        history.tap()
        XCTAssertTrue(earlier.waitForExistence(timeout:4))
        capture("Earlier on request")
    }

    func testGuestPerspectiveAndPlanning() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-15"
        app.launch()
        tap("guide.view")
        capture("Perspective switch")
        tap("I’m here")
        tap("guide.consult")
        XCTAssertTrue(app.staticTexts["consult.today"].firstMatch.waitForExistence(timeout:4))
        capture("Match today only")
        tap("Close")
        tap("guide.view")
        tap("Planning a stay")
        tap("Tomorrow")
        XCTAssertTrue(app.buttons["guide.row.arawak-collage@2026-12-16"].firstMatch.waitForExistence(timeout:4))
        capture("Planning a stay")
        tap("guide.view")
        tap("Just looking")
        XCTAssertTrue(app.buttons["guide.row.camellia@2026-12-15"].firstMatch.waitForExistence(timeout:4))
    }

    func testOrganizerAndOfflineHandoff() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-16"
        app.launchEnvironment["LOFFICIEL_TEST_DESK"] = "offline"
        app.launch()
        tap("guide.row.arawak-collage@2026-12-16")
        XCTAssertTrue(app.staticTexts["Les Audacieuses St Barth"].firstMatch.waitForExistence(timeout:4))
        XCTAssertTrue(app.descendants(matching:.any)["event.instagram"].firstMatch.exists)
        capture("Organizer details")
        tap("event.ask")
        XCTAssertTrue(app.staticTexts["enquiry.offline"].firstMatch.waitForExistence(timeout:4))
        tap("enquiry.review")
        XCTAssertTrue(app.buttons["enquiry.copy"].firstMatch.waitForExistence(timeout:4))
        XCTAssertTrue(app.buttons["enquiry.recheck"].firstMatch.exists)
        XCTAssertFalse(app.buttons["enquiry.send"].exists)
        capture("Copy while desk is unavailable")
    }

    func testGroupedVenuesStayReachable() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-15"
        app.launchEnvironment["LOFFICIEL_GUIDE_EVENING"] = "1"
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "map"
        app.launch()
        tap("map.group.beefbar")
        XCTAssertTrue(app.buttons["map.choose.bonito"].firstMatch.waitForExistence(timeout:4))
        capture("Gustavia places")
        tap("map.choose.bonito")
        let open = app.buttons["Open Dinner with the resident DJ"].firstMatch
        XCTAssertTrue(open.wait(for:\.isHittable,toEqual:true,timeout:5))
        capture("Bonito from the cluster")
        open.tap()
        XCTAssertTrue(app.buttons["event.map"].firstMatch.waitForExistence(timeout:4))
    }

    func testLandscapeKeepsTonightAndTheMapUsable() {
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        device.orientation = .portrait
        tap("Choose a date")
        tap("Today")
        tap("guide.evening")
        device.orientation = .landscapeLeft
        let first = app.buttons["guide.row.schoettel-preview@2026-12-15"].firstMatch
        let second = app.buttons["guide.row.casa-live@2026-12-15"].firstMatch
        XCTAssertTrue(second.waitForExistence(timeout:4))
        capture("Wide tonight")
        XCTAssertGreaterThan(app.frame.width,app.frame.height)
        let bar = app.tabBars.buttons["Guide"].firstMatch
        XCTAssertTrue(first.isHittable && second.isHittable)
        XCTAssertLessThan(second.frame.maxY,bar.frame.minY)
        XCTAssertLessThan(app.buttons["guide.evening"].firstMatch.frame.midX,first.frame.minX)
        app.tabBars.buttons["Map"].firstMatch.tap()
        let open = app.buttons["Open Sunset tapas at Cheval Blanc"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout:5))
        capture("Wide map")
        XCTAssertTrue(open.isHittable)
        XCTAssertLessThan(open.frame.maxY,bar.frame.minY)
        let search = app.buttons["Search the island"].firstMatch
        let style = app.buttons["Change map style"].firstMatch
        XCTAssertLessThan(search.frame.maxY,style.frame.minY)
        XCTAssertLessThan(style.frame.maxX,open.frame.minX)
        open.tap()
        let time = app.staticTexts["17:30 – 20:00"].firstMatch
        let ask = app.buttons["event.ask"].firstMatch
        XCTAssertTrue(time.waitForExistence(timeout:5))
        capture("Wide tapas")
        XCTAssertLessThan(time.frame.maxY,ask.frame.minY)
        XCTAssertGreaterThan(time.frame.minX,app.frame.midX - 60)
        device.orientation = .portrait
        XCTAssertTrue(time.wait(for:\.isHittable,toEqual:true,timeout:4))
        XCTAssertLessThan(time.frame.maxY,ask.frame.minY)
        capture("Tapas after rotation")
    }

    func testLandscapeAtLargeType() {
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-31"
        app.launchEnvironment["LOFFICIEL_GUIDE_EVENT"] = peggy
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "detail"
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityLarge.rawValue]
        app.launch()
        device.orientation = .landscapeRight
        let venue = app.buttons["event.map"].firstMatch
        let ask = app.buttons["event.ask"].firstMatch
        XCTAssertTrue(venue.wait(for:\.isHittable,toEqual:true,timeout:4))
        capture("Wide type")
        XCTAssertGreaterThan(app.frame.width,app.frame.height)
        XCTAssertGreaterThan(venue.frame.midX,app.frame.midX)
        let hours = app.staticTexts["From 20:00"].firstMatch
        let notice = app.staticTexts["Artist set time unconfirmed."].firstMatch
        XCTAssertTrue(hours.isHittable && notice.isHittable)
        XCTAssertLessThan(hours.frame.maxY,notice.frame.minY)
        XCTAssertTrue(app.frame.contains(notice.frame))
        let right = app.coordinate(withNormalizedOffset:CGVector(dx:0.72,dy:0.75))
        let up = app.coordinate(withNormalizedOffset:CGVector(dx:0.72,dy:0.18))
        // SwiftUI can report the off-screen link as hittable before a scroll.
        for _ in 0..<6 {
            if app.frame.contains(ask.frame) && ask.isHittable { break }
            right.press(forDuration:0.12,thenDragTo:up)
        }
        capture("Wide actions")
        XCTAssertTrue(app.frame.contains(ask.frame) && ask.isHittable)
        ask.tap()
        XCTAssertTrue(app.buttons["enquiry.review"].firstMatch.waitForExistence(timeout:4))
        capture("Wide enquiry")
    }

    func testTonightDoesNotReplaceHolidayStay() {
        tap("guide.consult")
        tap("consult.people-Increment")
        tap("taste.dinner")
        tap("consult.results")
        let dates = app.staticTexts["match.dates"].firstMatch
        XCTAssertTrue(dates.waitForExistence(timeout:4))
        let original = dates.label
        XCTAssertTrue(original.contains("28 Dec") && original.contains("3 Jan") && original.contains("3 guests"))
        tap("consult.edit")
        tap("Close")
        tap("Choose a date")
        tap("Today")
        tap("guide.evening")
        XCTAssertTrue(app.buttons["guide.row.bonito@2026-12-15"].firstMatch.waitForExistence(timeout:4))
        XCTAssertFalse(app.buttons["guide.row.camellia@2026-12-15"].exists)
        capture("Tonight")
        app.tabBars.buttons["Map"].firstMatch.tap()
        XCTAssertTrue(app.buttons["guide.evening"].firstMatch.waitForExistence(timeout:4))
        capture("Tonight map")
        app.tabBars.buttons["Guide"].firstMatch.tap()
        tap("guide.consult")
        let kept = app.staticTexts["consult.kept"].firstMatch
        XCTAssertTrue(kept.waitForExistence(timeout:4))
        XCTAssertTrue(kept.label.contains(original))
        tap("consult.people-Decrement")
        tap("taste.music")
        tap("consult.results")
        XCTAssertTrue(dates.waitForExistence(timeout:4))
        XCTAssertTrue(dates.label.contains("15 Dec") && dates.label.contains("2 guests") && !dates.label.contains("–"))
        capture("Tonight for two")
        tap("match.bonito@2026-12-15")
        tap("event.ask")
        tap("enquiry.review")
        let summary = app.staticTexts["enquiry.summary"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout:4))
        XCTAssertTrue(summary.label.contains("2 guests") && summary.label.contains("Bonito"))
        capture("Bonito review")
        tap("enquiry.close")
        XCTAssertTrue(summary.waitForNonExistence(timeout:4))
        app.tabBars.buttons["Plans"].firstMatch.tap()
        tap("plans.consult")
        tap("consult.results")
        XCTAssertTrue(dates.waitForExistence(timeout:4))
        XCTAssertEqual(dates.label,original)
        capture("Restored stay")
    }

    func testCompareFromEventPreservesSelection() {
        tap("guide.row." + black)
        capture("Compare directly")
        tap("event.compare")
        tap("consult.results")
        tap("consult.compare")
        XCTAssertTrue(app.buttons["compare." + black].firstMatch.waitForExistence(timeout:4))
        tap("compare." + peggy)
        tap("compare.apply")
        XCTAssertTrue(app.buttons["match." + black].firstMatch.waitForExistence(timeout:4))
        XCTAssertTrue(app.buttons["match." + peggy].exists)
        XCTAssertTrue(app.buttons["All matches"].exists)
    }

    func testSearchSourceAndMapForSameEvent() {
        tap("Search the island")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout:4))
        search.tap()
        search.typeText("Peggy")
        tap("find." + peggy)
        tap("guide.save." + peggy)
        let saved = app.buttons["guide.save." + peggy].firstMatch
        XCTAssertTrue(saved.label.contains("Remove from plans"))
        capture("Saved from search")
        tap("event.evidence")
        XCTAssertTrue(app.navigationBars["Gyp Sea Beach"].firstMatch.waitForExistence(timeout:5))
        capture("Peggy sources")
        tap("source.close")
        tap("event.map")
        XCTAssertTrue(app.buttons["Open Peggy Gou"].firstMatch.waitForExistence(timeout:5))
        capture("Peggy on the map")
        app.tabBars.buttons["Plans"].firstMatch.tap()
        XCTAssertTrue(saved.waitForExistence(timeout:5))
        XCTAssertTrue(saved.label.contains("Remove from plans"))
        capture("Peggy in plans")
    }

    func testTasteChangesRecommendationForSamePair() {
        tap("guide.consult")
        tap("consult.people-Increment")
        tap("consult.people-Increment")
        tap("taste.music")
        tap("taste.deep")
        tap("consult.results")
        tap("consult.compare")
        tap("compare." + black)
        tap("compare." + peggy)
        tap("compare.apply")
        let first = app.buttons["match." + black].firstMatch
        let second = app.buttons["match." + peggy].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 4))
        XCTAssertLessThan(first.frame.minY,second.frame.minY)
        capture("Deep house")
        tap("consult.edit")
        tap("taste.deep")
        tap("taste.disco")
        tap("consult.results")
        XCTAssertTrue(second.waitForExistence(timeout: 4))
        XCTAssertLessThan(second.frame.minY,first.frame.minY)
        XCTAssertTrue(app.buttons["All matches"].exists)
        capture("Disco")
        tap("match." + peggy)
        tap("event.ask")
        tap("enquiry.review")
        let summary = app.staticTexts["enquiry.summary"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 4))
        XCTAssertTrue(summary.label.contains("Peggy Gou"))
        XCTAssertTrue(summary.label.contains("4 guests"))
        XCTAssertTrue(summary.label.contains("Festival · From 20:00 · Set time unconfirmed"))
        XCTAssertTrue(app.buttons["enquiry.copy"].exists)
        XCTAssertTrue(app.buttons["enquiry.send"].exists)
        capture("Peggy review")
    }

    func testLargeReviewStartsWithTheDetails() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-31"
        app.launchEnvironment["LOFFICIEL_GUIDE_EVENT"] = peggy
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "detail"
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityLarge.rawValue]
        app.launch()
        tap("event.ask")
        let review = app.buttons["enquiry.review"].firstMatch
        XCTAssertTrue(review.waitForExistence(timeout:4))
        capture("Large enquiry")
        if !review.isHittable { app.swipeUp() }
        tap("enquiry.review")
        let summary = app.staticTexts["enquiry.summary"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout:4))
        XCTAssertGreaterThan(summary.frame.minY,app.navigationBars.firstMatch.frame.maxY)
        XCTAssertLessThan(summary.frame.minY,app.frame.midY)
        XCTAssertTrue(summary.label.contains("2 guests"))
        capture("Large review")
        tap("enquiry.edit")
        XCTAssertTrue(review.waitForExistence(timeout:4))
        XCTAssertTrue(app.switches["enquiry.table"].firstMatch.isHittable)
    }

    func testFindTheMagazineRestaurantInFlamands() {
        tap("Search the island")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout:4))
        field.tap()
        field.typeText("Langosteria 28")
        tap("find.langosteria-dinner@2026-12-28")
        XCTAssertTrue(app.buttons["event.map"].firstMatch.waitForExistence(timeout:4))
        XCTAssertTrue(app.staticTexts["18:00 – 23:00"].firstMatch.exists)
        capture("Langosteria")
        tap("event.map")
        XCTAssertTrue(app.buttons["Open Dinner at Cheval Blanc"].firstMatch.waitForExistence(timeout:5))
        capture("Flamands")
    }

    func testReadingRoomCanCloseWhileBottomDrawerIsVisible() {
        app.tabBars.buttons["Magazine"].firstMatch.tap()
        tap("issue.lofficiel-stbarth-02")
        XCTAssertTrue(app.buttons["reader.close"].firstMatch.waitForExistence(timeout:5))
        capture("Reading room")
        tap("reader.close")
        XCTAssertTrue(app.buttons["issue.lofficiel-stbarth-02"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["reader.close"].firstMatch.waitForNonExistence(timeout: 4))
    }
}
