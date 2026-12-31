import XCTest
@testable import NukeCapture

final class CardShowcaseTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_767_312_000) // 2026-01-02T00:00:00Z
    let id = UUID(uuidString: "10000000-0000-4000-8000-000000000001")!
    let stamp = "2026-01-01T22:00:00Z"

    private func decode<T: Decodable>(_ type: T.Type, _ fields: [String: Any]) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: fields))
    }

    private func lot(_ source: String) -> ExploreFeedItem {
        ExploreFeedItem(id: "live:" + id.uuidString, kind: .live, title: "Test", image: nil,
                        amount: 1_000_000, amountLabel: "Current bid", endsAt: now.addingTimeInterval(3600),
                        source: source, location: nil, facts: nil, seen: nil,
                        vehicleId: id, year: 1957, make: nil, model: nil,
                        link: URL(string: "https://example.test/lot/1"), ingestedAt: now.addingTimeInterval(-86400))
    }

    private func room(bidders: Int = 7) throws -> CardLotEngagement {
        try decode(CardLotEngagement.self, [
            "vehicle_id": id.uuidString, "bids": 10, "bidders": bidders, "watchers": 2599,
            "bids_24h": 3, "comments": 84, "comments_24h": 2, "questions": 9, "seller_replies": 13,
            "thread_read_at": stamp, "page_read_at": stamp, "page_basis": "the live listing's page"
        ])
    }

    private func group(_ attention: String = "top_quartile", premium: Bool = false) throws -> CardCohort {
        try decode(CardCohort.self, [
            "vehicle_id": id.uuidString, "cohort_key": "test", "cohort_label": "Test",
            "cabinet": premium ? 2 : 1, "cabinet_label": premium ? "Premium case" : "Top case",
            "dress_tier": premium ? "premium" : "grail", "as_of": stamp,
            "points": ["identity": ["case": "resolved"], "engagement": ["case": attention]]
        ])
    }

    func testPresentationRequiresEvidenceBeyondPriceAndDealerName() throws {
        for source in ["Private seller", "Dealer", "Unfamiliar venue"] {
            var item = lot(source)
            let face = try decode(CardFace.self, ["vehicle_id": id.uuidString, "frame_key": "tech", "seller_type": source])
            let evidence = try room()
            let cohort = try group()
            let pick = CardShowcase.select(item: item, face: face, foil: nil, cohort: cohort, room: evidence, now: now)
            XCTAssertEqual(pick?.bidders, 7)
            XCTAssertEqual(TradingCardChoice.frame(pinned: "rule", face: face, showcase: pick != nil), .graded)
            XCTAssertNil(CardShowcase.select(item: item, face: face, foil: nil, cohort: try group("middle"), room: evidence, now: now))
            XCTAssertNil(CardShowcase.select(item: item, face: face, foil: nil, cohort: try group(premium: true), room: evidence, now: now))
            XCTAssertNil(CardShowcase.select(item: item, face: face, foil: nil, cohort: cohort, room: try room(bidders: 1), now: now))
            XCTAssertNil(CardShowcase.select(item: item, face: face, foil: nil, cohort: cohort, room: nil, now: now))
            XCTAssertNil(CardShowcase.select(item: item, face: face, foil: nil, cohort: cohort, room: evidence, now: now.addingTimeInterval(3601)))
            var old = cohort
            old.asOf = "2025-12-01T22:00:00Z"
            XCTAssertNil(CardShowcase.select(item: item, face: face, foil: nil, cohort: old, room: evidence, now: now))
            item.liveStatusUnavailable = true
            XCTAssertNil(CardShowcase.select(item: item, face: face, foil: nil, cohort: cohort, room: evidence, now: now))
        }
    }

    func testEngagementDoorUsesThePrintedVehicleAndDistinguishesTheClocks() throws {
        let activity = try room()
        let value = try XCTUnwrap(activity.evidence(for: id))
        for word in ["7 bidders", "84 comments", "Discussion", "Page"] { XCTAssertTrue(value.contains(word)) }
        XCTAssertNil(activity.evidence(for: UUID()))
        XCTAssertNil(activity.evidence(for: nil))
    }

    /// The two owner examples are synthetic tests of the presentation, never listings.
    private func offer(_ family: String, _ year: Int, _ price: Int, spread: Int = 0, count: Int = 20,
                       cheaper: Int = 1, verified: String? = nil, includeSale: Bool = true) throws -> ExploreFeedItem {
        let sample: [String: Any] = ["year_from": year - spread, "year_to": year, "n": count, "by_source": ["Craigslist": count], "thin": false,
                                    "p25": 14000, "p50": 45000, "p75": 65000, "at_or_below": cheaper, "as_of": stamp]
        var position: [String: Any] = ["family": family, "family_id": id.uuidString, "basis": "asked", "asked": sample]
        if includeSale { position["sold"] = sample }
        let row = try decode(AskRow.self, [
            "event_id": "test", "vehicle_id": id.uuidString, "source": "craigslist",
            "url": "https://www.craigslist.org/view/d/fixture/1234", "year": year,
            "asking_price": price, "witnessed_at": verified ?? stamp, "live_until": "2026-01-03T22:00:00Z",
            "low_ask_until": "2026-01-03T08:00:00Z", "model": family, "position": position
        ])
        return ExploreFeedItem.from(row)
    }

    func testFindsAreOffersWithTwoInspectableSamplesAndNoConditionClaim() throws {
        for item in [try offer("Corvette", 1965, 4000), try offer("Charger", 1970, 10000)] {
            let line = try XCTUnwrap(item.lowAsk(at: now))
            XCTAssertTrue(line.contains("1 of 20"))
            XCTAssertFalse(line.localizedCaseInsensitiveContains("rust free"))
            let rows = ExploreWhyStack.rows(item: item, estimate: nil, fresh: false, now: now)
            XCTAssertEqual(rows.first?.value, line)
            XCTAssertEqual(rows.compactMap(\.url), [try XCTUnwrap(item.link)])
            XCTAssertEqual(rows.dropFirst().first?.url, item.link)
            XCTAssertTrue(rows.contains { $0.label.contains("20 asks") })
            XCTAssertTrue(rows.contains { $0.label.contains("20 sales") })
            XCTAssertNil(item.lowAsk(at: now.addingTimeInterval(2 * 86400)))
            XCTAssertNil(TradingCardPrint(item: item, face: nil, foil: nil, rail: nil).grade)
        }
    }

    func testThePhoneCannotMakeOrExtendAClassification() throws {
        var car = try offer("Corvette", 1972, 5500, count: 22, cheaper: 0)
        let expires = try XCTUnwrap(car.lowAskUntil)
        XCTAssertLessThan(expires, try XCTUnwrap(car.askExpires))
        XCTAssertFalse(car.showsLowAsk(at: expires))
        car.lowAskUntil = nil
        XCTAssertNil(car.lowAsk(at: now))
        XCTAssertFalse(car.showsLowAsk(at: now))
    }

    func testOnlyAnOutrightLowGetsACoverCallout() throws {
        let low = try offer("Corvette", 1972, 5500, count: 22, cheaper: 0)
        XCTAssertTrue(low.showsLowAsk(at: now))
        let tied = try offer("Mustang", 2025, 8000, count: 83, cheaper: 7)
        XCTAssertNotNil(tied.lowAsk(at: now))
        XCTAssertFalse(tied.showsLowAsk(at: now))
        XCTAssertFalse(low.showsLowAsk(at: now.addingTimeInterval(4 * 86400)))
    }

    func testOnlyComparableMilesAndActualAsks() throws {
        for flag in ["broken", "rolled_over", "exempt"] {
            let row = try decode(AskRow.self, ["event_id": "test", "listing_mileage": 10345,
                                              "odometer": flag, "price_kind": "current_bid"])
            let item = ExploreFeedItem.from(row)
            XCTAssertNil(item.miles)
            XCTAssertEqual(item.priceKind, "current_bid")
            let note = try XCTUnwrap(item.odometerNote)
            XCTAssertTrue(row.listingFacts.contains(note))
            XCTAssertEqual(note.contains("10,345"), flag == "rolled_over")
            let why = ExploreWhyStack.rows(item: item, estimate: nil, fresh: false, now: now)
            XCTAssertTrue(why.contains { $0.value == note })
        }
        var offer = try offer("Corvette", 1965, 4000)
        offer.priceKind = "current_bid"
        XCTAssertNil(offer.lowAsk(at: now))
    }

    func testThinOldMixedYearAndOrdinaryAsksGetNoDistinction() throws {
        for item in [try offer("Charger", 1970, 10000, spread: 9),
                     try offer("Charger", 1970, 10000, count: 9),
                     try offer("Charger", 1970, 10000, cheaper: 4),
                     try offer("Charger", 1970, 10000, includeSale: false),
                     try offer("Charger", 1970, 10000, verified: "2025-12-01T00:00:00Z"),
                     try offer("Charger", 1970, 14000),
                     try offer("Charger", 1970, 1234)] {
            XCTAssertNil(item.lowAsk(at: now))
        }
    }
}
