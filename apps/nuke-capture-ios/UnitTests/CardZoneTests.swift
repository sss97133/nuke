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
        XCTAssertEqual(CardZoneSource.of(CardZoneTap(zone: "state"), face: f), .record(field: "canonical_body_style"))
        XCTAssertEqual(CardZoneSource.of(CardZoneTap(zone: "counts"), face: f), .reader)
        // A count cell has no field: it is the reader's, never a guessed column.
        XCTAssertEqual(CardZoneSource.of(CardZoneTap(zone: "counts", stat: f.counts.first), face: f), .reader)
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
