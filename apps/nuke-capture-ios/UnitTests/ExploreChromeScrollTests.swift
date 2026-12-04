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
}
