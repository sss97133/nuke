// ExploreFeedFreshnessTests.swift — "new" means newly ingested and never shown,
// judged by ingest timestamps and listing ids, not auction recency.

import XCTest
@testable import NukeCapture

final class ExploreFeedFreshnessTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    private let t1 = Date(timeIntervalSince1970: 1_700_000_100)
    private let t2 = Date(timeIntervalSince1970: 1_700_000_200)
    private let t3 = Date(timeIntervalSince1970: 1_700_000_300)

    private func item(_ id: String, _ kind: ExploreFeedItem.Kind = .live,
                      ingested: Date? = nil, ends: Date? = nil,
                      image: String? = "https://x/y.jpg") -> ExploreFeedItem {
        ExploreFeedItem(id: id, kind: kind, title: id, image: image, amount: 1000,
                        amountLabel: kind == .live ? "Current bid" : "Asking",
                        endsAt: ends, source: "S", location: nil, facts: nil, seen: nil,
                        vehicleId: nil, year: nil, make: nil, model: nil, link: nil,
                        ingestedAt: ingested)
    }

    // MARK: Live board cache (pull-to-refresh must bypass it)

    func testLiveBoardCacheIsIgnoredWhenMaxAgeIsZero() {
        let cachedAt = t0
        XCTAssertFalse(LiveBoard.shouldReuseCache(cachedAt: cachedAt, now: t0.addingTimeInterval(1), maxAge: 0))
        XCTAssertTrue(LiveBoard.shouldReuseCache(cachedAt: cachedAt, now: t0.addingTimeInterval(10), maxAge: 30))
        XCTAssertFalse(LiveBoard.shouldReuseCache(cachedAt: cachedAt, now: t0.addingTimeInterval(31), maxAge: 30))
        XCTAssertFalse(LiveBoard.shouldReuseCache(cachedAt: nil, now: t0, maxAge: 30))
    }

    func testRefreshPageIsLargerThanTheScrollPage() {
        XCTAssertEqual(ExploreFeedPaging.livePage, 40)
        XCTAssertEqual(ExploreFeedPaging.askPage, 40)
        XCTAssertEqual(ExploreFeedPaging.refreshLivePage, 80)
        XCTAssertEqual(ExploreFeedPaging.refreshAskPage, 80)
        XCTAssertGreaterThan(ExploreFeedPaging.refreshLivePage, ExploreFeedPaging.livePage)
        XCTAssertGreaterThan(ExploreFeedPaging.refreshAskPage, ExploreFeedPaging.askPage)
    }

    func testEarlierAuctionMatchesRespectScopeVisibilityAndEndTime() {
        let lots = [item("coupe", ends: t3), item("coupe old", ends: t0),
                    item("coupe hidden", ends: t3), item("coupe no cover", ends: t3, image: nil),
                    item("coupe new", ends: t3), item("truck", ends: t3), item("coupe ask", .classified, ends: t3)]
        let seen = Set(lots.map(\.id)).subtracting(["coupe new"])
        func matches(_ filter: ExploreTuning) -> [String] {
            ExploreFeedFreshness.earlierMatches(lots, shown: seen, tune: filter,
                                                prefs: .init(hidden: ["coupe hidden"]), now: t1).map(\.id)
        }
        var tune = ExploreTuning()
        XCTAssertTrue(matches(tune).isEmpty)
        tune.phases = [.live]
        XCTAssertTrue(matches(tune).isEmpty)
        tune.make = "coupe"
        XCTAssertEqual(matches(tune), ["coupe"])
        tune.phases.append(.classified)
        XCTAssertTrue(matches(tune).isEmpty)
        tune.phases = [.live]
        tune.ebayPrivate = true
        XCTAssertTrue(matches(tune).isEmpty)
    }

    // MARK: Order and exclusion

    func testSortsByIngestNewestFirstAndPutsMissingStampsLast() {
        let out = ExploreFeedFreshness.sortByIngest([
            item("old", ingested: t0),
            item("new", ingested: t2),
            item("mid", ingested: t1),
            item("unknown")
        ])
        XCTAssertEqual(out.map(\.id), ["new", "mid", "old", "unknown"])
    }

    func testTieBreakOnIdIsStableAndDoesNotUseAuctionEnd() {
        let earlierEnd = item("b", ingested: t1, ends: t0)
        let laterEnd = item("a", ingested: t1, ends: t3)
        XCTAssertEqual(ExploreFeedFreshness.sortByIngest([earlierEnd, laterEnd]).map(\.id), ["a", "b"])
    }

    func testUnseenDropsShownIdsAndKeepsTheRest() {
        let out = ExploreFeedFreshness.unseen([
            item("live:1"), item("ask:2"), item("live:3")
        ], shown: ["ask:2", "live:1"])
        XCTAssertEqual(out.map(\.id), ["live:3"])
    }

    func testSplitTreatsOnlyUnseenIngestAfterTheCursorAsFresh() {
        let items = [
            item("fresh", ingested: t3),
            item("on-cursor", ingested: t1),
            item("older", ingested: t0),
            item("no-stamp")
        ]
        let split = ExploreFeedFreshness.split(unseen: items, cursor: t1)
        XCTAssertEqual(split.fresh.map(\.id), ["fresh"])
        XCTAssertEqual(split.backlog.map(\.id), ["on-cursor", "older", "no-stamp"])
    }

    func testWithoutACursorEverythingUnseenIsBacklogNotAReshuffle() {
        let split = ExploreFeedFreshness.split(unseen: [item("a", ingested: t2), item("b", ingested: t0)], cursor: nil)
        XCTAssertTrue(split.fresh.isEmpty)
        XCTAssertEqual(split.backlog.map(\.id), ["a", "b"])
    }

    func testAssemblePutsNewIngestFirstExcludesShownAndDoesNotReshuffleThem() {
        let live = [
            item("live:seen", .live, ingested: t3, ends: t0),
            item("live:fresh", .live, ingested: t2, ends: t0),
            item("live:back", .live, ingested: t0, ends: t3)
        ]
        let asks = [
            item("ask:fresh", .classified, ingested: t3),
            item("ask:seen", .classified, ingested: t2)
        ]
        let out = ExploreFeedFreshness.assemble(live: live, classified: asks,
                                                shown: ["live:seen", "ask:seen"], cursor: t1)
        XCTAssertEqual(out.map(\.id), ["ask:fresh", "live:fresh", "live:back"])
        XCTAssertFalse(out.map(\.id).contains("live:seen"))
        XCTAssertFalse(out.map(\.id).contains("ask:seen"))
    }

    func testFreshBacklogAndNextPagesUseSamePictureGateWithoutRewindingOffsets() {
        let missing = item("missing", .classified, ingested: t3, image: nil)
        let bad = item("bad", ingested: t3, image: "http://[")
        let good = item("car", .classified, ingested: t2)
        for cursor in [t0, t3] {
            let first = ExploreFeedFreshness.firstPage(live: [bad], classified: [missing, good],
                shown: [], cursor: cursor, liveLimit: 2, askLimit: 2)
            XCTAssertEqual(first.cards.map(\.id), ["car"])
            XCTAssertEqual(first.askTaken, 2)
            XCTAssertEqual(first.liveTaken, 1)
        }
        let next = ExploreFeedPaging.nextCards(live: [bad], classified: [missing, good],
                                               existing: [], prefs: ExplorePreferences())
        XCTAssertEqual(next.map(\.id), ["car"])
        let old = item("bad")
        let refreshed = ExploreFeedPaging.reconcileLive([old], current: [bad.id: bad])
        XCTAssertEqual(refreshed.first?.image, old.image)
        XCTAssertTrue(refreshed.first?.liveStatusUnavailable == true)
    }

    func testBrowsePreservesLocatorCoverWhenBaTResolvesTheLotToACanonicalVehicle() throws {
        let cover = Config.supabaseURL.absoluteString + "/storage/v1/object/public/vehicle-data/vehicles/"
            + UUID().uuidString + "/images/car.jpg"
        func lot(_ listing: String) throws -> ExploreFeedItem {
            let row: [Any] = [UUID().uuidString, 1973, "Porsche", "911", 5000, "2030-01-01T00:00:00Z",
                              NSNull(), NSNull(), cover, false, listing, "1973 Porsche 911"]
            return .from(try JSONDecoder().decode(LiveAuction.self, from: JSONSerialization.data(withJSONObject: row)))
        }
        let resolved = try lot("https://bringatrailer.com/listing/1973-porsche-911/")
        XCTAssertNotNil(resolved.vehicleId)
        XCTAssertEqual(resolved.image, cover)
        XCTAssertTrue(resolved.canShowInBrowse)
        XCTAssertFalse(try lot("https://carsandbids.com/auctions/911").canShowInBrowse)
        XCTAssertFalse(try lot("https://bringatrailer.com/model/911/").canShowInBrowse)
    }

    func testBrowseRejectsExplicitAccessoriesAndMismatchedCoversWithoutLosingProjects() {
        let id = UUID()
        let root = Config.supabaseURL.absoluteString + "/storage/v1/object/public/vehicle-data/vehicles/"
        let cover = root + id.uuidString + "/images/car.jpg"
        func offer(_ model: String, make: String = "Porsche", image: String? = nil) -> ExploreFeedItem {
            ExploreFeedItem(id: "ask:1", kind: .classified, title: make + " " + model, image: image ?? cover,
                            amount: 269, amountLabel: "Asking", endsAt: nil, source: "Classified", location: nil,
                            facts: nil, seen: nil, vehicleId: id, year: nil, make: make, model: model, link: nil)
        }
        XCTAssertFalse(offer("Design by Carrera Aviator Sunglasses – Made in Austria").canShowInBrowse)
        XCTAssertFalse(offer("", make: "Parts And Automobilia").canShowInBrowse)
        XCTAssertFalse(offer("FW41 F1 Car Engine Cover", make: "Williams").canShowInBrowse)
        XCTAssertFalse(offer("Aviator sunglasses with case").canShowInBrowse)
        XCTAssertTrue(offer("911 with engine cover").canShowInBrowse)
        XCTAssertTrue(offer("911 w/ sunglasses").canShowInBrowse)
        XCTAssertTrue(offer("911 project, no engine or transmission").canShowInBrowse)
        XCTAssertFalse(offer("911", image: root + UUID().uuidString + "/images/car.jpg").canShowInBrowse)
        for invalid in [" ", "unknown", "https://x/bill.pdf", "https://x/offer.html", "file:///tmp/x.jpg"] {
            XCTAssertFalse(offer("911", image: invalid).canShowInBrowse)
        }
    }

    func testFirstPageTakesTheLargerRefreshBatchInFreshnessOrder() {
        let live = (0..<100).map { item("live:\($0)", .live, ingested: t0.addingTimeInterval(TimeInterval($0))) }
        let asks = (0..<100).map { item("ask:\($0)", .classified, ingested: t0.addingTimeInterval(TimeInterval($0))) }
        let page = ExploreFeedFreshness.firstPage(live: live, classified: asks, shown: [], cursor: nil,
                                                  liveLimit: ExploreFeedPaging.refreshLivePage,
                                                  askLimit: ExploreFeedPaging.refreshAskPage)
        XCTAssertEqual(page.liveTaken, 80)
        XCTAssertEqual(page.askTaken, 80)
        XCTAssertEqual(page.cards.count, 160)
        // Newest ingest first; cursor is nil so the whole unseen set is backlog, still ingest-sorted.
        XCTAssertEqual(page.cards.first?.id, "live:99")
        XCTAssertEqual(page.cards[1].id, "ask:99")
        XCTAssertFalse(page.cards.contains(where: { $0.id == "live:0" || $0.id == "ask:0" }))
    }

    func testAppendPageLeavesAlreadyPagedCardsInPlace() {
        let head = [item("live:head", ingested: t0)]
        let existingTail = [item("live:old", ingested: t0)]
        let incoming = [item("live:new", ingested: t2)]
        let out = ExploreFeedFreshness.appendPage(existing: head + existingTail, shownCount: 1,
                                                  incoming: incoming, shown: [], cursor: t1)
        XCTAssertEqual(out.map(\.id), ["live:head", "live:new", "live:old"])
    }

    // MARK: On-device shown store

    func testImpressionsPersistPerUserAndDoNotLeakAcrossAccounts() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("imp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        var alice = ExploreFeedImpressions.load(userId: "alice", directory: dir)
        alice.record([item("ask:1", ingested: t1), item("live:2", ingested: t2)], at: t3)
        alice.save(directory: dir)

        let bob = ExploreFeedImpressions.load(userId: "bob", directory: dir)
        XCTAssertTrue(bob.shownIds.isEmpty)
        XCTAssertNil(bob.ingestCursor)

        let signedOut = ExploreFeedImpressions.load(userId: nil, directory: dir)
        XCTAssertEqual(signedOut.userKey, ExploreFeedImpressions.signedOutKey)
        XCTAssertTrue(signedOut.shownIds.isEmpty)

        let again = ExploreFeedImpressions.load(userId: "alice", directory: dir)
        XCTAssertEqual(again.shownIds, ["ask:1", "live:2"])
        XCTAssertEqual(again.ingestCursor, t2)
        XCTAssertEqual(ExploreFeedImpressions.userKey("alice"), "alice")
        XCTAssertEqual(ExploreFeedImpressions.userKey("  "), ExploreFeedImpressions.signedOutKey)
    }

    func testRecordingTheSameIdAgainDoesNotMoveTheCursorOrReshuffle() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("imp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        var store = ExploreFeedImpressions.load(userId: "user", directory: dir)
        store.record([item("ask:1", ingested: t1)], at: t2)
        store.record([item("ask:1", ingested: t3)], at: t3)
        XCTAssertEqual(store.records.count, 1)
        XCTAssertEqual(store.ingestCursor, t1)
        XCTAssertEqual(store.records.first?.shownAt, t2)
    }

    func testImpressionCapDropsTheOldestShownIds() {
        var store = ExploreFeedImpressions(userKey: "user", records: [])
        let first = (0..<5).map { item("old:\($0)", ingested: t0) }
        let later = (0..<3).map { item("new:\($0)", ingested: t1) }
        XCTAssertTrue(store.record(first, at: t0, cap: 5))
        XCTAssertFalse(store.record(first, at: t1, cap: 5))
        XCTAssertTrue(store.record(later, at: t1, cap: 5))
        XCTAssertTrue(store.excludedIDs(includingShown: true).isEmpty)
        XCTAssertEqual(store.excludedIDs(includingShown: false), store.shownIds)
        XCTAssertEqual(store.ingestCursor, t1)
        XCTAssertEqual(store.records.count, 5)
        XCTAssertEqual(Set(store.records.map(\.id)), Set(["old:3", "old:4", "new:0", "new:1", "new:2"]))
        XCTAssertFalse(store.shownIds.contains("old:0"))
    }
}
