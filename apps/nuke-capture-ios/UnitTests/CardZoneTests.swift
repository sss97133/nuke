import XCTest
@testable import NukeCapture

final class CardZoneTests: XCTestCase {
    /// A vehicle_card_face row as PostgREST returns it, with a listing claim folded (vehicle_card_claims).
    private func face(_ headlineBasis: String = "listing.cylinders", extra: String = "") -> CardFace {
        try! JSONDecoder().decode(CardFace.self, from: Data("""
        {"vehicle_id":"01ae5121-99fb-4e47-8504-5c36c9416c35","frame_key":"creature","frame_name":"Creature",
         "frame_rule":"r","headline_value":"6","headline_label":"CYL","headline_basis":"\(headlineBasis)",
         "horsepower":null,"torque":null,
         "stats":[{"label":"Engine","value":"6 cyl","field":"cylinders","basis":"listing"},
                  {"label":"Trans","value":"automatic","field":"transmission","basis":"record"},
                  {"label":"Cond","value":"good","field":"condition","basis":"listing"}],
         "trim":null,"body":"minivan","photos":9,"seen":2,"vin_present":false,"vin_confidence":null,
         "card_no":null,"card_total":null,"cylinders":6,"condition":"good","engine_text":"4.3 l v6","title_status":"clean","fuel":"gas",
         "interior":null,"claim_observation_id":"975fd752-20c2-42dd-a005-ca7c2cb0823b",
         "claim_url":"https://www.craigslist.org/view/d/x/y","claim_at":"2026-12-02T23:06:56.992+00:00",
         "claim_trust":0.45\(extra)}
        """.utf8))
    }

    func testDecodesTheClaimsAndTheirCitation() {
        let f = face()
        XCTAssertEqual(f.cylinders, 6)
        XCTAssertEqual(f.condition, "good")
        XCTAssertEqual(f.engineText, "4.3 l v6")
        XCTAssertEqual(f.titleStatus, "clean")
        XCTAssertEqual(f.claimTrust, 0.45)
        XCTAssertEqual(f.stats.first?.basis, "listing")
        XCTAssertEqual(f.stats[1].field, "transmission")
    }

    func testOldReaderRowStillDecodes() {
        // The reader before the claims fold: stats without field or basis, no claim columns.
        let f = try! JSONDecoder().decode(CardFace.self, from: Data("""
        {"vehicle_id":"01ae5121-99fb-4e47-8504-5c36c9416c35","stats":[{"label":"Miles","value":"14,000"}],
         "photos":0,"seen":0,"vin_present":false}
        """.utf8))
        XCTAssertNil(f.stats.first?.field)
        XCTAssertNil(f.cylinders)
        XCTAssertNil(f.claimURL)
    }

    func testEachZoneNamesItsSource() {
        let f = face()
        XCTAssertEqual(CardZoneSource.of(CardZoneTap(zone: "bar", stat: f.stats[0]), face: f), .listing(field: "cylinders"))
        XCTAssertEqual(CardZoneSource.of(CardZoneTap(zone: "bar", stat: f.stats[1]), face: f), .record(field: "transmission"))
        XCTAssertEqual(CardZoneSource.of(CardZoneTap(zone: "figure"), face: f), .listing(field: "cylinders"))
        XCTAssertEqual(CardZoneSource.of(CardZoneTap(zone: "figure"), face: face("listing.engine_text")),
                       .listing(field: "engine_text"))
        XCTAssertEqual(CardZoneSource.of(CardZoneTap(zone: "figure"), face: face("vehicles.horsepower")),
                       .record(field: "horsepower"))
        // The state tab is the card_state_marks row: its source is the mark's reader, not a vehicle column.
        XCTAssertEqual(CardZoneSource.of(CardZoneTap(zone: "state"), face: f), .reader)
        XCTAssertEqual(CardZoneSource.of(CardZoneTap(zone: "counts"), face: f), .reader)
        // A count cell has no field: it is the reader's, never a guessed column.
        XCTAssertEqual(CardZoneSource.of(CardZoneTap(zone: "counts", stat: f.counts.first), face: f), .reader)
    }

    func testSalesDateRequiresTheCorrectFoldAndAUsableRefresh() throws {
        let now = try XCTUnwrap(ProfileClock.date("2026-12-13T23:00:00Z"))
        let stamp = "2026-12-13T07:31:44.907096+00:00"
        func clock(_ raw: String, _ measure: String = "confirmed_sale_v1") -> String {
            let receipt = LedgerRefreshReceipt(refreshed_at: raw, populations: .init(
                measure: measure, public_records: nil, mapped_sales: nil, by_house: nil))
            return CardZonePresentation.salesClock(receipt, now: now)
        }
        let date = try XCTUnwrap(ProfileClock.date(stamp))
        XCTAssertEqual(clock(stamp), "Sales refreshed " + date.formatted(date: .abbreviated, time: .shortened))
        for value in [clock(stamp, "inventory"), clock("unknown"), clock("2026-12-14T01:00:00Z"),
                      CardZonePresentation.salesClock(nil, now: now)] {
            XCTAssertEqual(value, "Sales refresh date unknown")
        }
    }

    func testPanelDatesReadAsDays() {
        XCTAssertNotNil(CardZonePanel.day("2026-12-02T23:06:56.992+00:00"))
        XCTAssertNotNil(CardZonePanel.day("2026-12-02T23:06:56Z"))
        XCTAssertNil(CardZonePanel.day("not a date"))
    }

    func testRuleFallsBackToEveryFrameRow() {
        let rows = [
            CardZoneRule(frame_key: "*", zone_key: "figure", ord: 3, school_element: "HP", conversion: "c",
                         reader: "r", reasoning: "w"),
            CardZoneRule(frame_key: "battle", zone_key: "figure", ord: 3, school_element: "Power", conversion: "c",
                         reader: "r", reasoning: "w"),
        ]
        XCTAssertEqual(CardZoneRules.rule("figure", frame: .battle, in: rows)?.school_element, "Power")
        XCTAssertEqual(CardZoneRules.rule("figure", frame: .house, in: rows)?.school_element, "HP")
        XCTAssertNil(CardZoneRules.rule("weakness", frame: .house, in: rows))
    }
}

/// The listing's claims the card prints by name: seller, title, cylinders (card_frame_zones seller, title, cylinders).
final class CardClaimsLineTests: XCTestCase {
    /// A headline that is the cylinder count says it once, whichever source the count came from.
    func testCylinderHeadlineIsNotRepeatedAsAFact() throws {
        let ask = Data(#"{"event_id":"a","source":"craigslist","year":1992,"make":"Honda","model":"Accord","asking_price":2250}"#.utf8)
        let item = ExploreFeedItem.from(try JSONDecoder().decode(AskRow.self, from: ask))
        func facts(_ value: String, _ label: String, _ basis: String) throws -> [String] {
            let face = try JSONDecoder().decode(CardFace.self, from: Data("""
            {"vehicle_id":"01ae5121-99fb-4e47-8504-5c36c9416c35","headline_value":"\(value)","headline_label":"\(label)",
             "headline_basis":"\(basis)","stats":[],"photos":1,"seen":1,"vin_present":false,"cylinders":4}
            """.utf8))
            return TradingCardPrint(item: item, face: face, foil: nil, rail: nil).facts(besides: []).map(\.label)
        }
        for basis in ["listing.cylinders", "vehicles.engine_type", "listing.description (stated)"] {
            XCTAssertEqual(try facts("4", "CYL", basis), [], basis)
        }
        XCTAssertEqual(try facts("1992", "YR", "vehicles.year"), ["Cyl"])
    }

    func testListingBasedFactsKeepTheirReportQualification() {
        XCTAssertEqual(CardFace.Stat(label: "Seller", value: "Dealer", field: "seller_type", basis: "listing").presentationLabel, "Seller report")
        XCTAssertEqual(CardFace.Stat(label: "Title", value: "Clean", field: "title_status", basis: "record").presentationLabel, "Title")
    }

    func testCornerPreservesTitleAlternativesAndPrivateSellerEvidence() {
        let title = "Rebuilt, rebuildable & reconstructed"
        let report = CardFace.Stat(label: "Title", value: title, field: "title_status", basis: "listing")
        XCTAssertEqual(report.cornerReport, "Title report · " + title)
        let role = CardFace.Stat(label: "Seller", value: "Private seller", field: "seller_type", basis: "listing")
        XCTAssertEqual(role.cornerReport, "Seller report · Private")
        XCTAssertEqual(role.value, "Private seller")
        XCTAssertEqual(CardFace.zone(of: report), "title")
        XCTAssertEqual(CardFace.zone(of: role), "seller")
    }

    private func face(stats: String, cylinders: String = "8", seller: String = "\"dealer\"") -> CardFace {
        try! JSONDecoder().decode(CardFace.self, from: Data("""
        {"vehicle_id":"01ae5121-99fb-4e47-8504-5c36c9416c35","frame_key":"house","stats":[\(stats)],
         "photos":0,"seen":0,"vin_present":false,"cylinders":\(cylinders),"seller_type":\(seller),
         "claim_url":"https://www.ebay.com/itm/1","claim_at":"2026-12-03T10:00:00+00:00","claim_trust":0.5}
        """.utf8))
    }
    private let engineV8 = #"{"label":"Engine","value":"5.7L Gas V8","field":"engine_size","basis":"record"}"#
    private let engineBare = #"{"label":"Engine","value":"5.7L","field":"engine_size","basis":"record"}"#
    private let titleListing = #"{"label":"Title","value":"salvage","field":"title_status","basis":"listing"}"#
    private let titleRecord = #"{"label":"Title","value":"Clean","field":"title_status","basis":"record"}"#

    func testDecodesSellerType() {
        XCTAssertEqual(face(stats: engineV8).sellerType, "dealer")
        XCTAssertNil(face(stats: engineV8, seller: "null").sellerType)
    }

    func testFactsCarryFieldAndBasis() {
        let f = face(stats: [engineBare, titleListing].joined(separator: ","))
        let facts = f.listingFacts(engineShown: "5.7L")
        XCTAssertEqual(facts.map(\.label), ["Seller", "Title", "Cyl"])
        XCTAssertEqual(facts.map(\.value), ["Dealer", "Salvage", "8"])
        XCTAssertEqual(facts.map(\.field), ["seller_type", "title_status", "cylinders"])
        XCTAssertEqual(facts.map(\.basis), ["listing", "listing", "listing"])
        // A title the vehicle row states keeps its record basis, so its tap cites the record, not the listing.
        XCTAssertEqual(face(stats: titleRecord).listingFacts().first { $0.label == "Title" }?.basis, "record")
    }

    func testBlanksAreLeftOutNeverGuessed() {
        let f = face(stats: "", cylinders: "null", seller: "\"  \"")
        XCTAssertTrue(f.listingFacts().isEmpty)
        // A form's "no answer" is a blank: 2,359 of 49,405 folded faces carried Title UNSPECIFIED (2026-12-03).
        let unspecified = #"{"label":"Title","value":"UNSPECIFIED","field":"title_status","basis":"record"}"#
        XCTAssertFalse(face(stats: unspecified).listingFacts().contains { $0.label == "Title" })
    }

    func testCylindersNotRepeatedWhereTheEngineNamesThem() {
        let f = face(stats: engineV8)
        XCTAssertFalse(f.listingFacts(engineShown: "5.7L Gas V8").contains { $0.label == "Cyl" })
        XCTAssertTrue(f.listingFacts(engineShown: "5.7L").contains { $0.label == "Cyl" })
        XCTAssertTrue(CardFace.engineNamesCylinders("INLINE 4", 4))
        XCTAssertTrue(CardFace.engineNamesCylinders("8 cyl", 8))
        XCTAssertTrue(CardFace.engineNamesCylinders("2.5L Gas I6", 6))
        XCTAssertFalse(CardFace.engineNamesCylinders("6.0L Gas V8", 6))
        XCTAssertFalse(CardFace.engineNamesCylinders(nil, 8))
    }

    func testEachClaimOpensItsOwnZoneAndSource() {
        let f = face(stats: [engineBare, titleRecord].joined(separator: ","))
        let facts = f.listingFacts()
        XCTAssertEqual(facts.map(CardFace.zone(of:)), ["seller", "title", "cylinders"])
        XCTAssertEqual(CardZoneSource.of(CardZoneTap(zone: "seller", stat: facts[0]), face: f), .listing(field: "seller_type"))
        XCTAssertEqual(CardZoneSource.of(CardZoneTap(zone: "title", stat: facts[1]), face: f), .record(field: "title_status"))
        XCTAssertEqual(CardZoneSource.of(CardZoneTap(zone: "cylinders"), face: f), .listing(field: "cylinders"))
        // A spec cell that is not a claim stays the bar's.
        XCTAssertEqual(CardFace.zone(of: f.stats[0]), "bar")
        // A zone the car has no value for reads from the rule's reader, never a guessed column.
        XCTAssertEqual(CardZoneSource.of(CardZoneTap(zone: "seller"), face: face(stats: "", seller: "null")), .reader)
    }
}
