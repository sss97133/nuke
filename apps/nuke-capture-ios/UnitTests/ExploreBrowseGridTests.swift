// ExploreBrowseGridTests.swift — Browse's pinch ladder: how many cards across a screen offers, how one pinch
// steps, and which card a pinch started on.

import XCTest
@testable import NukeCapture

final class ExploreBrowseGridTests: XCTestCase {
    private let floor = ExploreBrowseFloor.builtIn   // 2.86 pt per card mm: a card 180 pt wide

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
}
