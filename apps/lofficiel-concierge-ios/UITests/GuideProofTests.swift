import XCTest
import UIKit

/// The booking boundary is separate. These checks finish on review and never send.
final class GuideProofTests: XCTestCase {
    private let app = XCUIApplication()
    private let black = "super-black-coffee@2026-12-28"
    private let peggy = "super-peggy-gou@2026-12-31"

    override func setUp() {
        continueAfterFailure = false
        if XCUIDevice.shared.orientation.isLandscape { XCUIDevice.shared.orientation = .portrait }
        app.launchEnvironment["LOFFICIEL_GUIDE_TEST"] = "1"
        app.launchEnvironment["LOFFICIEL_TEST_DESK"] = "online"
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-28"
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
    }

    /// Finds a yacht by typing her name, as a guest would. A blind scroll can stop with her row under the bar above the list.
    private func openYacht(_ name: String) throws {
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 8))
        field.tap()
        let clear = app.buttons["Clear text"].firstMatch
        if clear.exists { clear.tap() }
        field.typeText(name + "\n")
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'yachts.' AND label BEGINSWITH[c] %@", name)).firstMatch
        guard row.wait(for: \.isHittable, toEqual: true, timeout: 6) else { throw XCTSkip("\(name) is not around the island") }
        row.tap()
    }

    private func navigateBack() {
        let control = app.navigationBars.buttons["BackButton"].firstMatch
        XCTAssertTrue(control.wait(for:\.isHittable,toEqual:true,timeout:4))
        control.tap()
    }

    private func tap(_ id: String) {
        precondition(id != "enquiry.send")
        let button = app.buttons[id].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), id)
        // Confirm that both the target and the fixed action rail are usable.
        let ask = app.buttons["event.ask"].firstMatch
        if !button.isHittable || id == "event.evidence" && ask.exists && obscured(button,by:ask) {
            app.swipeUp()
        }
        if id == "event.evidence" && ask.exists {
            XCTAssertTrue(button.isHittable && app.frame.contains(button.frame))
            XCTAssertFalse(obscured(button,by:ask))
        }
        button.tap()
    }

    private func obscured(_ target:XCUIElement,by action:XCUIElement) -> Bool {
        target.frame.maxY > action.frame.minY - 6 && target.frame.minY < action.frame.maxY + 6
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
        navigateBack()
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
        saveFromArtistSearch()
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
        navigateBack()
        XCTAssertTrue(second.wait(for:\.isHittable,toEqual:true,timeout:4))
        second.swipeRight()
        XCTAssertTrue(first.wait(for:\.isHittable,toEqual:true,timeout:4))
        first.swipeLeft()
        XCTAssertTrue(second.wait(for:\.isHittable,toEqual:true,timeout:4))
        XCTAssertFalse(app.scrollViews["event.article"].exists)
        next.tap(); next.tap(); next.tap()
        let last = app.buttons["plans.idea."+peggy].firstMatch
        XCTAssertTrue(last.wait(for:\.isHittable,toEqual:true,timeout:4))
        capture("New Year’s Eve from a save")
        last.tap()
        XCTAssertTrue(app.buttons["guide.save."+peggy].firstMatch.waitForExistence(timeout:5))
        let adjust = app.buttons["event.less"].firstMatch
        XCTAssertTrue(adjust.waitForExistence(timeout:5))
        XCTAssertGreaterThanOrEqual(adjust.frame.height,44)
        if app.frame.height < 800 && adjust.frame.maxY > app.frame.maxY - 38 { app.swipeUp() }
        XCTAssertLessThanOrEqual(adjust.frame.maxY,app.frame.maxY - 38)
        tap("event.less")
        XCTAssertTrue(adjust.wait(for:\.isSelected,toEqual:true,timeout:4))
        capture("Suggest less beside the recommendation")
        navigateBack()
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
        saveFromArtistSearch()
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
        XCTAssertTrue(app.scrollViews["event.article"].waitForNonExistence(timeout:2))
        Thread.sleep(forTimeInterval:1.2)
        checkCount("seen")
        tap("Close")
        revealIdeas()
        XCTAssertTrue(second.wait(for:\.isHittable,toEqual:true,timeout:4))
        second.tap()
        XCTAssertTrue(app.buttons["guide.save."+black].firstMatch.waitForExistence(timeout:5))
        navigateBack()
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
        assertNoPromotion()
        saveFromArtistSearch()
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
        navigateBack()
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
        saveFromArtistSearch()
        assertNoPromotion()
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
        navigateBack()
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
        navigateBack()
    }

    // SwiftUI can report covered scroll content as hittable. Check the first
    // layout against the actual edge of the floating action bar.
    private func assertArtistTimingAboveActions() {
        let state = app.staticTexts["event.state"].firstMatch
        let doors = app.staticTexts["DJ set · Doors from midnight"].firstMatch
        let ask = app.buttons["event.ask"].firstMatch
        XCTAssertTrue(state.waitForExistence(timeout:4))
        XCTAssertTrue(doors.exists && ask.exists)
        XCTAssertTrue(state.label.contains("Doors in"))
        XCTAssertLessThanOrEqual(max(state.frame.maxY,doors.frame.maxY) + 12,ask.frame.minY)
    }

    private let barryID = "barry-guy-gerber@2026-12-26"

    private func saveFromArtistSearch() {
        tap("Search the island")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 12))
        field.tap()
        field.typeText("Guy Gerber")
        tap("find." + barryID)
        tap("guide.save." + barryID)
        navigateBack()
        // The native search field can resume active after returning from the event.
        let back = app.navigationBars.buttons["BackButton"].firstMatch
        if !back.wait(for:\.isHittable,toEqual:true,timeout:2) {
            tap("Close")
        }
        navigateBack()
    }

    private func assertNoPromotion() {
        XCTAssertFalse(app.buttons["guide.artist"].firstMatch.exists)
        XCTAssertFalse(app.images["event.artist"].firstMatch.exists)
        XCTAssertFalse(app.buttons["guide.row." + barryID].firstMatch.exists)
        XCTAssertFalse(app.buttons["guide.save." + barryID].firstMatch.exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format:"label CONTAINS[c] %@", "Guy Gerber")).firstMatch.exists)
    }

    func testTodayShowsOnlyItsOwnProgramme() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-16"
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = "2026-12-16"
        app.launchEnvironment["LOFFICIEL_GUIDE_TIME"] = "15:45"
        app.launch()
        let rows = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@", "guide.row."))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout:5))
        assertNoPromotion()
        XCTAssertTrue(rows.allElementsBoundByIndex.allSatisfy { $0.identifier.hasSuffix("@2026-12-16") })
        capture("Today follows the programme")
        tap("guide.evening")
        XCTAssertTrue(app.buttons["guide.evening"].firstMatch.isSelected)
        assertNoPromotion()
        capture("Tonight follows the programme")
    }

    func testDatedListingOpensTheCreditedPortrait() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-26"
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = "2026-12-16"
        app.launch()
        let brunch = app.buttons["guide.row.christmas@2026-12-26"].firstMatch
        XCTAssertTrue(brunch.wait(for:\.isHittable,toEqual:true,timeout:6))
        XCTAssertFalse(app.buttons["guide.artist"].firstMatch.exists)
        capture("26 December begins with its programme")
        let row = app.buttons["guide.row." + barryID].firstMatch
        let toolbar = app.buttons["guide.evening"].firstMatch
        let tabs = app.tabBars.firstMatch
        for _ in 0..<16 {
            if row.isHittable && row.frame.minY >= toolbar.frame.maxY && row.frame.midY < tabs.frame.minY { break }
            let height = app.frame.height
            let distance = row.exists ? (row.frame.midY - height * 0.53) / height : 0.4
            let drag = min(0.39,max(-0.2,distance))
            let start = app.coordinate(withNormalizedOffset:CGVector(dx:0.47,dy:0.63))
            let end = app.coordinate(withNormalizedOffset:CGVector(dx:0.47,dy:0.63 - drag))
            start.press(forDuration:0.08,thenDragTo:end,withVelocity:.slow,thenHoldForDuration:0.2)
        }
        XCTAssertEqual(app.buttons.matching(identifier:"guide.row." + barryID).count,1)
        XCTAssertTrue(row.isHittable)
        XCTAssertGreaterThanOrEqual(row.frame.minY,toolbar.frame.maxY)
        XCTAssertLessThan(row.frame.midY,tabs.frame.minY)
        XCTAssertTrue(app.buttons["guide.save." + barryID].firstMatch.exists)
        capture("Barry in the same list")
        row.tap()
        let image = app.images["event.artist"].firstMatch
        XCTAssertTrue(image.waitForExistence(timeout:4))
        XCTAssertEqual(image.frame.width / image.frame.height,0.8,accuracy:0.03)
        XCTAssertTrue(app.descendants(matching:.any)["event.artist.credit"].firstMatch.exists)
        capture("Guy Gerber at Barry")
        assertArtistTimingAboveActions()
        navigateBack()
        XCTAssertTrue(row.wait(for:\.isHittable,toEqual:true,timeout:4))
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
        XCTAssertTrue(doors.exists && clock.label.contains("Doors in"))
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
        if !citation.isHittable { app.swipeUp() }
        citation.tap()
        XCTAssertFalse(app.wait(for:.runningBackground,timeout:3),"A source opened outside the app")
        capture("A source over the app")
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
        if !app.frame.contains(tables.frame) || obscured(tables,by:ask) { app.swipeUp(velocity:.slow) }
        XCTAssertTrue(tables.isHittable && app.frame.contains(tables.frame))
        XCTAssertFalse(obscured(tables,by:ask))
        XCTAssertTrue(tables.label.contains("La Table du Guanahani"))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@", "24 December 2026 on SevenRooms")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Time unconfirmed"].exists)
        XCTAssertTrue(app.staticTexts["event.state"].firstMatch.label.contains("Starts in"))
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
        XCTAssertTrue(clock.label.contains("Doors in"))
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
        navigateBack()
        XCTAssertTrue(app.buttons["pulse.row.beefbar@2026-12-15"].firstMatch.wait(for:\.isHittable,toEqual:true,timeout:4))
        navigateBack()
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
        let current = app.buttons.matching(NSPredicate(format:"value CONTAINS %@ AND value CONTAINS %@", "Beefbar", "Until 23:00")).firstMatch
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

    func testReadOneEveningAcrossGuideMapAndSavedPlans() {
        let id = "petite-cedric@2026-12-26"
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-26"
        app.launch()
        let row = app.buttons["guide.row."+id].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout:6))
        let from = app.coordinate(withNormalizedOffset:CGVector(dx:0.47,dy:0.81))
        let to = app.coordinate(withNormalizedOffset:CGVector(dx:0.47,dy:0.26))
        from.press(forDuration:0.1,thenDragTo:to,withVelocity:.slow,thenHoldForDuration:0.18)
        let evening = app.buttons["guide.evening"].firstMatch
        XCTAssertTrue(evening.isHittable && evening.frame.minY < app.frame.height * 0.12)
        tap("guide.evening")
        tap("areas.show")
        let town = app.buttons["areas.Gustavia"].firstMatch
        XCTAssertTrue(town.waitForExistence(timeout:4))
        town.tap()
        let area = app.buttons["areas.show"].firstMatch
        XCTAssertTrue(area.wait(for:\.label,toEqual:"Gustavia",timeout:6))
        XCTAssertTrue(evening.isSelected)
        XCTAssertFalse(app.buttons["guide.artist"].firstMatch.exists)
        XCTAssertTrue(app.buttons["guide.row." + barryID].firstMatch.waitForExistence(timeout:5))
        XCTAssertTrue(row.isHittable)
        let anchor = row.frame
        XCTAssertGreaterThanOrEqual(anchor.minY,evening.frame.maxY)
        capture("Gustavia after the cover")
        row.tap()
        let address = app.buttons["event.map"].firstMatch
        XCTAssertTrue(address.waitForExistence(timeout:5))
        XCTAssertTrue(address.label.contains("La Petite Plage"))
        tap("guide.save."+id)
        tap("event.map")
        let scope = app.buttons["map.scope"].firstMatch
        XCTAssertTrue(scope.waitForExistence(timeout:6))
        XCTAssertTrue(scope.label.contains("Gustavia · 26 Dec evening"),scope.label)
        tap("map.back")
        navigateBack()
        XCTAssertTrue(row.wait(for:\.isHittable,toEqual:true,timeout:4))
        XCTAssertEqual(row.frame.minY,anchor.minY,accuracy:2)
        XCTAssertTrue(app.buttons["guide.save."+id].firstMatch.label.contains("Remove"))
        app.tabBars.buttons["Plans"].firstMatch.tap()
        tap("Cedric Gervais")
        XCTAssertTrue(address.waitForExistence(timeout:5))
        XCTAssertTrue(address.label.contains("La Petite Plage"))
        navigateBack()
        app.tabBars.buttons["Map"].firstMatch.tap()
        XCTAssertTrue(scope.waitForExistence(timeout:6))
        XCTAssertTrue(evening.isSelected && area.label == "Gustavia")
        XCTAssertTrue(scope.label.contains("26 Dec evening"),scope.label)
        capture("Same evening on the map")
        let listed = app.buttons["Open Cedric Gervais"].firstMatch
        XCTAssertTrue(listed.waitForExistence(timeout:6))
        listed.tap()
        tap("event.map")
        XCTAssertTrue(scope.wait(for:\.isHittable,toEqual:true,timeout:6))
        XCTAssertFalse(app.buttons["map.back"].firstMatch.exists)
        XCTAssertTrue(listed.isSelected)
        capture("Back to the original map")
        app.tabBars.buttons["Guide"].firstMatch.tap()
        XCTAssertTrue(row.wait(for:\.isHittable,toEqual:true,timeout:4))
        XCTAssertTrue(evening.isSelected && area.label == "Gustavia")
        XCTAssertEqual(row.frame.minY,anchor.minY,accuracy:2)
        capture("Back to the same line")
    }

    func testHotelMarkReturnsToBrunchAndUpdatesTheEstimate() {
        let id = "christmas@2026-12-26"
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-26"
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = "2026-12-16"
        app.launchEnvironment["LOFFICIEL_GUIDE_TIME"] = "10:12"
        app.launchEnvironment["LOFFICIEL_GUIDE_EVENT"] = id
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "detail"
        app.launch()
        let room = app.buttons["event.map"].firstMatch
        XCTAssertTrue(room.waitForExistence(timeout:6))
        XCTAssertTrue(room.label.contains("Gyp Sea Hotel") && room.label.contains("Colombier Hill"),room.label)
        XCTAssertTrue(app.staticTexts["event.state"].firstMatch.label.contains("Starts in 10d"))
        let estimate = app.staticTexts["price." + id].firstMatch
        XCTAssertTrue(estimate.label.contains("€170 for 2"))
        capture("Brunch on the hill")
        tap("event.mark")
        let back = app.buttons["map.back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout:6))
        XCTAssertTrue(back.label.contains("Christmas brunch"))
        capture("Colombier from the coral")
        tap("map.back")
        XCTAssertTrue(room.wait(for:\.isHittable,toEqual:true,timeout:6))
        // The underlying programme has a bookmark for this same date.
        let saves = app.buttons.matching(identifier:"guide.save."+id)
        guard let visibleSave = saves.allElementsBoundByIndex.first(where:{ $0.isHittable }) else {
            return XCTFail("No accessible Save on the event")
        }
        visibleSave.tap()
        XCTAssertTrue(visibleSave.label.contains("Remove"))
        let plus = app.buttons["price.guests-Increment"].firstMatch
        if !plus.isHittable || !app.frame.contains(estimate.frame) { app.swipeUp() }
        XCTAssertGreaterThanOrEqual(plus.frame.height,44)
        tap("price.guests-Increment")
        XCTAssertTrue(estimate.wait(for:\.label,toEqual:"€255 for 3",timeout:4))
        capture("Three places for brunch")
        tap("price.guests-Decrement")
        tap("price.guests-Decrement")
        XCTAssertTrue(estimate.wait(for:\.label,toEqual:"€85 for 1",timeout:4))
        XCTAssertFalse(app.buttons["price.guests-Decrement"].firstMatch.isEnabled)
        tap("event.map")
        tap("map.back")
        XCTAssertTrue(estimate.waitForExistence(timeout:5))
        XCTAssertTrue(estimate.label.contains("€85 for 1"))
    }

    func testBrunchKeepsItsPartyThroughTheMapPlansAndReview() {
        let id = "christmas@2026-12-26"
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-26"
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = "2026-12-16"
        app.launch()
        tap("guide.row." + id)
        let total = app.staticTexts["price." + id].firstMatch
        XCTAssertTrue(total.wait(for:\.label,toEqual:"€170 for 2",timeout:5))
        tap("price.guests-Increment")
        XCTAssertTrue(total.wait(for:\.label,toEqual:"€255 for 3",timeout:4))
        tap("event.map")
        tap("map.back")
        XCTAssertTrue(total.wait(for:\.label,toEqual:"€255 for 3",timeout:4))
        tap("guide.save." + id)
        navigateBack()
        app.tabBars.buttons["Plans"].firstMatch.tap()
        let plan = app.staticTexts["plans.estimate." + id].firstMatch
        XCTAssertTrue(plan.wait(for:\.label,toEqual:"€255 for 3",timeout:5))
        capture("Brunch for three in Plans")
        tap("Christmas brunch")
        XCTAssertTrue(total.wait(for:\.label,toEqual:"€255 for 3",timeout:5))
        tap("price.guests-Increment")
        navigateBack()
        XCTAssertTrue(plan.wait(for:\.label,toEqual:"€340 for 4",timeout:4))
        tap("Christmas brunch")
        XCTAssertTrue(total.wait(for:\.label,toEqual:"€340 for 4",timeout:4))
        tap("event.ask")
        tap("enquiry.review")
        let summary=app.staticTexts["enquiry.summary"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout:4))
        XCTAssertTrue(summary.label.contains("4 guests"))
        XCTAssertFalse(summary.label.contains("340"))
        capture("Party on the unsent review")
    }

    private func chooseFamily() {
        // On short phones, later choices are created as the reader scrolls.
        let family = app.buttons["taste.family"].firstMatch
        let results = app.buttons["consult.results"].firstMatch
        XCTAssertTrue(results.waitForExistence(timeout:4))
        let start = app.coordinate(withNormalizedOffset:CGVector(dx:0.43,dy:0.74))
        let finish = app.coordinate(withNormalizedOffset:CGVector(dx:0.43,dy:0.34))
        for _ in 0..<3 where !family.exists || !family.isHittable || family.frame.maxY > results.frame.minY {
            start.press(forDuration:0.09,thenDragTo:finish,withVelocity:.slow,thenHoldForDuration:0.14)
        }
        XCTAssertTrue(family.isHittable)
        XCTAssertLessThanOrEqual(family.frame.maxY,results.frame.minY)
        tap("taste.family")
    }

    func testSaveThePartyShownInGuideAfterChangingTheStay() {
        let id = "christmas@2026-12-26"
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-26"
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = "2026-12-16"
        app.launch()
        tap("guide.consult")
        tap("consult.people-Increment")
        tap("consult.people-Increment")
        tap("consult.results")
        let dates = app.staticTexts["match.dates"].firstMatch
        XCTAssertTrue(dates.waitForExistence(timeout:4))
        XCTAssertTrue(dates.label.contains("4 guests"))
        tap("consult.edit")
        tap("Close")
        tap("guide.row." + id)
        let total=app.staticTexts["price." + id].firstMatch
        XCTAssertTrue(total.wait(for:\.label,toEqual:"€340 for 4",timeout:5))
        tap("guide.save." + id)
        navigateBack()
        app.tabBars.buttons["Plans"].firstMatch.tap()
        let plan=app.staticTexts["plans.estimate." + id].firstMatch
        XCTAssertTrue(plan.wait(for:\.label,toEqual:"€340 for 4",timeout:5))
        capture("Saved as shown in the Guide")
    }

    func testTodayOnlyCanChangeAnUnsavedParty() {
        let id = "christmas@2026-12-26"
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-26"
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = "2026-12-26"
        app.launchEnvironment["LOFFICIEL_GUIDE_TIME"] = "08:15"
        app.launchEnvironment["LOFFICIEL_GUIDE_VIEW"] = "here"
        app.launch()
        tap("guide.row." + id)
        let total=app.staticTexts["price." + id].firstMatch
        tap("price.guests-Increment")
        XCTAssertTrue(total.wait(for:\.label,toEqual:"€255 for 3",timeout:5))
        navigateBack()
        tap("guide.consult")
        XCTAssertTrue(app.staticTexts["consult.today"].firstMatch.waitForExistence(timeout:4))
        tap("consult.people-Increment")
        tap("consult.people-Increment")
        if app.buttons["More"].firstMatch.exists { tap("More") }
        chooseFamily()
        tap("consult.results")
        tap("match." + id)
        XCTAssertTrue(total.wait(for:\.label,toEqual:"€340 for 4",timeout:5))
        tap("event.ask")
        tap("enquiry.review")
        let review=app.staticTexts["enquiry.summary"].firstMatch
        XCTAssertTrue(review.waitForExistence(timeout:4))
        XCTAssertTrue(review.label.contains("4 guests"))
        capture("A different party for today only")
    }

    func testConsultHonoursTheDatedPartyAndLeavesTheStayAlone() {
        let id = "christmas@2026-12-26"
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-26"
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = "2026-12-16"
        app.launch()
        tap("guide.row." + id)
        tap("price.guests-Increment")
        let total = app.staticTexts["price." + id].firstMatch
        XCTAssertTrue(total.wait(for:\.label,toEqual:"€255 for 3",timeout:4))
        navigateBack()
        tap("guide.consult")
        chooseFamily()
        tap("consult.results")
        let dates = app.staticTexts["match.dates"].firstMatch
        XCTAssertTrue(dates.waitForExistence(timeout:4))
        XCTAssertTrue(dates.label.contains("2 guests"))
        tap("match." + id)
        XCTAssertTrue(total.wait(for:\.label,toEqual:"€255 for 3",timeout:4))
        tap("guide.save." + id)
        navigateBack()
        XCTAssertTrue(dates.label.contains("2 guests"))
        tap("match." + id)
        XCTAssertTrue(total.wait(for:\.label,toEqual:"€255 for 3",timeout:4))
        tap("price.guests-Increment")
        navigateBack()
        XCTAssertTrue(dates.label.contains("2 guests"))
        tap("match." + id)
        XCTAssertTrue(total.wait(for:\.label,toEqual:"€340 for 4",timeout:4))
        capture("Saved brunch for four from a stay for two")
        tap("event.ask")
        tap("enquiry.review")
        let review=app.staticTexts["enquiry.summary"].firstMatch
        XCTAssertTrue(review.waitForExistence(timeout:4))
        XCTAssertTrue(review.label.contains("4 guests"))
    }

    func testChristmasMapCountsVenuesAndOpensTheLogo() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-25"
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "map"
        app.launch()
        let scope = app.buttons["map.scope"].firstMatch
        XCTAssertTrue(scope.wait(for:\.label,toEqual:"Expand list, Christmas Day, 20 places on map",timeout:6))
        // Two different venues now list “Christmas lunch”. Keep the exact venue,
        // even when earlier events put its row below the visible part of the list.
        let lunch = app.buttons.matching(NSPredicate(format: "label == %@ AND value BEGINSWITH[c] %@",
                                                      "Open Christmas lunch", "Nikki Beach")).firstMatch
        XCTAssertTrue(lunch.waitForExistence(timeout: 5))
        capture("Christmas on the map")
        scope.tap()
        XCTAssertTrue(scope.wait(for:\.label,toEqual:"Reduce list, Christmas Day, 20 places on map",timeout:5))
        capture("Christmas expanded")
        XCTAssertTrue(app.buttons["map.programme"].firstMatch.waitForExistence(timeout:4))
        XCTAssertTrue(app.buttons["map.programme"].firstMatch.label.contains("1 without a pin"))
        scope.tap()
        XCTAssertTrue(scope.wait(for:\.label,toEqual:"Expand list, Christmas Day, 20 places on map",timeout:4))
        let list = app.scrollViews["map.list"].firstMatch
        for _ in 0..<8 where !lunch.isHittable {
            let at = list.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.72))
            let to = list.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.24))
            at.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.25)
        }
        XCTAssertTrue(lunch.isHittable)
        lunch.tap()
        XCTAssertTrue(app.buttons["event.map"].firstMatch.waitForExistence(timeout:6))
        XCTAssertTrue(app.buttons["event.map"].firstMatch.label.contains("Nikki Beach"))
        capture("Lunch from the glass mark")
        navigateBack()
        XCTAssertTrue(scope.wait(for:\.isHittable,toEqual:true,timeout:5))
    }

    /// Needs rows from v_island_vessel, live or saved on the simulator.
    func testYachtWithoutAModelCanBeLocatedFromAllReports() throws {
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = "2026-12-30"
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-30"
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "map"
        app.launchArguments += ["-mapYachts", "YES"]
        app.launch()
        let all = app.buttons["map.allYachts"].firstMatch
        guard all.wait(for: \.isHittable, toEqual: true, timeout: 14) else {
            throw XCTSkip("No shareable positions available")
        }
        // The whole circle answers, not just the thin waves drawn in it.
        XCTAssertGreaterThanOrEqual(all.frame.width, 44)
        XCTAssertGreaterThanOrEqual(all.frame.height, 44)
        all.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.14)).tap()
        let scope = app.descendants(matching: .any)["map.yachtCoverage"].firstMatch
        XCTAssertTrue(scope.waitForExistence(timeout: 7))
        XCTAssertTrue(scope.label.contains("Last reports") && scope.label.contains("in 3D"), scope.label)
        tap("map.yachts")
        let unmodelled = app.buttons.matching(NSPredicate(format:
            "identifier IN {'yachts.profile', 'yachts.row'} AND NOT label CONTAINS[c] '3D'"))
        guard let row = unmodelled.allElementsBoundByIndex.first(where: { $0.isHittable }) else {
            throw XCTSkip("No unmodelled yacht in the visible list")
        }
        let name = row.label.components(separatedBy: ",").first ?? ""
        XCTAssertFalse(name.isEmpty)
        row.tap()
        let signal = app.descendants(matching: .any)["vessel.signal"].firstMatch
        XCTAssertTrue(signal.waitForExistence(timeout: 8))
        guard signal.label.contains("° N") else {
            XCTAssertFalse(app.buttons["vessel.map"].exists)
            throw XCTSkip("This network withholds the position")
        }
        XCTAssertTrue(signal.label.contains("° W") && signal.label.contains("may have moved"), signal.label)
        tap("vessel.map")
        let mark = app.buttons.matching(NSPredicate(format: "identifier == 'map.vessel' AND label BEGINSWITH[c] %@", name))
        XCTAssertTrue(mark.firstMatch.waitForExistence(timeout: 10), name)
        capture("An unmodelled yacht at its radio position")
        tap("map.leaveYachts")
        XCTAssertTrue(all.waitForExistence(timeout: 6))
    }

    func testYachtsOpenFromTheListAndNeverShowOnAnotherDate() throws {
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = "2026-12-24"
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-24"
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "map"
        app.launch()
        let chip = app.buttons["map.yachts"].firstMatch
        guard chip.waitForExistence(timeout:8) else { throw XCTSkip("No vessel rows on this device") }
        capture("Yachts from far out")
        chip.tap()
        let row = app.buttons.matching(NSPredicate(format:"label CONTAINS 'Reported owner'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout:5))
        capture("Yacht list")
        row.tap()
        XCTAssertTrue(app.descendants(matching:.any)["vessel.sheet"].firstMatch.waitForExistence(timeout:5))
        Thread.sleep(forTimeInterval:2)
        capture("Yacht with a reported owner")
        // The words that keep the claim honest and the time that keeps the position honest.
        let signal = app.descendants(matching:.any)["vessel.signal"].firstMatch
        XCTAssertTrue(signal.exists)
        XCTAssertTrue(signal.label.hasPrefix("Last signal · ") || signal.label.hasPrefix("Position · "),signal.label)
        XCTAssertTrue(signal.label.contains("island time"),signal.label)
        let caveat = app.staticTexts["As published. This doesn’t say who is aboard."].firstMatch
        for _ in 0..<5 where !caveat.exists { app.swipeUp() }
        XCTAssertTrue(caveat.exists)
        capture("Yacht, owner and position")
        app.navigationBars.buttons.firstMatch.tap()
        // A yacht with a profile page: photos with their credit, the yard, the charter rate.
        // The fleet changes. Choose a published profile with both photos and a rate.
        let known = app.buttons["yachts.profile"].firstMatch
        XCTAssertTrue(known.wait(for: \.isHittable, toEqual: true, timeout: 10))
        known.tap()
        XCTAssertTrue(app.descendants(matching:.any)["vessel.photos"].firstMatch.waitForExistence(timeout:5))
        let credit = app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH 'Photos: '")).firstMatch
        XCTAssertTrue(credit.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval:3)
        capture("Yacht profile, photos")
        app.swipeUp()
        capture("Yacht profile, facts")
        let rate = app.descendants(matching:.any)["vessel.rate"].firstMatch
        for _ in 0..<5 where !rate.exists { app.swipeUp() }
        XCTAssertTrue(rate.waitForExistence(timeout:3))
        app.swipeUp()
        capture("Yacht profile, toys and position")
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-31"
        app.launch()
        XCTAssertTrue(app.buttons["map.scope"].firstMatch.waitForExistence(timeout:6))
        XCTAssertFalse(app.buttons["map.yachts"].firstMatch.exists)
    }

    /// The year, the winters with their pages, and the charter request, which is opened and never sent.
    func testAYachtShowsItsYearItsWintersAndTheCharterRequest() throws {
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = "2026-12-24"
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-24"
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "map"
        app.launch()
        let chip = app.buttons["map.yachts"].firstMatch
        guard chip.waitForExistence(timeout:8) else { throw XCTSkip("No vessel rows on this device") }
        chip.tap()
        let sort = app.buttons["yachts.sort"].firstMatch
        XCTAssertTrue(sort.waitForExistence(timeout:5))
        sort.tap()
        capture("Yacht list, sort menu")
        app.buttons["Most winters here"].firstMatch.tap()
        sort.tap()
        app.buttons["For charter only"].firstMatch.tap()
        let row = app.buttons.matching(NSPredicate(format:"label CONTAINS 'winters at St Barth'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout:5))
        Thread.sleep(forTimeInterval:2)
        capture("For charter, most winters first")
        row.tap()
        let ask = app.buttons["vessel.ask"].firstMatch
        for _ in 0..<3 where !ask.isHittable { app.swipeUp() }
        XCTAssertTrue(ask.isHittable)
        ask.tap()
        XCTAssertTrue(app.buttons["yacht.request.send"].firstMatch.waitForExistence(timeout:5))
        capture("Charter request, not sent")
        app.buttons["Close"].firstMatch.tap()
        let year = app.descendants(matching:.any)["vessel.year"].firstMatch
        for _ in 0..<5 where !year.isHittable { app.swipeUp() }
        XCTAssertTrue(year.isHittable)
        capture("Yacht, last 365 days")
        let winters = app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH 'At least'")).firstMatch
        for _ in 0..<3 where !winters.isHittable { app.swipeUp() }
        winters.tap()
        Thread.sleep(forTimeInterval:1)
        capture("Yacht, winters with their pages")
        let map = app.buttons["vessel.map"].firstMatch
        XCTAssertTrue(map.wait(for:\.isHittable,toEqual:true,timeout:5))
        map.tap()
        XCTAssertTrue(app.buttons["map.vessel"].firstMatch.waitForExistence(timeout:6))
        Thread.sleep(forTimeInterval:4)
        capture("The yacht among its neighbours")
        XCTAssertFalse(app.staticTexts["No places in this area"].exists)
    }

    /// Halo's model on its page: it loads, turns under a finger and leaves the page free to scroll, then the map.
    func testAYachtsModelTurnsOnItsPage() throws {
        app.launchEnvironment["LOFFICIEL_DEBUG_SAVED_YACHTS"] = ProcessInfo.processInfo.environment["SAVED_YACHTS"]
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = "2026-12-24"
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-24"
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "map"
        let name = ProcessInfo.processInfo.environment["YACHT"] ?? "Halo"
        app.launch()
        let chip = app.buttons["map.yachts"].firstMatch
        guard chip.waitForExistence(timeout:8) else { throw XCTSkip("No vessel rows on this device") }
        chip.tap()
        XCTAssertTrue(app.buttons["yachts.sort"].firstMatch.waitForExistence(timeout:5))
        try openYacht(name)
        let model = app.descendants(matching:.any)["vessel.model"].firstMatch
        guard model.waitForExistence(timeout:40) else {
            capture("\(name), model did not open")
            return XCTFail("The model did not open")
        }
        Thread.sleep(forTimeInterval:3)
        capture("\(name), model")
        let from = model.coordinate(withNormalizedOffset:CGVector(dx:0.8,dy:0.5))
        from.press(forDuration:0.05,thenDragTo:model.coordinate(withNormalizedOffset:CGVector(dx:0.2,dy:0.5)))
        Thread.sleep(forTimeInterval:1)
        // Round through bow on and stern on, where the near end hangs lowest in the frame.
        for step in 1...5 {
            capture("\(name), turned \(step)")
            from.press(forDuration:0.05,thenDragTo:model.coordinate(withNormalizedOffset:CGVector(dx:0.6,dy:0.5)),withVelocity:.slow,thenHoldForDuration:0.3)
            Thread.sleep(forTimeInterval:0.5)
        }
        let top = model.frame.minY
        model.swipeUp()
        XCTAssertTrue(!model.exists || model.frame.minY < top,"A swipe up on the model scrolls the page")
        let map = app.buttons["vessel.map"].firstMatch
        for _ in 0..<8 where !map.isHittable { app.swipeUp() }
        map.tap()
        XCTAssertTrue(app.buttons["map.vessel"].firstMatch.waitForExistence(timeout:6))
        Thread.sleep(forTimeInterval:4)
        capture("\(name) on the map")
        app.maps.firstMatch.pinch(withScale:6,velocity:4)
        Thread.sleep(forTimeInterval:4)
        capture("\(name) at her true size")
    }

    /// With no download the page keeps the still picture, says so by offering another try, and the rest is there.
    func testAYachtsPageStandsWithoutItsModel() throws {
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = "2026-12-24"
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-24"
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "map"
        app.launchEnvironment["LOFFICIEL_DEBUG_NO_MODELS"] = "1"
        app.launch()
        let chip = app.buttons["map.yachts"].firstMatch
        guard chip.waitForExistence(timeout:8) else { throw XCTSkip("No vessel rows on this device") }
        chip.tap()
        XCTAssertTrue(app.buttons["yachts.sort"].firstMatch.waitForExistence(timeout:5))
        try openYacht("Halo")
        XCTAssertTrue(app.buttons["Try again"].firstMatch.waitForExistence(timeout:10))
        XCTAssertTrue(app.descendants(matching:.any)["vessel.model.still"].firstMatch.exists)
        XCTAssertFalse(app.descendants(matching:.any)["vessel.model"].firstMatch.exists)
        Thread.sleep(forTimeInterval:2)
        capture("Halo, no model")
    }

    func testYachtsWithLittlePublishedStillRead() throws {
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = "2026-12-24"
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-24"
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "map"
        app.launch()
        let chip = app.buttons["map.yachts"].firstMatch
        guard chip.waitForExistence(timeout:8) else { throw XCTSkip("No vessel rows on this device") }
        chip.tap()
        XCTAssertTrue(app.buttons["yachts.sort"].firstMatch.waitForExistence(timeout:5))
        for name in ["Moonrise","Blade"] {
            try openYacht(name)
            XCTAssertTrue(app.buttons["vessel.map"].firstMatch.waitForExistence(timeout:5))
            Thread.sleep(forTimeInterval:2)
            capture(name)
            app.swipeUp()
            capture(name + ", below")
            app.navigationBars.buttons.firstMatch.tap()
        }
    }

    func testVenueMarksSurviveTheYachtLayer() throws {
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = "2026-12-24"
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-24"
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "map"
        app.launch()
        guard app.buttons["map.yachts"].firstMatch.waitForExistence(timeout:8) else { throw XCTSkip("No vessel rows on this device") }
        app.buttons["Fit all locations"].firstMatch.tap()
        let mark = app.buttons["map.mark.cabane"].firstMatch
        XCTAssertTrue(mark.waitForExistence(timeout:5))
        capture("Venue marks beside the yachts")
        let map = app.maps.firstMatch
        map.pinch(withScale:3.2,velocity:2)
        capture("Hulls up close")
    }

    func testTheIslandIsNotOneNumber() {
        app.launchEnvironment["LOFFICIEL_GUIDE_TODAY"] = "2026-12-24"
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-31"
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "map"
        app.launch()
        let marks = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@ OR identifier BEGINSWITH %@","map.group.","map.mark."))
        let apart = expectation(for:NSPredicate(format:"count >= 3"),evaluatedWith:marks)
        wait(for:[apart],timeout:10)
        capture("New Year across the island")
    }

    func testNewYearMapSeparatesListingsFromPlaces() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-31"
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "map"
        app.launch()
        XCTAssertTrue(app.buttons["map.scope"].firstMatch.wait(for:\.label,
             toEqual:"Expand list, New Year’s Eve, 29 places on map · 32 listings",timeout:6))
        capture("New Year places and listings")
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
        // How many of the six Gustavia rooms fit beside this one depends on the phone's height.
        let local = NSPredicate(format:"label MATCHES %@","Expand list, Gustavia · 1 Jan, [4-6] places on map")
        wait(for:[expectation(for:local,evaluatedWith:app.buttons["map.scope"].firstMatch)],timeout:5)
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
        navigateBack()
        app.tabBars.buttons["Map"].firstMatch.tap()
        let date = app.buttons.matching(NSPredicate(format:"label == %@", "Choose a date"))
        XCTAssertTrue(date.firstMatch.waitForExistence(timeout:4))
        XCTAssertEqual(date.count,1)
        XCTAssertFalse(app.buttons["Change map style"].firstMatch.exists)
        // A slow simulator can miss the first hold; a tap there only fits the map, so holding again is safe.
        let styles = app.buttons["Street map"].firstMatch
        for _ in 0..<3 where !styles.exists {
            app.buttons["Fit all locations"].firstMatch.press(forDuration:1.5)
            _ = styles.waitForExistence(timeout:4)
        }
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
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-26"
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

    func testCoverOpensItsPageCreditsAndFacingSpread() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-26"
        app.launch()
        let link = app.buttons["guide.photo"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout:6))
        XCTAssertTrue(link.label.contains("Eye on the wave, Issue 10, page 87"))
        capture("Guide photograph at Le Toiny")
        app.coordinate(withNormalizedOffset:CGVector(dx:0.51,dy:0.165)).tap()
        let page = app.staticTexts["reader.page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout:5))
        XCTAssertEqual(page.label,"p. 87")
        capture("The original page 87")
        let credit = app.buttons["reader.credits"].firstMatch
        let photo = app.buttons["reader.photo"].firstMatch
        let spread = app.buttons["reader.spread"].firstMatch
        let positions = [credit.frame,photo.frame,spread.frame]
        tap("reader.credits")
        XCTAssertTrue(page.wait(for:\.label,toEqual:"p. 80",timeout:5))
        capture("Print credits on 80")
        tap("reader.spread")
        XCTAssertTrue(page.wait(for:\.label,toEqual:"pp. 86–87",timeout:5))
        capture("Facing spread 86 and 87")
        for (i,button) in [credit,photo,spread].enumerated() {
            XCTAssertTrue(button.isHittable)
            XCTAssertEqual(button.frame.midY,positions[i].midY,accuracy:1)
            XCTAssertEqual(button.frame.midX,positions[i].midX,accuracy:1)
        }
        tap("reader.photo")
        XCTAssertTrue(page.wait(for:\.label,toEqual:"p. 87",timeout:5))
        tap("reader.close")
        XCTAssertTrue(link.wait(for:\.isHittable,toEqual:true,timeout:6))
        XCTAssertTrue(link.label.contains("page 87"))
        tap("guide.evening")
        XCTAssertTrue(link.label.contains("Gustavia, Issue 5, page 115"))
        capture("The evening in Gustavia")
        tap("guide.photo")
        XCTAssertTrue(page.wait(for:\.label,toEqual:"p. 115",timeout:5))
        tap("reader.credits")
        XCTAssertTrue(page.wait(for:\.label,toEqual:"p. 114",timeout:5))
        capture("Printed credits in issue five")
        tap("reader.close")
        XCTAssertTrue(link.wait(for:\.isHittable,toEqual:true,timeout:6))
        XCTAssertTrue(link.label.contains("page 115"))
        capture("Return to the same evening")
    }

    func testASecondPhotographKeepsTheStoryAndTheDay() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-17"
        app.launch()
        let cover = app.buttons["guide.photo"].firstMatch
        XCTAssertTrue(cover.waitForExistence(timeout:6))
        XCTAssertTrue(cover.label.contains("Heaven on Earth, Issue 7, page 83"))
        tap("guide.photo")
        let page = app.staticTexts["reader.page"].firstMatch
        XCTAssertTrue(page.wait(for:\.label,toEqual:"p. 83",timeout:6))
        let coast = app.buttons["reader.frame.79"].firstMatch
        XCTAssertTrue(coast.waitForExistence(timeout:6))
        capture("Heaven on Earth in print")
        if !coast.isHittable {
            // Scroll the printed page itself, starting clear of its mode switch.
            let pageStart = app.coordinate(withNormalizedOffset:CGVector(dx:0.47,dy:0.64))
            pageStart.press(forDuration:0.1,thenDragTo:app.coordinate(withNormalizedOffset:CGVector(dx:0.47,dy:0.30)))
        }
        XCTAssertTrue(coast.wait(for:\.isHittable,toEqual:true,timeout:4))
        coast.tap()
        XCTAssertTrue(page.wait(for:\.label,toEqual:"p. 79",timeout:5))
        XCTAssertTrue(coast.isSelected)
        capture("A different photograph from this story")
        tap("reader.credits")
        XCTAssertTrue(page.wait(for:\.label,toEqual:"p. 77",timeout:5))
        tap("reader.photo")
        XCTAssertTrue(page.wait(for:\.label,toEqual:"p. 79",timeout:5))
        tap("reader.close")
        XCTAssertTrue(cover.wait(for:\.isHittable,toEqual:true,timeout:6))
        XCTAssertTrue(cover.label.contains("page 83"))
    }

    func testTurnTheShootAndScrollItsCreditsWithoutChangingTheDay() {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-26"
        app.launch()
        tap("guide.photo")
        let page = app.staticTexts["reader.page"].firstMatch
        XCTAssertTrue(page.wait(for:\.label,toEqual:"p. 87",timeout:5))
        let start = app.coordinate(withNormalizedOffset:CGVector(dx:0.80,dy:0.43))
        let end = app.coordinate(withNormalizedOffset:CGVector(dx:0.23,dy:0.43))
        start.press(forDuration:0.13,thenDragTo:end)
        let changed = page.wait(for:\.label,toEqual:"p. 89",timeout:5)
        capture("Page after a horizontal gesture")
        XCTAssertTrue(changed,page.label)
        XCTAssertTrue(app.buttons["reader.frame.89"].firstMatch.isSelected)
        capture("Next fashion photograph")
        let controls = app.buttons["reader.credits"].firstMatch
        let baseline = controls.frame
        let print = app.coordinate(withNormalizedOffset:CGVector(dx:0.48,dy:0.67))
        let top = app.coordinate(withNormalizedOffset:CGVector(dx:0.48,dy:0.31))
        print.press(forDuration:0.08,thenDragTo:top,withVelocity:.slow,thenHoldForDuration:0.15)
        let index = app.buttons["reader.frame.89"].firstMatch
        XCTAssertTrue(index.wait(for:\.isHittable,toEqual:true,timeout:4))
        XCTAssertLessThan(index.frame.maxY,controls.frame.minY)
        XCTAssertEqual(controls.frame.midY,baseline.midY,accuracy:1)
        XCTAssertEqual(page.label,"p. 89")
        capture("Reading under the photograph")
        top.press(forDuration:0.12,thenDragTo:print)
        XCTAssertTrue(page.wait(for:\.label,toEqual:"p. 89",timeout:4))
        tap("reader.credits")
        XCTAssertTrue(page.wait(for:\.label,toEqual:"p. 80",timeout:5))
        tap("reader.photo")
        XCTAssertTrue(page.wait(for:\.label,toEqual:"p. 89",timeout:5))
        end.press(forDuration:0.13,thenDragTo:start)
        XCTAssertTrue(page.wait(for:\.label,toEqual:"p. 87",timeout:5))
        tap("reader.close")
        let cover = app.buttons["guide.photo"].firstMatch
        XCTAssertTrue(cover.wait(for:\.isHittable,toEqual:true,timeout:6))
        XCTAssertTrue(cover.label.contains("page 87"))
    }

    private func turnToIndex(_ part:String) -> XCUIElement {
        app.launchEnvironment["LOFFICIEL_GUIDE_DATE"] = "2026-12-26"
        app.launch()
        tap("guide.photo")
        let page = app.staticTexts["reader.page"].firstMatch
        XCTAssertTrue(page.wait(for:\.label,toEqual:"p. 87",timeout:6))
        let control = app.buttons["reader.index."+part].firstMatch
        XCTAssertTrue(control.waitForExistence(timeout:18))
        let start = app.coordinate(withNormalizedOffset:CGVector(dx:0.45,dy:0.71))
        let end = app.coordinate(withNormalizedOffset:CGVector(dx:0.45,dy:0.25))
        for _ in 0..<4 where !control.isHittable || control.frame.maxY > app.frame.height - 98 {
            start.press(forDuration:0.09,thenDragTo:end,withVelocity:.slow,thenHoldForDuration:0.14)
        }
        XCTAssertTrue(control.isHittable)
        XCTAssertLessThan(control.frame.maxY,app.buttons["reader.credits"].firstMatch.frame.minY)
        return control
    }

    func testPortraitPullStepsBackThroughPrintBeforeClosing() {
        let control = turnToIndex("pieces")
        let start = control.frame.midY
        control.tap()
        let page = app.staticTexts["reader.page"].firstMatch
        XCTAssertTrue(page.wait(for:\.label,toEqual:"Index · Pieces",timeout:6))
        let item = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@", "reader.print.pieces.")).firstMatch
        XCTAssertTrue(item.wait(for:\.isHittable,toEqual:true,timeout:6))
        let number = item.identifier.split(separator:".").last!.split(separator:"-").first!
        item.tap()
        XCTAssertTrue(page.wait(for:\.label,toEqual:"p. " + number,timeout:6))
        let down = app.coordinate(withNormalizedOffset:CGVector(dx:0.51,dy:0.25))
        let end = app.coordinate(withNormalizedOffset:CGVector(dx:0.51,dy:0.84))
        down.press(forDuration:0.1,thenDragTo:end,withVelocity:.fast,thenHoldForDuration:0.15)
        XCTAssertTrue(page.wait(for:\.label,toEqual:"Index · Pieces",timeout:5))
        XCTAssertTrue(item.isHittable)
        capture("Portrait pull back to pieces")
        down.press(forDuration:0.1,thenDragTo:end,withVelocity:.fast,thenHoldForDuration:0.15)
        XCTAssertTrue(page.wait(for:\.label,toEqual:"p. 87",timeout:5))
        XCTAssertTrue(control.wait(for:\.isHittable,toEqual:true,timeout:5))
        XCTAssertEqual(control.frame.midY,start,accuracy:2)
        capture("Portrait after returning to the photograph")
    }

    func testWideReaderPullReturnsTheIndexAndKeepsControlsInReach() {
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        let control = turnToIndex("pieces")
        control.tap()
        let page = app.staticTexts["reader.page"].firstMatch
        XCTAssertTrue(page.wait(for:\.label,toEqual:"Index · Pieces",timeout:6))
        let item = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@", "reader.print.pieces.")).firstMatch
        XCTAssertTrue(item.wait(for:\.isHittable,toEqual:true,timeout:6))
        let number = item.identifier.split(separator:".").last!.split(separator:"-").first!
        item.tap()
        XCTAssertTrue(page.wait(for:\.label,toEqual:"p. " + number,timeout:6))
        device.orientation = .landscapeLeft
        let back = app.buttons["reader.back"].firstMatch
        XCTAssertTrue(back.wait(for:\.isHittable,toEqual:true,timeout:4))
        XCTAssertGreaterThan(app.frame.width,app.frame.height)
        let y = back.frame.midY
        let down = app.coordinate(withNormalizedOffset:CGVector(dx:0.31,dy:0.30))
        func pull(to offset:CGFloat) {
            let end = app.coordinate(withNormalizedOffset:CGVector(dx:0.31,dy:offset))
            down.press(forDuration:0.10,thenDragTo:end,withVelocity:.slow,thenHoldForDuration:0.17)
        }
        func assertSettled(_ button:XCUIElement) {
            let atRest = NSPredicate { _,_ in button.exists && abs(button.frame.midY-y) <= 2 }
            let settled = XCTNSPredicateExpectation(predicate:atRest,object:button)
            XCTAssertEqual(XCTWaiter.wait(for:[settled],timeout:2),.completed)
            XCTAssertEqual(button.frame.midY,y,accuracy:2)
        }
        capture("Landscape from an indexed page")
        pull(to:0.43)
        assertSettled(back)
        XCTAssertEqual(page.label,"p. " + number)
        pull(to:0.85)
        XCTAssertTrue(page.wait(for:\.label,toEqual:"Index · Pieces",timeout:5))
        assertSettled(back)
        capture("Landscape pull back to pieces")
        XCTAssertTrue(item.isHittable)
        pull(to:0.85)
        XCTAssertTrue(page.wait(for:\.label,toEqual:"p. 87",timeout:5))
        let close = app.buttons["reader.close"].firstMatch
        let photo = app.buttons["reader.photo"].firstMatch
        XCTAssertTrue(close.isHittable && photo.isHittable && app.frame.contains(photo.frame))
        assertSettled(close)
        capture("Landscape after returning to the photograph")
        tap("reader.close")
        XCTAssertTrue(close.waitForNonExistence(timeout:4))
    }

    func testIssueIndexReturnsToTheExactPrintAndPosition() {
        let control = turnToIndex("pieces")
        let startY = control.frame.midY
        let count = Int(control.label.split(separator:" ").first.map(String.init) ?? "")
        capture("From the photograph to the issue index")
        control.tap()
        let page = app.staticTexts["reader.page"].firstMatch
        XCTAssertTrue(page.wait(for:\.label,toEqual:"Index · Pieces",timeout:6))
        let refs = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@", "reader.print.pieces."))
        XCTAssertTrue(refs.firstMatch.waitForExistence(timeout:6))
        XCTAssertEqual(refs.count,count)
        capture("The issue in print order")
        let last = refs.element(boundBy:refs.count-1)
        for _ in 0..<6 where !last.isHittable { app.swipeUp() }
        XCTAssertTrue(last.isHittable)
        let y = last.frame.midY
        let number = last.identifier.split(separator:".").last!.split(separator:"-").first!
        last.tap()
        XCTAssertTrue(page.wait(for:\.label,toEqual:"p. " + number,timeout:6))
        capture("The indexed page")
        tap("reader.back")
        XCTAssertTrue(page.wait(for:\.label,toEqual:"Index · Pieces",timeout:6))
        XCTAssertTrue(last.wait(for:\.isHittable,toEqual:true,timeout:5))
        XCTAssertEqual(last.frame.midY,y,accuracy:2)
        tap("reader.back")
        XCTAssertTrue(page.wait(for:\.label,toEqual:"p. 87",timeout:6))
        XCTAssertTrue(control.wait(for:\.isHittable,toEqual:true,timeout:5))
        XCTAssertEqual(control.frame.midY,startY,accuracy:2)
        capture("Back to the same photograph and index")
    }

    func testFollowACreditIntoAnotherIssueAndBack() {
        let brands = turnToIndex("brands")
        let originY = brands.frame.midY
        brands.tap()
        let entry = app.buttons["reader.entry.dolce & gabbana"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout:6))
        let start = app.coordinate(withNormalizedOffset:CGVector(dx:0.45,dy:0.72))
        let end = app.coordinate(withNormalizedOffset:CGVector(dx:0.45,dy:0.32))
        for _ in 0..<8 where !entry.isHittable || entry.frame.maxY > app.frame.height - 45 {
            start.press(forDuration:0.08,thenDragTo:end,withVelocity:.slow,thenHoldForDuration:0.12)
        }
        XCTAssertTrue(entry.isHittable)
        let initialY = entry.frame.midY
        entry.tap()
        let feature = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@", "reader.feature.")).firstMatch
        XCTAssertTrue(feature.waitForExistence(timeout:16))
        XCTAssertTrue(feature.identifier.hasSuffix(".40"))
        let issue = app.staticTexts["reader.issue"].firstMatch
        XCTAssertTrue(issue.label.contains("N°10"))
        capture("Dolce and Gabbana in print")
        feature.tap()
        XCTAssertTrue(issue.wait(for:\.label,toEqual:"L'Officiel St Barth · N°8",timeout:6),issue.label)
        let page = app.staticTexts["reader.page"].firstMatch
        XCTAssertTrue(page.wait(for:\.label,toEqual:"pp. 40–41",timeout:6))
        capture("Casa in issue eight")
        tap("reader.back")
        XCTAssertTrue(feature.wait(for:\.isHittable,toEqual:true,timeout:6))
        XCTAssertTrue(issue.label.contains("N°10"))
        tap("reader.back")
        XCTAssertTrue(entry.wait(for:\.isHittable,toEqual:true,timeout:6))
        XCTAssertEqual(entry.frame.midY,initialY,accuracy:2)
        capture("Back in the brand index")
        tap("reader.back")
        XCTAssertTrue(page.wait(for:\.label,toEqual:"p. 87",timeout:6))
        XCTAssertTrue(brands.wait(for:\.isHittable,toEqual:true,timeout:4))
        XCTAssertEqual(brands.frame.midY,originY,accuracy:2)
        capture("Back from issue eight to the photograph")
    }

    func testMagazineMastheadsAndShortAndLongNamesAlign() {
        app.tabBars.buttons["Magazine"].firstMatch.tap()
        let perse = app.buttons["issue.lofficiel-stbarth-02"].firstMatch
        XCTAssertTrue(perse.waitForExistence(timeout:6))
        let magazine = app.tabBars.buttons["Magazine"].firstMatch
        XCTAssertLessThan(perse.frame.maxY,magazine.frame.minY)
        capture("James Perse complete cover")
        let frankie = app.buttons["issue.lofficiel-stbarth-07"].firstMatch
        let moda = app.buttons["issue.lofficiel-stbarth-10"].firstMatch
        let head = app.buttons["All issues"].firstMatch
        XCTAssertTrue(head.waitForExistence(timeout:4))
        // A swipe coasts, and on some screens it carried the row past the top. Drag less than the room a row leaves, then hold.
        let from = app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.7))
        for _ in 0..<16 where !frankie.exists || !moda.exists || max(frankie.frame.maxY,moda.frame.maxY) >= magazine.frame.minY {
            from.press(forDuration:0.05,thenDragTo:from.withOffset(CGVector(dx:0,dy:-180)),withVelocity:.default,thenHoldForDuration:0.2)
        }
        XCTAssertTrue(frankie.isHittable && moda.isHittable)
        XCTAssertGreaterThanOrEqual(frankie.frame.minY,head.frame.maxY)
        XCTAssertLessThan(moda.frame.maxY,magazine.frame.minY)
        XCTAssertTrue(moda.label.contains("Gabriela, Erika & Romeo"))
        XCTAssertEqual(frankie.frame.minY,moda.frame.minY,accuracy:1)
        XCTAssertEqual(frankie.frame.maxY,moda.frame.maxY,accuracy:1)
        XCTAssertEqual(frankie.frame.width,moda.frame.width,accuracy:1)
        capture("Frankie and Alta Moda share a baseline")
        let line = moda.frame.minY
        moda.tap()
        XCTAssertTrue(app.buttons["reader.close"].firstMatch.waitForExistence(timeout:5))
        XCTAssertFalse(app.buttons["reader.credits"].firstMatch.exists)
        tap("reader.close")
        XCTAssertTrue(moda.wait(for:\.isHittable,toEqual:true,timeout:6))
        XCTAssertEqual(moda.frame.minY,line,accuracy:2)
        capture("Back to the same issue row")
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
        let second = app.buttons["guide.row.beefbar@2026-12-15"].firstMatch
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
        XCTAssertFalse(search.frame.intersects(style.frame))
        XCTAssertTrue(style.isHittable && search.isHittable)
        XCTAssertLessThanOrEqual(style.frame.maxX,search.frame.minX)
        XCTAssertEqual(search.frame.midY,style.frame.midY,accuracy:2)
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
        XCTAssertTrue(app.frame.contains(time.frame))
        XCTAssertTrue(ask.isHittable && app.frame.contains(ask.frame))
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

    func testSharedPageKeepsItsOwnScan() {
        tap("Search the island")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout:4))
        field.tap()
        field.typeText("Hermes")
        XCTAssertTrue(app.buttons["archive.filter"].firstMatch.waitForExistence(timeout:17))
        tap("Riviera")
        let why = app.buttons["archive.why.lofficiel-riviera-02.38"].firstMatch
        for _ in 0..<7 where !why.isHittable {
            app.coordinate(withNormalizedOffset:CGVector(dx:0.54,dy:0.54))
                .press(forDuration:0.04,thenDragTo:app.coordinate(withNormalizedOffset:CGVector(dx:0.54,dy:0.2)),
                       withVelocity:.slow,thenHoldForDuration:0.08)
        }
        XCTAssertTrue(why.isHittable)
        why.tap()
        XCTAssertTrue(app.buttons["archive.read.lofficiel-riviera-02.38"].firstMatch.waitForExistence(timeout:4))
        tap("archive.copies")
        capture("Covers with a shared interior")
        tap("archive.copy.lofficiel-riviera-03")
        let read = "archive.read.lofficiel-riviera-03.38"
        XCTAssertTrue(app.buttons[read].firstMatch.waitForExistence(timeout:4))
        XCTAssertFalse(app.buttons["archive.read.lofficiel-riviera-02.38"].firstMatch.exists)
        capture("Evidence in the second file")
        tap(read)
        XCTAssertTrue(app.staticTexts["p. 38"].firstMatch.waitForExistence(timeout:6))
        capture("Read the selected copy")
        tap("reader.close")
    }

    func testMissingCaptionScan() {
        tap("Search the island")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout:4))
        field.tap()
        field.typeText("Hermes")
        XCTAssertTrue(app.buttons["archive.filter"].firstMatch.waitForExistence(timeout:17))
        tap("Riviera")
        let why = app.buttons["archive.why.lofficiel-riviera-02.62"].firstMatch
        for _ in 0..<7 where !why.isHittable {
            app.coordinate(withNormalizedOffset:CGVector(dx:0.54,dy:0.54))
                .press(forDuration:0.04,thenDragTo:app.coordinate(withNormalizedOffset:CGVector(dx:0.54,dy:0.2)),
                       withVelocity:.slow,thenHoldForDuration:0.08)
        }
        XCTAssertTrue(why.isHittable)
        why.tap()
        let text = app.staticTexts["archive.excerpt"].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout:5))
        XCTAssertTrue(text.label.contains("Boucles d’oreilles HERMÈS"))
        capture("Reviewed caption outside archive text")
        tap("scan.check")
        let machine = app.staticTexts["scan.text"].firstMatch
        XCTAssertTrue(machine.waitForExistence(timeout:20))
        XCTAssertTrue(machine.label.localizedStandardContains("Hermes"))
        app.swipeUp()
        capture("Automatic text on the same scan")
        tap("Done")
        tap("archive.page.lofficiel-riviera-02.62")
        XCTAssertTrue(app.staticTexts["p. 62"].firstMatch.waitForExistence(timeout:6))
        tap("reader.close")
    }

    func testSharedNameKeepsContext() {
        tap("Search the island")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout:4))
        field.tap()
        field.typeText("Chloe\n")   // The keyboard closes, as it does for a guest who reads the results.
        let menu = app.buttons["archive.filter"].firstMatch
        XCTAssertTrue(menu.wait(for:\.isHittable,toEqual:true,timeout:17))
        menu.tap()
        capture("Separate meanings")
        tap("archive.filter.Other name")
        let name = app.buttons["archive.why.lofficiel-riviera-13.140"].firstMatch
        for _ in 0..<4 where !(name.exists && name.isHittable) { app.swipeUp(velocity:.slow) }
        XCTAssertTrue(name.waitForExistence(timeout:6))
        name.tap()
        let text = app.staticTexts["archive.excerpt"].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout:5))
        XCTAssertTrue(text.label.contains("Genevaux"))
        capture("A person in the article")
        tap("Done")
        for _ in 0..<4 where !(menu.exists && menu.isHittable) { app.swipeDown(velocity:.slow) }
        menu.tap()
        tap("archive.filter.Product")
        let bag = app.buttons["archive.why.lofficiel-stbarth-22.98"].firstMatch
        for _ in 0..<4 where !(bag.exists && bag.isHittable) { app.swipeUp(velocity:.slow) }
        XCTAssertTrue(bag.waitForExistence(timeout:6))
        bag.tap()
        XCTAssertTrue(text.waitForExistence(timeout:5))
        XCTAssertTrue(text.label.contains("Sac en cuir"))
        capture("A leather bag in the credit")
        tap("Done")
        tap("archive.page.lofficiel-stbarth-22.98")
        XCTAssertTrue(app.staticTexts["p. 98"].firstMatch.waitForExistence(timeout:6))
        capture("The original product page")
        tap("reader.close")
        XCTAssertEqual(field.value as? String,"Chloe")
    }

    /// The app has no account, so nothing in it asks a guest to sign in, and no staff screen is a tap away.
    func testGuestAccessToPrint() {
        tap("Search the island")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout:4))
        field.tap()
        field.typeText("Hermes")
        XCTAssertTrue(app.staticTexts["archive.count"].firstMatch.waitForExistence(timeout:5))
        app.swipeUp()
        capture("Guest can read print")
        let staff = NSPredicate(format:"label IN {'Sign in','Account','Brand research','House key','Island data & availability'}")
        XCTAssertFalse(app.descendants(matching:.any).matching(staff).firstMatch.exists)
        app.terminate()
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "plans"
        app.launch()
        XCTAssertTrue(app.descendants(matching:.any)["plans.consult"].firstMatch.waitForExistence(timeout:12))
        app.swipeUp()
        capture("Plans without staff screens")
        XCTAssertFalse(app.descendants(matching:.any).matching(staff).firstMatch.exists)
    }

    func testPrintIndexDuringRefresh() {
        app.terminate()
        app.launchEnvironment["LOFFICIEL_DEBUG_OFFLINE"] = "1"
        app.launch()
        tap("Search the island")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout:4))
        field.tap()
        field.typeText("Hermes")
        let count = app.staticTexts["archive.count"].firstMatch
        XCTAssertTrue(count.waitForExistence(timeout:4))
        XCTAssertTrue(count.label.contains("44 pages"))
        XCTAssertTrue(app.staticTexts["archive.saved"].firstMatch.waitForExistence(timeout:3))
        XCTAssertTrue(app.buttons["Try again"].firstMatch.waitForExistence(timeout:4))
        capture("Brand results")
        tap("Riviera")
        XCTAssertTrue(count.label.contains("17 pages"))
        // Hermès also matches a shop, so the pages start lower, by the keyboard.
        app.coordinate(withNormalizedOffset:CGVector(dx:0.54,dy:0.54))
            .press(forDuration:0.04,thenDragTo:app.coordinate(withNormalizedOffset:CGVector(dx:0.54,dy:0.42)),
                   withVelocity:.slow,thenHoldForDuration:0.08)
        let first = app.buttons["archive.page.lofficiel-riviera-01.73"].firstMatch
        XCTAssertTrue(first.wait(for:\.isHittable,toEqual:true,timeout:6))
        first.tap()
        XCTAssertTrue(app.staticTexts["p. 73"].firstMatch.waitForExistence(timeout:5))
        tap("reader.close")
        XCTAssertEqual(field.value as? String,"Hermes")
        tap("St Barth")
        XCTAssertTrue(count.label.contains("27 pages"))
        capture("St Barth results")
    }

    func testSearchInsidePrint() {
        tap("Search the island")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout:4))
        field.tap()
        field.typeText("Hermes")
        let count = app.staticTexts["archive.count"].firstMatch
        XCTAssertTrue(count.waitForExistence(timeout:15))
        capture("Hermes in print")
        tap("Riviera")
        let first = app.buttons["archive.page.lofficiel-riviera-01.73"].firstMatch
        XCTAssertTrue(first.wait(for:\.isHittable,toEqual:true,timeout:6))
        first.tap()
        XCTAssertTrue(app.staticTexts["p. 73"].firstMatch.waitForExistence(timeout:5))
        tap("reader.close")
        XCTAssertEqual(field.value as? String,"Hermes")
        tap("St Barth")
        let dress = app.buttons["archive.page.lofficiel-stbarth-27.96"].firstMatch
        // The default application swipe starts inside the keyboard on
        // compact phones. Drag from the results, as a reader would.
        for _ in 0..<8 where !dress.isHittable {
            app.coordinate(withNormalizedOffset:CGVector(dx:0.54,dy:0.54))
                .press(forDuration:0.04,thenDragTo:app.coordinate(withNormalizedOffset:CGVector(dx:0.54,dy:0.2)),
                       withVelocity:.slow,thenHoldForDuration:0.08)
        }
        XCTAssertTrue(dress.isHittable)
        capture("St Barth citations")
        dress.tap()
        XCTAssertTrue(app.staticTexts["p. 96"].firstMatch.waitForExistence(timeout:5))
        capture("The printed page")
        let page = app.staticTexts["reader.page"].firstMatch
        XCTAssertEqual(page.label,"p. 96")
        app.coordinate(withNormalizedOffset:CGVector(dx:0.44,dy:0.38)).press(forDuration:0.6)
        let clothing = app.buttons["look.piece.dress"].firstMatch
        XCTAssertTrue(clothing.waitForExistence(timeout:10))
        capture("The complete look")
        clothing.tap()
        let runway = app.staticTexts["piece.runway"].firstMatch
        XCTAssertTrue(runway.waitForExistence(timeout:6))
        XCTAssertTrue(runway.label.contains("Look 22"))
        XCTAssertTrue(app.staticTexts["piece.credit"].firstMatch.label.contains("Robe en soie"))
        capture("Dress and runway")
        tap("piece.brand")
        tap("reader.brand.search")
        XCTAssertTrue(app.staticTexts["archive.count"].firstMatch.waitForExistence(timeout:12))
        tap("Done")
        tap("reader.back")
        XCTAssertTrue(app.staticTexts["piece.runway"].firstMatch.waitForExistence(timeout:5))
        tap("reader.back")
        XCTAssertTrue(app.staticTexts["p. 96"].firstMatch.waitForExistence(timeout:5))
        tap("reader.close")
        XCTAssertEqual(field.value as? String,"Hermes")
    }

    func testFacingPageDress() {
        app.terminate()
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "reader_issue"
        app.launchEnvironment["LOFFICIEL_DEBUG_SLUG"] = "lofficiel-stbarth-01"
        app.launchEnvironment["LOFFICIEL_DEBUG_PAGE"] = "115"
        app.launch()
        XCTAssertTrue(app.staticTexts["reader.page"].firstMatch.waitForExistence(timeout:10))
        let page = app.staticTexts["reader.page"].firstMatch
        XCTAssertEqual(page.label,"pp. 114–115")
        app.coordinate(withNormalizedOffset:CGVector(dx:0.75,dy:0.26)).press(forDuration:0.65)
        let dress = app.buttons["look.piece.rebellion frayed mini dress"].firstMatch
        XCTAssertTrue(dress.waitForExistence(timeout:8))
        capture("Facing credit on the photograph")
        dress.tap()
        XCTAssertTrue(app.staticTexts["piece.runway"].firstMatch.waitForExistence(timeout:5))
        XCTAssertTrue(app.staticTexts["piece.runway"].firstMatch.label.contains("Look 27"))
        XCTAssertTrue(app.buttons["reader.piece.page"].firstMatch.label.contains("114"))
        XCTAssertTrue(app.buttons["piece.photograph"].firstMatch.label.contains("115"))
        XCTAssertTrue(app.descendants(matching:.any)["piece.appearance"].firstMatch.exists)
        capture("Named dress and other wear")
        tap("reader.piece.page")
        XCTAssertTrue(app.staticTexts["p. 114"].firstMatch.waitForExistence(timeout:4))
    }

    func testNecklaceDressAndBootsOnOnePhotograph() {
        app.terminate()
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "reader_issue"
        app.launchEnvironment["LOFFICIEL_DEBUG_SLUG"] = "lofficiel-riviera-07"
        app.launchEnvironment["LOFFICIEL_DEBUG_PAGE"] = "131"
        app.launch()
        for (x,y,item) in [(0.51,0.235,"necklace"),(0.54,0.65,"dress"),(0.69,0.95,"shoes")] {
            // The first press descends from the spread to a single page.
            let surface = item == "necklace" ? "print.spread.131" : "print.image.131"
            let leaf = app.descendants(matching:.any)[surface].firstMatch
            XCTAssertTrue(leaf.waitForExistence(timeout:12))
            leaf.coordinate(withNormalizedOffset:CGVector(dx:x,dy:y)).press(forDuration:0.65)
            let first = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'look.piece.'")).firstMatch
            XCTAssertTrue(first.wait(for:\.isHittable,toEqual:true,timeout:10))
            XCTAssertEqual(first.identifier,"look.piece." + item)
            XCTAssertFalse(app.buttons["look.piece.black dress"].firstMatch.exists)
            XCTAssertFalse(app.buttons["look.piece.boots"].firstMatch.exists)
            capture("Selected " + item)
            if item == "necklace" {
                first.tap()
                let source = app.staticTexts["piece.pageText"].firstMatch
                XCTAssertTrue(source.waitForExistence(timeout:5))
                XCTAssertTrue(source.label.contains("CHOPARD"))
                capture("Necklace and original caption")
                tap("reader.back")
            } else {
                tap("Close look")
            }
        }
    }

    func testShoeCreditAcrossPublications() {
        app.terminate()
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "reader_issue"
        app.launchEnvironment["LOFFICIEL_DEBUG_SLUG"] = "lofficiel-riviera-07"
        app.launchEnvironment["LOFFICIEL_DEBUG_PAGE"] = "119"
        app.launch()
        let leaf = app.descendants(matching:.any)["print.spread.119"].firstMatch
        XCTAssertTrue(leaf.waitForExistence(timeout:12))
        capture("Two people in Riviera")
        leaf.coordinate(withNormalizedOffset:CGVector(dx:0.73,dy:0.81)).press(forDuration:0.65)
        let shoes = app.buttons["look.piece.shoes"].firstMatch
        XCTAssertTrue(shoes.wait(for:\.isHittable,toEqual:true,timeout:10))
        capture("Shoes near the press")
        shoes.tap()
        let related = app.buttons["piece.other.lofficiel-stbarth-21.92"].firstMatch
        XCTAssertTrue(related.waitForExistence(timeout:12))
        for _ in 0..<3 where !related.isHittable { app.swipeUp(velocity:.slow) }
        XCTAssertTrue(related.isHittable)
        capture("Same credit in St Barth")
        related.tap()
        XCTAssertTrue(app.staticTexts["p. 92"].firstMatch.waitForExistence(timeout:5))
        tap("reader.back")
        XCTAssertTrue(app.staticTexts["piece.credit"].firstMatch.waitForExistence(timeout:5))
        XCTAssertTrue(app.staticTexts["piece.credit"].firstMatch.label.contains("Sandales en cuir"))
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
        XCTAssertTrue(search.waitForExistence(timeout:4))
        XCTAssertEqual(search.value as? String,"Peggy")
        capture("Back to search")
        let leave = app.navigationBars.buttons["BackButton"].firstMatch
        if !leave.wait(for:\.isHittable,toEqual:true,timeout:2) {
            tap("Close")
        }
        self.navigateBack()
        XCTAssertTrue(app.tabBars.buttons["Plans"].firstMatch.wait(for:\.isHittable,toEqual:true,timeout:4))
        app.tabBars.buttons["Plans"].firstMatch.tap()
        XCTAssertTrue(saved.waitForExistence(timeout:5))
        XCTAssertTrue(saved.label.contains("Remove from plans"))
        capture("Peggy in plans")
    }

    func testSwipeBackToSearch() {
        tap("Search the island")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 12))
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

    func testReadingRoomReturnsToSameCover() {
        app.tabBars.buttons["Magazine"].firstMatch.tap()
        tap("issue.lofficiel-stbarth-02")
        XCTAssertTrue(app.buttons["reader.close"].firstMatch.waitForExistence(timeout:5))
        capture("Reading room")
        tap("reader.close")
        XCTAssertTrue(app.buttons["issue.lofficiel-stbarth-02"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["reader.close"].firstMatch.waitForNonExistence(timeout: 4))
    }
}

/// Normal guest navigation, with real directory rows. No deep links and no submissions.
final class ModelProofTests: XCTestCase {
    let app = XCUIApplication()
    override func setUp() {
        continueAfterFailure = false
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-mapYachts", "YES"]
        app.launch()
        let map = app.tabBars.buttons["Map"].firstMatch
        XCTAssertTrue(map.wait(for: \.isHittable, toEqual: true, timeout: 15))
        map.tap()
    }

    private func shot(_ name: String) {
        let photo = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        photo.name = name
        photo.lifetime = .keepAlways
        add(photo)
    }

    private func spin(_ model: XCUIElement, name: String) {
        XCTAssertTrue(model.waitForExistence(timeout: 60), "Expected an interactive exterior")
        XCTAssertTrue(model.label.localizedCaseInsensitiveContains(name), model.label)
        Thread.sleep(forTimeInterval: 1.0)
        shot(name + " exterior")
        let start = model.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.5))
        let end = model.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.5))
        start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.25)
        Thread.sleep(forTimeInterval: 0.45)
        shot(name + " turned")
    }

    // One villa a test: the three in one took 265 seconds on GitHub, and a test there has 240.
    func testAVillaFromTheMapAndItsNights() { villaFromMap("Nirvana", "sbh-lurin-nirvana", nights: true) }
    func testASecondVillaFromTheMap() { villaFromMap("Wine Note", "sbh-saint-jean-winenote") }
    func testAVillaShownOnTheMap() { villaFromMap("Tichka", "sbh-flamands-tichka", onMap: true) }

    private func villaFromMap(_ name: String, _ id: String, nights: Bool = false, onMap: Bool = false) {
        let directory = app.buttons["map.villas3D"].firstMatch
        XCTAssertTrue(directory.wait(for: \.isHittable, toEqual: true, timeout: 24))
        shot("Map entries")
        directory.tap()
        let row = app.buttons["villa3D." + id].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        if !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.isHittable)
        if nights { shot("Villas in 3D") }
        row.tap()
        let model = app.descendants(matching: .any)["villa.model"].firstMatch
        spin(model, name: name)
        app.buttons["villa.model.above"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 0.4)
        shot(name + " overhead")
        let top = model.frame.minY
        let down = model.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.84))
        let up = model.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.17))
        down.press(forDuration: 0.08, thenDragTo: up, withVelocity: .slow, thenHoldForDuration: 0.4)
        XCTAssertTrue(!model.exists || model.frame.minY < top)
        XCTAssertTrue(app.descendants(matching: .any)["dossier.nights"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(app.descendants(matching: .any)["dossier.rates"].firstMatch.waitForExistence(timeout: 12))
        XCTAssertFalse(app.staticTexts["BOOKING HISTORY"].exists)
        shot(name + " calendar")
        if nights {
            let dates = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'night.'"))
            let first = dates.firstMatch
            XCTAssertTrue(first.wait(for: \.isHittable, toEqual: true, timeout: 6))
            let original = first.identifier
            XCTAssertTrue(app.buttons["Later nights"].isHittable)
            app.buttons["Later nights"].tap()
            XCTAssertTrue(app.buttons[original].waitForNonExistence(timeout: 5))
            let later = dates.element(boundBy: 1)
            XCTAssertTrue(later.wait(for: \.isHittable, toEqual: true, timeout: 6))
            let arrival = String(later.identifier.dropFirst("night.".count))
            // The page writes 2027-01-15 as Fri 15 Jan.
            let read = DateFormatter(), written = DateFormatter()
            for f in [read, written] { f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC") }
            read.dateFormat = "yyyy-MM-dd"; written.dateFormat = "EEE d MMM"
            let night = read.date(from: arrival).map(written.string) ?? arrival
            later.tap()
            let source = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'calendar' AND label CONTAINS[c] 'this night'")).firstMatch
            XCTAssertTrue(source.waitForExistence(timeout: 8))
            shot("Calendar coverage")
            app.buttons["Close"].firstMatch.tap()
            XCTAssertTrue(source.waitForNonExistence(timeout: 6))
            let ratesTitle = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH[c] 'price a night' AND label CONTAINS[c] %@", night)).firstMatch
            XCTAssertTrue(ratesTitle.waitForExistence(timeout: 6))
            XCTAssertTrue(app.buttons["Earlier nights"].isHittable)
            app.buttons["Earlier nights"].tap()
            XCTAssertTrue(app.buttons[original].waitForExistence(timeout: 5))
        }
        if onMap {
            let show = app.buttons["Show on map"].firstMatch
            XCTAssertTrue(show.wait(for: \.isHittable, toEqual: true, timeout: 10))
            show.tap()
            let marker = app.buttons["map.modelVilla"].firstMatch
            XCTAssertTrue(marker.waitForExistence(timeout: 10))
            XCTAssertTrue(marker.label.contains(name))
            XCTAssertTrue(marker.label.localizedCaseInsensitiveContains("approximate"))
            shot("Villa location")
        } else {
            app.buttons["dossier.close"].firstMatch.tap()
            XCTAssertTrue(model.waitForNonExistence(timeout: 6))
        }
    }

    func testPastYachtHasAModelAndNoMapButton() throws {
        let yachts = app.buttons["map.yachts"].firstMatch
        XCTAssertTrue(yachts.wait(for: \.isHittable, toEqual: true, timeout: 25))
        yachts.tap()
        let past = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Past ·'")).firstMatch
        XCTAssertTrue(past.wait(for: \.isHittable, toEqual: true, timeout: 18))
        past.tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Past visit ·'")).firstMatch
        XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 10))
        let name = row.label.components(separatedBy: "3D").first!.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        XCTAssertFalse(name.isEmpty)
        shot("Past visits in 3D")
        row.tap()
        XCTAssertTrue(app.staticTexts["vessel.pastVisit"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["vessel.map"].exists)
        spin(app.descendants(matching: .any)["vessel.model"].firstMatch, name: name)
    }

    func testOnlyPastVisitsStillHasTheArchive() throws {
        app.terminate()
        app.launchEnvironment["LOFFICIEL_GUIDE_TEST"] = "1"
        app.launchEnvironment["LOFFICIEL_TEST_NO_OPEN_VISITS"] = "1"
        app.launch()
        app.tabBars.buttons["Map"].firstMatch.tap()
        let reports = app.buttons["map.yachts"].firstMatch
        XCTAssertTrue(reports.wait(for: \.isHittable, toEqual: true, timeout: 25))
        XCTAssertTrue(reports.label.contains("See past visits"), reports.label)
        XCTAssertFalse(app.buttons["map.vessel"].exists)
        reports.tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Past visit ·'")).firstMatch
        XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 20))
        XCTAssertFalse(app.buttons["yachts.models"].exists)
        shot("Only past yacht visits")
        row.tap()
        XCTAssertTrue(app.staticTexts["vessel.pastVisit"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["vessel.map"].exists)
    }

    func testYachtFilterAndModel() throws {
        let yachts = app.buttons["map.yachts"].firstMatch
        XCTAssertTrue(yachts.wait(for: \.isHittable, toEqual: true, timeout: 25))
        XCTAssertTrue(yachts.label.contains("Last signal · "), yachts.label)
        shot("Dated yacht positions")
        yachts.tap()
        XCTAssertTrue(app.navigationBars["Last reported positions"].firstMatch.waitForExistence(timeout: 8))
        let filter = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '3D only'")).firstMatch
        XCTAssertTrue(filter.wait(for: \.isHittable, toEqual: true, timeout: 7))
        filter.tap()
        let rows = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] '3D' AND NOT label BEGINSWITH '3D only' AND NOT identifier BEGINSWITH 'map.'"))
        let row = rows.firstMatch
        XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 8))
        let name = row.label.components(separatedBy: "3D").first!.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        XCTAssertFalse(name.isEmpty)
        XCTAssertTrue(row.label.contains("Last signal · ") || row.label.contains("Position · "), row.label)
        shot("3D yachts")
        row.tap()
        let signal = app.descendants(matching: .any)["vessel.signal"].firstMatch
        XCTAssertTrue(signal.waitForExistence(timeout: 8))
        XCTAssertTrue(signal.label.contains("may have moved"), signal.label)
        spin(app.descendants(matching: .any)["vessel.model"].firstMatch, name: name)
    }
}
