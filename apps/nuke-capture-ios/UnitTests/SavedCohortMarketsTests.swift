import XCTest
@testable import NukeCapture

final class SavedCohortMarketsTests: XCTestCase {
    // Public mv_family_outcomes and treemap_brand_families, read anonymously Dec 12, 2026.
    // These are market witnesses, never a user's actual preferences.
    private let k10 = UUID(uuidString: "023c138f-2f9e-4023-a3c3-bbdc2e1c0b43")!
    private let first = UUID(uuidString: "459c4fd1-e74d-4761-888e-44824bf19f7c")!
    private let second = UUID(uuidString: "c87f0b0b-cffe-45fa-8847-7af85cee7217")!
    private let k5 = UUID(uuidString: "adb636cd-28b3-428e-9b42-09a2e69ccf38")!

    private func member(_ vehicle: UUID) -> SavedMarket.Member {
        .init(vehicle_id: vehicle, brand: "Chevrolet", family_id: k10, family: "K10")
    }

    func testVisibleIDsOnlyAndOneQuotePerDistinctFamily() throws {
        let blazer = SavedMarket.Member(vehicle_id: k5, brand: "Chevrolet",
            family_id: UUID(uuidString: "2fb29b44-c07a-4802-b3eb-3e093ada1f27"), family: "K5 Blazer")
        let index = SavedMarket.Membership([member(first), member(second), blazer])
        XCTAssertEqual(index.groups(for: [first, second]).first?.groups.count, 1)
        let brands = index.groups(for: [first, second, second, k5])
        XCTAssertEqual(brands.map(\.id), ["Chevrolet"])
        XCTAssertEqual(brands.first?.groups.map(\.name), ["K10", "K5 Blazer"])
        let group = try XCTUnwrap(brands.first?.groups.first)
        XCTAssertEqual(group.saved, 2)
        XCTAssertEqual(group.id.token, k10.uuidString.lowercased())
        XCTAssertEqual(index.groups(for: [second]).first?.groups.first?.saved, 1)
        XCTAssertTrue(index.groups(for: []).isEmpty)
    }

    func testAbsentAmbiguousOrLabelOnlyIsUnmatched() {
        let index = SavedMarket.Membership([member(first), member(first), .init(vehicle_id: second, brand: "Chevrolet",
            family_id: nil, family: "K10")])
        XCTAssertTrue(index.groups(for: [first, second, k5]).isEmpty)
        XCTAssertNotEqual(SavedMarket.Key(brand: "GMC", family: k10), SavedMarket.Key(brand: "Chevrolet", family: k10))
    }

    private func quote(changes: [String: Any] = [:]) throws -> SavedMarket.Quote {
        let captured = #"{"family_key":"023c138f-2f9e-4023-a3c3-bbdc2e1c0b43","family":"K10","sold_12m":109,"sold_prior_12m":89,"raw_sold_12m":123,"raw_sold_prior_12m":104,"as_of":"2026-12-12T09:50:00.299394+00:00","coverage_changed":false,"not_settled":false}"#
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(captured.utf8)) as? [String: Any])
        json.merge(changes) { _, value in value }
        return try JSONDecoder().decode(SavedMarket.Quote.self, from: JSONSerialization.data(withJSONObject: json))
    }

    func testSamplesKeepTheirOwnCountsAndClock() throws {
        let q = try quote()
        XCTAssertTrue(q.valid)
        XCTAssertEqual(q.family_key, k10)
        XCTAssertEqual([q.sold_prior_12m, q.raw_sold_prior_12m], [89, 104])
        XCTAssertEqual([q.sold_12m, q.raw_sold_12m], [109, 123])
        XCTAssertNil(q.caution)
        XCTAssertFalse(try quote(changes: ["as_of": ""]).valid)
        XCTAssertFalse(try quote(changes: ["raw_sold_12m": 0]).valid)
        XCTAssertThrowsError(try quote(changes: ["raw_sold_prior_12m": NSNull()]))
    }

    func testRefusesUnqualifiedComparisons() throws {
        XCTAssertEqual(try quote(changes: ["coverage_changed": true]).caution, "Coverage changed")
        XCTAssertEqual(try quote(changes: ["not_settled": true]).caution, "Results still arriving")
        XCTAssertEqual(try quote(changes: ["sold_prior_12m": 0]).caution, "Too few to tell")
    }

    func testHistoryKeepsEveryDenominatorSeparateAndDoesNotPadTheChart() throws {
        let captured = #"{"n":2050,"truncated":true,"rows":[["21622ea8-a847-4d70-9e31-a0eee8634b93","2026-12-11",32500,"Bring a Trailer",1977,"K10 Silverado",null,"K10 Silverado"],["459c4fd1-e74d-4761-888e-44824bf19f7c","2026-12-10",499,"Example",1980,"K10"]]}"#
        let data = try XCTUnwrap(FamilySalesData.parse(Data(captured.utf8)))
        let evidence = SavedMarket.History(data)
        XCTAssertEqual(evidence.plotted.map(\.usd), [32500])
        XCTAssertTrue(evidence.summary.contains("Latest 2 of \(2050.formatted())"))
        XCTAssertTrue(evidence.summary.contains("Showing 1 at $500"))
        let empty = SavedMarket.History(.init(sales: [], n: 0, truncated: false))
        XCTAssertTrue(empty.plotted.isEmpty)
        XCTAssertFalse(empty.summary.contains("Latest"))
        let oversized = SavedMarket.History(.init(sales: Array(repeating: data.sales[0], count: 601),
                                                   n: 601, truncated: false))
        XCTAssertEqual(oversized.plotted.count, 600)
        XCTAssertTrue(oversized.summary.hasPrefix("Latest 600 of 601"))
    }
}
