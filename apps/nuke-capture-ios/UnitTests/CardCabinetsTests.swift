// CardCabinetsTests.swift — the feed's walk through the cabinets, and the location door's county read.

import XCTest
import os
@testable import NukeCapture

private let cuda = UUID(uuidString: "af0223cf-d524-4adc-93db-ec81aabf256f")!
private let corvette = UUID(uuidString: "8b715b1b-dd83-4a18-8e90-91edeafe71c3")!

private func card(_ id: String, vehicle: UUID?, kind: ExploreFeedItem.Kind = .live) -> ExploreFeedItem {
    ExploreFeedItem(id: id, kind: kind, title: id, image: "x", amount: 30_000, amountLabel: "Current bid",
                    endsAt: nil, source: "Bring a Trailer", location: "Lancaster, NY", facts: nil, seen: nil,
                    vehicleId: vehicle, year: 2009, make: "Chevrolet", model: "Corvette", link: nil)
}

/// card_cabinets as it answered on 2026-12-04 (the live counts trimmed to the two lots named here).
private let rows = """
[{"cabinet":1,"cabinet_label":"Top case","tier_key":"grail","live":0,"asks":7,"live_ids":[]},
 {"cabinet":2,"cabinet_label":"Premium case","tier_key":"premium","live":1,"asks":125,"live_ids":["af0223cf-d524-4adc-93db-ec81aabf256f"]},
 {"cabinet":3,"cabinet_label":"Foil case","tier_key":"foil","live":0,"asks":0,"live_ids":[]},
 {"cabinet":4,"cabinet_label":"Open shelf","tier_key":"standard","live":0,"asks":3318,"live_ids":[]},
 {"cabinet":5,"cabinet_label":"Commons","tier_key":"plain","live":1,"asks":11294,"live_ids":["8b715b1b-dd83-4a18-8e90-91edeafe71c3"]},
 {"cabinet":0,"cabinet_label":"Not shelved yet","tier_key":null,"live":0,"asks":36398,"live_ids":[]}]
"""

final class CardCabinetsTests: XCTestCase {
    private var cabinets: [CardCabinet] { try! JSONDecoder().decode([CardCabinet].self, from: Data(rows.utf8)) }

    func testFastReadPreservesMembership() async throws {
        let expected = cabinets
        let actual = try await CardCabinets.withinBrowseBudget { expected }
        XCTAssertEqual(actual, expected)
    }

    private func shelf() -> KeptCabinets {
        KeptCabinets(file: .temporaryDirectory.appending(path: "cases-\(UUID().uuidString).json"))
    }

    /// A server slower than the budget shows the cases this phone kept, and its late answer is kept for the next opening.
    func testASlowReadShowsTheKeptCasesAndKeepsTheLateAnswer() async throws {
        let shelf = shelf(), old = cabinets, late = Array(cabinets.dropLast())
        defer { try? FileManager.default.removeItem(at: shelf.file) }
        shelf.keep(old)
        // The server answers only once the phone has shown something, or after five seconds.
        let answered = OSAllocatedUnfairLock(initialState: false)
        let shown = try await CardCabinets.read(budget: .milliseconds(50), shelf: shelf) {
            for _ in 0..<500 where !answered.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(10)) }
            return late
        }
        XCTAssertEqual(shown, old)
        answered.withLock { $0 = true }
        for _ in 0..<40 where shelf.kept() == old { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(shelf.kept(), late)
    }

    func testAnAnswerInTimeReplacesTheKeptCases() async throws {
        let shelf = shelf(), old = cabinets, new = Array(cabinets.dropLast())
        defer { try? FileManager.default.removeItem(at: shelf.file) }
        shelf.keep(old)
        let shown = try await CardCabinets.read(budget: .seconds(2), shelf: shelf) { new }
        XCTAssertEqual(shown, new)
        XCTAssertEqual(shelf.kept(), new)
    }

    /// Nothing kept, or kept too long ago, and the read still fails as a failure.
    func testWithoutBelievableCasesTheReadFails() async {
        let shelf = shelf()
        defer { try? FileManager.default.removeItem(at: shelf.file) }
        let failing: @Sendable () async throws -> [CardCabinet] = { throw URLError(.notConnectedToInternet) }
        do { _ = try await CardCabinets.read(budget: .seconds(2), shelf: shelf, fetch: failing); XCTFail("Nothing was kept") }
        catch { XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet) }
        shelf.keep(cabinets)
        do {
            _ = try await CardCabinets.read(budget: .seconds(2), shelf: shelf, now: .now.addingTimeInterval(25 * 3600), fetch: failing)
            XCTFail("Kept a day ago")
        } catch { XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet) }
        shelf.keep([])
        XCTAssertEqual(shelf.kept(), cabinets, "An empty answer replaces nothing")
    }

    func testStalledLookupCancelsAndUsesFailurePath() async {
        let cancelled = expectation(description: "cabinet request cancelled")
        do {
            _ = try await CardCabinets.withinBrowseBudget(.milliseconds(50)) {
                do { try await Task.sleep(for: .seconds(5)) }
                catch is CancellationError {
                    cancelled.fulfill()
                    throw CancellationError()
                }
                return []
            }
            XCTFail("Expected timeout")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .timedOut)
        }
        await fulfillment(of: [cancelled], timeout: 1)
    }

    func testTheWalkGoesTopCaseDownAndSkipsEmptyCabinets() {
        XCTAssertEqual(CardCabinets.next(after: 1, in: cabinets), 2)
        XCTAssertEqual(CardCabinets.next(after: 2, in: cabinets), 4, "the foil case holds nothing today")
        XCTAssertEqual(CardCabinets.next(after: 5, in: cabinets), 0)
        XCTAssertNil(CardCabinets.next(after: 0, in: cabinets))
    }

    func testTheWalkStartsAtThePickOrTheFirstCabinetWithACard() {
        XCTAssertEqual(CardCabinets.start(picked: 1, in: cabinets), 1)
        XCTAssertEqual(CardCabinets.start(picked: 3, in: cabinets), 1, "an empty pick starts at the top")
        XCTAssertEqual(CardCabinets.start(picked: 5, in: cabinets), 5)
        XCTAssertNil(CardCabinets.start(picked: 1, in: []), "no cabinets read: the feed is every card")
    }

    func testLiveLotsGoToTheirCabinetAndUnknownLotsAreNotShelved() {
        let board = [card("live:a", vehicle: cuda), card("live:b", vehicle: corvette), card("live:c", vehicle: UUID())]
        XCTAssertEqual(CardCabinets.live(board, cabinet: 2, in: cabinets).map(\.id), ["live:a"])
        XCTAssertEqual(CardCabinets.live(board, cabinet: 5, in: cabinets).map(\.id), ["live:b"])
        XCTAssertEqual(CardCabinets.live(board, cabinet: 0, in: cabinets).map(\.id), ["live:c"])
        XCTAssertTrue(CardCabinets.live(board, cabinet: 1, in: cabinets).isEmpty)
    }

    func testAPlateOpensEachCabinetOnce() {
        let feed = [card("a", vehicle: nil), card("b", vehicle: nil), card("c", vehicle: nil), card("d", vehicle: nil)]
        let of = ["a": 1, "b": 1, "c": 2, "d": 2]
        XCTAssertEqual((0..<4).map { CardCabinets.opens($0, feed: feed, cabinetOf: of) }, [1, nil, 2, nil])
        XCTAssertNil(CardCabinets.opens(0, feed: feed, cabinetOf: [:]), "not walking cabinets: no plates")
    }

    func testCountLine() {
        XCTAssertEqual(cabinets[1].countLine, "1 live · 125 for sale")
        XCTAssertEqual(cabinets[0].countLine, "7 for sale")
    }

    /// The location zone opens the county sheet on a card with a vehicle and a sheet host; else its panel.
    func testTheLocationZoneOpensTheCounty() {
        XCTAssertEqual(CardZoneKey.location.route, .county)
        var hits: [String] = []
        func kit(_ item: ExploreFeedItem, doors: Bool) -> CardKit {
            CardKit(u: 6, print: TradingCardPrint(item: item, face: nil, foil: nil, rail: nil), onOpen: {}, onPrice: nil,
                    onDrill: doors ? { hits.append($0.kind.rawValue) } : nil, openURL: { _ in },
                    onZone: { hits.append("panel:" + $0.zone) }, frame: .tech)
        }
        kit(card("live:a", vehicle: cuda), doors: true).action("location")?()
        kit(card("live:a", vehicle: nil), doors: true).action("location")?()
        kit(card("live:a", vehicle: cuda), doors: false).action("location")?()
        XCTAssertEqual(hits, ["county", "panel:location", "panel:location"])
    }
}

final class CardCountyTests: XCTestCase {
    /// card_county for the Corvette, with the Erie County numbers card_county_fold_run wrote (2026-12-04 read).
    private let erie = """
    {"vehicle_id":"8b715b1b-dd83-4a18-8e90-91edeafe71c3","county_fips":"36029","county_name":"Erie","region_code":"NY",
     "zip":"14086","located_by":"bat","located_kind":"listing","located_at":"2026-12-04T05:57:49.163+00:00","make":"Chevrolet",
     "all_makes":{"located":884,"sold_12m":136,"sold_p25":9500,"sold_p50":18375,"sold_p75":34925,"live_now":2,"asks_now":33,
                  "zips":{"14086":19,"14006":177},"folded_at":"2026-12-04T20:11:00+00:00"},
     "same_make":{"located":122,"sold_12m":18,"sold_p25":21000,"sold_p50":35000,"sold_p75":94800,"live_now":1,"asks_now":2,
                  "zips":null,"folded_at":"2026-12-04T20:11:00+00:00"}}
    """

    func testDecodesAndTitles() throws {
        let r = try JSONDecoder().decode(CardCountyRead.self, from: Data(erie.utf8))
        XCTAssertEqual(r.title, "Erie County, NY")
        XCTAssertEqual(r.all_makes?.zips?["14006"], 177)
        XCTAssertEqual(r.band?.label, "Chevrolet sales", "18 Chevrolet sales are enough to set the car against")
    }

    func testAThinMakeFallsBackToEveryMake() throws {
        let thin = erie.replacingOccurrences(of: #""sold_12m":18"#, with: #""sold_12m":3"#)
        let r = try JSONDecoder().decode(CardCountyRead.self, from: Data(thin.utf8))
        XCTAssertEqual(r.band?.label, "Sales, every make")
    }

    func testNoCountyRecorded() throws {
        let none = #"{"vehicle_id":"8b715b1b-dd83-4a18-8e90-91edeafe71c3","county_fips":null,"county_name":null,"region_code":null,"zip":null,"located_by":null,"located_kind":null,"located_at":null,"make":"Chevrolet","all_makes":null,"same_make":null}"#
        let r = try JSONDecoder().decode(CardCountyRead.self, from: Data(none.utf8))
        XCTAssertNil(r.title)
        XCTAssertNil(r.band)
    }

    func testParishKeepsItsWordAndShadeGrows() {
        let r = try? JSONDecoder().decode(CardCountyRead.self, from: Data(#"{"county_name":"Orleans Parish","region_code":"LA"}"#.utf8))
        XCTAssertEqual(r?.title, "Orleans Parish, LA")
        XCTAssertEqual(CardCountyFormat.shade(0, max: 177), 0)
        XCTAssertLessThan(CardCountyFormat.shade(19, max: 177), CardCountyFormat.shade(177, max: 177))
        XCTAssertEqual(CardCountyFormat.money(18_375), "$18k")
        XCTAssertEqual(CardCountyFormat.money(9_500), "$9,500")
    }
}
