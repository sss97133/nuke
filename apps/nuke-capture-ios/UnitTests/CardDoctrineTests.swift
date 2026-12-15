// CardDoctrineTests.swift — the zone doctrine as the phone draws it: the state plate's palette case, where the price
// sits in its band, the engagement cells, and the built-in palette copy against the migration's rows.

import XCTest
@testable import NukeCapture

private func lot(endsIn hours: Double = 150, amount: Double? = 25_436, noReserve: Bool = false,
                 band: LiveAuction.Band? = nil) -> ExploreFeedItem {
    var out = ExploreFeedItem(id: "live:8b715b1b-dd83-4a18-8e90-91edeafe71c3", kind: .live,
                              title: "4,200-Mile 2009 Chevrolet Corvette GT1 Championship Edition Coupe 4LT 6-Speed",
                              image: nil, amount: amount, amountLabel: "Current bid",
                              endsAt: Date().addingTimeInterval(hours * 3600), source: "Bring a Trailer", location: nil,
                              facts: nil, seen: nil, vehicleId: nil, year: 2009, make: "Chevrolet", model: "Corvette",
                              link: nil)
    out.noReserve = noReserve
    out.band = band
    return out
}

/// The Corvette's band as market_pulse_live returned it on 2026-12-04 (p10 23,900, p50 30,250, p90 50,500, 73 sales).
private let corvetteBand = LiveAuction.Band(p10: 23_900, p50: 30_250, p90: 50_500, tier: "b", comps: 73)

final class CardStatePaletteTests: XCTestCase {
    func testFinalDayTakesOverInsideTwentyFourHours() {
        let now = Date()
        XCTAssertEqual(CardZonePalettes.stateCase(lot(endsIn: 150), now: now), "live")
        XCTAssertEqual(CardZonePalettes.stateCase(lot(endsIn: 23), now: now), "final_day")
        XCTAssertEqual(CardZonePalettes.stateCase(lot(endsIn: 23, noReserve: true), now: now), "final_day")
        XCTAssertEqual(CardZonePalettes.stateCase(lot(endsIn: 150, noReserve: true), now: now), "live_no_reserve")
        XCTAssertEqual(CardZonePalettes.stateCase(lot(endsIn: -1), now: now), "ended")
    }

    /// The built-in copy must say what the migration's rows say, case for case and value for value.
    func testBuiltInPalettesMatchTheMigration() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let dir = root.appendingPathComponent("supabase/migrations")
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        guard let file = files.first(where: { $0.hasSuffix("_card_zone_doctrine_and_lot_engagement.sql") }) else {
            throw XCTSkip("the doctrine migration is not in this checkout")
        }
        let sql = try String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8)
        for row in CardZonePalettes.builtIn {
            let fill = row.fill_hex.map { "'\($0)'" } ?? "NULL"
            let accent = row.accent_hex.map { "'\($0)'" } ?? "NULL"
            let needle = "('\(row.palette_key)','\(row.case_key)',"
            guard let r = sql.range(of: needle) else { return XCTFail("no row for \(row.palette_key)/\(row.case_key)") }
            let line = sql[r.lowerBound...].prefix(while: { $0 != "\n" })
            let compact = line.replacingOccurrences(of: " ", with: "")
            XCTAssertTrue(compact.contains("\(fill),'\(row.ink_hex)',\(accent)"),
                          "\(row.palette_key)/\(row.case_key) differs from the migration: \(line)")
        }
    }
}

final class CardBandPositionTests: XCTestCase {
    func testTheCorvetteSitsInTheLowHalf() throws {
        let a = try XCTUnwrap(CardAnalysis.make(item: lot(band: corvetteBand), estimate: nil))
        XCTAssertEqual(a.position, .lowHalf)
        XCTAssertEqual(a.verdict, "Bid between the low end and the median of 73 similar sales")
    }

    func testEveryPositionHasItsSentence() throws {
        let cases: [(Double, CardAnalysis.Position, String)] = [
            (20_000, .belowLow, "Bid under the low end of 73 similar sales"),
            (40_000, .highHalf, "Bid between the median and the high end of 73 similar sales"),
            (60_000, .aboveHigh, "Bid over the high end of 73 similar sales"),
        ]
        for (amount, position, words) in cases {
            let a = try XCTUnwrap(CardAnalysis.make(item: lot(amount: amount, band: corvetteBand), estimate: nil))
            XCTAssertEqual(a.position, position)
            XCTAssertEqual(a.verdict, words)
        }
    }

    func testNoBidNoSentence() throws {
        let a = try XCTUnwrap(CardAnalysis.make(item: lot(amount: nil, band: corvetteBand), estimate: nil))
        XCTAssertNil(a.position)
        XCTAssertNil(a.verdict)
    }

    func testEveryPositionHasAPaletteRow() {
        for p in [CardAnalysis.Position.belowLow, .lowHalf, .highHalf, .aboveHigh] {
            XCTAssertNotNil(CardZonePalettes.row("band", p.rawValue, in: []), p.rawValue)
        }
        XCTAssertNotNil(CardZonePalettes.row("band", "no_band", in: []))
    }
}

final class CardEngagementTests: XCTestCase {
    private func decode(_ json: String) throws -> CardLotEngagement {
        try JSONDecoder().decode(CardLotEngagement.self, from: Data(json.utf8))
    }

    func testMixedLotBatchPreservesUnknownsAndPageEvidence() throws {
        let json = """
        [{"vehicle_id":"\(UUID())","thread_read_at":"2026-12-04T11:05:00Z","bids":0,"comments":3},
         {"vehicle_id":"\(UUID())","bids":null,"bids_24h":null,"bidders":null,"comments":null,
          "comments_24h":null,"questions":null,"seller_replies":null,"thread_read_at":null,
          "views":626,"watchers":122,"page_read_at":"2026-12-04T11:00:00Z"},
         {"vehicle_id":"\(UUID())","thread_read_at":"2026-12-04T11:05:00Z","comments":2,"questions":1},
         {"vehicle_id":"\(UUID())"}]
        """
        let rows = try JSONDecoder().decode([CardLotEngagement].self, from: Data(json.utf8))
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(rows[0].cells.map(\.value), ["0", "–", "3", "–"])
        let page = rows[1]
        XCTAssertNil(page.bids)
        XCTAssertEqual(page.cells.map(\.value), ["–", "–", "–", "122"])
        let evidence = try XCTUnwrap(page.evidence(for: page.vehicleId))
        XCTAssertTrue(evidence.contains("122 watching"))
        XCTAssertFalse(evidence.contains("Discussion"))
        XCTAssertEqual(VehicleMarketBlock.itemRows(page, stateSaysNoBids: true).map(\.key), ["views", "watchers"])
        XCTAssertEqual(rows[2].cells.map(\.value), ["–", "–", "2", "–"])
        XCTAssertEqual(rows[2].cells[2].sub, "1 Q")
        XCTAssertTrue(rows[3].isEmpty)
    }

    func testCellsInTheDoctrinesOrder() throws {
        let e = try decode("""
        {"vehicle_id":"8b715b1b-dd83-4a18-8e90-91edeafe71c3","bids":14,"bids_24h":3,"bidders":9,"comments":38,
         "comments_24h":5,"questions":4,"seller_replies":6,"last_posted_at":"2026-12-04T11:00:00+00:00",
         "thread_read_at":"2026-12-04T11:05:00+00:00","views":7800,"watchers":322,"watch_rate":0.0413,
         "page_basis":"venue listing page"}
        """)
        XCTAssertFalse(e.isEmpty)
        XCTAssertEqual(e.cells.map(\.key), ["bids", "bidders", "comments", "watchers"])
        XCTAssertEqual(e.cells[0].value, "14")
        XCTAssertEqual(e.cells[0].sub, "+3 24h")
        XCTAssertEqual(e.cells[2].sub, "4 Q")
        XCTAssertEqual(e.cells[3].value, 322.formatted())
        XCTAssertNotNil(e.cells[3].sub)
    }

    /// No thread read: counts print a dash, never a zero the reader did not see.
    func testNoThreadPrintsDashes() throws {
        let e = try decode("""
        {"vehicle_id":"8b715b1b-dd83-4a18-8e90-91edeafe71c3","bids":0,"bids_24h":0,"bidders":0,"comments":0,
         "comments_24h":0,"questions":0,"seller_replies":0,"last_posted_at":null,"thread_read_at":null,
         "views":null,"watchers":322,"watch_rate":null,"page_basis":"venue listing page"}
        """)
        XCTAssertFalse(e.isEmpty)
        XCTAssertEqual(e.cells[0].value, "–")
        XCTAssertEqual(e.cells[3].value, 322.formatted())
    }

    func testNothingOnFileYieldsTheRow() throws {
        let e = try decode("""
        {"vehicle_id":"8b715b1b-dd83-4a18-8e90-91edeafe71c3","bids":0,"bids_24h":0,"bidders":0,"comments":0,
         "comments_24h":0,"questions":0,"seller_replies":0,"last_posted_at":null,"thread_read_at":null,
         "views":null,"watchers":null,"watch_rate":null,"page_basis":null}
        """)
        XCTAssertTrue(e.isEmpty)
    }
}

/// No datum prints twice (card_zone_datums): the level is horsepower only, and the claims line drops what a spec
/// already says and the crawler's seen date.
@MainActor
final class CardNoRepeatTests: XCTestCase {
    private func print(facts: String?) -> TradingCardPrint {
        let car = TradingCardFixtures.car("house")   // stats: Engine 455ci V8, Trans, Miles 13,000, …
        let o = car.print.item
        let item = ExploreFeedItem(id: o.id, kind: .classified, title: o.title, image: nil, amount: 12_500, amountLabel: "Asking",
                                   endsAt: nil, source: "Craigslist", location: nil, facts: facts,
                                   seen: "seen Dec 4, 2026", vehicleId: o.vehicleId, year: o.year, make: o.make,
                                   model: o.model, link: nil)
        return TradingCardPrint(item: item, face: car.print.face, foil: car.print.foil, rail: nil)
    }

    func testTheClaimsLineDropsPrintedSpecsAndTheSeenDate() {
        XCTAssertEqual(print(facts: "13,000 mi · good").note, "good")
        XCTAssertNil(print(facts: "13,000 mi").note)
        XCTAssertNil(print(facts: nil).note)
    }

    func testTheLevelIsHorsepowerOnly() {
        let hp = TradingCardFixtures.car("house").print
        XCTAssertEqual(hp.headline?.label, "HP")
        XCTAssertFalse(hp.headlineIsYear)
    }
}

final class CardPlaceholderClaimTests: XCTestCase {
    func testAnEmptyFieldWrittenAsAWordIsNotAClaim() {
        for v in ["UNSPECIFIED", "Unknown", "n/a", " none "] { XCTAssertTrue(TradingCardPrint.placeholder(v), v) }
        for v in ["Clean", "Dealer", "Salvage"] { XCTAssertFalse(TradingCardPrint.placeholder(v), v) }
    }
}
