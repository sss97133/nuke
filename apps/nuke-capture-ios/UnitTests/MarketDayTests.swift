import XCTest
@testable import NukeCapture

final class MarketDayTests: XCTestCase {
    let now = ProfileClock.date("2026-12-27T20:37:56Z")!

    func testCalendarLeavesHolesAndDoesNotCarryAResultIntoToday() throws {
        let wire = #"""
        {"v":1,"day":"2026-12-27","timezone":"America/Los_Angeles","as_of":"2026-12-27T20:37:56.574118+00:00",
         "met":0,"unmet":0,"unscored":0,"no_reserve_sold":0,"awaiting":0,"state":"unknown","houses":[],
         "days":[["2026-12-24",67,36,"up_slight"],["2026-12-26",46,49,"down_slight"]]}
        """#
        let day = try MarketDay.decode(Data(wire.utf8))
        let days = day.calendar
        XCTAssertNil(day.today.share)
        XCTAssertEqual(days.count, 31)
        XCTAssertEqual(days[27].result?.comparison, "Above usual")
        XCTAssertNil(days[28].result)
        XCTAssertEqual(days[29].result?.share, 46.0 / 95)
        XCTAssertEqual(days[29].result?.comparison, "Below usual")
        XCTAssertEqual(days[30].id, "2026-12-27")
        XCTAssertNil(days[30].result)
        XCTAssertThrowsError(try MarketDay.decode(Data(wire.replacingOccurrences(of: "America/Los_Angeles", with: "UTC").utf8)))
    }

    private func receipt(_ changes: [String: Any] = [:]) -> [String: Any] {
        let defaults: [String: Any] = [
            "id": "test-1", "vehicle_id": "00000000-0000-4000-9000-000000000002",
            "source_url": "https://pcarmarket.com/auction/fixture-2/?from=search", "house": "pcarmarket",
            "amount": 62000, "currency": "USD", "event_kind": "bid", "recovered": true,
            "bid_at": "2026-12-27T20:25:24Z", "ingested_at": "2026-12-27T20:37:10Z"
        ]
        return defaults.merging(changes) { $1 }
    }

    private func window(_ receipts: [[String: Any]], advance: Double = 0) throws -> MarketWindow {
        let wire: [String: Any] = ["receipt_version": 2, "minutes": 30, "as_of": "2026-12-27T20:37:56Z", "bids": receipts]
        let tape = try MarketTape.decode(JSONSerialization.data(withJSONObject: wire))
        let houses = try LiveHouses.decode(LiveBoardScaleFixtures.twoHouseBoard(now: now))
        let board = try JSONDecoder().decode(LiveBoard.self, from: LiveBoardScaleFixtures.bat(3, now: now))
        return MarketWindow(bat: board.auctions, houses: houses.auctions, tape: tape, now: now.addingTimeInterval(advance))
    }

    func testSourceClockAndListingDecideWhichBidCanOpen() throws {
        let cases: [[String: Any]] = [
            ["currency": "EUR"], ["event_kind": "price_snapshot"], ["event_kind": "bid_snapshot"],
            ["house": "bringatrailer"], ["source_url": "https://www.pcarmarket.com/auction/fixture-2-again"],
            ["source_url": "https://example.com/auction/fixture-2"], ["projection_error": "pending"],
            ["amount": 0], ["bid_at": "2026-12-27T20:37:57Z"], ["ingested_at": "2026-12-27T20:37:57Z"],
            ["bid_at": "2026-12-27T20:07:56Z"], ["vehicle_id": "broken"]
        ]
        let invalid = cases.enumerated().map { i, edits in receipt(edits.merging(["id": "bad-\(i)"]) { $1 }) }
        let w = try window(invalid + [receipt(), receipt()])
        XCTAssertEqual(w.bids.rows.map(\.id), ["test-1"])
        XCTAssertEqual(w.bids.bins.reduce(0, +), 1)
        XCTAssertEqual(w.bids.bins[17], 1, "The recovered bid belongs twelve minutes back")
        XCTAssertEqual(w.bids.rows.first?.vehicle?.id.uuidString.lowercased(), "00000000-0000-4000-9000-000000000002")
        XCTAssertTrue(try window([receipt()], advance: 361).bids.rows.isEmpty, "Do not keep a closed lot in the open tape")
    }

    func testEveryTimeBinOpensExactlyItsOwnMarks() throws {
        let w = try window([receipt()])
        XCTAssertEqual(w.open.count, 7)
        XCTAssertEqual(w.closing.rows.count, 4)
        XCTAssertEqual(w.track(.closing, house: "collecting-cars").rows.map(\.lot.currency), ["GBP", "EUR"])
        XCTAssertEqual(w.track(.bids, house: "bringatrailer").rows.count, 0)
        let selected = MarketBoardScope(house: "pcarmarket", label: nil)
        XCTAssertEqual(w.open.filter(selected.includes).count, 2)
        for track in [w.bids, w.closing] {
            for (i, bin) in track.bins.enumerated() {
                let range = track.lane.interval(i, now: now)
                XCTAssertEqual(track.rows.filter { track.lane.contains($0.time, in: range) }.count, bin)
            }
        }
        let past = MarketWindow.Lane.bids
        XCTAssertEqual(past.index(now, now: now), 29)
        XCTAssertEqual(past.index(now.addingTimeInterval(-60), now: now), 28)
        XCTAssertNil(past.index(now.addingTimeInterval(-1800), now: now))
        XCTAssertNil(MarketWindow.Lane.closing.index(now.addingTimeInterval(86400), now: now))
    }

    func testVenueCoverageAndUnitHaveToMatchForWeeklyChange() throws {
        // Subset of the public 27 December readings. Drop one middle house to simulate an interruption.
        let wire = #"""
        {"columns":["taken_at","house","bid_usd","lots","lots_with_bid","bid_usd_converted"],
         "points":[["2026-12-27T20:00:00Z","pcarmarket",374250,18,15,374250],
                   ["2026-12-27T20:00:00Z","collecting-cars",1152311,120,116,4929244],
                   ["2026-12-27T20:15:00Z","pcarmarket",374250,18,15,374250],
                   ["2026-12-27T20:30:00Z","collecting-cars",1152311,120,117,4939199],
                   ["2026-12-27T20:30:00Z","pcarmarket",374250,18,15,374250]],
         "week_ago":{"pcarmarket":{"at":"2026-12-20T20:45:00Z","bid_usd_converted":323000,"lots":18},
                     "collecting-cars":{"at":"2026-12-20T20:45:00Z","bid_usd_converted":6458906,"lots":171}}}
        """#
        let series = try MarketSeries(data: Data(wire.utf8))
        XCTAssertEqual(series.total.last.dollars, 5_313_449)
        XCTAssertEqual(series.total.last.lots, 138)
        XCTAssertEqual(series.total.points.map(\.segment), [0, 1])
        XCTAssertEqual(series.byHouse["pcarmarket"]?.points.count, 3)
        XCTAssertEqual(series.total.change(inLots: true), (138.0 / 189.0) - 1)
        let missing = wire.replacingOccurrences(of: "6458906", with: "null")
        XCTAssertNil(try MarketSeries(data: Data(missing.utf8)).total.week)
        let shifted = wire.replacingOccurrences(of: "lots_with_bid", with: "unexpected")
        XCTAssertThrowsError(try MarketSeries(data: Data(shifted.utf8)))
    }
}
