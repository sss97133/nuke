// ExploreFeedTests.swift — the Explore feed merges the two reads fairly, drops photo-less rows,
// and never duplicates a card.

import XCTest
@testable import NukeCapture

final class ExploreFeedTests: XCTestCase {
    func testPagingFixtureCanDecodeItsPages() throws {
        for (offset, expected) in [(0, 40), (40, 40), (80, 1)] {
            let (status, data) = FixtureBackend.browsePagingRead("classified_ask_board", ["p_offset": offset])
            XCTAssertEqual(status, 200)
            let board = try JSONDecoder().decode(AskBoard.self, from: data)
            XCTAssertEqual(board.rows.count, expected)
        }
    }
    private func item(_ id: String, _ kind: ExploreFeedItem.Kind, image: String? = "https://x/y.jpg") -> ExploreFeedItem {
        ExploreFeedItem(id: id, kind: kind, title: id, image: image, amount: 1000, amountLabel: "Asking",
                        endsAt: nil, source: "S", location: nil, facts: nil, seen: nil, vehicleId: nil,
                        year: nil, make: nil, model: nil, link: nil)
    }

    func testInterleavesAlternatelyAndKeepsTheLongerTail() {
        let out = ExploreFeedItem.interleave(live: [item("l1", .live), item("l2", .live)],
                                             classified: [item("c1", .classified), item("c2", .classified), item("c3", .classified)])
        XCTAssertEqual(out.map(\.id), ["l1", "c1", "l2", "c2", "c3"])
    }

    func testDropsRowsWithoutPhotosAndDuplicates() {
        let out = ExploreFeedItem.interleave(live: [item("l1", .live, image: nil), item("d", .live)],
                                             classified: [item("c1", .classified, image: ""), item("d", .classified)])
        XCTAssertEqual(out.map(\.id), ["d"])
    }

    func testKnownSourcesUseTheHostedMarkAndOthersKeepTheTextPill() {
        func source(_ name: String) -> ExploreFeedItem {
            ExploreFeedItem(id: name, kind: .live, title: name, image: "https://x/y.jpg", amount: nil, amountLabel: "Current bid",
                            endsAt: nil, source: name, location: nil, facts: nil, seen: nil, vehicleId: nil,
                            year: nil, make: nil, model: nil, link: nil)
        }
        XCTAssertEqual(source("Bring a Trailer").sourceLogoURL?.absoluteString, "https://nuke.ag/source-logos/bat.png")
        XCTAssertEqual(source("Craigslist").sourceLogoURL?.absoluteString, "https://nuke.ag/source-logos/craigslist.png")
        XCTAssertNil(source("some_unmapped_source").sourceLogoURL)
    }

    func testEmptyReadsGiveAnEmptyFeed() {
        XCTAssertTrue(ExploreFeedItem.interleave(live: [], classified: []).isEmpty)
    }
    // MARK: Paging (the feed used to stop at 40 lots + 40 asks out of ~1,000 lots and ~1,600 asks)

    func testNextPageStartsNearTheEnd() {
        XCTAssertFalse(ExploreFeedPaging.shouldLoadMore(appeared: 0, count: 80))
        XCTAssertFalse(ExploreFeedPaging.shouldLoadMore(appeared: 73, count: 80))
        XCTAssertTrue(ExploreFeedPaging.shouldLoadMore(appeared: 74, count: 80))
        XCTAssertTrue(ExploreFeedPaging.shouldLoadMore(appeared: 0, count: 3))
        XCTAssertFalse(ExploreFeedPaging.shouldLoadMore(appeared: 0, count: 0))
    }

    func testAskBoardIsExhaustedOnlyWhenItReturnsLessThanAsked() {
        XCTAssertFalse(ExploreFeedPaging.exhausted(read: 40, asked: 40))
        XCTAssertTrue(ExploreFeedPaging.exhausted(read: 12, asked: 40))
        XCTAssertTrue(ExploreFeedPaging.exhausted(read: 0, asked: 40))
    }

    func testAskPagingStopsAtTheReaderOffsetLimitWithoutClaimingCompleteness() {
        let before = ExploreFeedPaging.askProgress(offset: 4960, read: 40, asked: 40)
        XCTAssertEqual(before.nextOffset, 5000); XCTAssertFalse(before.exhausted); XCTAssertFalse(before.limited)
        let final = ExploreFeedPaging.askProgress(offset: 5000, read: 40, asked: 40)
        XCTAssertTrue(final.exhausted); XCTAssertTrue(final.limited)
        let partial = ExploreFeedPaging.askProgress(offset: 5000, read: 12, asked: 40)
        XCTAssertTrue(partial.exhausted); XCTAssertFalse(partial.limited)
        let overlap = ExploreFeedPaging.askProgress(offset: 4985, read: 40, asked: 40)
        XCTAssertEqual(overlap.nextOffset, 5000); XCTAssertFalse(overlap.exhausted)
    }

    // MARK: Keyset paging past 5,000 (classified_ask_board 20261203051700 returns `next`)

    func testABoardWithNextPagesByKeysetWithNoOffsetCeiling() throws {
        let json = #"{"as_of":"2026-12-03T03:00:00Z","window_hours":720,"population":{"asks":40000,"by_source":{"ebay_motors":30000}},"rows":[],"matching":40000,"new_since":312,"next":{"listed_at":"2026-12-01T10:00:00+00:00","id":"6b659fbe-dd1a-4d45-a5ab-85619bf4495d"}}"#
        let board = try JSONDecoder().decode(AskBoard.self, from: Data(json.utf8))
        XCTAssertEqual(board.new_since, 312)
        XCTAssertEqual(board.next?.id, "6b659fbe-dd1a-4d45-a5ab-85619bf4495d")
        let deep = ExploreFeedPaging.AskKey(offset: 0, before: board.next)
        let step = ExploreFeedPaging.advance(deep, read: 40, asked: 40,
                                             next: AskCursor(listed_at: "2026-11-01T00:00:00+00:00", id: "x"))
        XCTAssertFalse(step.exhausted); XCTAssertFalse(step.limited)
        XCTAssertEqual(step.key, ExploreFeedPaging.AskKey(offset: 0, before: AskCursor(listed_at: "2026-11-01T00:00:00+00:00", id: "x")))
        let end = ExploreFeedPaging.advance(step.key, read: 7, asked: 40, next: nil)
        XCTAssertTrue(end.exhausted); XCTAssertFalse(end.limited)
    }

    func testABoardWithoutNextKeepsTheOffsetWalkAndItsCeiling() {
        let step = ExploreFeedPaging.advance(ExploreFeedPaging.AskKey(offset: 40), read: 40, asked: 40, next: nil)
        XCTAssertEqual(step.key, ExploreFeedPaging.AskKey(offset: 80)); XCTAssertFalse(step.exhausted)
        let ceiling = ExploreFeedPaging.advance(ExploreFeedPaging.AskKey(offset: 5000), read: 40, asked: 40, next: nil)
        XCTAssertTrue(ceiling.exhausted); XCTAssertTrue(ceiling.limited)
    }

    func testNewSinceLineSaysHowManyLanded() {
        XCTAssertNil(ExploreFeedFreshness.newSinceLine(nil))
        XCTAssertEqual(ExploreFeedFreshness.newSinceLine(0), "No new listings since your last look")
        XCTAssertEqual(ExploreFeedFreshness.newSinceLine(1), "1 new listing since your last look")
        XCTAssertEqual(ExploreFeedFreshness.newSinceLine(2847), "\(2847.formatted()) new listings since your last look")
    }

    func testAdmittedSourcesHaveNamesLinksAndMarks() {
        XCTAssertEqual(CapturedListings.sourceName("ebay_motors"), "eBay Motors")
        XCTAssertNotNil(CapturedListings.sourceLink(platform: "ebay_motors", value: "https://www.ebay.com/itm/880153249597"))
        XCTAssertNil(CapturedListings.sourceLink(platform: "ebay_motors", value: "https://www.ebay.com/sch/i.html"))
        XCTAssertNotNil(CapturedListings.sourceLink(platform: "www.gatewayclassiccars.com",
                                                    value: "https://www.gatewayclassiccars.com/vehicles/chi/2835/2010-dodge-charger-rt"))
        XCTAssertNotNil(CapturedListings.sourceLink(platform: "classiccars",
                                                    value: "https://classiccars.com/listings/view/2130797/1965-chevrolet-chevelle-malibu-ss-for-sale-in-goodrich-michigan-48438"))
        XCTAssertNotNil(CapturedListings.sourceLink(platform: "Streetside Classics",
                                                    value: "https://www.streetsideclassics.com/vehicles/8670-dfw/1970-oldsmobile-cutlass-supreme"))
        XCTAssertNotNil(CapturedListings.sourceLink(platform: "GR Auto Gallery",
                                                    value: "https://www.grautogallery.com/vehicles/b6634-j/1953-ford-f100"))
        XCTAssertEqual(VehicleFirstScreen.sourceMarkURL(label: "eBay Motors")?.absoluteString,
                       "https://nuke.ag/source-logos/ebay-motors.png")
    }

    func testNextPageNeverRepeatsACardAndKeepsHiddenOnesOut() {
        var prefs = ExplorePreferences()
        prefs.hide("c2")
        let out = ExploreFeedPaging.nextCards(live: [item("l1", .live), item("l2", .live)],
                                              classified: [item("c1", .classified), item("c2", .classified)],
                                              existing: ["l1"], prefs: prefs)
        XCTAssertEqual(out.map(\.id), ["c1", "l2"])
    }

    func testEndLineSaysWhatTheFeedCovered() {
        XCTAssertTrue(ExploreFeedPaging.endLine(tuned: false).contains("unseen"))
        XCTAssertTrue(ExploreFeedPaging.endLine(tuned: false).contains("added to Nuke"))
        XCTAssertTrue(ExploreFeedPaging.endLine(tuned: true).contains("tuning"))
    }

    func testLiveRefreshMarksMissingLotsUnavailableAndRecoversThem() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func lot(_ id: String, _ end: TimeInterval?) -> ExploreFeedItem {
            ExploreFeedItem(id: id, kind: .live, title: id, image: "https://x/y.jpg", amount: 1000,
                            amountLabel: "Current bid", endsAt: end.map { now.addingTimeInterval($0) }, source: "S",
                            location: nil, facts: nil, seen: nil, vehicleId: nil, year: nil, make: nil, model: nil, link: nil)
        }
        let expired = lot("expired", -1), future = lot("future", 60), unknown = lot("unknown", nil)
        let oldExtended = lot("extended", -1), extended = lot("extended", 600)
        let classified = item("classified", .classified)
        let result = ExploreFeedPaging.reconcileLive([expired, future, oldExtended, classified, unknown],
                                                     current: [extended.id: extended])
        XCTAssertEqual(result.map(\.id), ["expired", "future", "extended", "classified", "unknown"])
        XCTAssertTrue(result[0].liveStatusUnavailable)
        XCTAssertTrue(result[1].liveStatusUnavailable)
        XCTAssertEqual(result[2].endsAt, extended.endsAt)
        XCTAssertFalse(result[2].liveStatusUnavailable)
        XCTAssertFalse(result[3].liveStatusUnavailable)
        XCTAssertTrue(result[4].liveStatusUnavailable)
        let recovered = lot("expired", 600)
        let again = ExploreFeedPaging.reconcileLive(result, current: [recovered.id: recovered, extended.id: extended])
        XCTAssertFalse(again[0].liveStatusUnavailable)
        XCTAssertEqual(again[0].endsAt, recovered.endsAt)
    }

    // MARK: Clock

    func testCountdownReadsSecondsInTheLastHourAndClosingAtTheEnd() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(ExploreClock.text(ends: now.addingTimeInterval(2 * 86_400 + 4 * 3600 + 59), now: now), "2d 4h")
        XCTAssertEqual(ExploreClock.text(ends: now.addingTimeInterval(3 * 3600 + 12 * 60 + 30), now: now), "3h 12m")
        XCTAssertEqual(ExploreClock.text(ends: now.addingTimeInterval(12 * 60 + 7), now: now), "12:07")
        XCTAssertEqual(ExploreClock.text(ends: now.addingTimeInterval(59), now: now), "0:59")
        XCTAssertEqual(ExploreClock.text(ends: now, now: now), "Closing")
        XCTAssertEqual(ExploreClock.text(ends: now.addingTimeInterval(-30), now: now), "Closing")
        XCTAssertEqual(ExploreClock.text(ends: now.addingTimeInterval(-900), now: now), "Status unknown")
        XCTAssertEqual(ExploreClock.tick(ends: now.addingTimeInterval(-900), now: now), 30)
        XCTAssertEqual(ExploreClock.tick(ends: now.addingTimeInterval(600), now: now), 1)
        XCTAssertEqual(ExploreClock.tick(ends: now.addingTimeInterval(7200), now: now), 30)
    }

    func testBoardIsReReadOnlyAroundALotsEnd() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func lot(_ left: TimeInterval) -> ExploreFeedItem {
            ExploreFeedItem(id: "live:\(left)", kind: .live, title: "t", image: "https://x/y.jpg", amount: 1000,
                            amountLabel: "Current bid", endsAt: now.addingTimeInterval(left), source: "Bring a Trailer",
                            location: nil, facts: nil, seen: nil, vehicleId: nil, year: nil, make: nil, model: nil, link: nil)
        }
        XCTAssertFalse(ExploreClock.needsRefresh([lot(3600), item("c1", .classified)], now: now))
        XCTAssertTrue(ExploreClock.needsRefresh([lot(3600), lot(120)], now: now))
        XCTAssertTrue(ExploreClock.needsRefresh([lot(-60)], now: now))
        XCTAssertFalse(ExploreClock.needsRefresh([lot(-3600)], now: now))
    }

    func testClockScheduleReachesTheHourBoundaryThenTicksEverySecond() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let end = start.addingTimeInterval(3610)
        let schedule = ExploreClockSchedule(ends: end)
        let entries = Array(schedule.entries(from: start, mode: .normal).prefix(4))
        XCTAssertEqual(entries.count, 4)
        XCTAssertEqual(entries[1].timeIntervalSince(entries[0]), 10, accuracy: 0.001)
        XCTAssertEqual(entries[2].timeIntervalSince(entries[1]), 1, accuracy: 0.001)
        XCTAssertEqual(entries[3].timeIntervalSince(entries[2]), 1, accuracy: 0.001)
        XCTAssertEqual(ExploreClock.nextInterval(ends: nil, now: start), 30)
        XCTAssertEqual(ExploreClock.nextInterval(ends: start.addingTimeInterval(-900), now: start), 30)
    }

    func testServerClockReadsTheDateHeaderAndIgnoresSubSecondNoise() {
        let server = ServerClock.parse("Mon, 23 Nov 2026 23:53:34 GMT")
        XCTAssertNotNil(server)
        XCTAssertEqual(server?.timeIntervalSince1970, 1_795_478_014)
        let device = Date(timeIntervalSince1970: 1_795_478_000)
        XCTAssertEqual(ServerClock.measured(server: server!, device: device), 14)
        XCTAssertEqual(ServerClock.measured(server: device.addingTimeInterval(1), device: device), 0)
        XCTAssertNil(ServerClock.parse("not a date"))
    }
}
