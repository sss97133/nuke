// CardMarksTests.swift — the printed card's state mark, its analysis line, and the rule that every zone it prints taps.

import XCTest
@testable import NukeCapture

private func feedItem(kind: ExploreFeedItem.Kind = .live, amount: Double? = 45_000, endsAt: Date? = Date().addingTimeInterval(3600),
                      noReserve: Bool = false, unavailable: Bool = false, band: LiveAuction.Band? = nil,
                      position: AskPosition? = nil) -> ExploreFeedItem {
    var out = ExploreFeedItem(id: kind == .live ? "live:00000000-0000-4000-8000-000000000001" : "ask:1", kind: kind,
                              title: "1973 Pontiac Firebird", image: "https://x/y.jpg", amount: amount,
                              amountLabel: kind == .live ? "Current bid" : "Asking", endsAt: kind == .live ? endsAt : nil,
                              source: kind == .live ? "Bring a Trailer" : "Craigslist", location: "Las Vegas, NV",
                              facts: noReserve ? "No reserve" : nil, seen: nil, vehicleId: nil,
                              year: 1973, make: "Pontiac", model: "Firebird", link: URL(string: "https://example.com/l"))
    out.noReserve = noReserve
    out.liveStatusUnavailable = unavailable
    out.band = band
    out.position = position
    return out
}

private func estimate(_ est: Double = 48_000, low: Double = 40_000, high: Double = 55_000) -> FinishEstimate {
    FinishEstimate(vehicleId: "00000000-0000-4000-8000-000000000001", estimate: est, low: low, high: high, grade: "B",
                   coverage: 0.8, sentence: nil, estimatedAt: Date(), bidAtEstimate: 45_000, compsThrough: nil)
}

private func soldPosition(sales: Int = 12, thin: Bool = false) -> AskPosition {
    let json = """
    {"family":"Firebird","cohort":"1970-81","match":"decade","sales":\(sales),"p25":20000,"p50":30000,"p75":40000,
     "rank":"within","basis":"sold",
     "sold":{"n":\(sales),"thin":\(thin),"p25":20000,"p50":30000,"p75":40000}}
    """
    return try! JSONDecoder().decode(AskPosition.self, from: Data(json.utf8))
}

final class CardStateMarkTests: XCTestCase {
    private let now = Date()

    func testStatePickFollowsTheRows() {
        XCTAssertEqual(CardStatePick.key(feedItem(unavailable: true), now: now), "status_unknown")
        XCTAssertEqual(CardStatePick.key(feedItem(noReserve: true), now: now), "live_no_reserve")
        XCTAssertEqual(CardStatePick.key(feedItem(), now: now), "live")
        XCTAssertEqual(CardStatePick.key(feedItem(endsAt: now.addingTimeInterval(-60)), now: now), "ended")
        // A no-reserve lot past its end is ended: the bidding is over either way.
        XCTAssertEqual(CardStatePick.key(feedItem(endsAt: now.addingTimeInterval(-60), noReserve: true), now: now), "ended")
        XCTAssertEqual(CardStatePick.key(feedItem(kind: .classified), now: now), "for_sale")
        // Status unknown outranks everything (rule order 1).
        XCTAssertEqual(CardStatePick.key(feedItem(endsAt: now.addingTimeInterval(-60), unavailable: true), now: now), "status_unknown")
        // On the open board with no end recorded: open.
        XCTAssertEqual(CardStatePick.key(feedItem(endsAt: nil), now: now), "live")
    }

    func testEveryPickHasABuiltInMark() {
        let keys = ["status_unknown", "live_no_reserve", "live", "ended", "for_sale"]
        XCTAssertEqual(CardStateMarks.builtIn.map(\.state_key), keys)
        XCTAssertEqual(CardStateMarks.builtIn.map(\.ord), [1, 2, 3, 4, 5])
        for key in keys {
            let m = CardStateMarks.mark(key, in: [])
            XCTAssertNotNil(m, key)
            XCTAssertNotNil(UIImage(systemName: m!.symbol), "\(key): SF Symbol \(m!.symbol) does not exist")
        }
    }

    func testTableRowsWinOverTheBuiltInCopy() throws {
        let rows = try JSONDecoder().decode([CardStateMark].self, from: Data("""
        [{"state_key":"live","ord":3,"label":"Bidding","symbol":"hammer","rule":"r","reader":"x","reasoning":"w"}]
        """.utf8))
        XCTAssertEqual(CardStateMarks.mark("live", in: rows)?.label, "Bidding")
        // A key the table lacks falls back to the built-in row.
        XCTAssertEqual(CardStateMarks.mark("for_sale", in: rows)?.label, "For sale")
    }

    func testNoReserveIsNotPrintedTwice() {
        let p = TradingCardPrint(item: feedItem(noReserve: true), face: nil, foil: nil, rail: nil)
        XCTAssertNil(p.note)
        let ask = TradingCardPrint(item: { var i = feedItem(kind: .classified); i = ExploreFeedItem(
            id: i.id, kind: i.kind, title: i.title, image: i.image, amount: i.amount, amountLabel: i.amountLabel, endsAt: nil,
            source: i.source, location: i.location, facts: "Clean title", seen: nil, vehicleId: nil, year: 1973,
            make: "Pontiac", model: "Firebird", link: nil); return i }(), face: nil, foil: nil, rail: nil)
        XCTAssertEqual(ask.note, "Clean title")
    }
}

final class CardAnalysisTests: XCTestCase {
    private let band = LiveAuction.Band(p10: 30_000, p50: 42_000, p90: 60_000, tier: "mid", comps: 14)

    func testEstimateWinsWhenTheBoardIsFresh() {
        let a = CardAnalysis.make(item: feedItem(band: band), estimate: estimate())
        XCTAssertEqual(a?.basis, .estimate)
        XCTAssertEqual(a?.lead, "Est. $48k")
        XCTAssertEqual(a?.range, "$40k–$55k")
        XCTAssertEqual(a?.at, 45_000)
        XCTAssertEqual(a?.mid, 48_000)
        // The bid sits inside the band on the bar.
        if let a, let m = a.marker { XCTAssertTrue(m > a.bandStart && m < a.bandEnd) } else { XCTFail("no marker") }
    }

    func testBandWhenThereIsNoEstimate() {
        let a = CardAnalysis.make(item: feedItem(band: band), estimate: nil)
        XCTAssertEqual(a?.basis, .band)
        XCTAssertEqual(a?.lead, "14 sales")
        XCTAssertEqual(a?.range, "$30k–$60k")
        // A band read with no comp count never says "0 sales".
        let bare = LiveAuction.Band(p10: 30_000, p50: 42_000, p90: 60_000, tier: "", comps: 0)
        XCTAssertEqual(CardAnalysis.make(item: feedItem(band: bare), estimate: nil)?.lead, "Sold range")
    }

    func testNoBidStillShowsTheRangeWithoutAMarker() {
        let a = CardAnalysis.make(item: feedItem(amount: 0, band: band), estimate: nil)
        XCTAssertNotNil(a)
        XCTAssertNil(a?.marker)
    }

    func testHonestAbsence() {
        XCTAssertNil(CardAnalysis.make(item: feedItem(), estimate: nil))
        XCTAssertNil(CardAnalysis.make(item: feedItem(unavailable: true, band: band), estimate: estimate()))
        // An ask under the rail's gate: fewer than five sales or a thin slice prints nothing.
        XCTAssertNil(CardAnalysis.make(item: feedItem(kind: .classified, position: soldPosition(sales: 3)), estimate: nil))
        XCTAssertNil(CardAnalysis.make(item: feedItem(kind: .classified, position: soldPosition(thin: true)), estimate: nil))
    }

    func testAskAgainstItsSoldSlice() {
        let a = CardAnalysis.make(item: feedItem(kind: .classified, amount: 18_000, position: soldPosition()), estimate: nil)
        XCTAssertEqual(a?.basis, .ask)
        XCTAssertEqual(a?.lead, "12 sales")
        XCTAssertEqual(a?.range, "$20k–$40k")
        // Under the slice: the marker sits left of the band.
        if let a, let m = a.marker { XCTAssertLessThan(m, a.bandStart) } else { XCTFail("no marker") }
    }

    func testTheLineReplacesThePhrase() {
        let rail = ExplorePriceRail.projected(bid: 45_000, estimate: estimate(), fresh: true)
        XCTAssertNotNil(TradingCardPrint(item: feedItem(), face: nil, foil: nil, rail: rail).phrase)
        XCTAssertNil(TradingCardPrint(item: feedItem(), face: nil, foil: nil, rail: rail, estimate: estimate()).phrase)
    }

    func testWhySheetExplainsABandOnlyLot() {
        let rows = ExploreWhyStack.rows(item: feedItem(band: band), estimate: nil, fresh: false)
        XCTAssertTrue(rows.contains { $0.label == "Similar sales" && $0.value == "14" })
        XCTAssertTrue(rows.contains { $0.label == "Sales band" })
    }
}

/// "All zones must be clickable" (Skylar, 2026-12-04): every zone a frame prints routes somewhere, on every card.
final class CardZoneRoutingTests: XCTestCase {
    private func kit(_ item: ExploreFeedItem, frame: TradingCardFrame, doors: Bool, log: @escaping (String) -> Void) -> CardKit {
        CardKit(u: 6, print: TradingCardPrint(item: item, face: nil, foil: nil, rail: nil),
                onOpen: { log("profile") },
                onPrice: doors ? { log("price") } : nil,
                onDrill: doors ? { d in log(d.kind.rawValue) } : nil,
                openURL: { _ in log("url") },
                onZone: { t in log("panel:" + t.zone) },
                frame: frame,
                onWhy: doors ? { log("why") } : nil)
    }

    func testClassifiedLocationLabelOpensCountyInEachRuleFrame() throws {
        let data = Data(#"{"event_id":"fixture","vehicle_id":"10000000-0000-4000-8000-000000000001","source":"fixture","ask":1234,"location":"Las Vegas, NV"}"#.utf8)
        let item = ExploreFeedItem.from(try JSONDecoder().decode(AskRow.self, from: data))
        XCTAssertEqual(item.location, "Las Vegas, NV")
        XCTAssertNotNil(item.vehicleId)
        XCTAssertNil(item.endsAt)
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../Sources/NukeCapture/TradingCard.swift").standardized
        let src = try String(contentsOf: url, encoding: .utf8)
        for frame in TradingCardFrame.allCases where frame != .graded {
            // Trace the printed pin to its actual key. Both location and move2 are declared.
            let prefix = "private struct \(frame.rawValue.capitalized)Frame: View"
            let start = try XCTUnwrap(src.range(of: prefix))
            let body = src[start.upperBound...].components(separatedBy: "\n// MARK:").first ?? ""
            let pins = body.components(separatedBy: "\n").filter { $0.contains(#"systemName: "mappin.and.ellipse""#) }
            XCTAssertEqual(pins.count, 1, frame.rawValue)
            let key = try XCTUnwrap(pins.first?.split(separator: "\"").dropFirst().first.map(String.init))
            XCTAssertEqual(key, "location", frame.rawValue)
            var hits: [String] = []
            kit(item, frame: frame, doors: true) { hits.append($0) }.action(key)?()
            kit(item, frame: frame, doors: false) { hits.append($0) }.action(key)?()
            kit(feedItem(kind: .classified), frame: frame, doors: true) { hits.append($0) }.action(key)?()
            XCTAssertEqual(hits, ["county", "panel:location", "panel:location"], frame.rawValue)
        }
    }

    func testEveryPrintedZoneTapsOnEveryCard() {
        let items = [feedItem(), feedItem(noReserve: true), feedItem(endsAt: Date().addingTimeInterval(-60)),
                     feedItem(unavailable: true), feedItem(kind: .classified), feedItem(kind: .classified, amount: nil)]
        for frame in TradingCardFrame.allCases {
            for item in items {
                for doors in [true, false] {
                    var hits: [String] = []
                    let k = kit(item, frame: frame, doors: doors) { hits.append($0) }
                    for key in frame.printedZones {
                        // The one exemption: a stale bid (status unavailable) is not a door without its price sheet.
                        if key == .move, item.liveStatusUnavailable, !doors { XCTAssertNil(k.action("move")); continue }
                        guard let act = k.action(key.rawValue) else {
                            XCTFail("\(frame.rawValue) prints '\(key.rawValue)' with no tap (\(item.id), doors \(doors))")
                            continue
                        }
                        act()
                        XCTAssertFalse(hits.last?.hasPrefix("url") ?? false, "\(key.rawValue) leaves the app")
                    }
                }
            }
        }
    }

    func testRoutesGoWhereTheirContentSays() {
        var hits: [String] = []
        let live = kit(feedItem(), frame: .house, doors: true) { hits.append($0) }
        for key in ["name", "art", "move", "analysis", "move2", "source", "credit", "state", "make", "set"] {
            live.action(key)?()
        }
        XCTAssertEqual(hits, ["profile", "profile", "price", "why", "clock", "source", "source", "panel:state", "panel:make",
                              "panel:set"])
        // An ask has no clock: its second move opens the move2 panel; without doors every door falls back to its panel.
        hits = []
        kit(feedItem(kind: .classified), frame: .house, doors: true) { hits.append($0) }.action("move2")?()
        kit(feedItem(), frame: .house, doors: false) { hits.append($0) }.action("analysis")?()
        kit(feedItem(unavailable: true), frame: .house, doors: true) { hits.append($0) }.action("move2")?()
        XCTAssertEqual(hits, ["panel:move2", "panel:analysis", "panel:move2"])
        // The creature's evidence letters open the move panel, not the price (zone(_:panel:)).
        XCTAssertTrue(try! String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../Sources/NukeCapture/TradingCard.swift").standardized, encoding: .utf8)
            .contains(#"k.zone("move", panel: true, costDots(evidence))"#))
    }

    /// The frames' source matches their declarations: every zone key a frame's body prints is one it declares, and
    /// every frame prints the owner's zones (state mark, venue mark, analysis, name, price, set line). The page bar and
    /// photo counter are not zones (they ride the pager with hit testing off, PR #4452).
    func testFramesPrintOnlyDeclaredZonesAndTheRequiredOnes() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../Sources/NukeCapture/TradingCard.swift").standardized
        let src = try String(contentsOf: url, encoding: .utf8)
        let names: [TradingCardFrame: String] = [.creature: "CreatureFrame", .battle: "BattleFrame", .stages: "StagesFrame",
                                                 .tech: "TechFrame", .house: "HouseFrame", .arcane: "ArcaneFrame",
                                                 .graded: "GradedFrame"]
        let doors: [String: CardZoneKey] = ["k.name(": .name, "k.price(": .move, "k.clock(": .move2, "k.source(": .source,
                                            "k.sourceMark(": .source, "k.built(": .set, "k.stateMark(": .state,
                                            "k.analysis(": .analysis, "k.makeMark(": .make, "k.window(": .art,
                                            "CardFace.zone(of:": .bar, "k.facts(": .seller,
                                            // The drawn frames' shared doors (TradingCard.swift, "What the four drawn
                                            // frames share"): the state plate, the band block, the compact bar, the art.
                                            "CardStatePlate(": .state, "k.bandBlock(": .analysis, "k.compactBar(": .analysis,
                                            "k.flexWindow(": .art]
        for (frame, name) in names {
            guard let start = src.range(of: "private struct \(name): View") else { XCTFail("no \(name)"); continue }
            let rest = src[start.upperBound...]
            let body = String(rest[..<(rest.range(of: "\n// MARK:")?.lowerBound ?? rest.endIndex)])
            var printed = Set<CardZoneKey>()
            let re = try NSRegularExpression(pattern: #"zone\("([a-z0-9]+)""#)
            for m in re.matches(in: body, range: NSRange(body.startIndex..., in: body)) {
                let key = String(body[Range(m.range(at: 1), in: body)!])
                guard let k = CardZoneKey(rawValue: key) else { XCTFail("\(name) prints unknown zone '\(key)'"); continue }
                printed.insert(k)
            }
            for (call, key) in doors where body.contains(call) { printed.insert(key) }
            if frame == .tech { printed.insert(.art) }  // full-bleed art, laid without k.window
            if frame == .battle { printed.insert(.art) }
            XCTAssertTrue(printed.isSubset(of: frame.printedZones),
                          "\(name) prints undeclared zones \(printed.subtracting(frame.printedZones).map(\.rawValue))")
            // The case selection explains itself in the set panel. A grade is never a price analysis.
            let required: Set<CardZoneKey> = frame == .graded ? [.state, .source, .set, .make, .name, .move, .move2, .art, .imprint, .engagement]
                                                              : [.state, .source, .analysis, .name, .move, .set, .art]
            XCTAssertTrue(required.isSubset(of: printed), "\(name) is missing \(required.subtracting(printed).map(\.rawValue))")
            // The old untappable prints are gone: a bare make wordmark, the venue's initial, the phase word.
            XCTAssertFalse(body.contains("MakeIdentityView("), "\(name) prints a make wordmark outside its zone")
            XCTAssertFalse(body.contains("venueInitial"), "\(name) prints the venue's initial instead of its mark")
            XCTAssertFalse(body.contains("Text(p.phase"), "\(name) prints the phase without the state mark")
        }
        XCTAssertNil(CardZoneKey(rawValue: "pages"))
        XCTAssertNil(CardZoneKey(rawValue: "counter"))
    }
}

final class MakeMarketStatsTests: XCTestCase {
    private func decode(_ json: String) -> MakeMarketStats {
        try! JSONDecoder().decode(MakeMarketStats.self, from: Data(json.utf8))
    }

    func testLineIsListingsAndShareSoldNeverAPrice() {
        let s = decode(#"{"total_listings":708,"sell_through_pct":0.78,"median_price":20250,"avg_price":24488,"top_models":[]}"#)
        XCTAssertEqual(s.line, "708 listings · 78% sold")
        XCTAssertFalse(s.line!.contains("$"))
        XCTAssertEqual(decode(#"{"total_listings":1}"#).line, "1 listing")
        XCTAssertEqual(decode(#"{"sell_through_pct":0.5}"#).line, "50% sold")
        // A share outside 0…1 is not a fraction: it is left out, never printed as 7800%.
        XCTAssertNil(decode(#"{"total_listings":0,"sell_through_pct":78}"#).line)
    }

    func testModelsAreMostListedFirstAndCleaned() {
        let s = decode(#"{"top_models":[{"model":"280z","count":122,"avg_price":1},{"model":"240z","count":256},{"model":" ","count":9},{"model":"510","count":0},{"model":"260z","count":35},{"model":"1600","count":35},{"model":"620","count":10},{"model":"2000","count":22}]}"#)
        XCTAssertEqual(s.models().map(\.model), ["240z", "280z", "1600", "260z", "2000"])
        XCTAssertEqual(s.models(2).map(\.count), [256, 122])
        XCTAssertEqual(decode("{}").models(), [])
    }

    func testFixtureBackendAnswersTheMakeReader() {
        // The make panel's read has a fixture answer: the panel never waits on the network in a fixture launch.
        let src = try! String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../Sources/NukeCapture/Debug/FixtureBackend.swift").standardized, encoding: .utf8)
        XCTAssertTrue(src.contains(#"case "get_make_market_stats":"#))
    }
}
