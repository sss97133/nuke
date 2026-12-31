import XCTest
@testable import NukeCapture

/// The other auction houses beside Bring a Trailer's board: their row shape, the merge, and their money.
/// The fixture is LiveBoardScaleFixtures.twoHouseBoard: Collecting Cars (pounds, euros) and PCarMarket (dollars).
final class LiveHousesTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-24T18:00:00Z")!

    private func houses() throws -> LiveHouses { try LiveHouses.decode(LiveBoardScaleFixtures.twoHouseBoard(now: now)) }
    private func bat(_ n: Int = 3) throws -> LiveBoard {
        try JSONDecoder().decode(LiveBoard.self, from: LiveBoardScaleFixtures.bat(n, now: now))
    }
    private func lot(_ id: String, bid: Any, currency: Any, ends: String = "2026-12-25T00:00:00Z") throws -> LiveAuction {
        let row: [Any] = [id, 1970, "ford", "Escort", bid, ends, NSNull(), NSNull(), NSNull(), NSNull(), NSNull(), NSNull(),
                          "collecting-cars", currency]
        let decoder = JSONDecoder()
        decoder.userInfo[.houseRows] = true
        return try decoder.decode(LiveAuction.self, from: JSONSerialization.data(withJSONObject: row))
    }

    func testOneVehicleCanReturnWithANewListingUnitWithoutMovingTheBand() throws {
        let id = "00000000-0000-4000-9000-000000000002"
        let url = "https://bringatrailer.com/listing/auction-1"
        func row(_ listing: String) -> [Any] {
            [id, 1982, "DeLorean", "DMC-12", 26250, "2026-12-25T00:00:00Z", NSNull(), NSNull(),
             NSNull(), false, listing, "DMC-12", 19000, 31000, 46000, "a", 19]
        }
        let rows = [row(url + "/"), row(url + "-2"), row(url + "-3"), row(url + "-4"), row(url + "-5")]
        func board(_ units: Any) throws -> LiveBoard {
            try JSONDecoder().decode(LiveBoard.self, from: JSONSerialization.data(withJSONObject:
                ["auctions": rows, "bid_units": units]))
        }
        let b = try board([url: "GBP", url + "-2": "USD", url + "-3": "EUR",
                           url + "-4": NSNull(), url + "-5": ["wrong"]])
        XCTAssertEqual(b.auctions.map(\.currency), ["GBP", "USD", "EUR", "", ""])
        XCTAssertEqual(b.auctions.map(\.band?.p50), [nil, 31000, nil, nil, nil])
        XCTAssertEqual(b.skippedRows, 0)
        let first = b.auctions[0]
        XCTAssertEqual(ExploreFeedItem.from(first).displayedAmount, "£26,250")
        XCTAssertEqual(ExploreFeedItem.from(b.auctions[2]).displayedAmount, "€26,250")
        XCTAssertEqual(ExploreFeedItem.from(b.auctions[3]).displayedAmount, "26,250")
        XCTAssertFalse(LiveBidRange.range(of: first).includes(b.auctions[1]))
        let selected = LiveSelection(open: b.auctions, filter: .init(), finish: nil, now: now)
        XCTAssertTrue(selected.hasOtherBatBids)
        XCTAssertEqual(selected.batBids, 26250)
        let raw: [String: Any] = ["value": 26250, "unit": "GBP", "trust": 0.9,
                                  "source": ["kind": "listing", "method": "bid", "url": url]]
        let claim = try JSONDecoder().decode(Claim.self, from: JSONSerialization.data(withJSONObject: raw))
        XCTAssertEqual(VehicleLiveBanner.pulseUnit(26250, price: claim, lot: first), "GBP")
        XCTAssertEqual(VehicleLiveBanner.pulseUnit(26250, price: claim, lot: b.auctions[1]), "")
        XCTAssertEqual(VehicleLiveBanner.pulseUnit(27000, price: claim, lot: first), "")
        XCTAssertEqual(VehicleLiveBanner.bid(26250, currency: first.currency), "£26,250")
        XCTAssertEqual(VehicleLiveBanner.bid(26250, currency: ""), "26,250")
        let bid: [String: Any] = ["id": "r", "vehicle_id": id, "source_url": url, "house": "bringatrailer",
                                  "currency": "GBP", "event_kind": "bid", "bid_at": "2026-12-24T17:58:00Z",
                                  "ingested_at": "2026-12-24T17:59:00Z", "amount": 27000]
        let tape = try MarketTape.decode(JSONSerialization.data(withJSONObject:
            ["receipt_version": 2, "minutes": 30, "as_of": "2026-12-24T18:00:00Z", "bids": [bid]]))
        let window = MarketWindow(bat: b.auctions, houses: [], tape: tape, now: now)
        XCTAssertEqual(window.recorded.count, 1)
        XCTAssertEqual(window.recorded.first?.entry.lot.currency, "GBP")
        for bad in [NSNull(), [url: "XXX"], [url: "???"], ["missing": "USD"], ["GBP"]] as [Any] {
            let only = try board(bad)
            XCTAssertTrue(only.auctions.allSatisfy { $0.currency.isEmpty && $0.band == nil })
            XCTAssertTrue(MarketWindow(bat: only.auctions, houses: [], tape: tape, now: now).recorded.isEmpty)
        }
    }

    func testHouseRowsCarryHouseAndCurrencyAndNoVerdict() throws {
        let board = try houses()
        XCTAssertEqual(board.auctions.map(\.house), ["collecting-cars", "pcarmarket", "collecting-cars", "pcarmarket", "pcarmarket"],
                       "a house the board leaves out is dropped")
        XCTAssertEqual(board.auctions.map(\.currency), ["GBP", "USD", "EUR", "USD", "USD"], "lowercase and missing codes")
        XCTAssertEqual(board.auctions.prefix(2).map(\.houseName), ["Collecting Cars", "PCarMarket"])
        XCTAssertEqual(board.auctions[0].make, "JAGUAR")
        XCTAssertNil(board.auctions[3].currentBid)
        XCTAssertTrue(board.auctions.allSatisfy { $0.band == nil && $0.endsAtDate != nil })
        XCTAssertNil(try lot("nulls", bid: NSNull(), currency: NSNull()).listingUrl)
    }

    func testAMissingBoardOrAMovedColumnIsAFailureNotAnEmptyMarket() {
        XCTAssertThrowsError(try LiveHouses.decode(Data(#"{"houses":[]}"#.utf8)))
        let moved = BoardContract.houseColumns.map { $0 == "house" ? "currency" : $0 == "currency" ? "house" : $0 }
        let data = try! JSONSerialization.data(withJSONObject: ["columns": moved, "auctions": []])
        XCTAssertThrowsError(try LiveHouses.decode(data))
        XCTAssertEqual(BoardContract.houseColumns, LiveBoardScaleFixtures.houseColumns)
    }

    func testMergeListsEachLotOnceBringATrailerFirstEndingSoonest() throws {
        let b = try bat().auctions, h = try houses().auctions
        let merged = LiveHouses.merge(bat: b, houses: h)
        XCTAssertEqual(merged.count, 7)
        XCTAssertEqual(Set(merged.map(\.id)).count, 7)
        XCTAssertNil(merged.first { $0.id == b[1].id }?.house, "Bring a Trailer's row wins a lot both list")
        XCTAssertEqual(merged.compactMap(\.endsAtDate), merged.compactMap(\.endsAtDate).sorted())
        XCTAssertEqual(LiveHouses.merge(bat: b, houses: []).map(\.id), b.map(\.id), "a failed second read changes nothing")
        XCTAssertEqual(LiveHouses.merge(bat: [], houses: h).count, 5)
        let late = try lot("same", bid: 1, currency: "GBP", ends: "2026-12-26T00:00:00Z")
        let soon = try lot("same", bid: 2, currency: "GBP")
        XCTAssertEqual(LiveHouses.merge(bat: [], houses: [late, soon]).map(\.currentBid), [2])
    }

    func testAForeignAmountNeverPrintsADollarSign() throws {
        XCTAssertEqual(LiveMoney.text(41_500, currency: "GBP"), "£41,500")
        XCTAssertEqual(LiveMoney.text(41_500, currency: "EUR"), "€41,500")
        XCTAssertEqual(LiveMoney.text(41_500, currency: "AUD"), "AUD 41,500")
        XCTAssertEqual(LiveMoney.text(41_500, currency: "USD"), LiveBoardView.bidNumber(41_500))
        XCTAssertEqual(LiveMoney.text(nil, currency: "GBP"), LiveBoardView.bidNumber(nil))
        for code in ["GBP", "EUR", "JPY", "AUD", "CAD", "CHF", "SEK"] {
            for amount in [1.0, 999, 38_250, 1_250_000] {
                XCTAssertFalse(LiveMoney.text(amount, currency: code).contains("$"))
                XCTAssertFalse(LiveMoney.text(amount, currency: code, compact: true).contains("$"))
            }
            XCTAssertFalse(ExploreFeedItem.from(try lot("x", bid: 38_250, currency: code)).displayedAmount.contains("$"))
        }
    }

    func testRangesAndBidOrderKeepCurrenciesApart() throws {
        let pounds = try lot("gbp", bid: 5_000, currency: "GBP"), bigPounds = try lot("gbp2", bid: 90_000, currency: "GBP")
        let euros = try lot("eur", bid: 7_000, currency: "EUR"), dollars = try lot("usd", bid: 100, currency: "USD")
        let none = try lot("none", bid: NSNull(), currency: "GBP")
        XCTAssertTrue(LiveBidRange.otherCurrency.includes(pounds))
        XCTAssertFalse(LiveBidRange.under10k.includes(pounds))
        XCTAssertTrue(LiveBidRange.under10k.includes(dollars))
        XCTAssertTrue(LiveBidRange.unrecorded.includes(none))
        XCTAssertEqual(LiveAuctionOrder.bid.sorted([none, pounds, euros, bigPounds, dollars]).map(\.id), ["usd", "eur", "gbp2", "gbp", "none"])
        var tune = ExploreTuning()
        tune.priceMax = 10_000
        XCTAssertEqual(tune.apply([pounds, dollars].map(ExploreFeedItem.from)).map(\.id), ["live:usd"])
    }

    func testSelectionCountsHousesAndKeepsTheWeekAgoLineToBringATrailer() throws {
        let b = try bat().auctions
        let open = LiveBoard.open(LiveHouses.merge(bat: b, houses: try houses().auctions), at: now)
        let all = LiveSelection(open: open, filter: .init(), finish: nil, now: now)
        XCTAssertEqual(all.openCount, 7)
        XCTAssertEqual(all.houseCounts.map(\.name), ["Bring a Trailer", "Collecting Cars", "PCarMarket"])
        XCTAssertEqual(all.houseCounts.map(\.count), [3, 2, 2])
        XCTAssertEqual(all.batBids, b.reduce(0) { $0 + ($1.currentBid ?? 0) })
        XCTAssertEqual(all.windowCounts[.all], 7)
        XCTAssertEqual(all.lots.map(\.id), open.map(\.id))
        XCTAssertEqual(all.after(all.lots[0], count: 3).map(\.id), all.lots[1...3].map(\.id))
        let foreign = LiveSelection(open: open, filter: .init(range: .otherCurrency), finish: nil, now: now)
        XCTAssertEqual(foreign.lots.map(\.currency), ["GBP", "EUR"])
        XCTAssertEqual(foreign.windowedCount, 7)
        let jaguar = LiveSelection(open: open, filter: .init(make: "JAGUAR"), finish: nil, now: now)
        XCTAssertTrue(jaguar.lots.contains { $0.house == "collecting-cars" })
        XCTAssertEqual(jaguar.mapped.count, 7, "the map keeps the other makes")
    }

    func testExploreCardNamesTheHouseAndCarriesNoEstimate() throws {
        let item = ExploreFeedItem.from(try houses().auctions[0])
        XCTAssertEqual(item.source, "Collecting Cars")
        XCTAssertEqual(item.displayedAmount, "£41,500")
        XCTAssertEqual(ExplorePriceRail.make(item: item, estimate: nil, fresh: true), .plain(caption: nil))
        let ours = ExploreFeedItem.from(try bat().auctions[1])
        XCTAssertEqual(ours.source, "Bring a Trailer")
        XCTAssertNil(ours.house)
        XCTAssertEqual(ours.currency, "USD")
    }

    func testOneReadNeverMarksTheOtherReadsLotsUnavailable() throws {
        let b = ExploreFeedItem.from(try bat().auctions[0]), h = ExploreFeedItem.from(try houses().auctions[0])
        let after = ExploreFeedPaging.reconcileLive([b, h], current: [:], covers: { $0.house == nil })
        XCTAssertEqual(after.map(\.liveStatusUnavailable), [true, false])
        let other = ExploreFeedPaging.reconcileLive([b, h], current: [:], covers: { $0.house != nil })
        XCTAssertEqual(other.map(\.liveStatusUnavailable), [false, true])
    }

    func testTheWalkReachesUnshelvedLotsThatJoinedLater() throws {
        let cabinets = [CardCabinet(cabinet: 5, cabinet_label: "Commons", tier_key: nil, live: 1, asks: 0, live_ids: []),
                        CardCabinet(cabinet: 0, cabinet_label: "Not shelved yet", tier_key: nil, live: 0, asks: 0, live_ids: [])]
        XCTAssertNil(CardCabinets.next(after: 5, in: cabinets))
        XCTAssertEqual(CardCabinets.next(after: 5, in: CardCabinets.reaching(unshelved: 2, in: cabinets)), 0)
        XCTAssertEqual(CardCabinets.reaching(unshelved: 0, in: cabinets), cabinets)
    }

    /// The house board's last slot is when the lot was read. A bid withheld for an old read says so; a lot nobody
    /// has bid on, and a board that doesn't send the slot, read as before.
    func testAWithheldBidSaysWhenItWasChecked() throws {
        func line(_ tail: String, reserve: Bool = true) throws -> String {
            let row = #"["id",2002,"Jeep","Wagoneer",null,"2026-12-25T00:00:00+00:00",null,null,null,\#(!reserve),null,"Wagoneer","ebay-motors","USD"\#(tail)]"#
            let decoder = JSONDecoder()
            decoder.userInfo[.houseRows] = true
            return try decoder.decode(LiveAuction.self, from: Data(row.utf8)).noBidLine(now: now)
        }
        XCTAssertEqual(try line(#",null,5000,"2026-12-22T17:00:00.123456+00:00""#), "Bid checked 2d ago")
        XCTAssertEqual(try line(#",null,null,"2026-12-22T17:00:00Z""#, reserve: false), "Bid checked 2d ago · no reserve")
        XCTAssertEqual(try line(#",0,5000,"2026-12-24T17:00:00Z""#), "No bids yet · opens at $5,000", "read, and nobody has bid")
        XCTAssertEqual(try line(",null,5000,null"), "No bids yet · opens at $5,000", "no read on record")
        XCTAssertEqual(try line(",null,5000"), "No bids yet · opens at $5,000", "a board without the slot")
        XCTAssertEqual(try line(""), "No bids yet", "an older board")
    }

    /// The car's own page prints the reserve beside the bid, so it takes the time alone, and only for a withheld bid.
    func testTheCarsPageSaysWhenAWithheldBidWasChecked() throws {
        func checked(_ tail: String) throws -> String? {
            let row = #"["id",2002,"Jeep","Wagoneer",null,"2026-12-25T00:00:00+00:00",null,null,null,true,null,"Wagoneer","ebay-motors","USD"\#(tail)]"#
            let decoder = JSONDecoder(); decoder.userInfo[.houseRows] = true
            return try decoder.decode(LiveAuction.self, from: Data(row.utf8)).bidChecked(now: now)
        }
        XCTAssertEqual(try checked(#",null,null,"2026-12-22T17:00:00Z""#), "Bid checked 2d ago")
        XCTAssertNil(try checked(#",0,5000,"2026-12-24T17:00:00Z""#), "nobody has bid")
        XCTAssertNil(try checked(",null,5000,null"), "no read on record")
    }

    func testASaleSaysWhenItsAmountIncludesThePremium() {
        XCTAssertEqual(SaleAmount.premium("gross_incl_premium"), "includes buyer's premium")
        XCTAssertNil(SaleAmount.premium("hammer")); XCTAssertNil(SaleAmount.premium(nil))
    }

    /// 1,100 Bring a Trailer lots alone, then with 1,900 more: the decode off the main thread, and the work the
    /// Live board does on it when a read lands or a filter changes.
    func testTimings() throws {
        let one = LiveBoardScaleFixtures.bat(1_100, now: now), two = LiveBoardScaleFixtures.houses(1_900, now: now)
        let b = try JSONDecoder().decode(LiveBoard.self, from: one).auctions, h = try LiveHouses.decode(two).auctions
        XCTAssertEqual(h.count, 1_900)
        let decode = try LiveBoardTimingTests.median { _ = try LiveHouses.decode(two) }
        func select(_ houses: [LiveAuction]) -> Double {
            LiveBoardTimingTests.median {
                let open = LiveBoard.open(LiveHouses.merge(bat: b, houses: houses), at: now)
                _ = LiveSelection(open: open, filter: .init(), finish: nil, now: now)
            }
        }
        let alone = select([]), both = select(h)
        let cards = LiveBoardTimingTests.median { _ = h.map(ExploreFeedItem.from) }
        print("TIMING houses 1900 rows \(two.count) bytes, check+decode \(String(format: "%.1f", decode)) ms")
        print("TIMING merge+select 1100 lots \(String(format: "%.1f", alone)) ms, 3000 lots \(String(format: "%.1f", both)) ms; 1900 cards \(String(format: "%.1f", cards)) ms")
        XCTAssertLessThan(both, 1_000)
    }
}
