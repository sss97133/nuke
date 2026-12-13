import XCTest
@testable import NukeCapture

/// The phone's market line against the web's (MarketLine.tsx). Fixtures, both captured 2026-12-10:
/// - market-pace-series-ford-mustang-20261210.json: market_pace_series(p_brand => 'Ford', p_family_key => the Mustang
///   family key) read logged out with the publishable key, after #4736 deployed.
/// - market-line-web-strings-ford-mustang-20261210.json: what the web component prints for that response, from the
///   web's own exported parsePaceSeries, visiblePoints, paceText and changeText (bundled and run in node), for every
///   range and measure: the face, the first and last day, the visible point count and five pinned days.
/// One response, two renderers, the same words.
final class MarketLineTests: XCTestCase {
    private func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "json"), "\(name).json not bundled")
        return try Data(contentsOf: url)
    }

    private func series() throws -> PaceSeries {
        try XCTUnwrap(PaceSeries.parse(data: fixture("market-pace-series-ford-mustang-20261210")))
    }

    func testDecodesTheCapturedReader() throws {
        let s = try series()
        XCTAssertEqual(s.houses, ["Bring a Trailer", "Mecum", "Bonhams"])
        XCTAssertEqual(s.settlingFrom, "2026-12-10")
        XCTAssertEqual(s.lastSettled, "2026-12-09")
        XCTAssertEqual(s.windowDays, 30)
        XCTAssertEqual(s.days.count, 367)
        XCTAssertEqual(s.weeks.count, 1331)
        XCTAssertEqual(Set(s.ranges.keys), Set(MarketRange.allCases))
        let y1 = try XCTUnwrap(s.ranges[.y1])
        XCTAssertEqual(y1.start, "2025-12-09")
        XCTAssertEqual(y1.paceNEnd, 4.2)
        XCTAssertEqual(y1.changeN, -0.1429)
        XCTAssertTrue(y1.enough)
        // ALL has no change (20261210114100): from the first measured month it is mostly the growth of capture.
        XCTAssertNil(s.ranges[.all]?.changeN)
        XCTAssertNil(s.ranges[.all]?.changeUsd)
        // A settling day carries its counts and no pace.
        let today = try XCTUnwrap(s.days.last)
        XCTAssertEqual(today.day, "2026-12-10")
        XCTAssertNil(today.paceN)
        XCTAssertTrue(s.isSettling(today))
    }

    func testHouseMovementCountsWithholdUnreconciledOrUnsupportedComparisons() throws {
        let houses = [["Bring a Trailer", 2693, 3302], ["Mecum", 938, 818],
                      ["Bonhams", 58, 0], ["Broad Arrow", 0, 0]] as [[Any]]
        func range(_ rows: [[Any]], earlier: Int = 3689, latest: Int = 4120, enough: Bool = true) throws -> PaceSeries.Range {
            let counts = rows.map { ["house": $0[0], "base": $0[1], "recent": $0[2]] }
            let sample: [String: Any] = ["through": "2026-12-11", "from": "2026-11-12", "base_from": "2025-11-12",
                                         "all_sources": 4652, "by_house": counts]
            let data: [String: Any] = ["start": "2025-12-11", "end": "2026-12-11", "sample": sample,
                                       "n30_start": earlier, "n30_end": latest, "enough": enough]
            return try XCTUnwrap(PaceSeries.parse(["ranges": ["1y": data]])?.ranges[.y1])
        }
        let r = try range(houses)
        XCTAssertEqual(MarketLineText.houseMovement(r, .y1, .sales), "Bring a Trailer +609 · Other houses −178")
        let inverted = try range(houses.map { [$0[0], $0[2], $0[1]] }, earlier: 4120, latest: 3689)
        XCTAssertEqual(MarketLineText.houseMovement(inverted, .y1, .sales), "Bring a Trailer −609 · Other houses +178")
        XCTAssertNil(MarketLineText.houseMovement(r, .y1, .usd))
        XCTAssertNil(MarketLineText.houseMovement(r, .all, .sales))
        XCTAssertNil(MarketLineText.houseMovement(try range(houses, latest: 4119), .y1, .sales))
        XCTAssertNil(MarketLineText.houseMovement(try range(houses, enough: false), .y1, .sales))
        XCTAssertNil(MarketLineText.houseMovement(try range(houses + [houses[3]]), .y1, .sales))
        XCTAssertNil(MarketLineText.houseMovement(try range([["A", 30, 50], ["B", 30, 50]],
                                                           earlier: 60, latest: 100), .y1, .sales))
    }

    func testSampleNeedsTheSameCutoffAndFallsBackOnOlderPayloads() throws {
        let captured = try series()
        let year = try XCTUnwrap(captured.ranges[.y1])
        XCTAssertNil(year.sample)
        XCTAssertEqual(MarketLineText.sampleLabel(year, days: captured.windowDays), "126 measured sales · 30 days")
        var data = try XCTUnwrap(JSONSerialization.jsonObject(with: fixture("market-pace-series-ford-mustang-20261210")) as? [String: Any])
        var ranges = try XCTUnwrap(data["ranges"] as? [String: [String: Any]])
        // Structural fixture only. No venue breakdown is inferred from the old payload.
        let sample: [String: Any] = ["through": year.end, "from": "2026-11-10", "base_from": "2025-11-10",
                                     "all_sources": 126, "by_house": [[String: Any]]()]
        ranges["1y"]?["sample"] = sample
        data["ranges"] = ranges
        let enriched = try XCTUnwrap(PaceSeries.parse(data)?.ranges[.y1])
        XCTAssertEqual(MarketLineText.sampleLabel(enriched, days: 30), "126 of 126 priced sales · 30 days")
        ranges["1y"]?["end"] = year.start
        data["ranges"] = ranges
        XCTAssertNil(PaceSeries.parse(data)?.ranges[.y1]?.sample)
    }

    func testRejectsAnythingButTheReadersObject() {
        XCTAssertNil(PaceSeries.parse(nil))
        XCTAssertNil(PaceSeries.parse([1, 2, 3]))
        XCTAssertNil(PaceSeries.parse(data: Data("null".utf8)))
        // An empty scope (the reader's no-sales shape) parses to an empty line, not a failure.
        let empty = PaceSeries.parse(["houses": ["Bring a Trailer"], "days": [], "weeks": [], "ranges": [:], "window_days": 30])
        XCTAssertEqual(empty?.days.count, 0)
        XCTAssertEqual(empty?.ranges.count, 0)
    }

    func testEveryRangeAndMeasureReadsAsTheWeb() throws {
        let s = try series()
        let web = try XCTUnwrap(JSONSerialization.jsonObject(with: fixture("market-line-web-strings-ford-mustang-20261210")) as? [String: Any])
        XCTAssertEqual(MarketLineText.foot(s), web["foot"] as? String)
        let ranges = try XCTUnwrap(web["ranges"] as? [String: [String: Any]])
        for range in MarketRange.allCases {
            let w = try XCTUnwrap(ranges[range.rawValue], range.rawValue)
            let pts = s.visiblePoints(range)
            XCTAssertEqual(pts.count, w["visible"] as? Int, "\(range) visible points")
            XCTAssertEqual(pts.first.map { MarketLineText.day($0.day, withYear: true) }, w["first"] as? String, "\(range) first day")
            XCTAssertEqual(pts.last.map { MarketLineText.day($0.day, withYear: true) }, w["last"] as? String, "\(range) last day")
            for measure in PaceMeasure.allCases {
                let wm = try XCTUnwrap(w[measure.rawValue] as? [String: Any])
                let face = MarketLineText.face(s, range: range, measure: measure)
                XCTAssertEqual(face.value, wm["value"] as? String, "\(range) \(measure) value")
                XCTAssertEqual([face.lead, face.sub].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " "),
                               wm["sub"] as? String, "\(range) \(measure) sub")
                for pin in try XCTUnwrap(wm["pins"] as? [[String: Any]]) {
                    let i = try XCTUnwrap(pin["index"] as? Int)
                    let f = MarketLineText.face(s, range: range, measure: measure, pinned: pts[i])
                    XCTAssertEqual(f.value, pin["value"] as? String, "\(range) \(measure) pin \(i) value")
                    XCTAssertEqual(f.sub, pin["sub"] as? String, "\(range) \(measure) pin \(i) sub")
                }
            }
        }
    }

    func testTextMatchesTheWebsRounding() {
        XCTAssertEqual(MarketLineText.change(-0.0455), "▼4.5%")   // toFixed on the double's exact value
        XCTAssertEqual(MarketLineText.change(0.1432), "▲14%")
        XCTAssertEqual(MarketLineText.change(0.0004), "0.0%")
        XCTAssertEqual(MarketLineText.change(nil), "")
        XCTAssertEqual(MarketLineText.fixed(0.25, 1), "0.3")       // an exact tie rounds up, as toFixed does
        XCTAssertEqual(MarketLineText.pace(135.13, .sales), "135 sales/day")
        XCTAssertEqual(MarketLineText.pace(1234.5, .sales), "1,235 sales/day")
        XCTAssertEqual(MarketLineText.pace(4.2, .sales), "4.2 sales/day")
        XCTAssertEqual(MarketLineText.pace(6_457_413, .usd), "$6.5M/day")
        XCTAssertEqual(MarketLineText.pace(190_023, .usd), "$190K/day")
        XCTAssertEqual(MarketLineText.money(2_899_854_536), "$2.9B")
        XCTAssertEqual(MarketLineText.money(193_722_397), "$194M")
        XCTAssertEqual(MarketLineText.pace(nil, .sales), "—")
        XCTAssertEqual(MarketLineText.day("2026-12-04"), "Dec 4")
        XCTAssertEqual(MarketLineText.day("2026-12-04", withYear: true), "Dec 4, 2026")
    }

    func testShortRangesAreThePlainTiles() {
        XCTAssertEqual(MarketRange.allCases.filter(\.isShort), [.w1, .m1, .m3])
        XCTAssertEqual(MarketRange.allCases.filter(\.isWeekly), [.y5, .all])
        XCTAssertEqual(MarketRange.allCases.map(\.label), ["1W", "1M", "3M", "1Y", "5Y", "ALL"])
    }
}
