import XCTest
@testable import NukeCapture

final class LibraryDatesTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }

    private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    func testAlbumSearchUsesFoldersAndNamesOnThisPhone() {
        let albums = [
            LocalPhotoAlbum(id: "a", name: "Engine 10", folderPath: ["Atelier", "Alfa Roméo"], sourceKind: "2", photos: []),
            LocalPhotoAlbum(id: "b", name: "Engine 2", folderPath: ["Blazer"], sourceKind: "2", photos: []),
            LocalPhotoAlbum(id: "c", name: nil, folderPath: ["Other"], sourceKind: "2", photos: [])
        ]
        let catalog = LocalAlbumCatalog(accessScope: "full", observedAt: Date(), albums: albums)
        XCTAssertEqual(PhotoAlbumQuery("engine").albums(in: catalog).map(\.id), ["b", "a"])
        XCTAssertEqual(PhotoAlbumQuery("  ENGINE  romeo ").albums(in: catalog).map(\.id), ["a"])
        XCTAssertEqual(PhotoAlbumQuery("  ").albums(in: catalog).count, 3)
        XCTAssertEqual(PhotoAlbumQuery("Other").albums(in: catalog).map(\.id), ["c"])
        XCTAssertTrue(PhotoAlbumQuery("Porsche").albums(in: catalog).isEmpty)
        let limited = LocalAlbumCatalog(accessScope: "limited", observedAt: Date(), albums: albums)
        XCTAssertTrue(PhotoAlbumQuery("engine").albums(in: limited).isEmpty)
    }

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

extension LibraryDatesTests {
    func testCalendarOpensPopulatedMonthsAndSkipsUnknownDates() throws {
        var c = calendar
        c.firstWeekday = 2
        let photos: [Date?] = [
            date("2026-12-27T18:17:12Z"), date("2026-12-27T18:17:07Z"), date("2026-12-03T11:00:00Z"),
            date("2024-02-29T14:00:00Z"), nil
        ]
        let source = LibraryDates(count: photos.count, calendar: c) { photos[$0] }
        let december = try XCTUnwrap(PhotoMonth(source, showing: XCTUnwrap(photos.first!)))
        XCTAssertEqual(december.offset, 1)
        XCTAssertEqual(december.indices, 0..<3)
        XCTAssertEqual(december.days[27]?.indices, 0..<2)
        XCTAssertEqual(december.days[3]?.indices, 2..<3)
        XCTAssertEqual(december.days.count, 2)
        XCTAssertNil(december.newer)
        let february = try XCTUnwrap(PhotoMonth(source, showing: XCTUnwrap(december.older)))
        XCTAssertEqual(february.count, 29)
        XCTAssertEqual(february.newer, photos[2])
        XCTAssertNil(february.older)
        XCTAssertNil(PhotoMonth(source, showing: date("2024-03-02T12:00:00Z")))
    }

    func testWithinDayStripCountsExactMomentsWithoutFillingAGap() throws {
        let start = date("2026-12-27T18:17:00Z")
        let seconds = [12, 12, 10, 0]
        let source = LibraryDates(count: seconds.count, calendar: calendar) { start.addingTimeInterval(Double(seconds[$0])) }
        let group = try XCTUnwrap(source.group(.day, at: start))
        let series = try XCTUnwrap(PhotoDaySeries(source, group: group))
        XCTAssertEqual(series.buckets.count, 13)
        XCTAssertEqual(series.occupied, [0, 10, 12])
        XCTAssertEqual(series.buckets[0], 3..<4)
        XCTAssertEqual(series.buckets[12], 0..<2)
        XCTAssertEqual(series.buckets.flatMap { $0 }.sorted(), Array(group.indices))
        XCTAssertEqual(series.nearest(to: 3), 0)
        XCTAssertEqual(series.nearest(to: 8), 10)
        XCTAssertEqual(series.nearest(to: 13), 12)
    }

    func testLongDayUsesRealElapsedSecondsIncludingRepeatedHour() throws {
        let stamps = ["2026-11-02T04:59:59Z", "2026-11-01T06:15:00Z",
                      "2026-11-01T05:15:00Z", "2026-11-01T04:00:00Z"].map(date)
        let source = LibraryDates(count: stamps.count, calendar: calendar) { stamps[$0] }
        let group = try XCTUnwrap(source.group(.day, at: stamps[0]))
        let series = try XCTUnwrap(PhotoDaySeries(source, group: group))
        XCTAssertEqual(series.occupied, [0, 1, 2, 24])
        XCTAssertEqual(series.buckets.flatMap { $0 }.sorted(), Array(group.indices))
        XCTAssertNil(PhotoDaySeries(source, group: .init(start: group.start, indices: 0..<5)))
    }

    func testSeriesForHugeSingleDayReadsBoundariesInsteadOfEveryAsset() throws {
        let stamp = date("2026-12-27T05:00:00Z")
        var probes = 0
        let source = LibraryDates(count: 85_000, calendar: calendar) {
            probes += 1
            return stamp.addingTimeInterval(Double(84_999 - $0))
        }
        let group = try XCTUnwrap(source.group(.day, at: stamp))
        let series = try XCTUnwrap(PhotoDaySeries(source, group: group))
        XCTAssertLessThanOrEqual(series.buckets.count, 48)
        XCTAssertEqual(series.buckets.reduce(0) { $0 + $1.count }, 85_000)
        XCTAssertLessThan(probes, 900)
    }
}
