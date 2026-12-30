// ExploreBrowseGridTests.swift — Browse's pinch ladder: how many cards across a screen offers, how one pinch
// steps, and which card a pinch started on.

import XCTest
@testable import NukeCapture

final class ExploreBrowseGridTests: XCTestCase {
    private let floor = ExploreBrowseFloor.builtIn   // 2.86 pt per card mm: a card 180 pt wide

    func testImpressionsRequireHalfAVisibleCardAtTheCurrentDensity() {
        let anchors = ExploreBrowseAnchors()
        anchors.frames = [
            "half": (2, CGRect(x: 0, y: -50, width: 40, height: 100)),
            "less": (2, CGRect(x: 40, y: 51, width: 40, height: 100)),
            "off": (2, CGRect(x: 0, y: 110, width: 40, height: 100)),
            "prior": (1, CGRect(x: 0, y: 0, width: 40, height: 100))
        ]
        XCTAssertTrue(anchors.visibleCards(columns: 2).isEmpty)
        anchors.viewport = CGRect(x: 0, y: 0, width: 80, height: 100)
        XCTAssertEqual(anchors.visibleCards(columns: 2), ["half"])
        anchors.viewport.origin.y = 100
        XCTAssertEqual(anchors.visibleCards(columns: 2), ["less", "off"])
    }

    func testAFixtureRunStartsOneAcrossAndAnOrdinaryLaunchKeepsTheChoice() throws {
        let suite = "ExploreBrowseGridTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(2, forKey: ExploreBrowseDensity.key)
        ExploreBrowseDensity.startFixtureRunOneAcross(fixtureRun: false, defaults: defaults)
        XCTAssertEqual(defaults.integer(forKey: ExploreBrowseDensity.key), 2)
        ExploreBrowseDensity.startFixtureRunOneAcross(fixtureRun: true, defaults: defaults)
        XCTAssertNil(defaults.persistentDomain(forName: suite)?[ExploreBrowseDensity.key])
    }

    func testCellWidthSharesTheScreenLessItsGaps() {
        // iPhone 17 Pro upright, 402 pt: two across leaves three 8 pt gaps.
        XCTAssertEqual(ExploreBrowseDensity.cellWidth(width: 402, columns: 2), 189, accuracy: 0.01)
        XCTAssertEqual(ExploreBrowseDensity.cellWidth(width: 402, columns: 1), 386, accuracy: 0.01)
        XCTAssertEqual(ExploreBrowseDensity.cellWidth(width: 0, columns: 3), 0)
    }

    func testAPhoneOffersTwoAcross() {
        // 402 pt: two across is 189 pt (3.0 pt/mm); three across would be 123 pt (1.96), under the floor.
        XCTAssertEqual(ExploreBrowseDensity.maxColumns(width: 402, floor: floor), 2)
        XCTAssertEqual(ExploreBrowseDensity.maxColumns(width: 440, floor: floor), 2)
    }

    func testANarrowPhoneStillOffersTwo() {
        // 375 pt: two across is 175.5 pt, 3% under the floor; the pinch still steps.
        XCTAssertEqual(ExploreBrowseDensity.maxColumns(width: 375, floor: floor), 2)
        XCTAssertEqual(ExploreBrowseDensity.maxColumns(width: 0, floor: floor), 2)
    }

    func testWiderScreensOfferMore() {
        // The Duo open (669 pt) holds three; an iPad upright (834 pt) four; every cell stays at the floor or above.
        XCTAssertEqual(ExploreBrowseDensity.maxColumns(width: 669, floor: floor), 3)
        XCTAssertEqual(ExploreBrowseDensity.maxColumns(width: 834, floor: floor), 4)
        for width in [669.0, 834.0, 1024.0, 1366.0] {
            let n = ExploreBrowseDensity.maxColumns(width: width, floor: floor)
            XCTAssertGreaterThanOrEqual(ExploreBrowseDensity.cellWidth(width: width, columns: n) / ExploreBrowseDensity.cardMM, floor)
            XCTAssertLessThan(ExploreBrowseDensity.cellWidth(width: width, columns: n + 1) / ExploreBrowseDensity.cardMM, floor)
        }
    }

    func testALowerProvenFloorOpensThreeAcrossOnAPhone() {
        // When a step is proven at 1.9 pt/mm (a 120 pt card), the same phone offers three with no app change.
        XCTAssertEqual(ExploreBrowseDensity.maxColumns(width: 402, floor: 1.9), 3)
    }

    func testStoredChoiceIsHeldInsideWhatTheScreenOffers() {
        XCTAssertEqual(ExploreBrowseDensity.columns(stored: 4, width: 402, floor: floor), 2)
        XCTAssertEqual(ExploreBrowseDensity.columns(stored: 0, width: 402, floor: floor), 1)
        XCTAssertEqual(ExploreBrowseDensity.columns(stored: 3, width: 834, floor: floor), 3)
    }

    func testOnePinchMovesOneStep() {
        XCTAssertEqual(ExploreBrowseDensity.step(from: 1, magnification: 0.7, max: 3), 2)
        XCTAssertEqual(ExploreBrowseDensity.step(from: 2, magnification: 0.3, max: 3), 3)
        XCTAssertEqual(ExploreBrowseDensity.step(from: 3, magnification: 0.5, max: 3), 3)   // already at the most
        XCTAssertEqual(ExploreBrowseDensity.step(from: 3, magnification: 1.4, max: 3), 2)
        XCTAssertEqual(ExploreBrowseDensity.step(from: 1, magnification: 2.0, max: 3), 1)   // one across is the least
        XCTAssertEqual(ExploreBrowseDensity.step(from: 2, magnification: 1.1, max: 3), 2)   // too small to mean it
        XCTAssertEqual(ExploreBrowseDensity.step(from: 2, magnification: 0.9, max: 3), 2)
    }

    func testTheBarButtonWalksTheLadderAndWraps() {
        XCTAssertEqual(ExploreBrowseDensity.next(after: 1, max: 2), 2)
        XCTAssertEqual(ExploreBrowseDensity.next(after: 2, max: 2), 1)
        XCTAssertEqual(ExploreBrowseDensity.next(after: 2, max: 3), 3)
    }

    func testFloorIsTheLeastProvenSize() {
        XCTAssertEqual(ExploreBrowseFloor.floor(of: [nil, 2.86, 3.6]), 2.86)
        XCTAssertEqual(ExploreBrowseFloor.floor(of: [1.9, 2.86]), 1.9)
        XCTAssertNil(ExploreBrowseFloor.floor(of: [nil, nil]))
        XCTAssertNil(ExploreBrowseFloor.floor(of: [0]))
        XCTAssertNil(ExploreBrowseFloor.floor(of: []))
    }

    func testAPinchNamesTheCardItStartedOn() {
        let frames: [String: CGRect] = [
            "a": CGRect(x: 8, y: 0, width: 189, height: 264),
            "b": CGRect(x: 205, y: 0, width: 189, height: 264),
            "c": CGRect(x: 8, y: 272, width: 189, height: 264),
        ]
        XCTAssertEqual(ExploreBrowseAnchors.card(at: CGPoint(x: 300, y: 100), in: frames), "b")
        // In the gap between cards: the nearest centre.
        XCTAssertEqual(ExploreBrowseAnchors.card(at: CGPoint(x: 100, y: 268.5), in: ["a": frames["a"]!, "b": frames["b"]!]), "a")
        XCTAssertEqual(ExploreBrowseAnchors.card(at: CGPoint(x: 100, y: 400), in: frames), "c")
        XCTAssertNil(ExploreBrowseAnchors.card(at: .zero, in: [:]))
    }

    /// Two across, scrolled 1,000 pt: the content's origin is above the screen.
    private func squeezedAnchors() -> ExploreBrowseAnchors {
        let anchors = ExploreBrowseAnchors()
        anchors.viewport = CGRect(x: 0, y: 0, width: 402, height: 874)
        anchors.origin = CGPoint(x: 0, y: -1000)
        anchors.frames = [
            "a": (2, CGRect(x: 8, y: 60, width: 189, height: 264)),
            "b": (2, CGRect(x: 205, y: 60, width: 189, height: 264)),
            "c": (2, CGRect(x: 8, y: 332, width: 189, height: 264)),
            "d": (2, CGRect(x: 205, y: 332, width: 189, height: 264)),
            // A pager card's frame, where "d" is now: another layout's.
            "old": (1, CGRect(x: 41, y: 300, width: 320, height: 447)),
            // A cell that scrolled away keeps its last frame, off the screen.
            "gone": (2, CGRect(x: 205, y: -400, width: 189, height: 264)),
        ]
        return anchors
    }

    func testAChangeOfColumnsKeepsThePinchedCardElseTheMiddleOne() {
        let ids = ["gone", "a", "b", "c", "d"]
        // A pinch at content (300, 1400) is screen (300, 400): card "d", not the old pager card.
        XCTAssertEqual(squeezedAnchors().card(pinch: CGPoint(x: 300, y: 1400), columns: 2), "d")
        XCTAssertEqual(squeezedAnchors().jump(from: 2, to: 1, pinch: CGPoint(x: 300, y: 1400), ids: ids)?.target, "d")
        // The bar button has no pinch: the card nearest the middle of the screen; in the gap between c and d,
        // the leading one.
        XCTAssertEqual(squeezedAnchors().card(pinch: nil, columns: 2), "c")
        // Squeezing to three across asks for the row that holds the card.
        XCTAssertEqual(squeezedAnchors().jump(from: 2, to: 3, ids: ids)?.target, ExploreBrowseDensity.rowID("c"))
        // No frame known: the top of the feed.
        XCTAssertEqual(ExploreBrowseAnchors().jump(from: 1, to: 2, ids: ids)?.card, "gone")
        XCTAssertNil(ExploreBrowseAnchors().jump(from: 1, to: 2, ids: []))
    }

    func testTheBarButtonKeepsTheTopWhileTheFirstCardIsOnTheScreen() {
        // "a" is the feed's first card and on the screen: the button keeps it, though "c" is nearer the middle.
        XCTAssertEqual(squeezedAnchors().jump(from: 2, to: 1, ids: ["a", "b", "c", "d"])?.card, "a")
        // A pinch still keeps the card under the fingers.
        XCTAssertEqual(squeezedAnchors().jump(from: 2, to: 1, pinch: CGPoint(x: 300, y: 1400), ids: ["a", "b", "c", "d"])?.card, "d")
        // The first card scrolled away: the middle one.
        XCTAssertEqual(squeezedAnchors().jump(from: 2, to: 1, ids: ["gone", "a", "b", "c", "d"])?.card, "c")
    }

    func testAChangeOfColumnsForgetsTheFramesOfTheLayoutItLeaves() {
        let anchors = squeezedAnchors()
        _ = anchors.jump(from: 2, to: 1, ids: ["a", "b", "c", "d"])
        // Those cells are torn down on the screen; kept, their frames would answer the next pinch.
        XCTAssertTrue(anchors.frames.isEmpty)
    }

    func testAJumpHasLandedWhenItsCardIsInTheMiddleHalfOfTheScreen() {
        let anchors = ExploreBrowseAnchors()
        anchors.viewport = CGRect(x: 0, y: 0, width: 402, height: 874)
        anchors.frames = ["a": (1, CGRect(x: 41, y: 213, width: 320, height: 447)),
                          "b": (1, CGRect(x: 41, y: -402, width: 320, height: 447)),
                          "c": (2, CGRect(x: 8, y: 305, width: 189, height: 264))]
        XCTAssertTrue(anchors.landed("a", columns: 1))
        // 615 pt above the middle: the miss measured on the phone-sized simulator.
        XCTAssertFalse(anchors.landed("b", columns: 1))
        // A frame from the layout before the change says nothing about this one.
        XCTAssertFalse(anchors.landed("c", columns: 1))
        XCTAssertFalse(anchors.landed("zz", columns: 1))
        XCTAssertFalse(ExploreBrowseAnchors.landed(CGRect(x: 0, y: 0, width: 10, height: 10), in: .zero))
    }

    func testTheFeedIsCutIntoRows() {
        XCTAssertEqual(ExploreBrowseDensity.rows(count: 5, columns: 2), [0..<2, 2..<4, 4..<5])
        XCTAssertEqual(ExploreBrowseDensity.rows(count: 6, columns: 3), [0..<3, 3..<6])
        XCTAssertEqual(ExploreBrowseDensity.rows(count: 0, columns: 2), [])
        XCTAssertEqual(ExploreBrowseDensity.rows(count: 2, columns: 0), [0..<1, 1..<2])
        // A card that opens a cabinet starts a row, so its plate can run the grid's width above it.
        XCTAssertEqual(ExploreBrowseDensity.rows(count: 6, columns: 2, breaks: [0, 3]), [0..<2, 2..<3, 3..<5, 5..<6])
        XCTAssertEqual(ExploreBrowseDensity.rows(count: 5, columns: 3, breaks: [1]), [0..<1, 1..<4, 4..<5])
    }

    func testAJumpAsksForTheCardOrItsRow() {
        let ids = ["a", "b", "c", "d", "e"]
        // One across the scroll is sent to the card; in the grid, to the row that holds it.
        XCTAssertEqual(ExploreBrowseDensity.scrollTarget(card: "d", ids: ids, columns: 1), "d")
        XCTAssertEqual(ExploreBrowseDensity.scrollTarget(card: "d", ids: ids, columns: 2), ExploreBrowseDensity.rowID("c"))
        XCTAssertEqual(ExploreBrowseDensity.scrollTarget(card: "e", ids: ids, columns: 2), ExploreBrowseDensity.rowID("e"))
        XCTAssertEqual(ExploreBrowseDensity.scrollTarget(card: "c", ids: ids, columns: 3), ExploreBrowseDensity.rowID("a"))
        XCTAssertEqual(ExploreBrowseDensity.scrollTarget(card: "zz", ids: ids, columns: 2), "zz")
        // With a row broken at "d" (a cabinet opens there), "e" sits in d's row and "c" is alone in its own.
        XCTAssertEqual(ExploreBrowseDensity.scrollTarget(card: "e", ids: ids, columns: 2, breaks: [3]), ExploreBrowseDensity.rowID("d"))
        XCTAssertEqual(ExploreBrowseDensity.scrollTarget(card: "c", ids: ids, columns: 2, breaks: [3]), ExploreBrowseDensity.rowID("c"))
        XCTAssertNotEqual(ExploreBrowseDensity.rowID("a"), "a")
    }
}
