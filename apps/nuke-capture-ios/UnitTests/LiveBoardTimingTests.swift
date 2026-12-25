import XCTest
@testable import NukeCapture

/// How long the phone spends on a board the size it meets in use. The rows are generated (LiveBoardScaleFixtures).
/// Prints its numbers; the bounds are wide, so a slow machine does not fail them.
final class LiveBoardTimingTests: XCTestCase {
    static func median(_ runs: Int = 15, _ work: () throws -> Void) rethrows -> Double {
        var ms: [Double] = []
        for _ in 0..<runs {
            let start = CFAbsoluteTimeGetCurrent()
            try work()
            ms.append((CFAbsoluteTimeGetCurrent() - start) * 1_000)
        }
        return ms.sorted()[runs / 2]
    }

    func testBatBoardDecodeTime() throws {
        let data = LiveBoardScaleFixtures.bat(1_100)
        let decode = try Self.median {
            try BoardContract.check(data)
            _ = try JSONDecoder().decode(LiveBoard.self, from: data)
        }
        print("TIMING bat 1100 rows \(data.count) bytes, check+decode \(String(format: "%.1f", decode)) ms")
        XCTAssertEqual(try JSONDecoder().decode(LiveBoard.self, from: data).auctions.count, 1_100)
        XCTAssertLessThan(decode, 2_000)
    }
}
