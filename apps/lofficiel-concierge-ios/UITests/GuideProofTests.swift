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

    func testSwipeThePhotographAndSwitchBackToToday() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-15"
        app.launchEnvironment["LOFFICIEL_GUIDE_TIME"] = "20:42"
        app.launchEnvironment["LOFFICIEL_GUIDE_VIEW"] = "here"
        app.launch()
        let date = app.buttons["Choose a date"].firstMatch
        XCTAssertTrue(date.waitForExistence(timeout:4))
        XCTAssertEqual(app.buttons.matching(identifier:"Choose a date").count,1)
        let meal = app.buttons["guide.row.beefbar@2026-12-15"].firstMatch
        XCTAssertTrue(meal.isHittable)
        let right = app.coordinate(withNormalizedOffset:CGVector(dx:0.83,dy:0.175))
        let left = app.coordinate(withNormalizedOffset:CGVector(dx:0.17,dy:0.175))
        capture("On the island now")
        right.press(forDuration:0.15,thenDragTo:left)
        let workshop = app.buttons["guide.row.arawak-collage@2026-12-16"].firstMatch
        XCTAssertTrue(workshop.waitForExistence(timeout:5))
        capture("Swipe to tomorrow")
        left.press(forDuration:0.15,thenDragTo:right)
        XCTAssertTrue(meal.waitForExistence(timeout:4))
        tap("guide.evening")
        XCTAssertTrue(app.buttons["guide.evening"].firstMatch.isSelected)
        capture("Evening selected")
        tap("guide.evening")
        XCTAssertFalse(app.buttons["guide.evening"].firstMatch.isSelected)
        tap("guide.view")
        tap("guide.preferences")
        XCTAssertTrue(app.switches["choices.personalise"].firstMatch.waitForExistence(timeout:5))
        capture("Your guide")
    }

    private func switchOption(_ id:String,from expected:String) {
        let control = app.switches[id].firstMatch
        XCTAssertTrue(control.waitForExistence(timeout:5))
        XCTAssertEqual(control.value as? String,expected)
        control.coordinate(withNormalizedOffset:CGVector(dx:0.92,dy:0.5)).tap()
        let changed = expectation(for:NSPredicate(format:"value == %@",expected == "1" ? "0":"1"),evaluatedWith:control)
        wait(for:[changed],timeout:4)
    }

    func testPersonalGuideAndEditorialCountsAreIndependent() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-15"
        app.launchEnvironment["LOFFICIEL_GUIDE_TIME"] = "20:42"
        app.launchEnvironment["LOFFICIEL_GUIDE_VIEW"] = "here"
        app.launch()
        let tabs = app.tabBars.firstMatch
        let suggestion = app.buttons["guide.suggestion"].firstMatch
        XCTAssertFalse(suggestion.exists)
        tabs.buttons["Plans"].firstMatch.tap()
        let settings = app.buttons["plans.preferences"].firstMatch
        XCTAssertTrue(settings.wait(for:\.isHittable,toEqual:true,timeout:4))
        XCTAssertTrue(settings.label.contains("Personalise"))
        capture("Personalise from plans")
        tap("plans.requests")
        XCTAssertTrue(app.navigationBars["Requests"].firstMatch.waitForExistence(timeout:4))
        tap("Close")
        tap("plans.preferences")
        switchOption("choices.personalise",from:"0")
        XCTAssertEqual(app.switches["choices.share"].firstMatch.value as? String,"0")
        tap("Close")
        tabs.buttons["Guide"].firstMatch.tap()
        tap("guide.save.beefbar@2026-12-15")
        XCTAssertTrue(suggestion.waitForExistence(timeout:4))
        XCTAssertTrue(suggestion.label.contains("From your saves"))
        capture("A pick explained")
        tabs.buttons["Plans"].firstMatch.tap()
        capture("Saved dinner")
        XCTAssertTrue(settings.label.contains("Your guide"))
        tap("plans.preferences")
        XCTAssertFalse(app.staticTexts["choices.delivery"].exists)
        tap("choices.clear")
        tap("Clear history")
        XCTAssertTrue(app.buttons["choices.clear"].firstMatch.waitForNonExistence(timeout:4))
        switchOption("choices.personalise",from:"1")
        switchOption("choices.share",from:"0")
        tap("Close")
        let saved = app.buttons["guide.save.beefbar@2026-12-15"].firstMatch
        XCTAssertTrue(saved.label.contains("Remove from plans"))
        tabs.buttons["Guide"].firstMatch.tap()
        XCTAssertFalse(suggestion.exists)
        tap("guide.row.beefbar@2026-12-15")
        tap("Close event")
        tabs.buttons["Plans"].firstMatch.tap()
        tap("plans.preferences")
        let last = app.staticTexts["choices.delivery"].firstMatch
        XCTAssertTrue(last.waitForExistence(timeout:5))
        XCTAssertTrue(last.label.contains("Preview only"))
        XCTAssertFalse(app.staticTexts["choices.themes"].exists)
        switchOption("choices.share",from:"1")
        XCTAssertFalse(last.exists)
    }

    func testFindAnotherDateInPlansAndReturnToTheSameIdea() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-16"
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = "2026-12-16"
        app.launchEnvironment["LOFFICIEL_GUIDE_TIME"] = "05:10"
        app.launch()
        tap("guide.view")
        tap("guide.preferences")
        switchOption("choices.personalise",from:"0")
        XCTAssertEqual(app.switches["choices.share"].firstMatch.value as? String,"0")
        tap("Close")
        tap("guide.artist")
        tap("guide.save.barry-guy-gerber@2026-12-26")
        tap("Close event")
        let tabs = app.tabBars.firstMatch
        tabs.buttons["Plans"].firstMatch.tap()
        let next = app.buttons["ideas.next"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout:6))
        capture("Plans with a saved portrait")
        if !next.isHittable || next.frame.maxY > app.frame.maxY - 240 { app.swipeUp() }
        let first = app.buttons["plans.idea.super-whomadewho@2026-12-27"].firstMatch
        let second = app.buttons["plans.idea."+black].firstMatch
        XCTAssertTrue(first.isHittable)
        capture("From one save to a new date")
        next.tap()
        XCTAssertTrue(second.wait(for:\.isHittable,toEqual:true,timeout:4))
        capture("Black Coffee in Plans")
        second.tap()
        XCTAssertTrue(app.buttons["guide.save."+black].firstMatch.waitForExistence(timeout:5))
        capture("Open Black Coffee from Plans")
        tap("Close event")
        XCTAssertTrue(second.wait(for:\.isHittable,toEqual:true,timeout:4))
        second.swipeRight()
        XCTAssertTrue(first.wait(for:\.isHittable,toEqual:true,timeout:4))
        first.swipeLeft()
        XCTAssertTrue(second.wait(for:\.isHittable,toEqual:true,timeout:4))
        XCTAssertFalse(app.buttons["Close event"].exists)
        next.tap(); next.tap(); next.tap()
        let last = app.buttons["plans.idea."+peggy].firstMatch
        XCTAssertTrue(last.wait(for:\.isHittable,toEqual:true,timeout:4))
        capture("New Year’s Eve from a save")
        last.tap()
        XCTAssertTrue(app.buttons["guide.save."+peggy].firstMatch.waitForExistence(timeout:5))
        tap("event.less")
        tap("Close event")
        XCTAssertTrue(last.waitForNonExistence(timeout:5))
        if !app.buttons["plans.preferences"].firstMatch.isHittable { app.swipeDown() }
        tap("plans.preferences")
        XCTAssertFalse(app.staticTexts["choices.delivery"].exists)
        tap("choices.clear")
        tap("Clear history")
        tap("Close")
        XCTAssertTrue(next.waitForNonExistence(timeout:5))
        XCTAssertTrue(app.buttons["guide.save.barry-guy-gerber@2026-12-26"].firstMatch.exists)
    }

    func testOnlyAnOpenedPlanIdeaCountsAsAnOpen() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-16"
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = "2026-12-16"
        app.launchEnvironment["LOFFICIEL_GUIDE_TIME"] = "05:10"
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "privacy"
        app.launchEnvironment["LOFFICIEL_COUNT_REHEARSAL"] = "0"
        app.launch()
        switchOption("choices.personalise",from:"0")
        switchOption("choices.share",from:"0")
        tap("Close")
        tap("guide.artist")
        tap("guide.save.barry-guy-gerber@2026-12-26")
        tap("Close event")
        app.tabBars.firstMatch.buttons["Plans"].firstMatch.tap()
        let next = app.buttons["ideas.next"].firstMatch
        let first = app.buttons["plans.idea.super-whomadewho@2026-12-27"].firstMatch
        let second = app.buttons["plans.idea."+black].firstMatch
        let settings = app.buttons["plans.preferences"].firstMatch
        let delivery = app.staticTexts["choices.delivery"].firstMatch
        func checkCount(_ action:String) {
            if !settings.isHittable { app.swipeDown() }
            tap("plans.preferences")
            XCTAssertTrue(delivery.waitForExistence(timeout:5))
            XCTAssertEqual(delivery.label,"Preview only · " + action + " · suggestion")
        }
        func revealIdeas() {
            XCTAssertTrue(next.waitForExistence(timeout:5))
            if !next.isHittable || next.frame.maxY > app.frame.maxY - 240 { app.swipeUp() }
        }
        revealIdeas()
        XCTAssertTrue(first.isHittable)
        first.swipeLeft()
        XCTAssertTrue(second.wait(for:\.isHittable,toEqual:true,timeout:4))
        // A visible listing needs a full second in the foreground.
        XCTAssertTrue(app.buttons["Close event"].waitForNonExistence(timeout:2))
        Thread.sleep(forTimeInterval:1.2)
        checkCount("seen")
        tap("Close")
        revealIdeas()
        XCTAssertTrue(second.wait(for:\.isHittable,toEqual:true,timeout:4))
        second.tap()
        XCTAssertTrue(app.buttons["guide.save."+black].firstMatch.waitForExistence(timeout:5))
        tap("Close event")
        checkCount("open")
        switchOption("choices.share",from:"1")
        XCTAssertFalse(delivery.exists)
    }

    func testPlanIdeasAtLargerText() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-16"
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = "2026-12-16"
        app.launchEnvironment["LOFFICIEL_GUIDE_TIME"] = "05:10"
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "privacy"
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityLarge.rawValue]
        app.launch()
        switchOption("choices.personalise",from:"0")
        tap("Close")
        capture("Guide with larger text")
        for _ in 0..<4 {
            if app.buttons["guide.artist"].firstMatch.isHittable { break }
            app.swipeUp(velocity:.slow)
        }
        tap("guide.artist")
        tap("guide.save.barry-guy-gerber@2026-12-26")
        tap("Close event")
        app.tabBars.firstMatch.buttons["Plans"].firstMatch.tap()
        let next = app.buttons["ideas.next"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout:6))
        capture("Saved artist at large type")
        for _ in 0..<5 {
            if next.isHittable && next.frame.maxY < app.frame.maxY - 180 { break }
            app.swipeUp(velocity:.slow)
        }
        XCTAssertTrue(next.isHittable)
        next.tap()
        let item = app.buttons["plans.idea."+black].firstMatch
        XCTAssertTrue(item.wait(for:\.isHittable,toEqual:true,timeout:4))
        XCTAssertLessThanOrEqual(item.frame.maxX,app.frame.maxX + 1)
        capture("Black Coffee at large type")
        item.tap()
        XCTAssertTrue(app.buttons["guide.save."+black].firstMatch.waitForExistence(timeout:5))
        tap("Close event")
        XCTAssertTrue(item.wait(for:\.isHittable,toEqual:true,timeout:4))
    }

    func testOneDanceSaveDoesNotPromoteAnUnrelatedDinner() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-16"
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = "2026-12-16"
        app.launchEnvironment["LOFFICIEL_GUIDE_TIME"] = "01:11"
        app.launch()
        tap("guide.view")
        tap("guide.preferences")
        switchOption("choices.personalise",from:"0")
        XCTAssertEqual(app.switches["choices.share"].firstMatch.value as? String,"0")
        tap("Close")
        tap("guide.artist")
        tap("guide.save.barry-guy-gerber@2026-12-26")
        tap("Close event")
        XCTAssertTrue(app.buttons["guide.artist"].firstMatch.waitForExistence(timeout:4))
        let pick = app.buttons["guide.suggestion"].firstMatch
        let piano = app.buttons["guide.row.piano@2026-12-15"].firstMatch
        XCTAssertTrue(piano.waitForExistence(timeout:5))
        XCTAssertFalse(pick.exists)
        capture("Piano stays on the page")
        tap("Choose a date")
        let day = app.buttons.matching(NSPredicate(format:"label CONTAINS[c] %@", "28 Dec")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout:5))
        day.tap()
        XCTAssertTrue(pick.waitForExistence(timeout:5))
        XCTAssertTrue(pick.label.contains("Black Coffee"),pick.label)
        XCTAssertTrue(pick.label.localizedCaseInsensitiveContains("Music & dancing"))
        capture("From Gerber to Black Coffee")
        pick.tap()
        XCTAssertTrue(app.buttons["guide.save."+black].firstMatch.waitForExistence(timeout:5))
        tap("Close event")
    }

    func testMusicSaveLeavesPricedDinnerInTheProgramme() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-28"
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = "2026-12-16"
        app.launchEnvironment["LOFFICIEL_GUIDE_TIME"] = "01:11"
        app.launch()
        tap("guide.view")
        tap("guide.preferences")
        switchOption("choices.personalise",from:"0")
        XCTAssertEqual(app.switches["choices.share"].firstMatch.value as? String,"0")
        tap("Close")
        tap("guide.save."+black)
        XCTAssertTrue(app.buttons["guide.save."+black].firstMatch.label.contains("Remove"))
        tap("Choose a date")
        let day = app.buttons.matching(NSPredicate(format:"label CONTAINS[c] %@", "31 Dec")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout:5))
        day.tap()
        XCTAssertTrue(app.buttons["guide.row."+peggy].firstMatch.waitForExistence(timeout:5))
        let dinner = app.buttons["guide.row.nikki-nye@2026-12-31"].firstMatch
        XCTAssertTrue(dinner.waitForExistence(timeout:5))
        XCTAssertFalse(app.buttons["guide.suggestion"].exists)
        capture("Dinner stays in the programme")
        tap("guide.row.nikki-nye@2026-12-31")
        XCTAssertTrue(app.buttons["guide.save.nikki-nye@2026-12-31"].firstMatch.waitForExistence(timeout:5))
        tap("Close event")
    }

    // SwiftUI can report covered scroll content as hittable. Check the first
    // layout against the actual edge of the floating action bar.
    private func assertArtistTimingAboveActions() {
        let state = app.staticTexts["event.state"].firstMatch
        let doors = app.staticTexts["DJ set · Doors from midnight"].firstMatch
        let ask = app.buttons["event.ask"].firstMatch
        XCTAssertTrue(state.waitForExistence(timeout:4))
        XCTAssertTrue(doors.exists && ask.exists)
        XCTAssertTrue(state.label.contains("Set time unconfirmed"))
        XCTAssertLessThanOrEqual(max(state.frame.maxY,doors.frame.maxY) + 12,ask.frame.minY)
    }

    func testGuyGerberPhotoOpensFromTheGuide() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-15"
        app.launchEnvironment["LOFFICIEL_GUIDE_TIME"] = "22:25"
        app.launch()
        let lead = app.buttons["guide.artist"].firstMatch
        XCTAssertTrue(lead.wait(for:\.isHittable,toEqual:true,timeout:5))
        capture("Photo in the island guide")
        lead.tap()
        let image = app.images["event.artist"].firstMatch
        XCTAssertTrue(image.waitForExistence(timeout:4))
        XCTAssertEqual(image.frame.width / image.frame.height,0.8,accuracy:0.03)
        XCTAssertTrue(app.descendants(matching:.any)["event.artist.credit"].firstMatch.exists)
        capture("Guy Gerber at Barry")
        assertArtistTimingAboveActions()
        tap("Close event")
        XCTAssertTrue(lead.waitForExistence(timeout:4))
    }

    func testArtistWithLargerText() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-26"
        app.launchEnvironment["LOFFICIEL_GUIDE_EVENT"] = "barry-guy-gerber@2026-12-26"
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "detail"
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityLarge.rawValue]
        app.launch()
        let image = app.images["event.artist"].firstMatch
        XCTAssertTrue(image.waitForExistence(timeout:4))
        capture("Artist with large type")
        let clock = app.staticTexts["event.state"].firstMatch
        let doors = app.staticTexts["DJ set · Doors from midnight"].firstMatch
        for _ in 0..<4 {
            if app.frame.contains(clock.frame) && clock.isHittable { break }
            app.swipeUp(velocity:.slow)
        }
        XCTAssertTrue(app.frame.contains(clock.frame) && clock.isHittable)
        XCTAssertTrue(doors.exists && clock.label.contains("Set time unconfirmed"))
        XCTAssertGreaterThan(clock.frame.minY,doors.frame.maxY)
        capture("Large type and set time")
    }

    func testCitationsStayDistinctFromMapLinks() {
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "detail"
        func show(_ programme:String,_ day:String) {
            app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = day
            app.launchEnvironment["LOFFICIEL_GUIDE_EVENT"] = programme + "@" + day
            app.launch()
            tap("event.evidence")
            XCTAssertTrue(app.buttons["source.close"].firstMatch.waitForExistence(timeout:4))
        }
        let citation = app.descendants(matching:.any)["source.reference.1"].firstMatch
        let location = app.descendants(matching:.any)["source.location"].firstMatch
        show("pablo-villanova","2026-12-26")
        XCTAssertTrue(citation.waitForExistence(timeout:4))
        XCTAssertTrue(citation.label.contains("access.sb") && citation.label.contains("Address source"))
        XCTAssertFalse(location.exists)
        capture("Pablo single address citation")
        show("piano","2026-12-15")
        XCTAssertTrue(location.waitForExistence(timeout:4))
        XCTAssertTrue(location.label.contains("View map") && location.label.contains("openstreetmap.org"))
        capture("Le Café map and credit")
        show("barry-guy-gerber","2026-12-26")
        XCTAssertTrue(citation.waitForExistence(timeout:4))
        XCTAssertTrue(citation.label.contains("No Distance") && citation.label.contains("Dixon"))
        capture("Barry artist and venue sources")
    }

    func testMusicAndDatedTableLinks() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-26"
        app.launchEnvironment["LOFFICIEL_GUIDE_EVENT"] = "barry-guy-gerber@2026-12-26"
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "detail"
        app.launch()
        let link = app.descendants(matching:.any)["event.musicLink"].firstMatch
        let ask = app.buttons["event.ask"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout:5))
        if link.frame.maxY >= ask.frame.minY - 12 { app.swipeUp(velocity:.slow) }
        XCTAssertTrue(link.isHittable && app.frame.contains(link.frame))
        XCTAssertTrue(link.label.contains("No Distance") && link.label.contains("Bandcamp"))
        capture("A record from Guy Gerber and Dixon")
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-24"
        app.launchEnvironment["LOFFICIEL_GUIDE_EVENT"] = "airelles-eve@2026-12-24"
        app.launch()
        let tables = app.descendants(matching:.any)["event.hostTables"].firstMatch
        XCTAssertTrue(tables.waitForExistence(timeout:4))
        if tables.frame.maxY >= ask.frame.minY - 12 { app.swipeUp(velocity:.slow) }
        XCTAssertTrue(tables.isHittable && app.frame.contains(tables.frame))
        XCTAssertTrue(tables.label.contains("La Table du Guanahani"))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@", "24 December 2026 on SevenRooms")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Time unconfirmed"].exists)
        XCTAssertTrue(app.staticTexts["event.state"].firstMatch.label.contains("Time to confirm"))
        XCTAssertLessThan(app.staticTexts["event.take"].firstMatch.frame.maxY,tables.frame.minY)
        XCTAssertFalse(link.exists)
        capture("Dated table link at La Table du Guanahani")
    }

    func testArtistInLandscape() {
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-26"
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = "2026-12-26"
        app.launchEnvironment["LOFFICIEL_GUIDE_EVENT"] = "barry-guy-gerber@2026-12-26"
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "detail"
        app.launch()
        device.orientation = .landscapeRight
        let image = app.images["event.artist"].firstMatch
        let clock = app.staticTexts["event.state"].firstMatch
        XCTAssertTrue(image.waitForExistence(timeout:4))
        capture("Artist in landscape")
        XCTAssertTrue(app.frame.width > app.frame.height)
        XCTAssertTrue(clock.waitForExistence(timeout:4))
        XCTAssertTrue(clock.label.contains("Today"))
        XCTAssertLessThan(image.frame.maxX,clock.frame.minX)
        assertArtistTimingAboveActions()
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

    func testMapUsesTheCurrentDinnerWindow() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-16"
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = "2026-12-16"
        app.launchEnvironment["LOFFICIEL_GUIDE_TIME"] = "20:04"
        app.launchEnvironment["LOFFICIEL_GUIDE_VIEW"] = "here"
        app.launch()
        tap("guide.row.beefbar@2026-12-16")
        tap("event.map")
        let current = app.buttons.matching(NSPredicate(format:"label CONTAINS %@ AND label CONTAINS %@", "Beefbar", "Until 23:00")).firstMatch
        XCTAssertTrue(current.waitForExistence(timeout:6))
        capture("Current dinner on map")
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

    func testChristmasMapCountsVenuesAndOpensTheLogo() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-25"
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "map"
        app.launch()
        let scope = app.buttons["map.scope"].firstMatch
        XCTAssertTrue(scope.wait(for:\.label,toEqual:"Expand list, Christmas Day, 4 places on map",timeout:6))
        let lunch = app.buttons["Open Christmas lunch"].firstMatch
        XCTAssertTrue(lunch.wait(for:\.isHittable,toEqual:true,timeout:4))
        capture("Christmas on the map")
        scope.tap()
        XCTAssertTrue(scope.wait(for:\.label,toEqual:"Reduce list, Christmas Day, 4 places on map",timeout:5))
        capture("Christmas expanded")
        XCTAssertTrue(app.buttons["map.programme"].firstMatch.waitForExistence(timeout:4))
        XCTAssertTrue(app.buttons["map.programme"].firstMatch.label.contains("1 without a pin"))
        scope.tap()
        XCTAssertTrue(scope.wait(for:\.label,toEqual:"Expand list, Christmas Day, 4 places on map",timeout:4))
        lunch.tap()
        XCTAssertTrue(app.buttons["event.map"].firstMatch.waitForExistence(timeout:6))
        XCTAssertTrue(app.buttons["event.map"].firstMatch.label.contains("Nikki Beach"))
        capture("Lunch from the glass mark")
        tap("Close event")
        XCTAssertTrue(scope.wait(for:\.isHittable,toEqual:true,timeout:5))
    }

    func testNewYearMapSeparatesListingsFromPlaces() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-31"
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "map"
        app.launch()
        XCTAssertTrue(app.buttons["map.scope"].firstMatch.wait(for:\.label,
             toEqual:"Expand list, New Year’s Eve, 13 places on map · 14 listings",timeout:6))
        capture("Thirteen places and fourteen listings")
    }

    func testHarbourMapStaysLocalAndReturnsToTheEvent() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2027-01-01"
        app.launchEnvironment["LOFFICIEL_GUIDE_EVENT"] = "petite-ruckus@2027-01-01"
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "detail"
        app.launch()
        tap("event.map")
        let harbour = app.buttons["Open DJ Ruckus"].firstMatch
        let saintJean = app.buttons["Open New Year’s Day lunch"].firstMatch
        let back = app.buttons["map.back"].firstMatch
        XCTAssertTrue(harbour.wait(for:\.isHittable,toEqual:true,timeout:6))
        XCTAssertTrue(app.buttons["map.scope"].firstMatch.wait(for:\.label,toEqual:"Expand list, Gustavia · 1 Jan, 2 places on map",timeout:5))
        XCTAssertFalse(saintJean.exists)
        capture("Gustavia in view")
        tap("Fit all locations")
        XCTAssertTrue(saintJean.waitForExistence(timeout:6))
        capture("Whole island after fit")
        let start = back.coordinate(withNormalizedOffset:CGVector(dx:0.51,dy:0.62))
        start.press(forDuration:0.08,thenDragTo:start.withOffset(CGVector(dx:0,dy:168)))
        XCTAssertTrue(back.waitForNonExistence(timeout:4))
        XCTAssertTrue(app.buttons["event.map"].firstMatch.waitForExistence(timeout:4))
        tap("event.map")
        XCTAssertTrue(back.waitForExistence(timeout:4))
        let left = app.maps.firstMatch.coordinate(withNormalizedOffset:CGVector(dx:0.02,dy:0.58))
        left.press(forDuration:0.08,thenDragTo:left.withOffset(CGVector(dx:185,dy:0)))
        XCTAssertTrue(back.waitForNonExistence(timeout:4))
        tap("event.map")
        tap("map.back")
        XCTAssertTrue(app.staticTexts["DJ Ruckus"].firstMatch.waitForExistence(timeout:5))
        tap("Close event")
        app.tabBars.buttons["Map"].firstMatch.tap()
        let date = app.buttons.matching(NSPredicate(format:"label == %@", "Choose a date"))
        XCTAssertTrue(date.firstMatch.waitForExistence(timeout:4))
        XCTAssertEqual(date.count,1)
        XCTAssertFalse(app.buttons["Change map style"].firstMatch.exists)
        app.buttons["Fit all locations"].firstMatch.press(forDuration:0.9)
        capture("Map style on hold")
        tap("Street map")
    }

    func testMapPanClearsAnOffscreenAddress() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2027-01-01"
        app.launchEnvironment["LOFFICIEL_GUIDE_EVENT"] = "petite-ruckus@2027-01-01"
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "map"
        app.launch()
        let harbour = app.buttons["Open DJ Ruckus"].firstMatch
        XCTAssertTrue(harbour.wait(for:\.isHittable,toEqual:true,timeout:6))
        capture("Harbour list with both marks")
        let chart = app.maps.firstMatch
        // MapKit extends underneath the glass. Pan on the exposed chart.
        let a = chart.coordinate(withNormalizedOffset:CGVector(dx:0.14,dy:0.34))
        let b = chart.coordinate(withNormalizedOffset:CGVector(dx:0.89,dy:0.34))
        a.press(forDuration:0.09,thenDragTo:b,withVelocity:.slow,thenHoldForDuration:0.25)
        XCTAssertTrue(harbour.waitForNonExistence(timeout:6))
        capture("After leaving the harbour")
        tap("Fit all locations")
        XCTAssertTrue(harbour.waitForExistence(timeout:5))
        XCTAssertTrue(app.buttons["Open New Year’s Day lunch"].firstMatch.waitForExistence(timeout:4))
        capture("Restored island")
    }

    func testCoverPhotographyAndIssueLabels() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-15"
        app.launch()
        let byline = app.buttons["guide.coverStory"].firstMatch
        XCTAssertTrue(byline.waitForExistence(timeout:5))
        XCTAssertTrue(byline.label.contains("Skylar Williams"))
        for _ in 0..<12 where !byline.isHittable { app.swipeUp() }
        tap("guide.coverStory")
        XCTAssertTrue(app.buttons["reader.close"].firstMatch.waitForExistence(timeout:5))
        capture("Cover story opens in magazine")
        tap("reader.close")
        let magazine = app.tabBars.buttons["Magazine"].firstMatch
        XCTAssertTrue(magazine.wait(for:\.isHittable,toEqual:true,timeout:5))
        magazine.tap()
        let shelf = app.buttons["issue.lofficiel-stbarth-05"].firstMatch
        for _ in 0..<4 where !shelf.isHittable { app.swipeUp() }
        XCTAssertTrue(shelf.waitForExistence(timeout:4))
        XCTAssertTrue(shelf.label.contains("Lindsey Wixson"))
        capture("Issue names")
    }

    func testAreaChoosesAQuietNeighbourhoodAndResets() {
        tap("areas.show")
        tap("areas.start")
        tap("Gustavia")
        capture("Distance from Gustavia")
        let find = app.searchFields.firstMatch
        find.tap()
        find.typeText("Saline")
        XCTAssertTrue(app.buttons["areas.Grande Saline"].firstMatch.waitForExistence(timeout:4))
        capture("Saline near the guest")
        tap("areas.Grande Saline")
        tap("Show all areas")
        XCTAssertTrue(app.buttons["guide.row." + black].firstMatch.waitForExistence(timeout:4))
    }

    func testLateMatchShowsOnlyRemainingIdeasAndNoCeiling() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-15"
        app.launchEnvironment["LOFFICIEL_GUIDE_TIME"] = "23:00"
        app.launchEnvironment["LOFFICIEL_GUIDE_VIEW"] = "here"
        app.launch()
        tap("guide.consult")
        XCTAssertTrue(app.staticTexts["consult.today"].firstMatch.waitForExistence(timeout:5))
        XCTAssertFalse(app.buttons["taste.lunch"].firstMatch.exists)
        XCTAssertFalse(app.buttons["taste.beach"].firstMatch.exists)
        XCTAssertFalse(app.buttons["Daytime"].firstMatch.exists)
        XCTAssertFalse(app.textFields["Maximum euros per guest"].firstMatch.exists)
        capture("Late island match")
        tap("consult.people-Increment")
        tap("consult.results")
        XCTAssertTrue(app.staticTexts["match.dates"].firstMatch.waitForExistence(timeout:4))
    }

    func testFestiveWeekSourcesDinnerAndShopping() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2027-01-01"
        app.launchEnvironment["LOFFICIEL_GUIDE_EVENT"] = "petite-ruckus@2027-01-01"
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "detail"
        app.launch()
        XCTAssertTrue(app.staticTexts["event.state"].firstMatch.waitForExistence(timeout:4))
        XCTAssertTrue(app.staticTexts["event.state"].firstMatch.label.contains("Party in"))
        XCTAssertTrue(app.staticTexts["Party 19:00 – 02:00"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["DJ set time unconfirmed."].firstMatch.exists)
        for id in ["event.flyer","event.instagram","event.hostTables"] {
            XCTAssertTrue(app.descendants(matching:.any)[id].firstMatch.isHittable,id)
        }
        capture("Ruckus source poster")
        let plus = app.buttons["price.guests-Increment"].firstMatch
        for _ in 0..<4 where !plus.isHittable { app.swipeUp() }
        tap("price.guests-Increment")
        let value = app.staticTexts["price.petite-ruckus@2027-01-01"].firstMatch
        XCTAssertTrue(value.waitForExistence(timeout:4))
        XCTAssertTrue(value.label.contains("€339 for 3"))
        capture("Festive dinner example")
        tap("beforeDinner.toggle")
        app.swipeUp()
        capture("Holiday boutique check")
        tap("event.ask")
        XCTAssertTrue(app.buttons["enquiry.review"].firstMatch.waitForExistence(timeout:5))
        tap("enquiry.review")
        let summary=app.staticTexts["enquiry.summary"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout:4))
        XCTAssertTrue(summary.label.contains("3 guests"))
        XCTAssertFalse(summary.label.contains("339"))
    }

    func testBeforeDinnerTimingAndSource() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-16"
        app.launchEnvironment["LOFFICIEL_GUIDE_EVENT"] = "barry-dinner@2026-12-16"
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "detail"
        app.launch()
        let button = app.buttons["beforeDinner.toggle"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout:5))
        for _ in 0..<3 where !button.isHittable { app.swipeUp() }
        tap("beforeDinner.toggle")
        app.swipeUp()
        let stop = app.staticTexts["beforeDinner.shop"].firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout:4))
        XCTAssertTrue(stop.label.contains("Lolita Jaca"))
        capture("Night Shop before Barry")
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
        let style = app.buttons["Fit all locations"].firstMatch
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
        tap("map.back")
        let back = app.navigationBars.buttons["BackButton"].firstMatch
        XCTAssertTrue(back.wait(for:\.isHittable,toEqual:true,timeout:4))
        XCTAssertEqual(back.label,"Search")
        back.tap()
        // The system first closes an active search field when returning from a hit.
        let close = app.buttons["search.close"].firstMatch
        if !close.waitForExistence(timeout:2) {
            capture("Search after returning")
            tap("Close")
        }
        XCTAssertTrue(close.waitForExistence(timeout:3))
        capture("Back to search")
        tap("search.close")
        XCTAssertTrue(app.tabBars.buttons["Plans"].firstMatch.wait(for:\.isHittable,toEqual:true,timeout:4))
        app.tabBars.buttons["Plans"].firstMatch.tap()
        XCTAssertTrue(saved.waitForExistence(timeout:5))
        XCTAssertTrue(saved.label.contains("Remove from plans"))
        capture("Peggy in plans")
    }

    func testSwipeBackToSearch() {
        tap("Search the island")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout:4))
        field.tap()
        field.typeText("Guy Gerber")
        let result = app.buttons["find.barry-guy-gerber@2026-12-26"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout:5))
        result.tap()
        XCTAssertTrue(app.images["event.artist"].firstMatch.waitForExistence(timeout:5))
        capture("Artist from search")
        assertArtistTimingAboveActions()
        let start = app.coordinate(withNormalizedOffset:CGVector(dx:0.003,dy:0.41))
        let end = app.coordinate(withNormalizedOffset:CGVector(dx:0.86,dy:0.41))
        start.press(forDuration:0.08,thenDragTo:end)
        XCTAssertTrue(result.wait(for:\.isHittable,toEqual:true,timeout:5))
        XCTAssertEqual(field.value as? String,"Guy Gerber")
        capture("Edge swipe to search")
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
