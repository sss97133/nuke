import XCTest
@testable import NukeCapture

final class MarketCarsTests: XCTestCase {
    private let start = ISO8601DateFormatter().date(from: "2026-12-30T18:00:00Z")!

    private func read(_ rows: [[String: Any]], day: String = "2026-12-30") throws -> MarketCars {
        try JSONDecoder().decode(MarketCars.self, from: JSONSerialization.data(withJSONObject: ["v": 1, "as_of": "2026-12-30T17:00:00Z", "day": day, "cars": rows]))
    }

    private func row(_ n: Int, _ minutes: Double, _ code: String, price: Double? = nil, currency: String? = "USD", extra: [String: Any] = [:]) -> [String: Any] {
        var row: [String: Any] = ["lot": String(format: "00000000-0000-4000-8000-%012d", n), "id": String(format: "10000000-0000-4000-8000-%012d", n),
                                  "ends": start.addingTimeInterval(minutes * 60).formatted(.iso8601), "code": code, "source": "bat",
                                  "year": 1970 + n, "make": "Porsche", "model": "911", "image": "https://bringatrailer.com/wp-content/uploads/\(n).jpg"]
        if let price { row["price"] = price }
        if let price, price > 0, let currency { row["currency"] = currency }
        return row.merging(extra) { _, new in new }
    }

    func testCarsStandInClosingOrderAndABrokenRowIsLeftOut() throws {
        let cars = try read([row(3, 20, "o", price: 5), row(1, 0, "q", price: 10), ["lot": "no"], row(2, 10, "x")])
        XCTAssertEqual(cars.cars.map(\.year), [1971, 1973])
        XCTAssertEqual(cars.cars.first?.name, "1971 Porsche 911")
        XCTAssertEqual(cars.cars.first?.link.id, cars.cars.first?.vehicle)
    }

    func testTheRowRestsAtTheNextCloseAndAfterTheDayAtTheHighestSale() throws {
        let day = try read([row(1, 0, "s", price: 40_000), row(2, 10, "u", price: 900_000), row(3, 20, "o", price: 5), row(4, 30, "q", price: 6)])
        XCTAssertEqual(day.rest(start.addingTimeInterval(12 * 60))?.year, 1973)
        // Its time has come but no result is in: the row moves on to the next one.
        XCTAssertEqual(day.rest(start.addingTimeInterval(21 * 60))?.year, 1974)
        XCTAssertEqual(day.rest(start.addingTimeInterval(60 * 60))?.year, 1971, "a sale stands before a higher bid that did not sell")
        XCTAssertNil(try read([]).rest(start))
    }

    func testPricesCompareInOneCurrencyOnly() throws {
        let day = try read([row(1, 0, "s", price: 40_000), row(2, 1, "s", price: 9_000_000, currency: "JPY"), row(3, 2, "s", price: 60_000),
                            row(4, 3, "s"), row(5, 4, "u", price: 70_000)])
        XCTAssertEqual(day.byPrice.map(\.year), [1973, 1971, 1972, 1974, 1975])
    }

    func testATouchedColumnFindsItsFirstCarAndACarItsColumn() throws {
        let track = try XCTUnwrap(MarketDayTrack((0...60).map { .init(start.addingTimeInterval(Double($0) * 60), .open) }, limit: 13))
        XCTAssertEqual(track.minutes, 5)
        let day = try read([row(1, 1, "o"), row(2, 31, "o"), row(3, 34, "o"), row(4, 60, "o")])
        XCTAssertEqual(day.car(from: track.range(6).lowerBound)?.year, 1972)
        // Nothing closes there: the next car after it.
        XCTAssertEqual(day.car(from: track.range(2).lowerBound)?.year, 1972)
        XCTAssertEqual(day.car(from: track.range(12).lowerBound)?.year, 1974)
        XCTAssertEqual(day.cars.map { track.column($0.ends) }, [0, 6, 6, 12])
        XCTAssertEqual(track.column(start.addingTimeInterval(-600)), 0)
        XCTAssertEqual(track.column(start.addingTimeInterval(9_999)), 12)
    }

    func testACarWithoutMakeOrModelKeepsItsTitle() throws {
        let day = try read([row(1, 0, "o", extra: ["make": NSNull(), "model": NSNull(), "title": "Porsche 356 Speedster by Intermeccanica"])])
        XCTAssertEqual(day.cars.first?.name, "Porsche 356 Speedster by Intermeccanica")
        XCTAssertEqual(try read([row(2, 0, "o", price: -4), row(3, 0, "o", price: 0)]).cars.map(\.price), [nil, nil])
    }
}
