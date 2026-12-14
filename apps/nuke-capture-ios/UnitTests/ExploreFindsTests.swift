import XCTest
@testable import NukeCapture

final class ExploreFindsTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_767_312_000)

    private func ask(_ n: Int, _ model: String = "Bronco", make: String = "Ford",
                     source: String = "craigslist", seller: Any? = nil, vehicle: Int? = nil,
                     photo: Bool = true, price: Int = 5500, validFor: TimeInterval? = 600,
                     observation: String? = "00000000-0000-4000-8001-000000000001",
                     itemURL: String? = nil, year: Int = 1972, below: Int = 1) throws -> ExploreFeedItem {
        let stamp = now.addingTimeInterval(-3600).formatted(.iso8601)
        let slice: [String: Any] = ["year_from": year, "year_to": year, "thin": false, "as_of": stamp,
                                    "n": 22, "by_source": ["Craigslist": 22], "at_or_below": below, "p25": 18125, "p50": 25000, "p75": 29100]
        var row: [String: Any] = [
            "event_id": "id\(n)", "vehicle_id": String(format: "00000000-0000-4000-8000-%012d", vehicle ?? n),
            "url": source == "ebay_motors" ? "https://www.ebay.com/itm/\(n)" : "https://www.craigslist.org/view/d/fixture/\(n)",
            "source": source, "make": make, "model": model,
            "year": year, "asking_price": price, "witnessed_at": stamp,
            "live_until": now.addingTimeInterval(3600).formatted(.iso8601),
            "position": ["basis": "asked", "family_id": "10000000-0000-4000-8000-000000000001",
                         "family": model, "asked": slice, "sold": slice]
        ]
        if photo { row["image"] = "https://fixture.nuke.invalid/\(n).jpg" }
        row["low_ask_until"] = validFor.map { now.addingTimeInterval($0).formatted(.iso8601) }
        row["observation_id"] = observation
        if let itemURL { row["url"] = itemURL }
        row["seller_type"] = seller
        let board: [String: Any] = ["population": [:], "rows": [row], "as_of": stamp]
        let decoded = try JSONDecoder().decode(AskBoard.self, from: JSONSerialization.data(withJSONObject: board))
        return try XCTUnwrap(decoded.browseCards.first)
    }

    private func ordinary() throws -> [ExploreFeedItem] {
        try (1...14).map { try ask($0, $0 == 1 ? "Bronco" : "Mustang", price: 25000) }
    }

    func testOnlyDeliberateOpensOrMoreCanChangeUpcomingCards() throws {
        let lead = try ask(20)
        let original = try ordinary()
        for kind in [ExploreSignalEvent.Kind.impression, .page, .dwell, .photo, .tune, .choice, .share,
                     .openProfile, .press] {
            var feed = original
            var picks = ExploreFinds()
            picks.receive([lead])
            picks.opened(feed[0], kind: kind, now: now)
            picks.mix(into: &feed, shown: [original[0].id], tune: .init(), prefs: .init(), now: now)
            if kind == .openProfile || kind == .press {
                XCTAssertEqual(feed[1], lead)
                XCTAssertEqual(feed.filter { $0.id != lead.id }, original)
            } else {
                XCTAssertEqual(feed, original)
            }
        }
        var picks = ExploreFinds()
        var feed = original
        picks.opened(feed[0], kind: .choice, choice: .more, now: now)
        picks.receive([lead])
        picks.mix(into: &feed, shown: [feed[0].id], tune: .init(), prefs: .init(), now: now)
        XCTAssertEqual(feed[1], lead)
    }

    func testLateArrivalPreservesScrolledBackPrefixAndSpacesAtMostTwo() throws {
        let original = try ordinary()
        let exact = try ask(20), related = try ask(21, "Galaxie")
        let notRelated = try ask(22, "Camaro", make: "Chevrolet")
        var feed = original
        var picks = ExploreFinds()
        let shown = Set(original.prefix(5).map(\.id))
        picks.opened(original[0], kind: .press, now: now)
        picks.opened(original[0], kind: .openProfile, now: now)
        picks.mix(into: &feed, shown: shown, tune: .init(), prefs: .init(), now: now)
        XCTAssertEqual(feed, original)
        picks.receive([notRelated, related, exact, exact, try ask(23, "Fairlane")])
        picks.mix(into: &feed, shown: shown, tune: .init(), prefs: .init(), now: now)
        XCTAssertEqual(feed.prefix(5), original.prefix(5))
        XCTAssertEqual(feed[5], exact)
        XCTAssertEqual(feed[11], related)
        XCTAssertEqual(feed.filter { !picks.inserted.contains($0.id) }, original)
        XCTAssertEqual(picks.inserted, [exact.id, related.id])
        let first = feed
        picks.opened(feed[1], kind: .openProfile, now: now)
        picks.mix(into: &feed, shown: shown, tune: .init(), prefs: .init(), now: now)
        XCTAssertEqual(feed, first)
        let later = try ask(24)
        XCTAssertEqual(picks.excludingSuggestions([exact, try ask(25, vehicle: 20), later], feed: feed), [later])
    }

    func testHiddenLessMissingPhotoExpiredUnseenAndTuneAreHardGates() throws {
        var feed = try ordinary()
        let hidden = try ask(20), less = try ask(21, "F-100")
        let old = try ask(22), noPhoto = try ask(23, photo: false), seen = try ask(24)
        let ordinaryPrice = try ask(25, price: 25000), other = try ask(27, make: "Honda")
        let allowed = try ask(28, "F-150")
        var stale = old
        stale.askExpires = now
        let sameVehicle = try ask(29, vehicle: 1)
        let accessory = try ask(30, "Bronco sunglasses")
        var prefs = ExplorePreferences()
        prefs.hide(hidden.id)
        prefs.avoid("ford|f-100")
        let original = feed
        var picks = ExploreFinds()
        picks.receive([hidden, less, stale, noPhoto, seen, ordinaryPrice, other, sameVehicle, accessory, allowed])
        picks.opened(feed[0], kind: .openProfile, now: now)
        let shown: Set = [feed[0].id, seen.id]
        for tune in [ExploreTuning(priceMin: 7000), ExploreTuning(sources: ["KSL"]),
                     ExploreTuning(phases: [.live]), ExploreTuning(ebayPrivate: true)] {
            picks.mix(into: &feed, shown: shown, tune: tune, prefs: prefs, now: now)
            XCTAssertEqual(feed, original)
        }
        picks.mix(into: &feed, shown: shown, tune: .init(), prefs: prefs, now: now)
        XCTAssertEqual(feed[1], allowed)
        var past = feed
        var visited = picks
        visited.expire(in: &past, shown: shown.union([allowed.id]), now: now.addingTimeInterval(3601), enabled: true)
        XCTAssertEqual(past, feed)
        picks.expire(in: &feed, shown: shown, now: now.addingTimeInterval(3601), enabled: true)
        XCTAssertEqual(feed, original)
    }

    func testQualificationExpiresIndependentlyOfListingAndInterest() throws {
        let before = try ordinary()
        var feed = before
        let upcoming = try ask(20, validFor: 2)
        var picks = ExploreFinds()
        let shown: Set = [feed[0].id]
        picks.opened(feed[0], kind: .press, now: now)
        picks.receive([try ask(21, validFor: nil), try ask(22, validFor: 0), upcoming])
        picks.mix(into: &feed, shown: shown, tune: .init(), prefs: .init(), now: now)
        XCTAssertEqual(feed[1], upcoming)
        XCTAssertEqual(picks.nextCheck, now.addingTimeInterval(2))
        picks.expire(in: &feed, shown: shown, now: now.addingTimeInterval(1), enabled: true)
        XCTAssertEqual(feed[1], upcoming)
        picks.expire(in: &feed, shown: shown, now: now.addingTimeInterval(2), enabled: true)
        XCTAssertNil(picks.nextCheck)
        XCTAssertEqual(feed, before)
    }

    func testNewerBoardAmountAndExplicitRunStayIntactAndOptOutClearsInterest() throws {
        var feed = try ordinary()
        let updated = try ask(20, price: 6000)
        feed.insert(updated, at: 4)
        let before = feed
        let available = try ask(21)
        var picks = ExploreFinds()
        let shown: Set = [feed[0].id]
        var prefs = ExplorePreferences()
        prefs.prefer("ford|mustang")
        picks.opened(feed[0], kind: .press, now: now)
        picks.receive([try ask(20), available])
        picks.mix(into: &feed, shown: shown, tune: .init(), prefs: prefs, now: now)
        XCTAssertEqual(feed.prefix(4), before.prefix(4))
        XCTAssertEqual(feed[4], available)
        XCTAssertEqual(feed[5], updated)
        picks.expire(in: &feed, shown: shown, now: now, enabled: false)
        XCTAssertEqual(feed, before)
        picks.stopLearning()
        picks.beginLoad()
        picks.receive([available])
        picks.mix(into: &feed, shown: shown, tune: .init(), prefs: prefs, now: now)
        XCTAssertEqual(feed, before)
    }

    func testDoNotInventInterestAcrossErasOrIgnoreExplicitChoices() throws {
        let open = try ask(1, "Charger", make: "Dodge", year: 1970)
        let van = try ask(2, "RAM 3500", make: "Dodge", year: 1996)
        let newer = try ask(3, "Charger", make: "Dodge", year: 2020)
        let dart = try ask(4, "Dart", make: "Dodge", year: 1972)
        func result(_ offers: [ExploreFeedItem], _ prefs: ExplorePreferences = .init()) -> [ExploreFeedItem] {
            var feed = [open]
            var picks = ExploreFinds()
            picks.receive(offers)
            picks.opened(open, kind: .press, now: now)
            picks.mix(into: &feed, shown: [open.id], tune: .init(), prefs: prefs, now: now)
            return feed
        }
        XCTAssertEqual(result([van, newer]), [open])
        XCTAssertEqual(result(Array(repeating: van, count: 100) + [dart]), [open, dart])
        XCTAssertEqual(result(Array(repeating: van, count: 160) + [dart]), [open])
        var prefs = ExplorePreferences()
        prefs.prefer("dodge|charger")
        XCTAssertEqual(result([van, newer, dart], prefs), [open, newer])
    }

    func testEraThenEvidenceBreakSameModelTiesInBothDirections() throws {
        func first(_ year: Int, _ options: [ExploreFeedItem]) throws -> ExploreFeedItem {
            var feed = [try ask(1, "Corvette", make: "Chevrolet", price: 25000, year: year)]
            var picks = ExploreFinds()
            picks.receive(options)
            picks.opened(feed[0], kind: .press, now: now)
            picks.mix(into: &feed, shown: [feed[0].id], tune: .init(), prefs: .init(), now: now)
            return try XCTUnwrap(feed.dropFirst().first)
        }
        let modern = try ask(20, "Corvette", make: "Chevrolet", source: "ebay_motors", year: 2024)
        let project = try ask(21, "corvette", make: "Chevrolet", year: 1972, below: 0)
        let other = try ask(22, "Corvette", make: "Chevrolet", year: 1970)
        XCTAssertEqual(try first(1963, [modern, project]), project)
        XCTAssertEqual(try first(1969, [modern, other, project]), project)
        XCTAssertEqual(try first(2023, [project, modern]), modern)
        XCTAssertEqual(try first(1976, [other, project]), project)

        func seller(_ n: Int, _ claim: String, observation: String? = "00000000-0000-4000-8001-000000000001") throws -> ExploreFeedItem {
            try ask(n, "Corvette", make: "Chevrolet", source: "ebay_motors", seller: claim,
                    observation: observation, year: 2024)
        }
        let dealer = try seller(23, "dealer"), person = try seller(24, "private seller")
        let unverified = try seller(25, "private seller", observation: nil)
        XCTAssertEqual(try first(2023, [dealer, modern, person]), person)
        XCTAssertEqual(try first(2023, [dealer, modern, unverified]), modern)
        XCTAssertEqual(try first(2023, [dealer]), dealer)
    }

    func testUnseenPromotionsReturnToOrdinaryOrderWithoutSpendingAnotherSlot() throws {
        for disabled in [true, false] {
            var feed = try ordinary()
            let first = try ask(20, validFor: 2), second = try ask(21, validFor: 3)
            feed.insert(first, at: 9)
            feed.insert(second, at: 10)
            let original = feed
            var picks = ExploreFinds()
            let shown: Set = [feed[0].id]
            picks.opened(feed[0], kind: .press, now: now)
            picks.opened(feed[0], kind: .openProfile, now: now)
            picks.receive([second, first, try ask(22)])
            picks.mix(into: &feed, shown: shown, tune: .init(), prefs: .init(), now: now)
            XCTAssertEqual(feed[1], second)
            XCTAssertEqual(feed[7], first)
            picks.expire(in: &feed, shown: shown, now: now.addingTimeInterval(2), enabled: !disabled)
            picks.expire(in: &feed, shown: shown, now: now.addingTimeInterval(3), enabled: !disabled)
            XCTAssertEqual(feed, original)
            XCTAssertTrue(picks.inserted.isEmpty)
            picks.mix(into: &feed, shown: shown, tune: .init(), prefs: .init(), now: now.addingTimeInterval(3))
            XCTAssertEqual(feed, original)
        }
    }

    func testLaterPageCanReclaimAnUnseenSuggestionButNeverAnEndedListing() throws {
        for ended in [true, false] {
            var feed = try ordinary()
            let original = feed
            var picks = ExploreFinds()
            let shown: Set = [feed[0].id]
            let ad = try ask(20, validFor: 2)
            let page = [try ask(21), ad, try ask(22)]
            picks.opened(feed[0], kind: .press, now: now)
            picks.receive([ad])
            picks.mix(into: &feed, shown: shown, tune: .init(), prefs: .init(), now: now)
            let additions = picks.excludingSuggestions(page, feed: feed)
            feed += additions
            XCTAssertEqual(additions, [page[0], page[2]])
            picks.expire(in: &feed, shown: shown, now: now.addingTimeInterval(ended ? 3601 : 3), enabled: true)
            XCTAssertEqual(feed, original + (ended ? additions : page))
        }
    }

    func testExactUpcomingAdMovesOnceAndExplicitPreferenceWins() throws {
        var feed = try ordinary()
        let exact = try ask(20), preferred = try ask(21, "F-150")
        feed.append(preferred)
        var picks = ExploreFinds()
        picks.receive([exact, preferred])
        picks.opened(feed[0], kind: .press, now: now)
        var prefs = ExplorePreferences()
        prefs.prefer("ford|f-150")
        picks.mix(into: &feed, shown: [feed[0].id], tune: .init(), prefs: prefs, now: now)
        XCTAssertEqual(feed[1], preferred)
        XCTAssertEqual(Set(feed.map(\.id)).count, feed.count)
        XCTAssertFalse(feed.contains(exact))
    }

    func testRefreshRetiresPoolAndExpiredInterestDoesNotTransfer() throws {
        var feed = try ordinary()
        let before = feed
        var picks = ExploreFinds()
        picks.opened(feed[0], kind: .press, now: now)
        picks.receive([try ask(20)])
        picks.beginLoad()
        XCTAssertTrue(picks.candidates.isEmpty)
        picks.receive([try ask(21)])
        picks.mix(into: &feed, shown: [feed[0].id], tune: .init(), prefs: .init(),
                  now: now.addingTimeInterval(ExploreFinds.lifetime))
        XCTAssertEqual(feed, before)
        XCTAssertTrue(ExploreFinds.canRead(.init(), enabled: true))
        XCTAssertFalse(ExploreFinds.canRead(.init(), enabled: false))
        XCTAssertFalse(ExploreFinds.canRead(.init(ebayPrivate: true), enabled: true))
        XCTAssertFalse(ExploreFinds.canRead(.init(phases: [.live]), enabled: true))
    }

    func testOnlySameAdPrivateEbayClassifiedPassesAndRemovingRestoresConflicts() throws {
        let source = "ebay_motors"
        let ad = try ask(1, source: source, seller: "private seller", price: 25000)
        let dealer = try ask(2, source: source, seller: "dealer")
        let rows = [ad, dealer, try ask(3, source: source), try ask(4, seller: "private seller"),
                    try ask(5, source: source, seller: "likely_private"), try ask(6, source: source, seller: 1)]
        let original = ExploreTuning(eraFrom: 1960, phases: [.live], sources: ["KSL"])
        var tune = original
        tune.ebayPrivate = true
        XCTAssertEqual(tune.apply(rows), [ad])
        XCTAssertNil(ad.lowAsk(at: now))
        XCTAssertEqual(tune.changedFields(from: original), ["source"])
        XCTAssertEqual(tune.chips.map(\.title), ["eBay private sellers", "From 1960"])
        let chip = try XCTUnwrap(tune.chips.first)
        tune.removing(chip)
        XCTAssertEqual(tune, original)
        XCTAssertTrue(tune.apply(rows).isEmpty)
        XCTAssertEqual(ExploreTuning().apply(rows), rows)
    }

    func testPrivateSellerNeedsAnObservationAndCanonicalItemURL() throws {
        let source = "ebay_motors", claim = "private seller"
        let tune = ExploreTuning(ebayPrivate: true)
        for observation in [nil, "", "bogus"] as [String?] {
            XCTAssertFalse(tune.matches(try ask(10, source: source, seller: claim, observation: observation)))
        }
        for url in ["", "http://ebay.com/itm/123", "https://ebay.com.evil.invalid/itm/123",
                    "https://example.ebay.com/itm/123", "https://www.ebay.com/usr/123",
                    "https://www.ebay.com/itm/abc", "https://www.ebay.com/itm/123?q=x"] {
            XCTAssertFalse(tune.matches(try ask(10, source: source, seller: claim, itemURL: url)), url)
        }
        XCTAssertTrue(tune.matches(try ask(10, source: source, seller: claim, itemURL: "https://ebay.com/itm/123")))
    }

    func testPrivateSellerPreferenceDoesNotFollowAccountChanges() throws {
        let name = "ExploreFindsTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let viewer = UUID().uuidString
        let original = ExploreTuning(priceMax: 20000)
        var tune = original
        tune.ebayPrivate = true
        tune.save(defaults: defaults, viewer: viewer)
        XCTAssertEqual(ExploreTuning.load(defaults: defaults, viewer: viewer), tune)
        XCTAssertEqual(ExploreTuning.load(defaults: defaults, viewer: UUID().uuidString), original)
        XCTAssertEqual(ExploreTuning.load(defaults: defaults), original)
        original.save(defaults: defaults, viewer: viewer)
        XCTAssertEqual(ExploreTuning.load(defaults: defaults, viewer: viewer), original)
    }
}
