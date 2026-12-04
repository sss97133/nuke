import XCTest
@testable import NukeCapture

final class ExploreRailSwipeTests: XCTestCase {
    private let left = CGSize(width: -180, height: 0)

    func testChangedPagerSelectionCannotAdvanceTheSameStrokeTwice() {
        let origin = ExploreRailSwipeOrigin(page: 0, epoch: 7, viewer: "a")
        var selected = 1 // Selection may change before the rail gesture ends.
        selected = origin.target(in: [0, 1, 2], translation: left, epoch: 7, viewer: "a", authenticatedViewer: "a") ?? selected
        XCTAssertEqual(selected, 1)
    }

    func testEndedGestureCannotMoveSelectionAfterAccountReset() {
        let origin = ExploreRailSwipeOrigin(page: 0, epoch: 7, viewer: "a")
        XCTAssertNil(origin.target(in: [0, 1, 2], translation: left, epoch: 8, viewer: "b", authenticatedViewer: "b"))
        // Also reject while the view has not observed the session change, or after switching away and back.
        XCTAssertNil(origin.target(in: [0, 1, 2], translation: left, epoch: 7, viewer: "a", authenticatedViewer: "b"))
        XCTAssertNil(origin.target(in: [0, 1, 2], translation: left, epoch: 9, viewer: "a", authenticatedViewer: "a"))
    }

    func testVerticalShortAndOutOfBoundsDragsDoNotPage() {
        let origin = ExploreRailSwipeOrigin(page: 0, epoch: 0, viewer: nil)
        for delta in [CGSize(width: 4, height: -180), CGSize(width: -20, height: 0), CGSize(width: 180, height: 0)] {
            XCTAssertNil(origin.target(in: [0, 1], translation: delta, epoch: 0, viewer: nil, authenticatedViewer: nil))
        }
        XCTAssertNil(origin.target(in: [1, 2], translation: left, epoch: 0, viewer: nil, authenticatedViewer: nil))
    }
}
