// ExploreCardDrillTests.swift — the words the Explore card's three doors put in their sheets:
// the absolute close in the reader's zone, time left to the second, the auction's length,
// the listing's host, and what VoiceOver says for each door.

import XCTest
@testable import NukeCapture

final class ExploreCardDrillTests: XCTestCase {
    private func item(kind: ExploreFeedItem.Kind = .live, amount: Double? = 45_000, endsAt: Date? = nil,
                      link: URL? = nil, listedAt: Date? = nil) -> ExploreFeedItem {
        ExploreFeedItem(id: "live:1", kind: kind, title: "1967 Chevrolet C10", image: "https://x/y.jpg", amount: amount,
                        amountLabel: "Current bid", endsAt: endsAt, source: "Bring a Trailer", location: nil, facts: nil,
                        seen: nil, vehicleId: nil, year: 1967, make: "Chevrolet", model: "C10", link: link, listedAt: listedAt)
    }

    func testPreciseRemainingCountsDownAndKeepsEndUnconfirmed() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let day: TimeInterval = 86_400, hour: TimeInterval = 3600, minute: TimeInterval = 60
        let twoDays: TimeInterval = 2 * day + 3 * hour + 4 * minute + 5
        let threeHours: TimeInterval = 3 * hour + 4 * minute + 5
        let fourMinutes: TimeInterval = 4 * minute + 5
        XCTAssertEqual(ExploreCardDrill.preciseRemaining(now.addingTimeInterval(twoDays), now: now), "2d 03h 04m 05s")
        XCTAssertEqual(ExploreCardDrill.preciseRemaining(now.addingTimeInterval(threeHours), now: now), "3h 04m 05s")
        XCTAssertEqual(ExploreCardDrill.preciseRemaining(now.addingTimeInterval(fourMinutes), now: now), "4m 05s")
        XCTAssertEqual(ExploreCardDrill.preciseRemaining(now.addingTimeInterval(9), now: now), "0m 09s")
        XCTAssertEqual(ExploreCardDrill.preciseRemaining(now, now: now), "Closing")
        XCTAssertEqual(ExploreCardDrill.preciseRemaining(now.addingTimeInterval(-60), now: now), "Closing")
        XCTAssertEqual(ExploreCardDrill.preciseRemaining(now.addingTimeInterval(-900), now: now), "Status unknown")
    }

    func testRunLengthNeedsBothEndsInOrder() {
        let listed = Date(timeIntervalSince1970: 0)
        let week: TimeInterval = 604_800, dayAndHour: TimeInterval = 90_000, fiveHours: TimeInterval = 18_000
        XCTAssertEqual(ExploreCardDrill.runLength(listed: listed, ends: listed.addingTimeInterval(week)), "7 days")
        XCTAssertEqual(ExploreCardDrill.runLength(listed: listed, ends: listed.addingTimeInterval(dayAndHour)), "1 day 1 hour")
        XCTAssertEqual(ExploreCardDrill.runLength(listed: listed, ends: listed.addingTimeInterval(fiveHours)), "5 hours")
        XCTAssertNil(ExploreCardDrill.runLength(listed: nil, ends: listed))
        XCTAssertNil(ExploreCardDrill.runLength(listed: listed, ends: nil))
        XCTAssertNil(ExploreCardDrill.runLength(listed: listed.addingTimeInterval(10), ends: listed))
    }

    func testAbsoluteCloseIsInTheGivenZone() {
        // 2026-11-10T19:45:00Z is 2:45 PM in New York (EST).
        let date = Date(timeIntervalSince1970: 1_794_339_900)
        let s = ExploreCardDrill.absolute(date, timeZone: TimeZone(identifier: "America/New_York")!,
                                          locale: Locale(identifier: "en_US"))
        XCTAssertTrue(s.contains("Nov 10"), s)
        XCTAssertTrue(s.contains("2026"), s)
        XCTAssertTrue(s.contains("2:45"), s)
        XCTAssertTrue(s.contains("PM"), s)
        XCTAssertTrue(s.contains("EST"), s)
    }

    func testHostDropsWwwAndNeedsALink() {
        XCTAssertEqual(ExploreCardDrill.host(URL(string: "https://www.BringATrailer.com/listing/x/")), "bringatrailer.com")
        XCTAssertEqual(ExploreCardDrill.host(URL(string: "https://sfbay.craigslist.org/a")), "sfbay.craigslist.org")
        XCTAssertNil(ExploreCardDrill.host(nil))
    }

    func testEachDoorHasItsOwnIdentityAndVoiceOverLabel() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let threeHoursFour: TimeInterval = 11_040
        let it = item(endsAt: now.addingTimeInterval(threeHoursFour))
        let ids = Set([ExploreCardDrill.Kind.source, .clock, .bid].map { ExploreCardDrill(kind: $0, item: it).id })
        XCTAssertEqual(ids.count, 3)
        XCTAssertEqual(ExploreCardDrill.accessibilityLabel(.source, item: it, now: now), "Source, Bring a Trailer")
        XCTAssertEqual(ExploreCardDrill.accessibilityLabel(.clock, item: it, now: now), "Time left, 3h 4m left")
        XCTAssertEqual(ExploreCardDrill.accessibilityLabel(.bid, item: it, now: now), "Current bid, $45,000")
        XCTAssertEqual(ExploreCardDrill.accessibilityLabel(.clock, item: item(), now: now), "Time left, close time unknown")
    }

    func testLiveItemCarriesItsListingTimeAndClassifiedsDoNot() {
        let listed = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(item(listedAt: listed).listedAt, listed)
        XCTAssertNil(item(kind: .classified).listedAt)
    }

    func testListingQualifiersKeepTheRolloverAndUseOnlyTheMatchingVenue() throws {
        let data = Data(#"""
        {"event_id":"offer","source":"craigslist","vehicle_id":"d75b6d59-ffed-4bd0-8af2-4631850e08f6",
         "year":1994,"make":"Ford","model":"RANGER XLT","region":"MT","odometer":"rolled_over",
         "asking_price":4900,"mileage":179037,"transmission":"automatic","drivetrain":"4wd","condition":"good",
         "position":{"family":"Ranger","family_id":"ranger","basis":"asked",
          "asked":{"year_from":1994,"year_to":1994,"n":91,"thin":false,"p50":2500,
          "by_source":{"Craigslist":38,"Other":54},"venues":{"Craigslist":{"n":38,"p50":3200}},"as_of":"2026-12-13T08:00:00Z"}}}
        """#.utf8)
        let row = try JSONDecoder().decode(AskRow.self, from: data)
        let card = ExploreFeedItem.from(row)
        XCTAssertEqual(card.cardSubject.model, "Ranger")
        XCTAssertEqual(card.model, "RANGER XLT")
        XCTAssertNil(card.miles)
        XCTAssertEqual(card.qualifiers.map(\.decal), ["ROLLOVER", "4×4", "AUTO", "MT"])
        let now = try XCTUnwrap(ProfileClock.date("2026-12-13T15:00:00Z"))
        XCTAssertEqual(card.comparableAsks(at: now)?.median, 2500)
        XCTAssertEqual(card.comparableAsks(at: now)?.count, 92)
        XCTAssertEqual(card.position?.asked?.n, 91)
        for total in [52, 55] {
            let mismatch = String(decoding: data, as: UTF8.self)
                .replacingOccurrences(of: "\"Other\":54", with: "\"Other\":\(total)")
            let altered = try JSONDecoder().decode(AskRow.self, from: Data(mismatch.utf8))
            XCTAssertNil(ExploreFeedItem.from(altered).comparableAsks(at: now))
        }
        XCTAssertEqual(card.venueAsks(at: now)?.median, 3200)
        XCTAssertEqual(card.venueAsks(at: now)?.count, 38)
        XCTAssertNil(card.venueAsks(at: now.addingTimeInterval(172800)))
        var wrong = row
        wrong.region = nil
        wrong.drivetrain = nil
        wrong.transmission = nil
        XCTAssertEqual(ListingQualifier.read(wrong).map(\.decal), ["ROLLOVER"])
        for change in [("\"craigslist\"", "\"ksl\""), ("\"n\":38", "\"n\":3"),
                       ("\"thin\":false", "\"thin\":true"), ("\"year_from\":1994", "\"year_from\":1993")] {
            let altered = String(decoding: data, as: UTF8.self).replacingOccurrences(of: change.0, with: change.1)
            let other = try JSONDecoder().decode(AskRow.self, from: Data(altered.utf8))
            XCTAssertNil(ExploreFeedItem.from(other).venueAsks(at: now))
        }
    }
    func testOfferDisclosureOverridesConflictingVehicleSpecsInEveryPrint() throws {
        let data = Data(#"""
        {"event_id":"project","source":"facebook_marketplace","year":1972,"make":"Chevrolet",
         "model":"C10","asking_price":2250,"title_status":"Missing","condition":" no engine or transmission ",
         "transmission":"automatic","drivetrain":"4wd"}
        """#.utf8)
        let face = try JSONDecoder().decode(CardFace.self, from: Data(#"""
        {"vehicle_id":"01ae5121-99fb-4e47-8504-5c36c9416c35","frame_key":"creature","frame_name":"Creature",
         "frame_rule":"r","headline_value":"240","headline_label":"HP","headline_basis":"record",
         "stats":[{"label":"Engine","value":"V8","field":"cylinders","basis":"record"},
                  {"label":"Title","value":"Clean","field":"title_status","basis":"record"},
                  {"label":"Trans","value":"automatic","field":"transmission","basis":"record"},
                  {"label":"Body","value":"Truck","field":"body","basis":"record"}],
         "photos":9,"seen":2,"vin_present":false,"cylinders":8}
        """#.utf8))
        let item = ExploreFeedItem.from(try JSONDecoder().decode(AskRow.self, from: data))
        XCTAssertEqual(item.offerDisclosure, "no title · no engine or transmission")
        XCTAssertTrue(item.qualifiers.isEmpty)
        let print = TradingCardPrint(item: item, face: face, foil: nil, rail: nil)
        XCTAssertNil(print.headline)
        XCTAssertEqual(print.stats.map(\.label), ["Body"])
        XCTAssertTrue(print.facts(besides: []).isEmpty)
        XCTAssertEqual(print.cells(4, claims: 2).map(\.label), ["Body"])
        XCTAssertEqual(face.cylinders, 8)
    }

    func testTitleAndConditionRetainSeparateMeanings() throws {
        let data = Data(#"""
        {"event_id":"project","source":"craigslist","asking_price":500,
         "title_status":"clean","condition":"salvage · ad says “frame is shot”"}
        """#.utf8)
        let item = ExploreFeedItem.from(try JSONDecoder().decode(AskRow.self, from: data))
        XCTAssertEqual(item.offerDisclosure, "clean title · salvage condition · ad says “frame is shot”")
    }

    func testUnknownBidAndHeadlineAreIndependentOfActivity() throws {
        let data = Data(#"["id",2002,"Jeep","Grand Cherokee",0,null,null,null,null,false,null,"Grand Cherokee 4&#215;4"]"#.utf8)
        let item = ExploreFeedItem.from(try JSONDecoder().decode(LiveAuction.self, from: data))
        XCTAssertEqual(item.title, "Grand Cherokee 4×4")
        // Bring a Trailer's board carries 0 before the first bid.
        XCTAssertEqual(item.displayedAmount, "No bids yet")
        XCTAssertEqual(TradingCardPrint(item: item, face: nil, foil: nil, rail: nil).amount, "No bids yet")
        let unknown = Data(#"["id",2002,"Jeep","Grand Cherokee",null,null,null,null,null,false,null,"Grand Cherokee"]"#.utf8)
        XCTAssertEqual(ExploreFeedItem.from(try JSONDecoder().decode(LiveAuction.self, from: unknown)).displayedAmount, "Amount unavailable")
    }

    /// The house board's last two slots (20261230051500): bids so far, and the opening price while there are none.
    func testALotNobodyHasBidOnSaysWhatItOpensAt() throws {
        func lot(_ bid: String, _ tail: String) throws -> ExploreFeedItem {
            let row = #"["id",2002,"Jeep","Wagoneer",\#(bid),"2030-01-01T00:00:00+00:00","2029-12-31T23:30:00+00:00",null,null,false,"https://www.ebay.com/itm/1","Wagoneer","ebay-motors","USD"\#(tail)]"#
            let decoder = JSONDecoder()
            decoder.userInfo[.houseRows] = true
            return ExploreFeedItem.from(try decoder.decode(LiveAuction.self, from: Data(row.utf8)))
        }
        let opens = try lot("null", ",0,5000")
        XCTAssertEqual([opens.amountLabel, opens.displayedAmount], ["Opens at", "$5,000"])
        XCTAssertNil(opens.amount, "an opening price is not a bid")
        XCTAssertEqual(TradingCardPrint(item: opens, face: nil, foil: nil, rail: nil).amount, "Opens at $5,000")
        XCTAssertEqual(ExploreCardOverlay.priceLabel(item: opens, now: Date(timeIntervalSince1970: 1_893_455_000)), "Opens at", "never \"bid on record\" in the last hour")

        XCTAssertEqual(try lot("null", ",0,null").displayedAmount, "No bids yet")
        let bid = try lot("700", ",4,null")
        XCTAssertEqual([bid.amountLabel, bid.displayedAmount], ["Current bid", "$700"])
        XCTAssertTrue(ExploreCardOverlay.priceLabel(item: bid, now: Date(timeIntervalSince1970: 1_893_455_000)).hasPrefix("Bid on record"))
        XCTAssertEqual(bid.bidCount, 4)
        XCTAssertEqual(try lot("null", ",null,null").displayedAmount, "Amount unavailable", "the reader didn't say")
        XCTAssertEqual(try lot("null", "").displayedAmount, "Amount unavailable", "an older board doesn't say")
    }
}
