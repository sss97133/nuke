import XCTest
@testable import NukeCapture

final class AskingMarketTests: XCTestCase {
    private func distribution(_ json: String) throws -> AskingDistribution {
        AskingDistribution(try JSONDecoder().decode(AskPopulation.self, from: Data(json.utf8)))
    }

    func testBarsCoverTheWindowWithoutTurningMissingCountsIntoZeroes() throws {
        let complete = try distribution(#"{"asks":12,"priced":10,"by_tier":{"under_5k":4,"5k_15k":6,"unpriced":2},"by_source":{"ebay":5,"craigslist":7}}"#)
        XCTAssertEqual(complete.unpriced, 2)
        XCTAssertEqual(complete.tiers?[.under_5k], 4)
        XCTAssertEqual(complete.tiers?[.t100k_plus], 0)
        XCTAssertEqual(complete.sources.map(\.id), ["craigslist", "ebay"])
        let partial = try distribution(#"{"asks":12,"by_tier":{"under_5k":4},"by_source":{"ebay":5}}"#)
        XCTAssertNil(partial.tiers)
        XCTAssertNil(partial.unpriced)
        XCTAssertTrue(partial.sources.isEmpty)
        for json in [
            #"{"by_tier":{}}"#, #"{"asks":1,"by_tier":{"other":1}}"#,
            #"{"asks":1,"by_tier":{"under_5k":3,"5k_15k":-2}}"#,
            #"{"asks":1,"priced":0,"by_tier":{"under_5k":1}}"#
        ] { XCTAssertNil(try distribution(json).tiers) }
    }

    func testPageMatchesTheTimeSourceAndPriceTogether() throws {
        let query = AskingQuery(window: .h24, tier: .under_5k, source: "ebay")
        var data = LiveBoardScaleFixtures.asking(["p_hours": 24, "p_tier": "under_5k", "p_sources": ["ebay"]]).1
        let page = try JSONDecoder().decode(AskBoard.self, from: data)
        XCTAssertTrue(query.accepts(page))
        XCTAssertEqual(page.matching, 1)
        XCTAssertEqual(page.population.listings, 2)
        XCTAssertEqual(page.rows.first?.id, "ask-0")
        XCTAssertNotEqual(page.as_of, page.populationAsOf)
        XCTAssertFalse(AskingQuery(window: .d7).accepts(page))
        XCTAssertFalse(AskingQuery(window: .h24, tier: .t5k_15k).accepts(page))
        XCTAssertFalse(AskingQuery(window: .h24, source: "craigslist").accepts(page))
        data = Data(#"{"as_of":"2026-12-28T10:00:00Z","window_hours":24,"population":{},"rows":[{}]}"#.utf8)
        XCTAssertFalse(query.accepts(try JSONDecoder().decode(AskBoard.self, from: data)))
    }

    func testUnreadableTimeWindowCannotMasqueradeAsThreeDays() throws {
        let data = Data(#"{"as_of":"2026-12-28T10:00:00Z","window_hours":"missing","population":{},"rows":[]}"#.utf8)
        XCTAssertFalse(AskingQuery().accepts(try JSONDecoder().decode(AskBoard.self, from: data)))
    }

    func testPagingWillNotRepeatAnEventOrMovePastAnUnchangedCursor() throws {
        func board(_ ids: [String], _ cursor: String) throws -> AskBoard {
            let payload: [String: Any] = ["as_of": "2026-12-28T10:00:00Z", "window_hours": 72,
                "population": ["asks": 8], "matching": 8, "rows": ids.map { ["event_id": $0] },
                "next": ["id": cursor, "listed_at": "2026-12-28T09:00:00Z"]]
            return try JSONDecoder().decode(AskBoard.self, from: JSONSerialization.data(withJSONObject: payload))
        }
        var shown = AskingPage(query: .init(), board: try board(["1", "2"], "2"))
        XCTAssertTrue(shown.hasMore)
        shown.append(try board(["2", "3"], "3"))
        XCTAssertEqual(shown.rows.map(\.id), ["1", "2", "3"])
        XCTAssertTrue(shown.hasMore)
        shown.append(try board(["3"], "3"))
        XCTAssertFalse(shown.hasMore)
    }
}
