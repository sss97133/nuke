// ExploreChromeScrollTests.swift — Browse's scroll rolls Explore's bars away on the way down and back on the way
// up, measured from the turning point so slow scrolls count the same as fast ones.

import XCTest
@testable import NukeCapture

final class ExploreChromeScrollTests: XCTestCase {
    private func run(_ offsets: [CGFloat]) -> [Bool] {
        var state = (hidden: false, anchor: CGFloat(0))
        return offsets.map { o in
            state = ExploreChromeScroll.step(hidden: state.hidden, anchor: state.anchor, offset: o)
            return state.hidden
        }
    }

    func testTopBandAlwaysShowsBars() {
        XCTAssertEqual(run([0, 30, 59, -40]), [false, false, false, false])
    }

    func testLeavingTheTopBandDownwardHidesBars() {
        XCTAssertEqual(run([0, 40, 80]), [false, false, true])
    }

    func testUpScrollTwelvePointsFromDeepestPointShowsBars() {
        XCTAssertEqual(run([0, 100, 400, 395, 390, 388]), [false, true, true, true, true, false])
    }

    func testSlowDownScrollHidesTwelvePointsPastTheTurn() {
        // Bars back at 380, then 3 pt per frame down: hidden again at 392.
        XCTAssertEqual(run([0, 100, 400, 380, 383, 386, 389, 392]),
                       [false, true, true, false, false, false, false, true])
    }

    func testJitterKeepsState() {
        XCTAssertEqual(run([0, 100, 130, 125, 131, 126]), [false, true, true, true, true, true])
    }

    func testReturningToTopShowsBars() {
        XCTAssertEqual(run([0, 100, 200, 50]), [false, true, true, false])
    }

    /// The CI loop, modelled at its worst: every flip moves the reported offset by the bar height with no inset
    /// change, at 60 readings a second. Without the hold the bars flipped on every frame; with it, at most
    /// twice a second.
    func testInsetFeedbackCannotFlipFasterThanTheHold() {
        // A 20 pt scroll down starts it; each flip then moves the offset the way that triggers the opposite flip.
        var hidden = false, anchor: CGFloat = 400, lastFlip: TimeInterval = -10, offset: CGFloat = 420, flips = 0
        var previous = ExploreChromeScroll.Reading(offset: 400, inset: 0)
        for frame in 1...180 {
            let now = Double(frame) / 60
            let reading = ExploreChromeScroll.Reading(offset: offset, inset: 0)
            let next = ExploreChromeScroll.read(hidden: hidden, anchor: anchor, lastFlip: lastFlip,
                                                old: previous, new: reading, now: now)
            if next.hidden != hidden { flips += 1; offset += next.hidden ? -100 : 100 }
            (hidden, anchor, lastFlip, previous) = (next.hidden, next.anchor, next.lastFlip, reading)
        }
        XCTAssertGreaterThanOrEqual(flips, 1, "the scroll down still hides the bars")
        XCTAssertLessThanOrEqual(flips, 6, "3 s of readings")
    }

    func testHoldReanchorsSoAScrollAfterItIsMeasuredFromWhereItEnded() {
        let r = ExploreChromeScroll.Reading.init
        var s = ExploreChromeScroll.read(hidden: false, anchor: 100, lastFlip: -10, old: r(100, 0), new: r(120, 0), now: 0)
        XCTAssertEqual(s.hidden, true); XCTAssertEqual(s.lastFlip, 0)
        s = ExploreChromeScroll.read(hidden: true, anchor: s.anchor, lastFlip: s.lastFlip, old: r(120, 0), new: r(80, 0), now: 0.2)
        XCTAssertEqual(s.hidden, true, "held"); XCTAssertEqual(s.anchor, 80)
        s = ExploreChromeScroll.read(hidden: true, anchor: s.anchor, lastFlip: s.lastFlip, old: r(80, 0), new: r(75, 0), now: 0.6)
        XCTAssertEqual(s.hidden, true, "5 pt up from the held point is not a turn")
        s = ExploreChromeScroll.read(hidden: true, anchor: s.anchor, lastFlip: s.lastFlip, old: r(75, 0), new: r(66, 0), now: 0.7)
        XCTAssertEqual(s.hidden, false, "14 pt up from the held point shows the bars")
    }

    func testInsetChangeReanchorsWithoutFlipping() {
        let r = ExploreChromeScroll.Reading.init
        let s = ExploreChromeScroll.read(hidden: true, anchor: 400, lastFlip: -10, old: r(400, 120), new: r(300, 60), now: 5)
        XCTAssertEqual(s.hidden, true); XCTAssertEqual(s.anchor, 300)
    }

    /// Past the bottom edge the scroll rubber-bands back as it settles; that is not a scroll up. Measured on the
    /// browse-paging fixture (iPhone 17 Pro, 2026-12-04): the bars hid at 71 pt, the swipe reached 361.3, settled back to
    /// 349.3 inside the deceleration and the bars came back, so BrowseChromeScrollUITests failed at "top bar stayed".
    func testBottomBounceDoesNotBringTheBarsBack() {
        // Content 900 pt in a 600 pt container under a 62 pt top inset and a 0 pt bottom inset: the edge is 362.
        let at = { (y: CGFloat) in
            ExploreChromeScroll.reading(offsetY: y - 62, insetTop: 62, insetBottom: 0, contentHeight: 900, containerHeight: 600)
        }
        XCTAssertEqual(at(300).offset, 300)
        XCTAssertEqual(at(375).offset, 362, "past the edge reads as the edge")
        var s = (hidden: true, anchor: CGFloat(362), lastFlip: TimeInterval(-10))
        var old = at(375)
        for y in stride(from: CGFloat(374), through: 362, by: -1) {
            let new = at(y)
            s = ExploreChromeScroll.read(hidden: s.hidden, anchor: s.anchor, lastFlip: s.lastFlip, old: old, new: new, now: 1)
            old = new
        }
        XCTAssertEqual(s.hidden, true, "the bounce back to the edge keeps the bars away")
        // A real scroll up from the edge still brings them back.
        s = ExploreChromeScroll.read(hidden: s.hidden, anchor: s.anchor, lastFlip: s.lastFlip, old: old, new: at(340), now: 2)
        XCTAssertEqual(s.hidden, false)
        // Content shorter than the container never scrolls: every reading is 0.
        XCTAssertEqual(ExploreChromeScroll.reading(offsetY: -40, insetTop: 62, insetBottom: 0, contentHeight: 300,
                                                   containerHeight: 600).offset, 0)
    }

    /// A scroll moving by itself never brings the bars back mid-feed; a drag up does, and the top band always does.
    func testOnlyADragUpBringsTheBarsBack() {
        let r = ExploreChromeScroll.Reading.init
        // Coasting: 297.3 back to 285 with no finger on the glass (the measured reversal).
        var s = (hidden: true, anchor: CGFloat(297.3), lastFlip: TimeInterval(-10))
        var old = r(297.3, 62)
        for y in stride(from: CGFloat(296), through: 285, by: -1) {
            s = ExploreChromeScroll.read(hidden: s.hidden, anchor: s.anchor, lastFlip: s.lastFlip, old: old, new: r(y, 62),
                                         now: 1, dragging: false)
            old = r(y, 62)
        }
        XCTAssertEqual(s.hidden, true, "a scroll moving by itself keeps the bars away")
        XCTAssertEqual(s.anchor, 285, "and re-anchors where it stopped")
        // The finger then drags up 14 pt: the bars come back.
        s = ExploreChromeScroll.read(hidden: s.hidden, anchor: s.anchor, lastFlip: s.lastFlip, old: old, new: r(271, 62),
                                     now: 2, dragging: true)
        XCTAssertEqual(s.hidden, false)
        // Coasting into the top band shows them whatever the phase.
        s = ExploreChromeScroll.read(hidden: true, anchor: 300, lastFlip: -10, old: r(70, 62), new: r(40, 62), now: 3, dragging: false)
        XCTAssertEqual(s.hidden, false)
    }
}
