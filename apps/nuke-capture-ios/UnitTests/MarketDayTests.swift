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

    private func lots(_ codes: String, every seconds: TimeInterval) -> [MarketDay.Lot] {
        codes.enumerated().map { MarketDay.Lot(now.addingTimeInterval(Double($0.offset) * seconds), .init(rawValue: String($0.element))!) }
    }

    func testEveryLotKeepsItsPlaceInTimeAndTheColumnsFitTheScreen() throws {
        for (count, seconds) in [(1, 60.0), (150, 66), (331, 113), (900, 95)] {
            let day = lots(String(repeating: "s", count: count), every: seconds)
            let track = try XCTUnwrap(MarketDayTrack(day.reversed(), limit: 45))
            XCTAssertLessThanOrEqual(track.columns.count, 45)
            XCTAssertEqual(track.columns.flatMap { $0 }, day, "\(count)")
            for (i, column) in track.columns.enumerated() {
                for lot in column {
                    XCTAssertTrue(track.range(i).contains(lot.ends))
                    XCTAssertEqual(Int(track.position(lot.ends) * Double(track.columns.count) + 1e-9), i)
                }
            }
        }
        XCTAssertNil(MarketDayTrack([], limit: 45))
    }

    func testTheRunningShareLeavesOutNoReserveAndOpenLotsAndStartsAtTheFifthClose() throws {
        let track = try XCTUnwrap(MarketDayTrack(lots("snsuqsuosn", every: 60), limit: 45))
        // s, s, u, s, u, s close with a reserve: the fifth is the second u, the sixth the last s.
        XCTAssertEqual(track.running.map(\.share), [3.0 / 5, 4.0 / 6])
        XCTAssertEqual(track.running.first?.time, now.addingTimeInterval(360))
    }

    func testTheHeadlineSaysWhichDayItIsAboutAndOnlyTodayClaimsAUsualShare() throws {
        func read(_ phase: String) throws -> MarketDay {
            try MarketDay.decode(MarketDayFixtures.day(phase, now: ProfileClock.date("2026-12-30T21:00:00Z")!))
        }
        func line(_ day: MarketDay, _ slot: MarketDay.Slot?) -> String { MarketFront.sentence(slot, today: day.calendar.last, day: day) }
        let closed = try read("closed")
        XCTAssertEqual(closed.lots?.elements.count, 150)
        XCTAssertEqual(line(closed, closed.calendar.last), "Wednesday: 50% of reserves met, usually 61%.")
        XCTAssertEqual(closed.calendar.last?.result?.word, "Red.")
        XCTAssertTrue(line(try read("open"), try read("open").calendar.last).hasPrefix("Wednesday so far: "))
        let before = try read("before")
        XCTAssertNil(before.calendar.last?.result)
        let finished = before.calendar.last { $0.result != nil }
        XCTAssertEqual(line(before, finished), "Tuesday: 53% of reserves met, below usual.")
        XCTAssertEqual(line(before, before.calendar[0]), "Mon, Nov 30: 71% of reserves met, above usual.")
        XCTAssertEqual(line(before, before.calendar.last), "Wednesday: no reserve auctions closed.")
    }

    func testAReadingWithAnUnknownLotCodeKeepsTheOthers() throws {
        let wire = #"""
        {"v":1,"day":"2026-12-27","timezone":"America/Los_Angeles","as_of":"2026-12-27T20:37:56Z","met":1,"unmet":0,"unscored":0,
         "no_reserve_sold":0,"awaiting":0,"state":"early","houses":[],"days":[],
         "lots":[["2026-12-27T20:00:00+00:00","s"],["2026-12-27T20:01:00+00:00","z"],["2026-12-27T20:02:00+00:00","o"]]}
        """#
        let day = try MarketDay.decode(Data(wire.utf8))
        XCTAssertEqual(day.lots?.elements.map(\.result), [.met, .open])
        XCTAssertEqual(day.today.word, "Too early.")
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

    func testWithheldHouseStaysVisibleWhenTheChartAlsoOmitsIt() throws {
        let wire = Data(#"{"houses":[{"house":"cars-and-bids","lots":69,"on_board":false},{"house":"pcarmarket","lots":0,"on_board":true}],"auctions":[]}"#.utf8)
        let board = try LiveHouses.decode(wire)
        XCTAssertEqual(board.excludedLabels(chartHouses: ["bringatrailer", "pcarmarket"]), ["Cars & Bids"])
        XCTAssertEqual(board.excludedLabels(chartHouses: []), ["Cars & Bids"])
        XCTAssertEqual(board.excludedLabels(chartHouses: ["cars-and-bids", "collecting-cars"]), ["Cars & Bids", "Collecting Cars"])
        let restored = try LiveHouses.decode(Data(#"{"houses":[{"house":"cars-and-bids","on_board":true}],"auctions":[]}"#.utf8))
        XCTAssertTrue(restored.excludedLabels(chartHouses: ["cars-and-bids"]).isEmpty)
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
        let added = now.recentReports(since: prior, retaining: [])
        XCTAssertEqual(added, ["test-1", "snapshot"])
        XCTAssertTrue(now.recentReports(since: nil, retaining: added).isEmpty)
        let next = try tape("20:38:30", [receipt(), receipt(["id": "snapshot", "event_kind": "bid_snapshot"])])
        XCTAssertEqual(next.recentReports(since: now, retaining: added), added)
        XCTAssertTrue(try tape("20:39:10", [receipt()]).recentReports(since: next, retaining: added).isEmpty)
        XCTAssertTrue(next.recentReports(since: prior, retaining: added).isEmpty)
        XCTAssertTrue(prior.recentReports(since: next, retaining: added).isEmpty)
        let visible = try window([receipt()])
        XCTAssertEqual(visible.bids.rows.first?.reportDelay, 706)
        XCTAssertEqual(visible.bids.bins[17], 1)
        XCTAssertNil(visible.closing.rows.first?.reportDelay)
    }

    func testReportsOpenTheMatchedArrivalsEvenWhenTheNewestBidIsDifferent() throws {
        let board = try window([
            receipt(["id": "earlier", "bid_at": "2026-12-27T20:12:00Z", "ingested_at": "2026-12-27T20:37:40Z"]),
            receipt(["id": "latest", "bid_at": "2026-12-27T20:35:00Z", "ingested_at": "2026-12-27T20:35:10Z"]),
            receipt(["id": "tied", "bid_at": "2026-12-27T20:15:00Z", "ingested_at": "2026-12-27T20:37:40Z"]),
            receipt(["id": "expired", "bid_at": "2026-12-27T19:58:00Z"]),
            receipt(["id": "relist", "source_url": "https://pcarmarket.com/auction/other/"])
        ])
        XCTAssertEqual(board.bids.rows.map(\.id), ["latest", "tied", "earlier"])
        let first = try XCTUnwrap(MarketReports(window: board, checked: now, house: nil, marked: []))
        XCTAssertEqual(first.label, "Reports")
        XCTAssertEqual(first.other.map(\.id), ["tied", "earlier", "latest"])
        let marked: Set<String> = ["earlier", "tied", "expired", "relist"]
        let page = try XCTUnwrap(MarketReports(window: board, checked: now, house: "pcarmarket", marked: marked))
        XCTAssertEqual(page.label, "2 new reports")
        XCTAssertEqual(page.added.map(\.id), ["tied", "earlier"])
        XCTAssertEqual(page.other.map(\.id), ["latest"])
        XCTAssertNil(MarketReports(window: board, checked: now, house: "bringatrailer", marked: marked))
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

    func testSelectedMinuteStaysOnItsSourceTimesWhenTheBarsAdvance() throws {
        let arriving = receipt(["bid_at": "2026-12-27T20:37:05Z"])
        let first = try window([arriving])
        let next = try window([arriving], advance: 15)
        XCTAssertEqual(first.bids.entries(in: 29).count, 1)
        XCTAssertEqual(next.bids.entries(in: 29).count, 0)
        XCTAssertEqual(next.bids.entries(in: 28).count, 1)
        let minute = try XCTUnwrap(first.bids.interval(for: 29))
        XCTAssertEqual(first.bids.entries(during: minute).map(\.id), ["test-1"])
        XCTAssertEqual(next.bids.entries(during: minute).map(\.id), ["test-1"])
        let later = try window([arriving], advance: 65)
        XCTAssertEqual(later.bids.cursor(for: minute), 28)
        XCTAssertEqual(later.bids.entries(during: minute).map(\.id), ["test-1"])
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

extension MarketDayTests {
    func testMarketListingPhotoRequiresTheSameLivePublicAppearanceAndAnEmptyRecord() throws {
        let id = UUID()
        let url = "https://auction.test/lot/4"
        let photo = "https://images.auction.test/covered-4.jpg"
        let header = VehicleHeaderRow(id: id, year: 2004, make: "Land Rover", model: "Defender",
                                      trim: nil, primary_image_url: photo, city: nil, state: nil,
                                      image_count: 0, is_public: true)
        func route(_ picture: String) throws -> MarketLotRoute {
            let raw: [Any] = [id.uuidString, 2004, "Land Rover", "Defender", 1450,
                              "2027-01-04T19:12:00Z", NSNull(), NSNull(), picture, false, url]
            let lot = try JSONDecoder().decode(LiveAuction.self, from: JSONSerialization.data(withJSONObject: raw))
            return try XCTUnwrap(MarketLotRoute(lot))
        }
        func claim(_ source: String, method: String = "bid") throws -> Claim {
            let raw: [String: Any] = ["value": 1450, "trust": 0.9, "unit": "GBP",
                                      "source": ["kind": "listing", "url": source, "method": method]]
            return try JSONDecoder().decode(Claim.self, from: JSONSerialization.data(withJSONObject: raw))
        }
        let exact = try route(photo)
        let active = try claim(url + "/")
        let preview = try XCTUnwrap(exact.preview(vehicle: header, price: active, now: now))
        XCTAssertEqual(preview.photo, photo)
        XCTAssertEqual(preview.destination.absoluteString, url)
        XCTAssertNil(exact.preview(vehicle: header, price: active, now: try XCTUnwrap(exact.ends)))
        XCTAssertNil(exact.preview(vehicle: header, price: try claim(url + "-relisted"), now: now))
        XCTAssertNil(exact.preview(vehicle: header, price: try claim(url, method: "sold"), now: now))
        XCTAssertNil(exact.preview(vehicle: header, price: nil, now: now))
        var changed = header
        changed.image_count = 1
        XCTAssertNil(exact.preview(vehicle: changed, price: active, now: now))
        changed = header
        changed.is_public = false
        XCTAssertNil(exact.preview(vehicle: changed, price: active, now: now))
        changed = header
        changed.merged_into_vehicle_id = UUID()
        XCTAssertNil(exact.preview(vehicle: changed, price: active, now: now))
        changed = header
        changed.deleted_at = "2026-12-20"
        XCTAssertNil(exact.preview(vehicle: changed, price: active, now: now))
        for other in ["http://auction.test/x.jpg", "https://notauction.test/x.jpg", "https://other.test/x.jpg"] {
            let supplied = try route(other)
            XCTAssertNil(supplied.preview(vehicle: header, price: active, now: now))
            let another = VehicleHeaderRow(id: id, year: 2004, make: nil, model: nil, trim: nil,
                                           primary_image_url: other, city: nil, state: nil,
                                           image_count: 0, is_public: true)
            XCTAssertNil(supplied.preview(vehicle: another, price: active, now: now))
        }
    }
}

extension MarketDayTests {
    func testOpeningAHighPreservesExactAmountAndSourceWithoutChangingTheClaim() throws {
        let board = try window([high(["amount": 19100])])
        let event = try XCTUnwrap(board.highs.rows.first)
        let route = try XCTUnwrap(event.vehicle)
        let url = try XCTUnwrap(event.receipt?.source_url)
        var header = VehicleHeaderRow(id: route.id, year: 1958, make: "Chevrolet", model: "Apache",
                                      trim: nil, primary_image_url: nil, city: nil, state: nil,
                                      image_count: 7, is_public: true)
        func bid(_ source: String, method: String = "bid") throws -> Claim {
            let raw: [String: Any] = ["value": 5000, "trust": 0.7, "unit": "USD",
                                      "source": ["kind": "listing", "url": source, "method": method]]
            return try JSONDecoder().decode(Claim.self, from: JSONSerialization.data(withJSONObject: raw))
        }
        let older = try bid(url)
        let opened = try XCTUnwrap(route.reading(vehicle: header, price: older, now: now))
        XCTAssertEqual(opened.receipt?.id, event.id)
        XCTAssertEqual(opened.amount, 19100)
        XCTAssertEqual(older.value.number, 5000)
        XCTAssertNil(route.reading(vehicle: header, price: try bid("https://pcarmarket.com/auction/relist"), now: now))
        XCTAssertNil(route.reading(vehicle: header, price: try bid(url, method: "sold"), now: now))
        XCTAssertNil(route.reading(vehicle: header, price: older, now: try XCTUnwrap(route.ends)))
        XCTAssertNil(route.reading(vehicle: header, price: older, now: now.addingTimeInterval(-120)))
        XCTAssertEqual(route.reading(vehicle: header, price: nil, now: now, current: event.lot), event)
        let different = try XCTUnwrap(board.open.first { $0.id != event.lot.id })
        XCTAssertNil(route.reading(vehicle: header, price: older, now: now, current: different))
        XCTAssertNil(route.reading(vehicle: header, price: older, now: try XCTUnwrap(route.ends), current: event.lot))
        header.is_public = false
        XCTAssertNil(route.reading(vehicle: header, price: older, now: now))
        XCTAssertNil(route.reading(vehicle: header, price: older, now: now, current: event.lot))
    }

    func testOverviewShowsOtherAuctionsAndFullTapeKeepsBothBids() throws {
        let w = try window([receipt(["id": "early"]), receipt(["id": "late", "bid_at": "2026-12-27T20:33:00Z",
            "amount": 64000]), high(["id": "same"]),
            high(["id": "other", "vehicle_id": "00000000-0000-4000-9000-000000000001",
                  "house": "collecting-cars", "currency": "GBP", "amount": 41500,
                  "source_url": "https://collectingcars.com/for-sale/fixture-1"])])
        let bids = w.bids.rows
        let other = try XCTUnwrap(w.highs.rows.first { $0.id == "other" })
        let same = try XCTUnwrap(w.highs.rows.first { $0.id == "same" })
        XCTAssertEqual(MarketWindow.overview(bids + [same]).map(\.id), ["late"])
        XCTAssertTrue(MarketWindow.overview([]).isEmpty)
        XCTAssertEqual(MarketWindow.overview(bids).map(\.id), ["late"])
        XCTAssertEqual(MarketWindow.overview(bids + [other]).map(\.id), ["late", other.id])
        XCTAssertEqual(MarketWindow.overview([other] + bids).map(\.id), [other.id, "late"])
        XCTAssertEqual(w.bids.rows.map(\.id), ["late", "early"])
    }

    func testPreviousBidComesFromTheSameAuctionAndUnambiguousSourceTime() throws {
        let a = receipt(["id": "lower", "bid_at": "2026-12-27T20:34:11Z", "amount": 57500])
        let b = receipt(["id": "higher", "bid_at": "2026-12-27T20:36:13Z", "amount": 62000])
        let other = receipt(["id": "relist", "source_url": "https://pcarmarket.com/auction/another",
                             "bid_at": "2026-12-27T20:35:10Z", "amount": 60000])
        let reports = try window([b, a, other, high(["amount": 71000]), b])
        XCTAssertEqual(reports.bids.rows.map(\.id), ["higher", "lower"])
        XCTAssertEqual(reports.bids.rows.first?.bidChange, 4500)
        XCTAssertNil(reports.bids.rows.last?.bidChange)
        XCTAssertNil(reports.highs.rows.first?.bidChange)
        let sameSecond = receipt(["id": "tied", "bid_at": "2026-12-27T20:34:11Z", "amount": 58500])
        XCTAssertNil(try window([a, b, sameSecond]).bids.rows.first?.bidChange)
        XCTAssertNil(try window([b, other]).bids.rows.first?.bidChange)
    }
}

extension MarketDayTests {
    private func closingAuction(_ clock: Date) throws -> (LiveBoard, MarketTape, MarketLotRoute) {
        let id = "00000000-0000-4000-8000-000000000033"
        let url = "https://bringatrailer.com/listing/closing-33"
        func stamp(_ offset: Double) -> String {
            ISO8601DateFormatter().string(from: clock.addingTimeInterval(offset))
        }
        let row: [Any] = [id, 1956, "CHEVROLET", "Nomad", 106000, stamp(-1), stamp(-60),
                          stamp(-7200), NSNull(), false, url, "1956 Chevrolet Nomad"]
        let raw = try JSONSerialization.data(withJSONObject: ["auctions": [row]])
        let board = try JSONDecoder().decode(LiveBoard.self, from: raw)
        let route = try XCTUnwrap(MarketLotRoute(try XCTUnwrap(board.auctions.first)))
        let report = receipt(["id": "extended", "vehicle_id": id, "source_url": url, "house": "bringatrailer",
                              "bid_at": stamp(-5), "ingested_at": stamp(-4), "end_at": stamp(115), "amount": 109500])
        let content: [String: Any] = ["receipt_version": 2, "minutes": 30, "as_of": stamp(0), "bids": [report]]
        let tape = try MarketTape.decode(JSONSerialization.data(withJSONObject: content))
        return (board, tape, route)
    }

    func testOpeningAtTheBellChecksTheSameBidBeforeExpiringTheLot() throws {
        let (board, tape, route) = try closingAuction(now)
        let id = route.id.uuidString
        XCTAssertTrue(board.open(at: now).isEmpty)
        let rows = tape.bids.elements
        let update = try XCTUnwrap(VehicleScreenRules.openLot(vehicleId: id, on: board, opening: route, reports: rows, now: now))
        let live = update.lot
        XCTAssertEqual(update.standing?.id, "extended")
        XCTAssertEqual(live.currentBid, 109500)
        XCTAssertEqual(live.endsAtDate, now.addingTimeInterval(115))
        XCTAssertEqual(MarketWindow(bat: board.auctions, houses: [], tape: tape, now: now).open, [live])
        XCTAssertNil(VehicleScreenRules.openLot(vehicleId: id, on: board, opening: nil, reports: rows, now: now))
        XCTAssertNil(VehicleScreenRules.openLot(vehicleId: id, on: board, opening: route, reports: [], now: now))
        let missing = try JSONDecoder().decode(LiveBoard.self, from: LiveBoardScaleFixtures.bat(1, now: now))
        XCTAssertNil(VehicleScreenRules.openLot(vehicleId: id, on: missing, opening: route, reports: rows, now: now))
        XCTAssertNil(VehicleScreenRules.openLot(vehicleId: id, on: board, opening: route, reports: rows, now: now.addingTimeInterval(116)))
        var header = VehicleHeaderRow(id: route.id, year: 1956, make: "Chevrolet", model: "Nomad",
                                      trim: nil, primary_image_url: nil, city: nil, state: nil,
                                      image_count: 7, is_public: true)
        XCTAssertNil(route.reading(vehicle: header, price: nil, now: now))
        XCTAssertEqual(route.closingReport(vehicle: header, now: now)?.amount, 106000)
        XCTAssertEqual(route.reading(vehicle: header, price: nil, now: now, current: live)?.amount, 106000)
        XCTAssertNil(route.closingReport(vehicle: header, now: now.addingTimeInterval(181)))
        XCTAssertNil(route.closingReport(vehicle: header, now: now.addingTimeInterval(-61)))
        XCTAssertEqual(route.laterReport(update, vehicle: header, now: now)?.amount, 109500)
        XCTAssertEqual(route.laterReport(update, vehicle: header, now: now)?.observedAt, now.addingTimeInterval(-5))
        XCTAssertNil(route.laterReport(route.entry, vehicle: header, now: now))
        XCTAssertNil(route.laterReport(update, vehicle: header, now: now.addingTimeInterval(115)))
        XCTAssertNil(route.laterReport(update, vehicle: header, now: now.addingTimeInterval(-6)))
        header.is_public = false
        XCTAssertNil(route.laterReport(update, vehicle: header, now: now))
        XCTAssertNil(route.closingReport(vehicle: header, now: now))
    }

    func testOnlyTheSelectedCloseRetriesAnEmptyFirstBoard() {
        XCTAssertEqual(VehicleScreenRules.marketFollowStep(.noOpenLot, retries: 0), .rest)
        for (i, wait) in VehicleScreenRules.marketRetryWaits.enumerated() {
            XCTAssertEqual(VehicleScreenRules.marketFollowStep(.noOpenLot, retries: i, checkingClose: true), .retry(after: wait))
        }
        XCTAssertEqual(VehicleScreenRules.marketFollowStep(.noOpenLot, retries: VehicleScreenRules.marketRetryWaits.count,
                                                           checkingClose: true), .rest)
        XCTAssertEqual(VehicleScreenRules.marketFollowStep(.open, retries: 0, checkingClose: true), .follow)
    }

    @MainActor
    func testDisappearingExtendedLotRequiresFreshBoardEvidenceToReturn() async throws {
        let clock = ServerClock.now()
        let (board, tape, _) = try closingAuction(clock)
        let missing = try JSONDecoder().decode(LiveBoard.self, from: Data(#"{"auctions":[]}"#.utf8))
        let reads = MarketReads()
        await reads.tape.read { tape }
        await reads.firstBoard(true) { _ in board }
        XCTAssertEqual(reads.window?.open.first?.currentBid, 109500)
        XCTAssertFalse(try XCTUnwrap(reads.window).missingClose(on: board, at: clock))
        XCTAssertFalse(try XCTUnwrap(reads.window).missingClose(on: missing, at: clock.addingTimeInterval(120)))
        var ages = [TimeInterval]()
        await reads.firstBoard(false) { age in
            ages.append(age)
            if ages.count == 1 { return missing }
            XCTAssertEqual(reads.window?.open, [])
            return board
        }
        XCTAssertEqual(ages, [30, 0])
        XCTAssertEqual(reads.window?.open.first?.currentBid, 109500)
        ages = []
        await reads.firstBoard(false) { age in
            ages.append(age)
            return missing
        }
        XCTAssertEqual(ages, [30, 0])
        XCTAssertEqual(reads.window?.open, [])
    }
}

extension MarketDayTests {
    func testTimeSelectionInTheMapKeepsOnlyThoseOpenListingsAndCountsEachLotOnce() throws {
        let w = try window([receipt()])
        let row = try XCTUnwrap(w.bids.rows.first)
        let slice = try XCTUnwrap(w.bids.interval(for: 17))
        let chosen = MarketBoardScope.Selection(period: .init(lane: .bids, range: slice), rows: [row, row])
        let scope = MarketBoardScope(house: nil, label: nil, selection: chosen)
        XCTAssertEqual(scope.visible(w.open, at: now), [row.lot])
        let wrongHouse = MarketBoardScope(house: "bringatrailer", label: nil, selection: chosen)
        XCTAssertTrue(wrongHouse.visible(w.open, at: now).isEmpty)
        let end = try XCTUnwrap(row.lot.endsAtDate)
        XCTAssertTrue(scope.visible(w.open, at: end).isEmpty)
        XCTAssertTrue(scope.visible(w.open.filter { $0.id != row.lot.id }, at: now).isEmpty)
        let clock = MarketWindow.Period(lane: .closing, range: DateInterval(start: now, end: end.addingTimeInterval(1)))
        let due = MarketBoardScope.Selection(period: clock, rows: [row])
        XCTAssertTrue(due.includes(row.lot))
        let update = receipt(["bid_at":"2026-12-27T20:37:05Z","end_at":"2026-12-27T20:47:56Z"])
        let renewed = try window([update])
        let moved = try XCTUnwrap(renewed.closing.rows.first { $0.lot.id == row.lot.id })
        XCTAssertFalse(due.includes(moved.lot))
        XCTAssertTrue(chosen.includes(moved.lot))
        let newer = MarketBoardScope(house: nil, label: nil, reports: renewed.updates, selection: due)
        XCTAssertTrue(newer.visible(w.open, at: now).isEmpty, "A new end must be applied before the period check")
    }
}
