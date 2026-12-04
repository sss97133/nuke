import XCTest
@testable import NukeCapture

final class MapListingQueryTests: XCTestCase {
    private let friday = ISO8601DateFormatter().date(from: "2026-12-04T23:45:00Z")!
    private func parse(_ text: String, in query: MapListingQuery = .init()) throws -> MapListingQuery {
        guard case .filters(let result, _) = MapListingQuery.parse(text, within: query, now: friday) else {
            throw NSError(domain: "MapListingQueryTests", code: 1, userInfo: [NSLocalizedDescriptionKey: text])
        }
        return result
    }

    func testNationStateAndModelYearsCompose() throws {
        let trucks = try parse("Show me all the trucks in the USA")
        XCTAssertEqual(trucks.parameters, ["p_body": "truck"])
        let co = try parse("Colorado", in: trucks)
        for years in ["1975-6", "1975–76", "1975-1976"] {
            let selected = try parse(years + " GM", in: co)
            XCTAssertEqual(selected.parameters, ["p_make": "GM", "p_state": "CO", "p_year_min": "1975",
                                                "p_year_max": "1976", "p_body": "truck"])
        }
    }

    func testPostedWeekAndSevenDaysHaveSeparateDates() throws {
        let calendar = try parse("1975-76 GM trucks posted last week in Colorado")
        XCTAssertEqual(calendar.postedFrom, "2026-11-23T00:00:00Z")
        XCTAssertEqual(calendar.postedBefore, "2026-11-30T00:00:00Z")
        let seven = try parse("last 7 days", in: calendar)
        XCTAssertEqual(seven.postedFrom, "2026-11-28T00:00:00Z")
        XCTAssertEqual(seven.postedBefore, "2026-12-05T00:00:00Z")
        let viewed = try parse("1975-76 GM truck I saw last week in Colorado", in: calendar)
        XCTAssertNil(viewed.postedFrom)
        XCTAssertEqual(viewed.requestedViewPeriod, "last week")
        XCTAssertEqual(viewed.state, "CO")
        for phrase in ["I saw a 1975-6 GM truck last week in Colorado",
                       "Last week I saw a 1975-6 GM truck in Colorado"] {
            XCTAssertEqual(try parse(phrase), viewed)
        }
        let remembered = try parse("I know I saw this truck last week and it was posted in Colorado")
        XCTAssertEqual(remembered.requestedViewPeriod, "last week")
        XCTAssertNil(remembered.postedFrom)
        XCTAssertEqual(remembered.state, "CO")
    }

    func testARecognizedWordCannotDropAnUnsupportedConstraint() {
        if case .filters = MapListingQuery.parse("1975 GM red lifted trucks in Colorado", within: .init()) {
            XCTFail("The map cannot silently drop 'red lifted'")
        }
    }
}
