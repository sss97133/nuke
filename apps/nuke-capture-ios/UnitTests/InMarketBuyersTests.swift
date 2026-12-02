import XCTest
@testable import NukeCapture

final class InMarketBuyersTests: XCTestCase {
    func testReaderNameAndVersionAreStable() {
        XCTAssertEqual(InMarketBuyers.reader, "in_market_buyers_v1")
        XCTAssertEqual(InMarketBuyers.version, 1)
        XCTAssertFalse(InMarketBuyers.attribution.lowercased().contains("nuke user"))
        XCTAssertTrue(InMarketBuyers.attribution.lowercased().contains("not nuke"))
    }

    func testScoreBandsAndAlreadyOnListingEvidence() {
        let khaki = InMarketBuyers.Row(
            username: "Khakikruiser", score: 305, lotsBid: 4, maxBid: 40_500,
            wins: 0, losses: 4, seriousLostClose: 4, alreadyOnSubject: false,
            subjectMaxBid: nil, stillInMarket: true, recentWinner: false,
            latestActivity: Date(), reasons: "Lost 4 serious bids on close comps in the vehicle's price band; Lost a serious bid on a same-year 455 car with a manual gearbox; Still in market after a loss",
            evidence: "1973 1973 Pontiac Firebird Trans Am 4-Speed lost $39000 cid=5d834b8f-8b7c-491a-baf9-ad04a6c838ef",
            evidenceCommentIds: ["5d834b8f-8b7c-491a-baf9-ad04a6c838ef"],
            matchRank: 1)
        XCTAssertEqual(khaki.confidence, .mediumHigh)
        XCTAssertEqual(khaki.confidenceLine, "Medium-high · in-market")
        XCTAssertTrue(khaki.displayEvidence.contains("same-year 455"))
        XCTAssertEqual(khaki.sourceMarkLabel, "bat")
        XCTAssertFalse(khaki.displayEvidence.lowercased().contains("nuke"))

        let highBidder = InMarketBuyers.Row(
            username: "reupdegrove", score: 305, lotsBid: 13, maxBid: 39_750,
            wins: 0, losses: 12, seriousLostClose: 6, alreadyOnSubject: true,
            subjectMaxBid: 28_000, stillInMarket: true, recentWinner: false,
            latestActivity: Date(), reasons: "Already bidding on this listing ($28000)",
            evidence: nil, evidenceCommentIds: [], matchRank: 2)
        XCTAssertTrue(highBidder.confidenceLine.contains("already on this listing"))
        XCTAssertTrue(highBidder.displayEvidence.contains("Already on this listing"))
        XCTAssertTrue(highBidder.displayEvidence.contains("28,000") || highBidder.displayEvidence.contains("28000"))

        XCTAssertEqual(InMarketBuyers.Confidence.of(score: 435), .high)
        XCTAssertEqual(InMarketBuyers.Confidence.of(score: 280), .mediumHigh)
        XCTAssertEqual(InMarketBuyers.Confidence.of(score: 200), .medium)
        XCTAssertEqual(InMarketBuyers.Confidence.of(score: 199), .lower)
    }

    func testDecoderReadsSnakeCasePayloadAndCommentIds() throws {
        let json = """
        {"username":"Mainlymuscle","score":435,"lots_bid":17,"max_bid":95500,
         "wins":0,"losses":17,"serious_lost_close":7,"already_on_subject":false,
         "still_in_market":true,"recent_winner":false,
         "reasons":"Lost 7 serious bids on close comps in the vehicle's price band",
         "evidence":"1973 1973 Pontiac Firebird Trans Am 4-Speed lost $26455 cid=e4319691-e6c4-4364-81e9-51ea4f9f162e",
         "evidence_comment_ids":["e4319691-e6c4-4364-81e9-51ea4f9f162e"],
         "source_mark_label":"bat","match_rank":1}
        """.data(using: .utf8)!
        let row = try JSONDecoder().decode(InMarketBuyers.Row.self, from: json)
        XCTAssertEqual(row.username, "Mainlymuscle")
        XCTAssertEqual(row.score, 435)
        XCTAssertEqual(row.confidence, .high)
        XCTAssertEqual(row.evidenceCommentIds, ["e4319691-e6c4-4364-81e9-51ea4f9f162e"])
        XCTAssertEqual(row.maxBid, 95_500)
        XCTAssertFalse(row.alreadyOnSubject)
    }
}
