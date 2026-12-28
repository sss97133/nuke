import XCTest
@testable import NukeCapture

final class MarketDayTests: XCTestCase {
    let now = ProfileClock.date("2026-12-27T20:37:56Z")!

    @MainActor
    func testScheduledClosingShowsSecondsBeforeTheDeadlineAndNeverInfersSale() {
        func clock(_ interval: TimeInterval) -> String {
            LiveBoardView.countdown(now.addingTimeInterval(interval), now: now)
        }
        XCTAssertEqual(clock(11040), "3h 4m left")
        XCTAssertEqual(clock(60), "1:00 left")
        XCTAssertEqual(clock(36), "0:36 left")
        XCTAssertEqual(clock(0.5), "<1s left")
        XCTAssertEqual(clock(0), "closing")
        XCTAssertEqual(clock(-900), "Status unknown")
        XCTAssertEqual(LiveBoardView.remaining(now.addingTimeInterval(36), now: now), "<1m left")
    }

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

    private func window(_ receipts: [[String: Any]], advance: Double = 0,
                        prior: [MarketTape.Receipt] = []) throws -> MarketWindow {
        let wire: [String: Any] = ["receipt_version": 2, "minutes": 30, "as_of": "2026-12-27T20:37:56Z", "bids": receipts]
        let tape = try MarketTape.decode(JSONSerialization.data(withJSONObject: wire))
        let houses = try LiveHouses.decode(LiveBoardScaleFixtures.twoHouseBoard(now: now))
        let board = try JSONDecoder().decode(LiveBoard.self, from: LiveBoardScaleFixtures.bat(3, now: now))
        return MarketWindow(bat: board.auctions, houses: houses.auctions, tape: tape,
                            now: now.addingTimeInterval(advance), priorReadings: prior)
    }

    func testExcludedLiveHouseIsDifferentFromOneReportingAnEmptyList() throws {
        let wire = Data(#"{"houses":[{"house":"pcarmarket","on_board":false},{"house":"collecting-cars","on_board":true}],"auctions":[]}"#.utf8)
        let houses = try LiveHouses.decode(wire)
        XCTAssertFalse(MarketBoardScope.hasLiveList(for: "pcarmarket", bat: nil, other: houses))
        XCTAssertTrue(MarketBoardScope.hasLiveList(for: "collecting-cars", bat: nil, other: houses))
        XCTAssertFalse(MarketBoardScope.hasLiveList(for: "bringatrailer", bat: nil, other: houses))
        XCTAssertFalse(MarketBoardScope.hasLiveList(for: "ebay-motors", bat: nil, other: houses))
        XCTAssertFalse(MarketBoardScope.hasLiveList(for: "pcarmarket", bat: nil, other: nil))
        let board = try JSONDecoder().decode(LiveBoard.self, from: LiveBoardScaleFixtures.bat(3, now: now))
        XCTAssertTrue(MarketBoardScope.hasLiveList(for: "bringatrailer", bat: board, other: nil))
        let w = try window([])
        XCTAssertEqual(w.overlappingRows, 1)
        XCTAssertEqual(Set(w.open.map(\.id)).count, w.open.count)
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

    func testArrivalIsComparedBetweenChecksButBinnedByBidTime() throws {
        func tape(_ clock: String, _ rows: [[String: Any]]) throws -> MarketTape {
            let wire: [String: Any] = ["receipt_version": 2, "minutes": 30, "as_of": "2026-12-27T" + clock + "Z", "bids": rows]
            return try MarketTape.decode(JSONSerialization.data(withJSONObject: wire))
        }
        let prior = try tape("20:37:05", [receipt(["id": "known"])])
        let now = try tape("20:37:20", [
            receipt(), receipt(), receipt(["id": "known"]),
            receipt(["id": "late-source", "ingested_at": "2026-12-27T20:37:05Z"]),
            receipt(["id": "future", "ingested_at": "2026-12-27T20:37:21Z"]),
            receipt(["id": "snapshot", "event_kind": "bid_snapshot"])
        ])
        XCTAssertEqual(now.newReports(since: prior), ["test-1"])
        XCTAssertTrue(now.newReports(since: nil).isEmpty)
        XCTAssertTrue(now.newReports(since: now).isEmpty)
        XCTAssertTrue(prior.newReports(since: now).isEmpty)
        XCTAssertTrue(try now.newReports(since: tape("20:31:00", [])).isEmpty)
        let visible = try window([receipt()])
        XCTAssertEqual(visible.bids.rows.first?.reportDelay, 706)
        XCTAssertEqual(visible.bids.bins[17], 1)
        XCTAssertNil(visible.closing.rows.first?.reportDelay)
    }

    func testSourceNotesDoNotTurnCoverageGapsIntoBidCounts() throws {
        func tape(_ status: Any) throws -> MarketTape {
            let wire: [String: Any] = ["receipt_version": 2, "minutes": 30, "as_of": "2026-12-27T21:59:27Z",
                                       "source_status": status, "bids": [receipt()]]
            return try MarketTape.decode(JSONSerialization.data(withJSONObject: wire))
        }
        let status: [[String: Any]] = [
            ["house": "cars-and-bids", "collection_state": "paused"],
            ["house": "purplewave", "native_poll_minutes": 120],
            ["house": "ebay-motors", "collection_state": "scheduled"],
            ["house": "pcarmarket", "has_error": true],
            ["house": "other", "native_poll_minutes": "unknown"]
        ]
        let read = try tape(status)
        XCTAssertEqual(read.collectionNote(for: "cars-and-bids"), "Automatic collection paused")
        XCTAssertEqual(read.collectionNote(for: "purplewave"), "Collection scheduled every 120 min")
        XCTAssertEqual(read.collectionNote(for: "pcarmarket"), "Inventory check failed")
        XCTAssertNil(read.collectionNote(for: "ebay-motors"))
        XCTAssertNil(read.collectionNote(for: "bringatrailer"))
        XCTAssertNil(try tape([["house": "purplewave", "native_poll_minutes": -1]]).collectionNote(for: "purplewave"))
        XCTAssertEqual(try tape("unknown").bids.elements.count, 1)
    }

    func testSelectedBinAndItsRowsRollTogetherAfterEachCheck() throws {
        let arriving = receipt(["bid_at": "2026-12-27T20:37:05Z"])
        let first = try window([arriving])
        let next = try window([arriving], advance: 15)
        XCTAssertEqual(first.bids.entries(in: 29).count, 1)
        XCTAssertEqual(next.bids.entries(in: 29).count, 0)
        XCTAssertEqual(next.bids.entries(in: 28).count, 1)
        for track in [first.bids, next.bids, first.closing, next.closing] {
            for i in track.bins.indices {
                let interval = try XCTUnwrap(track.interval(for: i))
                let entries = track.entries(in: i)
                XCTAssertEqual(track.bins[i], entries.count)
                XCTAssertEqual(entries.map(\.id), track.rows.filter { track.lane.contains($0.time, in: interval) }.map(\.id))
            }
            XCTAssertNil(track.interval(for: nil))
            XCTAssertEqual(track.entries(in: nil).count, track.rows.count)
        }
    }

    func testNewerExactEpisodeExtendsTheScheduleBeforeExpiryAndCarriesIntoTheMap() throws {
        let later = "2026-12-27T20:47:56Z"
        let bid = receipt(["amount": 65_000, "bid_at": "2026-12-27T20:37:05Z", "end_at": later])
        let current = try window([bid, receipt()], advance: 361)
        let event = try XCTUnwrap(current.bids.rows.first)
        let extended = try XCTUnwrap(current.closing.rows.first { $0.id == event.lot.id })
        XCTAssertEqual(extended.time, ProfileClock.date(later))
        XCTAssertEqual(extended.lot.currentBid, 65_000)
        XCTAssertEqual(extended.standing?.bid_at, "2026-12-27T20:37:05Z")
        XCTAssertEqual(extended.lot.updatedAt, "2026-12-27T20:34:56Z")
        XCTAssertEqual(current.bids.rows.count, 1)
        let scope = MarketBoardScope(house: "pcarmarket", label: nil, reports: current.updates)
        let source = try LiveHouses.decode(LiveBoardScaleFixtures.twoHouseBoard(now: now))
        let shown = scope.visible(source.auctions, at: now.addingTimeInterval(361))
        XCTAssertEqual(shown.first { $0.id == extended.id }?.endsAtDate, extended.time)
        XCTAssertEqual(shown.first { $0.id == extended.id }?.currentBid, 65_000)
        XCTAssertFalse(scope.visible(source.auctions, at: now.addingTimeInterval(601)).contains { $0.id == extended.id })
        let revisedBoard = try LiveHouses.decode(LiveBoardScaleFixtures.twoHouseBoard(now: now.addingTimeInterval(300)))
        XCTAssertEqual(scope.visible(revisedBoard.auctions, at: now.addingTimeInterval(361))
            .first { $0.id == extended.id }?.currentBid, 62_000, "A later board supersedes the earlier receipt")
    }

    func testSnapshotCanRefreshAStandingHighButCannotBecomeAnIndividualBid() throws {
        let item = receipt(["event_kind": "bid_snapshot", "bid_at": "2026-12-27T20:37:05Z",
                            "amount": 61_000, "listing_end_at": "2026-12-27T20:47:56Z"])
        let latest = try window([item], advance: 361)
        XCTAssertTrue(latest.bids.rows.isEmpty)
        XCTAssertEqual(latest.closing.rows.first { $0.house == "pcarmarket" }?.lot.currentBid, 61_000)
        for edit in [["event_kind": "price_snapshot"], ["bid_at": "2026-12-27T20:34:56Z"],
                     ["house": "collecting-cars"], ["projection_error": "pending"], ["currency": "EUR"],
                     ["source_url": "https://pcarmarket.com/auction/another/"],
                     ["ingested_at": "2026-12-27T21:00:00Z"], ["bid_at": "2026-12-27T21:00:00Z"]] {
            let stale = try window([item.merging(edit) { $1 }], advance: 361)
            XCTAssertTrue(stale.updates.isEmpty)
            XCTAssertNil(stale.closing.rows.first { $0.house == "pcarmarket" })
        }
        let shorter = try window([item.merging(["listing_end_at": "2026-12-27T20:39:56Z"]) { $1 }])
        XCTAssertEqual(shorter.closing.rows.first { $0.house == "pcarmarket" }?.time, now.addingTimeInterval(360))
    }

    private func high(_ changes: [String: Any] = [:]) -> [String: Any] {
        let reading: [String: Any] = ["event_kind": "bid_snapshot", "clock_basis": "board_read",
                                      "bid_count": 21, "bid_at": "2026-12-27T20:37:05Z"]
        return receipt(reading.merging(changes) { $1 })
    }

    func testLatestHighCountsEachOpenLotOnceAndRemembersWhatChanged() throws {
        let older = high(["id": "early", "bid_count": 20, "amount": 61_500, "bid_at": "2026-12-27T20:08:00Z",
                          "ingested_at": "2026-12-27T20:08:03Z"])
        let first = try window([older])
        XCTAssertNil(first.highs.rows.first?.observedChange)
        let next = try window([high(), high()], advance: 15, prior: first.recentHighs)
        XCTAssertEqual(next.highs.rows.count, 1)
        XCTAssertEqual(next.highs.bins.reduce(0, +), 1)
        XCTAssertTrue(next.bids.rows.isEmpty)
        let item = try XCTUnwrap(next.highs.rows.first)
        XCTAssertEqual(item.receipt?.bid_count, 21)
        XCTAssertEqual(item.observedChange, 500)
        XCTAssertEqual(item.priorHigh?.bid_count, 20)
        XCTAssertEqual(item.time, ProfileClock.date("2026-12-27T20:37:05Z"))
        XCTAssertTrue(next.track(.highs, house: "collecting-cars").rows.isEmpty)
        XCTAssertEqual(try window([high(), older]).highs.rows.first?.observedChange, 500)
        XCTAssertNil(try window([high(["amount": 61_500]), older]).highs.rows.first?.observedChange)
        XCTAssertNil(try window([high(["clock_basis": "source_read"]), older]).highs.rows.first?.observedChange)
        XCTAssertTrue(try window([], prior: next.recentHighs).highs.rows.isEmpty)
    }

    func testHighRequiresTimedReadingBidCountAndMatchingAuction() throws {
        let excluded: [[String: Any]] = [
            ["bid_at": "2026-12-27T20:07:56Z"], ["ingested_at": "2026-12-27T20:38:00Z"],
            ["bid_at": "2026-12-27T20:38:00Z"], ["event_kind": "price_snapshot"],
            ["source_url": "https://pcarmarket.com/auction/relisted"], ["house": "collecting-cars"],
            ["currency": "CAD"], ["amount": 0], ["bid_count": 0], ["bid_count": NSNull()],
            ["clock_basis": "unknown"], ["clock_basis": NSNull()], ["projection_error": "pending"]
        ]
        for change in excluded {
            XCTAssertTrue(try window([high(change)]).highs.rows.isEmpty, String(describing: change))
        }
        let conflict = high(["amount": 65_000, "id": "other"])
        XCTAssertTrue(try window([high(), conflict]).highs.rows.isEmpty)
        let expired = try window([high()], advance: 361)
        XCTAssertTrue(expired.highs.rows.isEmpty, "A reading cannot revive a closed lot")
        let pair = try window([high(), receipt(["id": "real-bid"])])
        XCTAssertEqual(pair.bids.rows.map(\.id), ["real-bid"])
        XCTAssertEqual(pair.highs.rows.map(\.id), ["test-1"])
    }

    func testScopedBoardKeepsItsOwnWriteClockStalenessAndSkippedRows() throws {
        func unreadable(_ data: Data) throws -> Data {
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            var auctions = try XCTUnwrap(object["auctions"] as? [Any])
            auctions.append(NSNull())
            object["auctions"] = auctions
            return try JSONSerialization.data(withJSONObject: object)
        }
        let old = now.addingTimeInterval(-3600)
        let bat = try JSONDecoder().decode(LiveBoard.self, from: unreadable(LiveBoardScaleFixtures.bat(2, now: old)))
        let houses = try LiveHouses.decode(unreadable(LiveBoardScaleFixtures.twoHouseBoard(now: old)))
        func line(_ house: String?) -> String {
            MarketBoardScope(house: house, label: nil).qualifications(bat: bat, other: houses, at: now).joined()
        }
        XCTAssertTrue(line("bringatrailer").contains("over 45 minutes old"))
        XCTAssertTrue(line("bringatrailer").contains("1 unreadable row skipped"))
        XCTAssertFalse(line("bringatrailer").contains("other houses"))
        XCTAssertTrue(line("pcarmarket").contains("over 45 minutes"))
        XCTAssertTrue(line("pcarmarket").contains("1 unreadable row skipped across other houses"))
        XCTAssertFalse(line("pcarmarket").contains("Bring a Trailer"))
        XCTAssertTrue(line(nil).contains("Bring a Trailer record updated"))
        XCTAssertTrue(line(nil).contains("PCarMarket"))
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
