import XCTest
@testable import NukeCapture

final class PossibleBuyersTests: XCTestCase {
    private let eventId = "20f5a874-7ab5-465d-80b3-8fdc5bbf8e0b"

    /// The 19 comments ingested for the live Trans Am lot on 2026-12-01.
    private func todayComments() -> [PossibleBuyers.Comment] {
        let rows: [(String, String, String, Double?, String)] = [
            ("nbbeep", "bid", "USD $4,000 bid placed by nbbeep", 4_000, "2026-11-30T23:32:32Z"),
            ("Gmmuscleusa", "observation", "Talk about a come up! Started life as a lowly inline 6 Firebird, now it goes down the road as a Trans Am.", nil, "2026-11-30T23:42:53Z"),
            ("GooseGas83", "bid", "USD $5,000 bid placed by GooseGas83", 5_000, "2026-11-30T23:50:32Z"),
            ("Craven", "question", "Is the original motor still available? Jk jk. Whew", nil, "2026-12-01T00:26:02Z"),
            ("brooksgn", "observation", "I'd remove the SD from the shaker but otherwise this is a perfect build.", nil, "2026-12-01T01:04:33Z"),
            ("The1969Judge", "bid", "USD $17,200 bid placed by The1969Judge", 17_200, "2026-12-01T01:11:25Z"),
            ("David2201", "bid", "USD $20,000 bid placed by David2201", 20_000, "2026-12-01T01:32:27Z"),
            ("stugottz", "observation", "Awesome TA build that looks like she'd be pure fun.", nil, "2026-12-01T01:35:42Z"),
            ("K.P.", "observation", "Great job on the transformation to the final product.", nil, "2026-12-01T04:01:20Z"),
            ("Ep90266", "observation", "Bad to the bone clone!", nil, "2026-12-01T05:08:52Z"),
            ("ICU_UCME", "question", "You have pic s before primer in original paint n body. Gear ratio.", nil, "2026-12-01T11:04:51Z"),
            ("Dollycat3", "observation", "What an absolutely wonderful build, I love everything about it.", nil, "2026-12-01T14:16:18Z"),
            ("johnnyvett", "observation", "Very nice attention to detail. Average person would think it was the real deal.", nil, "2026-12-01T15:22:10Z"),
            ("61vet", "observation", "That was a nice conversion. Beautiful car. Good luck.", nil, "2026-12-01T15:44:23Z"),
            ("TransAmDrifter", "observation", "Please advise if the rear quarters were replaced.", nil, "2026-12-01T16:13:13Z"),
            ("pontvtt", "observation", "Concerned with fitment of fender's, hood, front-end panel and door gaps.", nil, "2026-12-01T17:12:35Z"),
            ("joseyfnwales", "observation", "aftermarket front fenders, fender flairs and spoilers im assuming why there is s", nil, "2026-12-01T17:17:00Z"),
            ("pontvtt", "question", "Transmission appears to have a 7/8- inch countershaft.", nil, "2026-12-01T17:21:43Z"),
            ("reupdegrove", "bid", "USD $28,000 bid placed by reupdegrove", 28_000, "2026-12-01T17:40:27Z"),
        ]
        return rows.enumerated().map { index, row in
            PossibleBuyers.Comment(id: "c\(index)", auctionEventId: eventId, sourceURL: nil,
                                   author: row.0, text: row.2, type: row.1, bidAmount: row.3, postedAt: row.4)
        }
    }

    func testReaderNameAndVersionAreStable() {
        XCTAssertEqual(PossibleBuyers.reader, "possible_buyers_v1")
        XCTAssertEqual(PossibleBuyers.version, 1)
    }

    func testTodaysLotRanksBiddersThenQuestionsThenCommenters() {
        let rows = PossibleBuyers.rows(comments: todayComments(), auctionEventId: eventId)
        XCTAssertEqual(rows.map(\.username), [
            "reupdegrove", "David2201", "The1969Judge", "GooseGas83", "nbbeep",
            "pontvtt", "ICU_UCME", "Craven",
            "joseyfnwales", "TransAmDrifter", "61vet", "johnnyvett", "Dollycat3",
            "Ep90266", "K.P.", "stugottz", "brooksgn", "Gmmuscleusa",
        ])
        XCTAssertEqual(rows.first?.role, .leadingBid)
        XCTAssertEqual(rows.first?.confidence, .high)
        XCTAssertEqual(rows.first?.bidAmount, 28_000)
        XCTAssertTrue(rows.first!.evidence.contains("28,000") || rows.first!.evidence.contains("28000"))
        XCTAssertEqual(rows[1].role, .bid)
        XCTAssertEqual(rows[1].confidence, .mediumHigh)
        XCTAssertEqual(rows[5].username, "pontvtt")
        XCTAssertEqual(rows[5].role, .question)
        XCTAssertEqual(rows[5].confidence, .medium)
        XCTAssertTrue(rows[5].evidence.hasPrefix("Asked:"))
        XCTAssertEqual(Set(rows.filter { $0.role == .comment }.map(\.confidence)), [.lower])
        // pontvtt both commented and asked — one row, as a question-asker.
        XCTAssertEqual(rows.filter { $0.username == "pontvtt" }.count, 1)
        XCTAssertTrue(rows.allSatisfy { $0.sourceMarkLabel == "bat" })
        XCTAssertFalse(PossibleBuyers.attribution.lowercased().contains("nuke user"))
        XCTAssertTrue(PossibleBuyers.attribution.lowercased().contains("not nuke"))
    }

    func testABidderWhoAlsoAskedAppearsOnceAsABidder() {
        let comments = todayComments() + [
            PossibleBuyers.Comment(id: "q", auctionEventId: eventId, sourceURL: nil,
                                   author: "reupdegrove", text: "Does it have a roll cage?",
                                   type: "question", bidAmount: nil, postedAt: "2026-12-01T17:41:00Z"),
        ]
        let rows = PossibleBuyers.rows(comments: comments, auctionEventId: eventId)
        XCTAssertEqual(rows.filter { $0.username == "reupdegrove" }.count, 1)
        XCTAssertEqual(rows.first?.username, "reupdegrove")
        XCTAssertEqual(rows.first?.role, .leadingBid)
    }

    func testAnonymousAndSellerRowsAreOmittedAndOtherAuctionsAreOutOfScope() {
        let comments: [PossibleBuyers.Comment] = [
            .init(id: "1", auctionEventId: eventId, sourceURL: nil, author: "Anonymous",
                  text: "Nice", type: "observation", bidAmount: nil, postedAt: "2026-12-01T12:00:00Z"),
            .init(id: "2", auctionEventId: eventId, sourceURL: nil, author: "skylarwilliams (The Seller)",
                  text: "Thanks", type: "seller_response", bidAmount: nil, postedAt: "2026-12-01T12:01:00Z"),
            .init(id: "3", auctionEventId: "other-event", sourceURL: nil, author: "intruder",
                  text: "USD $99,000 bid placed", type: "bid", bidAmount: 99_000, postedAt: "2026-12-01T12:02:00Z"),
            .init(id: "4", auctionEventId: eventId, sourceURL: nil, author: "realbuyer",
                  text: "USD $1,000 bid placed", type: "bid", bidAmount: 1_000, postedAt: "2026-12-01T12:03:00Z"),
        ]
        let rows = PossibleBuyers.rows(comments: comments, auctionEventId: eventId)
        XCTAssertEqual(rows.map(\.username), ["realbuyer"])
        XCTAssertEqual(rows.first?.role, .leadingBid)
    }
}
