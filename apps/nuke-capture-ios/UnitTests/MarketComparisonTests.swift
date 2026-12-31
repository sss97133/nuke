import XCTest
@testable import NukeCapture

final class MarketComparisonTests: XCTestCase {
    // Two houses from live_board_share, trimmed to the readings either side of one scrub and
    // the current reading. The prior period has hourly marks rather than every quarter-hour.
    private let sample = #"""
    {"columns":["taken_at","house","bid_usd","lots","lots_with_bid","bid_usd_converted"],
     "points":[["2026-12-19T19:45:00Z","pcarmarket",320750,18,13,320750],
               ["2026-12-19T19:45:00Z","collecting-cars",627941,180,180,12883452],
               ["2026-12-26T19:30:00Z","pcarmarket",327250,17,14,327250],
               ["2026-12-26T19:30:00Z","collecting-cars",957159,128,128,5793639],
               ["2026-12-26T19:45:00Z","collecting-cars",957159,128,128,5816040],
               ["2026-12-26T19:45:00Z","pcarmarket",327250,17,14,327250],
               ["2026-12-27T21:30:00Z","collecting-cars",1171600,120,117,5011407],
               ["2026-12-27T21:30:00Z","pcarmarket",376250,18,15,376250]],
     "week_ago":{"pcarmarket":{"at":"2026-12-20T21:45:00Z","lots":18,"bid_usd_converted":324500},
                 "collecting-cars":{"at":"2026-12-20T21:45:00Z","lots":171,"bid_usd_converted":6627717}}}
    """#

    func testDollarsAndLotsAtTheSameMarkAcrossBothWeeks() throws {
        let series = try MarketSeries(data: Data(sample.utf8))
        let all = series.total
        XCTAssertEqual(all.points.map(\.segment), [1, 1, 2])
        XCTAssertEqual(all.earlier.count, 1)
        XCTAssertEqual(MarketSeries.Line.isolated(in: all.points).map(\.time), [all.last.time])
        XCTAssertEqual(MarketSeries.Line.isolated(in: all.earlier).count, 1)
        XCTAssertTrue(MarketSeries.Line.isolated(in: []).isEmpty)
        XCTAssertEqual(all.earlier.first?.dollars, 13_204_202)
        let time = try XCTUnwrap(ProfileClock.date("2026-12-26T19:45:00Z"))
        let matched = all.comparison(at: time)
        XCTAssertEqual(matched.current?.dollars, 6_143_290)
        XCTAssertEqual(matched.difference(inLots: false), -7_060_912)
        XCTAssertEqual(matched.difference(inLots: true), -53)
        XCTAssertEqual(matched.change(inLots: true), (145.0 / 198.0) - 1)
        let changes = series.byHouse.values.compactMap { $0.comparison(at: time).difference(inLots: false) }
        XCTAssertEqual(changes.sorted(), [-7_067_412, 6_500])
        XCTAssertEqual(changes.reduce(0, +), matched.difference(inLots: false))
        XCTAssertEqual(all.nearest(to: time.addingTimeInterval(-15))?.time, time)
        XCTAssertNil(all.nearest(to: time.addingTimeInterval(3600)))
        XCTAssertNil(all.comparison(at: time.addingTimeInterval(-900)).previous)
        XCTAssertNil(all.comparison(at: time.addingTimeInterval(-900)).difference(inLots: true))
    }

    func testCurrentReferenceHasItsOwnClockAndNeverBecomesAHistoricalMark() throws {
        let series = try MarketSeries(data: Data(sample.utf8))
        let all = series.total
        let pair = all.comparison(at: all.last.time)
        XCTAssertEqual(pair.current?.dollars, 5_387_657)
        XCTAssertEqual(pair.previous?.time, ProfileClock.date("2026-12-20T21:45:00Z"))
        XCTAssertEqual(pair.previous?.dollars, 6_952_217)
        XCTAssertEqual(pair.difference(inLots: true), -51)
        XCTAssertNil(all.point(at: try XCTUnwrap(pair.previous?.time)))
        let mixed = sample.replacingOccurrences(of: "21:45:00Z\",\"lots\":18", with: "21:30:00Z\",\"lots\":18")
        let unpaired = try MarketSeries(data: Data(mixed.utf8))
        XCTAssertNil(unpaired.total.week)
        XCTAssertNil(unpaired.total.change(inLots: true))
        XCTAssertEqual(unpaired.byHouse["pcarmarket"]?.change(inLots: true), 0)
    }

    func testNewerRequestTimeDoesNotMoveAnExactWeeklyAnchor() throws {
        // At 21:59, the reader uses 22:00 one week earlier. Both the latest board
        // and the retained hourly sample for this roster are stamped 21:45.
        let wire = #"""
        {"columns":["taken_at","house","bid_usd","lots","lots_with_bid","bid_usd_converted"],
         "points":[["2026-12-20T21:45:00Z","bringatrailer",38604577,862,862,38604577],
                   ["2026-12-27T21:45:00Z","bringatrailer",21863107,563,563,21863107]],
         "week_ago":{"bringatrailer":{"at":"2026-12-20T22:00:00Z","lots":862,"bid_usd_converted":38678544}}}
        """#
        let series = try MarketSeries(data: Data(wire.utf8))
        XCTAssertEqual(series.total.earlier.count, 1)
        XCTAssertEqual(series.total.week?.time, ProfileClock.date("2026-12-20T21:45:00Z"))
        XCTAssertEqual(series.byHouse["bringatrailer"]?.week?.dollars, 38_604_577)
        XCTAssertEqual(series.total.comparison(at: series.total.last.time).difference(inLots: false), -16_741_470)
    }

    func testRefreshingAnUnchangedBoardDoesNotPushTheReferenceAway() throws {
        let exactWire = sample.replacingOccurrences(of: "T21:45:00Z", with: "T21:30:00Z")
        let prior = try MarketSeries(data: Data(exactWire.utf8))
        let later = sample.replacingOccurrences(of: "6627717", with: "6630000")
        let held = try MarketSeries(data: Data(later.utf8), retaining: prior)
        XCTAssertEqual(held.total.week?.time, prior.total.week?.time)
        XCTAssertEqual(held.total.week?.dollars, prior.total.week?.dollars)
        XCTAssertEqual(held.byHouse["collecting-cars"]?.week?.dollars, 6_627_717)

        let corrected = exactWire.replacingOccurrences(of: "6627717", with: "6630000")
        let fresh = try MarketSeries(data: Data(corrected.utf8), retaining: held)
        XCTAssertEqual(fresh.byHouse["collecting-cars"]?.week?.dollars, 6_630_000)
        let advanced = later.replacingOccurrences(of: "27T21:30:00Z", with: "27T21:45:00Z")
        XCTAssertEqual(try MarketSeries(data: Data(advanced.utf8), retaining: prior).total.week?.dollars, 6_954_500)
        let missing = later.replacingOccurrences(of: "6630000", with: "null")
        XCTAssertNil(try MarketSeries(data: Data(missing.utf8), retaining: prior).total.week)
    }

    func testMissingContributorDoesNotEraseTheOtherWeekOrCreateADrop() throws {
        let wire = sample.replacingOccurrences(of: "5816040", with: "null")
        let series = try MarketSeries(data: Data(wire.utf8))
        let time = try XCTUnwrap(ProfileClock.date("2026-12-26T19:45:00Z"))
        let pair = series.total.comparison(at: time)
        XCTAssertNil(pair.current)
        XCTAssertEqual(pair.previous?.lots, 198)
        XCTAssertNil(pair.difference(inLots: false))
        XCTAssertEqual(series.byHouse["pcarmarket"]?.comparison(at: time).difference(inLots: false), 6500)
        let noPrior = sample.replacingOccurrences(of: "12883452", with: "null")
        let partial = try MarketSeries(data: Data(noPrior.utf8))
        XCTAssertTrue(partial.total.earlier.isEmpty)
        XCTAssertNil(partial.total.comparison(at: time).change(inLots: false))
        XCTAssertEqual(partial.total.comparison(at: time).current?.lots, 145)
        XCTAssertEqual(partial.byHouse["pcarmarket"]?.earlier.count, 1)
    }

    func testZeroPriorIsAnAmountButNotARate() throws {
        let noBids = sample.replacingOccurrences(of: "320750]", with: "0]")
        let series = try MarketSeries(data: Data(noBids.utf8))
        let time = try XCTUnwrap(ProfileClock.date("2026-12-26T19:45:00Z"))
        let comparison = try XCTUnwrap(series.byHouse["pcarmarket"]?.comparison(at: time))
        XCTAssertEqual(comparison.difference(inLots: false), 327250)
        XCTAssertNil(comparison.change(inLots: false))
        XCTAssertNotNil(comparison.change(inLots: true))
    }

    func testUnrenderableDollarsCannotReachTheCompactOrExactLabels() throws {
        let oversized = sample.replacingOccurrences(of: "5816040", with: "1e90")
        XCTAssertThrowsError(try MarketSeries(data: Data(oversized.utf8)))
        let oversizedPrior = sample.replacingOccurrences(of: "6627717", with: "1e90")
        let result = try MarketSeries(data: Data(oversizedPrior.utf8))
        XCTAssertNil(result.total.week)
        XCTAssertNil(result.byHouse["collecting-cars"]?.week)
        XCTAssertNotNil(result.byHouse["pcarmarket"]?.week)
    }
}

extension MarketComparisonTests {
    func testMissingConversionsTravelWithTheReadingAndDoNotRemoveLots() throws {
        let wire = #"""
        {"columns":["taken_at","house","bid_usd","lots","lots_with_bid","bid_usd_converted","lots_unconverted"],
         "points":[["2026-12-19T19:45:00Z","pcarmarket",100,4,4,125,0],
                   ["2026-12-19T19:45:00Z","collecting-cars",100,5,4,125,0],
                   ["2026-12-26T19:45:00Z","pcarmarket",140,4,4,140,0],
                   ["2026-12-26T19:45:00Z","collecting-cars",100,6,6,170,2]],
         "week_ago":{}}
        """#
        let series = try MarketSeries(data: Data(wire.utf8))
        let all = series.total
        XCTAssertEqual(all.last.dollars, 310)
        XCTAssertEqual(all.last.lots, 10)
        XCTAssertEqual(all.last.omission, "2 bids left out")
        XCTAssertNil(all.change(inLots: false))
        XCTAssertNil(all.comparison(at: all.last.time).difference(inLots: false))
        XCTAssertEqual(all.comparison(at: all.last.time).difference(inLots: true), 1)
        XCTAssertEqual(try XCTUnwrap(series.byHouse["pcarmarket"]?.change(inLots: false)), 0.12, accuracy: 1e-8)
        XCTAssertNil(series.byHouse["collecting-cars"]?.change(inLots: false))
        let prior = MarketSeries.Comparison(previous: all.last, current: all.week)
        XCTAssertEqual(prior.bidGap, "Prior total partial")
        XCTAssertNil(prior.change(inLots: false))
        let invalid = wire.replacingOccurrences(of: "170,2", with: "170,7")
        XCTAssertThrowsError(try MarketSeries(data: Data(invalid.utf8)))
    }

    func testMissingWeeklyCoverageUsesTheWeeklyCountAndLeavesOldWireReadable() throws {
        let wire = #"""
        {"columns":["taken_at","house","bid_usd","lots","lots_with_bid","bid_usd_converted"],
         "points":[["2026-12-26T19:45:00Z","bringatrailer",125,4,4,150]],
         "week_ago":{"bringatrailer":{"at":"2026-12-19T19:40:00Z","lots":3,"bid_usd_converted":135,"lots_unconverted":1}}}
        """#
        let series = try MarketSeries(data: Data(wire.utf8))
        XCTAssertNil(series.total.last.omitted)
        XCTAssertEqual(series.total.week?.omitted, 1)
        XCTAssertNil(series.total.change(inLots: false))
        XCTAssertNotNil(series.total.change(inLots: true))
    }
}
