import XCTest
@testable import NukeCapture

final class AskEvidenceTests: XCTestCase {
    // Public board terms from the 2026-12-13 04:09 UTC response. No seller, URL or vehicle identifiers.
    private let bronco = #"""
    {"family":"Bronco","basis":"asked","share":0.882,
     "asked":{"n":17,"year_from":1973,"year_to":1973,"thin":false,"at_or_below":15,
       "p25":24277,"p50":24277,"p75":65000,"by_source":{"Craigslist":16,"Facebook Marketplace":1},
       "miles":{"n":15,"p50":1000},"as_of":"2026-12-12T08:00:00.838009+00:00"},
     "sold":{"n":179,"year_from":1973,"year_to":1973,"thin":false,"at_or_below":89,
       "p25":49875,"p50":70500,"p75":110500,"by_source":{"Bring a Trailer":128,"Mecum":32,"Barrett-Jackson":19},
       "miles":{"n":135,"p50":6000},"first_on":"2013-01-15","last_on":"2026-11-14","as_of":"2026-12-12T08:00:00.838009+00:00"}}
    """#

    private func decode(_ position: String, price: Int = 70000) throws -> AskRow {
        let json = """
        {"population":{},"rows":[{"event_id":"fixture","asking_price":\(price),"position":\(position)}]}
        """
        return try XCTUnwrap(JSONDecoder().decode(AskBoard.self, from: Data(json.utf8)).rows.first)
    }

    func testBroncoKeepsBothPopulationsAndNeutralBrowse() throws {
        let row = try decode(bronco)
        let pos = try XCTUnwrap(row.position)
        let evidence = pos.comparisons(ask: row.ask)
        XCTAssertEqual(evidence.map(\.title), ["17 asks · 1973 Bronco", "179 sales · 1973 Bronco"])
        let asks = try XCTUnwrap(evidence.first).lines.joined(separator: "\n")
        let sales = try XCTUnwrap(evidence.last).lines.joined(separator: "\n")
        for term in ["15 of 17", "$24,277", "Craigslist (16)", "Facebook Marketplace (1)", "1,000 mi", "365 days before 2026-12-12"] {
            XCTAssertTrue(asks.contains(term), term)
            XCTAssertFalse(sales.contains(term), term)
        }
        for term in ["89 of 179", "$70,500", "Bring a Trailer (128)", "Mecum (32)", "Barrett-Jackson (19)", "6,000 mi", "2013-01-15 to 2026-11-14"] {
            XCTAssertTrue(sales.contains(term), term)
            XCTAssertFalse(asks.contains(term), term)
        }
        XCTAssertEqual(pos.sales, 179)
        XCTAssertNil(AskPlacement.placement(pos: pos, ask: row.ask))
        let item = ExploreFeedItem.from(row)
        let rail = ExplorePriceRail.make(item: item, estimate: nil, fresh: false)
        XCTAssertFalse(rail.hasBand)
        XCTAssertNil(rail.rough)
        XCTAssertEqual(rail.phrase, "Vs. other asks")
        XCTAssertEqual(ExploreAnalytics.reading(for: item, now: Date()).placementNote, rail.phrase)
        let details = ExploreWhyStack.rows(item: item, estimate: nil, fresh: false)
        XCTAssertEqual(details.prefix(2).map(\.value), [asks, sales])
        XCTAssertTrue(details.contains { $0.value == AskComparison.caution })
        XCTAssertFalse(details.contains { $0.value == ExploreAnalytics.notEnoughSales })
    }

    func testSoldBasisKeepsItsBandAndThinAsksStayCountOnly() throws {
        let row = try decode(#"""
        {"family":"Arnage","basis":"sold","sold":{"n":36,"thin":false,"year_from":2001,"year_to":2001,
          "p25":23012,"p50":32250,"p75":39125,"at_or_below":0},
          "asked":{"n":5,"thin":true,"year_from":1996,"year_to":2006,"by_source":{"Craigslist":2,"Facebook Marketplace":3}}}
        """#, price: 14900)
        let p = try XCTUnwrap(row.position)
        let evidence = p.comparisons(ask: row.ask)
        XCTAssertEqual(evidence.map(\.title), ["36 sales · 2001 Arnage", "5 asks · 1996–2006 Arnage"])
        XCTAssertTrue(evidence.first?.lines.contains("0 of 36 at or below $14,900") == true)
        XCTAssertNil(evidence.last?.strip)
        XCTAssertEqual(ExploreAnalytics.soldBracket(p)?.n, 36)
        XCTAssertEqual(ExplorePriceRail.cohort(ask: row.ask, position: p).low, 23012)
    }

    func testAskOnlyCannotSupplySaleOrMileageAndMissingPriceCannotRank() throws {
        let row = try decode(#"""
        {"family":"Equinox","basis":"asked","asked":{"n":43,"thin":false,"year_from":2011,"year_to":2011,
        "at_or_below":23,"p25":1925,"p50":2750,"p75":4240,"miles":{"n":11,"p50":161000}}}
        """#, price: 2800)
        let pos = try XCTUnwrap(row.position)
        XCTAssertNil(ExploreAnalytics.soldBracket(pos))
        XCTAssertNil(pos.median_miles)
        XCTAssertNil(pos.houses)
        XCTAssertEqual(pos.sales, 0)
        let item = try XCTUnwrap(pos.comparisons(ask: nil).first)
        XCTAssertNil(item.strip)
        XCTAssertFalse(item.lines.contains { $0.contains("at or below") })
        XCTAssertNil(try decode("null").position)
    }

    func testRankDenominatorDoesNotRewriteSourceTotalsOrBorrowMissingEvidence() throws {
        let row = try decode(#"""
        {"family":"Example","basis":"asked","asked":{"n":10,"thin":false,"at_or_below":4,"p25":5,"p50":10,"p75":15,
        "by_source":{"Craigslist":11}},"sold":{"n":5,"thin":true,"by_source":{"Mecum":5},"miles":{"n":3,"p50":75000}}}
        """#, price: 9)
        let evidence = try XCTUnwrap(row.position).comparisons(ask: row.ask)
        let asks = try XCTUnwrap(evidence.first).lines.joined(separator: " ")
        XCTAssertFalse(asks.contains("4 of 10"))
        XCTAssertTrue(evidence.first?.title.contains("11 asks") == true)
        XCTAssertTrue(asks.contains("Median $10"))
        XCTAssertTrue(asks.contains("Source sample of 11"))
        XCTAssertTrue(asks.contains("Craigslist (11)"))
        XCTAssertFalse(asks.contains("Mecum"))
        XCTAssertFalse(asks.contains("mi"))
        XCTAssertNil(evidence.last?.strip)
    }
}
