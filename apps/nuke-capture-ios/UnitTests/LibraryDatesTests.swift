import XCTest
@testable import NukeCapture

final class LibraryDatesTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }

    private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    func testBoundariesUseLocalCivilTimeAndKeepGapsAndUnknowns() throws {
        // The fall-back day has both occurrences of 1:15. Midnight starts a distinct day.
        let photos: [Date?] = [
            date("2026-11-02T05:00:00Z"), date("2026-11-02T04:59:59Z"), date("2026-11-01T06:15:00Z"),
            date("2026-11-01T05:15:00Z"), date("2026-11-01T04:00:00Z"), date("2026-11-01T03:59:59Z"),
            date("2024-02-29T14:00:00Z"), nil
        ]
        let dates = LibraryDates(count: photos.count, calendar: calendar) { photos[$0] }
        let years = dates.groups(.year)
        XCTAssertEqual(years.map(\.indices), [0..<6, 6..<7])
        let first = try XCTUnwrap(years.first)
        let months = dates.groups(.month, in: first.indices)
        XCTAssertEqual(months.map(\.indices), [0..<5, 5..<6])
        XCTAssertEqual(dates.groups(.day, in: months[0].indices).map(\.indices), [0..<1, 1..<5])
        XCTAssertEqual(dates.group(.day, at: try XCTUnwrap(photos[2]))?.indices, 1..<5)
        XCTAssertNil(dates.group(.day, at: date("2026-10-28T04:00:00Z")))
        XCTAssertNil(dates.group(.year, at: date("2025-01-02T00:00:00Z")))
        XCTAssertEqual(dates.group(.day, at: date("2024-02-29T19:00:00Z"))?.indices, 6..<7)
    }

    func testLargeDayNeedsOnlyBoundaryReadsAndNeverWrapsIntoAnAdjacentDate() throws {
        let photo = date("2026-12-27T20:00:00Z")
        var probes = 0
        let dates = LibraryDates(count: 85_000, calendar: calendar) { i in
            probes += 1
            return i < 10 ? photo.addingTimeInterval(86_400) : (i < 84_900 ? photo : nil)
        }
        let day = try XCTUnwrap(dates.group(.day, at: photo))
        XCTAssertEqual(day.indices, 10..<84_900)
        XCTAssertLessThan(probes, 40)
        let pages = LibraryPageOrder(count: 85_000, indices: nil, bounds: day.indices)
        XCTAssertNil(pages.neighbor(of: 10, step: -1))
        XCTAssertEqual(pages.neighbor(of: 10, step: 1), 11)
        XCTAssertNil(pages.neighbor(of: 84_899, step: 1))
    }

    func testEmptySourceAndUndatedSourceHaveNoCalendar() {
        let empty = LibraryDates(count: 0, calendar: calendar) { _ in XCTFail("No photo here"); return nil }
        XCTAssertEqual(empty.groups(.year), [])
        XCTAssertNil(empty.group(.day, at: Date()))
        let undated = LibraryDates(count: 8, calendar: calendar) { _ in nil }
        XCTAssertEqual(undated.groups(.year), [])
        XCTAssertNil(undated.group(.month, at: Date()))
    }
}
