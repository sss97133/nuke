import XCTest
@testable import NukeCapture

final class ListingDiscussionPagingTests: XCTestCase {
    func testCursorPreservesTimestampPrecisionAndBreaksTiesByID() throws {
        let id = try XCTUnwrap(UUID(uuidString: "00000000-0000-4000-8000-00000000001e"))
        let cursor = try XCTUnwrap(ListingDiscussionCursor(id: id, timestamp: "2026-11-27T10:00:00.123456+00:00"))
        XCTAssertEqual(cursor.filter, "posted_at.lt.2026-11-27T10:00:00.123456Z,and(posted_at.eq.2026-11-27T10:00:00.123456Z,id.gt.00000000-0000-4000-8000-00000000001e),posted_at.is.null")
        XCTAssertEqual(ListingDiscussionCursor(id: id, timestamp: nil)?.filter,
                       "and(posted_at.is.null,id.gt.00000000-0000-4000-8000-00000000001e)")
    }

    func testCursorRejectsUntrustedOrUnsupportedDates() throws {
        let id = try XCTUnwrap(UUID(uuidString: "00000000-0000-4000-8000-00000000001e"))
        XCTAssertNil(ListingDiscussionCursor(id: id, timestamp: "2026-11-27T10:00:00Z),id.gt.0"))
        XCTAssertNil(ListingDiscussionCursor(id: id, timestamp: "2026-11-27T10:00:00+05:00"))
        XCTAssertNil(ListingDiscussionCursor(id: id, timestamp: "not a timestamp"))
    }
}
