import XCTest
@testable import NukeCapture

final class FinishFreshnessTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func estimate(id: String, age: TimeInterval, bid: Double?) -> FinishEstimate {
        FinishEstimate(vehicleId: id, estimate: 61_600, low: 51_900, high: 81_900,
                       grade: "A", coverage: 0.8, sentence: nil,
                       estimatedAt: now.addingTimeInterval(-age), bidAtEstimate: bid,
                       compsThrough: nil, model: "33")
    }

    func testFreshHeartbeatDoesNotMakeAnOldLotOrDifferentBidCurrent() {
        let old = estimate(id: "old", age: 21 * 3600, bid: 40_000)
        let current = estimate(id: "current", age: 5 * 60, bid: 42_000)
        let board = FinishBoard(fresh: true, writerAt: now.addingTimeInterval(-60),
                                byId: [old.vehicleId: old, current.vehicleId: current])
        XCTAssertNil(board.currentEstimate(for: "old", bid: 42_000, now: now))
        XCTAssertNil(board.currentEstimate(for: "current", bid: 43_000, now: now))
        XCTAssertNil(board.currentEstimate(for: "current", bid: nil, now: now))
        let visible = board.currentEstimate(for: "current", bid: 42_000, now: now)
        XCTAssertEqual(visible?.estimate, 61_600)
        XCTAssertEqual(ExplorePriceRail.projected(bid: 42_000, estimate: visible, fresh: true).basis, .projected)
        XCTAssertEqual(ExplorePriceRail.projected(bid: 42_000, estimate: nil, fresh: true).basis, .none)
    }

    func testLotAndWriterExpireAndRejectImpossibleFutureDates() {
        let atBoundary = estimate(id: "lot", age: 2 * 3600 - 1, bid: 42_000)
        let board = FinishBoard(fresh: true, writerAt: now, byId: ["lot": atBoundary])
        XCTAssertNotNil(board.currentEstimate(for: "lot", bid: 42_000, now: now))
        XCTAssertNil(board.currentEstimate(for: "lot", bid: 42_000, now: now.addingTimeInterval(1)))

        let current = estimate(id: "lot", age: 1, bid: 42_000)
        XCTAssertNil(FinishBoard(fresh: true, writerAt: now.addingTimeInterval(-7200), byId: ["lot": current])
            .currentEstimate(for: "lot", bid: 42_000, now: now))
        XCTAssertNil(FinishBoard(fresh: true, writerAt: now.addingTimeInterval(61), byId: ["lot": current])
            .currentEstimate(for: "lot", bid: 42_000, now: now))
        let future = estimate(id: "lot", age: -61, bid: 42_000)
        XCTAssertNil(FinishBoard(fresh: true, writerAt: now, byId: ["lot": future])
            .currentEstimate(for: "lot", bid: 42_000, now: now))
        XCTAssertNil(FinishBoard(fresh: false, writerAt: now, byId: ["lot": current])
            .currentEstimate(for: "lot", bid: 42_000, now: now))
    }
}
