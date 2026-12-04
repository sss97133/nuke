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
}
