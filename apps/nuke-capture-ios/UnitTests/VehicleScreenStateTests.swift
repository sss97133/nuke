// VehicleScreenStateTests.swift — the vehicle screen's sections follow the car's market state.
//
// Owner, 2026-12-04, on a live auction lot opened by someone who does not own the car: the make chip was a
// large card of text, the open auction was listed as a past event, and the owner's Work and Labor sections
// drew for a stranger with nothing in them. These hold the rules that replaced that.

import XCTest
@testable import NukeCapture

final class VehicleScreenStateTests: XCTestCase {
    // MARK: Owner sections

    private func jobs(_ rows: String = "[]", access: String? = nil) throws -> JobLoad<MyWorkOrders> {
        let viewer = access.map { #"{"context":"visitor","slots":[],"vehicle_access":\#($0)}"# } ?? #"{"context":"visitor","slots":[]}"#
        return .loaded(try JobReaders.decode(MyWorkOrders.self, from: Data(#"{"rows":\#(rows),"viewer":\#(viewer)}"#.utf8)))
    }

    func testOwnerSectionsAreHiddenForANonOwnerWithNoWork() throws {
        XCTAssertFalse(VehicleScreenRules.showsOwnerSection(isOwner: false, hasContent: false))
        XCTAssertTrue(VehicleScreenRules.showsOwnerSection(isOwner: true, hasContent: false))
        XCTAssertTrue(VehicleScreenRules.showsOwnerSection(isOwner: false, hasContent: true))

        // The Work card: a signed-in stranger on a listing, no work order on the car.
        let empty = try jobs()
        let stranger = VehicleWorkSection.plan(followsMarketState: true, ownerContext: false, post: .inspect,
                                               listingContext: true, jobs: empty)
        XCTAssertFalse(stranger.draws)
        // Still reading, or refused: nothing for a stranger either.
        XCTAssertFalse(VehicleWorkSection.plan(followsMarketState: true, ownerContext: false, post: .none,
                                               listingContext: true, jobs: .loading).draws)
        // The owner keeps the card and its entries.
        let owner = VehicleWorkSection.plan(followsMarketState: true, ownerContext: true, post: .post,
                                            listingContext: true, jobs: empty)
        XCTAssertTrue(owner.draws)
        XCTAssertTrue(owner.planEntry)
        XCTAssertEqual(owner.postEntry, .post)
        // Other screens (the garage, the work tab) are unchanged.
        let elsewhere = VehicleWorkSection.plan(followsMarketState: false, ownerContext: false, post: .inspect,
                                                listingContext: true, jobs: empty)
        XCTAssertTrue(elsewhere.draws)
        XCTAssertEqual(elsewhere.postEntry, .inspect)
    }

    func testAStrangerSeesWorkThatExistsWithoutThePlanEntries() throws {
        let page = try JobReaders.decode(MyWorkOrders.self, from: Data(JobFixtures.vehicleWorkOrders.utf8))
        XCTAssertFalse(page.rows.isEmpty)
        let plan = VehicleWorkSection.plan(followsMarketState: true, ownerContext: false, post: .inspect,
                                           listingContext: true, jobs: .loaded(page))
        XCTAssertTrue(plan.draws)
        XCTAssertFalse(plan.planEntry)
        XCTAssertEqual(plan.postEntry, VehicleWorkCard.PostEntry.none)
    }

    func testLaborDrawsForAStrangerOnlyWhenASegmentIsAppraised() throws {
        let priced = #"{"vehicle_id":"00000000-0000-0000-0000-0000000000a1","applicable":true,"segments":[{"segment":"engine","hours_min":4,"hours_typical":6,"hours_max":9}]}"#
        let unpriced = #"{"vehicle_id":"00000000-0000-0000-0000-0000000000a1","applicable":true,"segments":[{"segment":"engine","hours_min":null,"hours_typical":null,"hours_max":null}]}"#
        let a = try JSONDecoder().decode(LaborAppraisal.self, from: Data(priced.utf8))
        let b = try JSONDecoder().decode(LaborAppraisal.self, from: Data(unpriced.utf8))
        XCTAssertTrue(VehicleLaborAppraisalSection.isAppraised(a))
        XCTAssertFalse(VehicleLaborAppraisalSection.isAppraised(b))
        XCTAssertFalse(VehicleLaborAppraisalSection.isAppraised(nil))
        // The reader's own "being calculated" answer is a status of a car that has labor evidence: it stays.
        let pending = #"{"vehicle_id":"00000000-0000-0000-0000-0000000000a1","status":"not_yet_computed","segments":[],"state":{"fresh":false,"computed":false}}"#
        XCTAssertTrue(VehicleLaborAppraisalSection.isAppraised(try JSONDecoder().decode(LaborAppraisal.self, from: Data(pending.utf8))))
    }

    // MARK: Recorded events

    private func day(_ d: String, _ kinds: [String: Int]) -> ProfileSection.TimelineDay { .init(day: d, kinds: kinds) }

    func testTheLiveEpisodeIsNotAPastEvent() {
        // One event on record, and it is the open lot's own listing (listed that day): the list holds nothing.
        let only = [day("2026-11-28", ["auction_listed": 1])]
        XCTAssertTrue(VehicleScreenRules.pastDays(only, openLotListedDay: "2026-11-28").isEmpty)
        // The board keeps an instant and the timeline a date: the day either side is the same listing.
        XCTAssertTrue(VehicleScreenRules.pastDays(only, openLotListedDay: "2026-11-29").isEmpty)
        XCTAssertTrue(VehicleScreenRules.pastDays([day("2026-12-01", ["auction_listed": 1])], openLotListedDay: "2026-11-30").isEmpty)
        // The same record once the lot has closed: it is a past event.
        XCTAssertEqual(VehicleScreenRules.pastDays(only, openLotListedDay: nil).map(\.day), ["2026-11-28"])

        // An earlier listing stays; only the open lot's listing is held out, and other events on its day stay.
        let history = [day("2026-11-28", ["auction_listed": 1, "comment": 3]),
                       day("2019-05-02", ["auction_listed": 1, "sale": 1])]
        let past = VehicleScreenRules.pastDays(history, openLotListedDay: "2026-11-28")
        XCTAssertEqual(past.map(\.day), ["2026-11-28", "2019-05-02"])
        XCTAssertNil(past[0].kinds["auction_listed"])
        XCTAssertEqual(past[0].kinds["comment"], 3)
        XCTAssertEqual(past[1].kinds["auction_listed"], 1)

        // A live lot whose listing the reader did not carry removes nothing.
        let other = [day("2020-01-01", ["sale": 1])]
        XCTAssertEqual(VehicleScreenRules.pastDays(other, openLotListedDay: "2026-11-28").map(\.day), ["2020-01-01"])
    }

    func testAnEarlierListingStaysWhenTheOpenLotIsNotMatchedToIt() {
        // The only timeline event is a 2019 listing; a 2026 lot is open and its own event has not landed.
        let old = [day("2019-05-02", ["auction_listed": 1])]
        XCTAssertEqual(VehicleScreenRules.pastDays(old, openLotListedDay: "2026-12-04").map(\.day), ["2019-05-02"])
        XCTAssertEqual(VehicleScreenRules.pastDays(old, openLotListedDay: "2026-12-04")[0].kinds["auction_listed"], 1)
        // An open lot with no listed date on the board establishes no match either.
        XCTAssertEqual(VehicleScreenRules.pastDays(old, openLotListedDay: nil).count, 1)
        XCTAssertEqual(VehicleScreenRules.pastDays(old, openLotListedDay: "not a day").count, 1)
        XCTAssertEqual(VehicleScreenRules.utcDay(ProfileClock.date("2026-12-04T18:43:53.302343+00:00")), "2026-12-04")
        XCTAssertEqual(VehicleScreenRules.utcDay(ProfileClock.date("2026-12-04T23:30:00-05:00")), "2026-12-05")
    }

    // MARK: Market state over time

    private func estimate(at: Date, bid: Double?) -> FinishEstimate {
        FinishEstimate(vehicleId: "00000000-0000-0000-0000-0000000000a1", estimate: 30_000, low: 26_000, high: 35_000,
                       grade: "B", coverage: 0.8, sentence: nil, estimatedAt: at, bidAtEstimate: bid, compsThrough: nil)
    }

    func testOpenAndEstimateAreDecidedByTheClockWhenDrawn() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        // A lot read while open is not open once its end has passed, and a lot with no end is not open.
        XCTAssertTrue(VehicleScreenRules.lotIsOpen(endsAt: now.addingTimeInterval(1), now: now))
        XCTAssertFalse(VehicleScreenRules.lotIsOpen(endsAt: now, now: now))
        XCTAssertFalse(VehicleScreenRules.lotIsOpen(endsAt: now.addingTimeInterval(-60), now: now))
        XCTAssertFalse(VehicleScreenRules.lotIsOpen(endsAt: nil, now: now))

        // An estimate made at the bid shown, ten minutes ago, is current; two hours on it is not.
        let made = estimate(at: now.addingTimeInterval(-600), bid: 21_000)
        XCTAssertEqual(VehicleScreenRules.currentFinish(made, bid: 21_000, now: now), made)
        XCTAssertNil(VehicleScreenRules.currentFinish(made, bid: 21_000, now: now.addingTimeInterval(2 * 60 * 60)))
        // A new bid withdraws it; so does a lot with no bid, and an estimate with no bid recorded.
        XCTAssertNil(VehicleScreenRules.currentFinish(made, bid: 22_000, now: now))
        XCTAssertNil(VehicleScreenRules.currentFinish(made, bid: nil, now: now))
        XCTAssertNil(VehicleScreenRules.currentFinish(estimate(at: now, bid: nil), bid: 21_000, now: now))
        XCTAssertNil(VehicleScreenRules.currentFinish(nil, bid: 21_000, now: now))
    }

    func testTheEstimateIsThisLotsOnlyWhenItsReaderBoundItToTheListing() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let exact = estimate(at: now.addingTimeInterval(-300), bid: 21_000)
        let vehicleLevel = estimate(at: now.addingTimeInterval(-120), bid: 21_000)
        // The listing-bound reader holds an estimate: it is drawn as this lot's, ahead of the vehicle-keyed one.
        XCTAssertEqual(VehicleScreenRules.finishToDraw(episode: exact, vehicleLevel: vehicleLevel, bid: 21_000, now: now),
                       MarketFinish(estimate: exact, boundToListing: true))
        // It holds none: the vehicle-keyed estimate is drawn, marked as not bound to the listing, never as this lot's.
        XCTAssertEqual(VehicleScreenRules.finishToDraw(episode: nil, vehicleLevel: vehicleLevel, bid: 21_000, now: now),
                       MarketFinish(estimate: vehicleLevel, boundToListing: false))
        XCTAssertNil(VehicleScreenRules.finishToDraw(episode: nil, vehicleLevel: nil, bid: 21_000, now: now))
        // A listing-bound estimate made at an earlier bid gives way to a vehicle-keyed one made at this bid, marked.
        let earlier = estimate(at: now.addingTimeInterval(-300), bid: 19_000)
        XCTAssertEqual(VehicleScreenRules.finishToDraw(episode: earlier, vehicleLevel: vehicleLevel, bid: 21_000, now: now),
                       MarketFinish(estimate: vehicleLevel, boundToListing: false))
        // Either one is withdrawn by a later bid.
        XCTAssertNil(VehicleScreenRules.finishToDraw(episode: exact, vehicleLevel: vehicleLevel, bid: 23_000, now: now))
    }

    // MARK: Identity row

    private func mark(kind: String, brand: String, label: String) throws -> VehicleIdentityMark {
        let json = #"{"id":"m1","brand":"\#(brand)","year_start":1903,"year_end":2035,"mark_kind":"\#(kind)","display_label":"\#(label)","svg_markup":"<svg></svg>","provenance_note":"","vetted":true}"#
        return try JSONDecoder().decode(VehicleIdentityMark.self, from: Data(json.utf8))
    }

    private func chip(_ m: VehicleIdentityMark?, label: String, kind: ProfileHeaderHUDChip.Kind = .identityMark) -> ProfileHeaderHUDChip {
        ProfileHeaderHUDChip(id: "c", kind: kind, prefix: kind == .identityMark ? nil : "SERIES", label: label,
                             subLabel: nil, rpoCode: nil, mark: m)
    }

    func testTheMakeChipFallsBackToTextWhenTheMakeHasNoWordmark() throws {
        let unknown = chip(try mark(kind: "marque_emblem", brand: "Zzyzx Motor Works", label: "ZZYZX"), label: "ZZYZX")
        XCTAssertNil(MakeWordmarkCatalogue.entry(for: "Zzyzx Motor Works"))
        XCTAssertTrue(ProfileHeaderBlock.isMakeChip(unknown, make: "Zzyzx Motor Works"))
        XCTAssertEqual(ProfileHeaderBlock.chipLettering(chip: unknown, make: "Zzyzx Motor Works", year: 1999, candidates: []),
                       .text("Zzyzx Motor Works"))

        // Any other chip with no source-backed mark draws its word.
        let series = chip(nil, label: "F-350 Super Duty", kind: .series)
        XCTAssertFalse(ProfileHeaderBlock.isMakeChip(series, make: "Ford"))
        XCTAssertEqual(ProfileHeaderBlock.chipLettering(chip: series, make: "Ford", year: 1999, candidates: []),
                       .text("F-350 Super Duty"))
    }

    func testTheMakeChipDrawsTheBundledWordmarkWhenTheCatalogueSaysItApplies() throws {
        let ford = chip(try mark(kind: "marque_emblem", brand: "Ford", label: "FORD"), label: "FORD")
        XCTAssertEqual(ProfileHeaderBlock.chipLettering(chip: ford, make: "Ford", year: 1999, candidates: [],
                                                        bundledApplies: { _, _ in true }), .bundled("Ford"))
        XCTAssertEqual(ProfileHeaderBlock.chipLettering(chip: ford, make: "Ford", year: 1931, candidates: [],
                                                        bundledApplies: { _, year in (year ?? 0) >= 1976 }), .text("Ford"))
    }

    // MARK: Era lettering

    private func dated(id: String = "m", kind: String = "marque_emblem", brand: String = "Chevrolet", family: String? = nil,
                       label: String, from: Int, to: Int, vetted: Bool, isPublic: Bool, source: String?) throws -> VehicleIdentityMark {
        var row: [String: Any] = ["id": id, "brand": brand, "year_start": from, "year_end": to, "mark_kind": kind,
                                  "display_label": label, "vetted": vetted, "public_reference": isPublic]
        if let family { row["family"] = family }
        if let source { row["source_asset_id"] = source }
        return try JSONDecoder().decode(VehicleIdentityMark.self, from: JSONSerialization.data(withJSONObject: row))
    }

    private let cutOut = URL(string: "https://nuke.ag/stacks/makes/emblems/example-cut.png")!

    func testA1965ChevroletDrawsNoDatedMarkToday() throws {
        // The ledger's 1960-1972 Chevrolet row as it stands: vetted, hand-typed, no source, not a public reference.
        let handTyped = try dated(label: "CHEVROLET (1960–1972)", from: 1960, to: 1972, vetted: true, isPublic: false, source: nil)
        XCTAssertFalse(VehicleEraMarks.mayDraw(handTyped, year: 1965, hasAssetRow: false))
        let candidates = [VehicleEraMarks.Candidate(mark: handTyped, image: cutOut)]
        XCTAssertEqual(VehicleEraMarks.makeLettering(make: "Chevrolet", year: 1965, candidates: candidates,
                                                     bundledApplies: { _, _ in false }), .text("Chevrolet"))
        // The catalogue states no years today, so it does not say its wordmark applies to a 1965 car.
        XCTAssertFalse(VehicleEraMarks.bundledWordmarkApplies(make: "Chevrolet", year: 1965))
        XCTAssertEqual(VehicleEraMarks.makeLettering(make: "Chevrolet", year: 1965, candidates: candidates), .text("Chevrolet"))
        // The bundled wordmark is the next answer only when the catalogue says it applies to the year.
        XCTAssertEqual(VehicleEraMarks.makeLettering(make: "Chevrolet", year: 1965, candidates: candidates,
                                                     bundledApplies: { _, _ in true }), .bundled("Chevrolet"))
    }

    func testASourceBackedPublicMarkThatCoversTheYearIsDrawn() throws {
        let sourced = try dated(label: "Chevrolet", from: 1960, to: 1972, vetted: false, isPublic: true, source: "asset-1")
        let candidates = [VehicleEraMarks.Candidate(mark: sourced, image: cutOut)]
        XCTAssertEqual(VehicleEraMarks.makeLettering(make: "chevrolet", year: 1965, candidates: candidates,
                                                     bundledApplies: { _, _ in true }), .ledger(sourced, image: cutOut))
        // Outside its years, with no year, for another make, or with nothing to draw, it is not the answer.
        for year in [1959, 1973, nil] as [Int?] {
            XCTAssertEqual(VehicleEraMarks.makeLettering(make: "Chevrolet", year: year, candidates: candidates,
                                                         bundledApplies: { _, _ in false }), .text("Chevrolet"))
        }
        XCTAssertEqual(VehicleEraMarks.makeLettering(make: "Pontiac", year: 1965, candidates: candidates,
                                                     bundledApplies: { _, _ in false }), .text("Pontiac"))
        XCTAssertEqual(VehicleEraMarks.makeLettering(make: "Chevrolet", year: 1965,
                                                     candidates: [.init(mark: sourced, image: nil)],
                                                     bundledApplies: { _, _ in false }), .text("Chevrolet"))
        // A source is the row's own source asset or an asset row; a public reference with neither is not drawn.
        let unsourced = try dated(label: "Chevrolet", from: 1960, to: 1972, vetted: true, isPublic: true, source: nil)
        XCTAssertFalse(VehicleEraMarks.mayDraw(unsourced, year: 1965, hasAssetRow: false))
        XCTAssertTrue(VehicleEraMarks.mayDraw(unsourced, year: 1965, hasAssetRow: true))
    }

    func testTwoMarksThatCoverAYearResolveToTheNarrowerSpan() throws {
        let wide = try dated(id: "a", label: "Chevrolet", from: 1960, to: 1987, vetted: false, isPublic: true, source: "s1")
        let narrow = try dated(id: "b", label: "Chevrolet", from: 1977, to: 1977, vetted: false, isPublic: true, source: "s2")
        for order in [[wide, narrow], [narrow, wide]] {
            let candidates = order.map { VehicleEraMarks.Candidate(mark: $0, image: cutOut) }
            XCTAssertEqual(VehicleEraMarks.makeLettering(make: "Chevrolet", year: 1977, candidates: candidates,
                                                         bundledApplies: { _, _ in false }), .ledger(narrow, image: cutOut))
        }
    }

    func testAModelChipDrawsItsSourceBackedMarkElseItsWord() throws {
        // The resolver's hand-typed model row, and the source-backed row the artwork reader selected for the car.
        let handTyped = try dated(id: "h", kind: "model_wordmark", brand: "Pontiac", family: "Firebird", label: "FIREBIRD",
                                  from: 1970, to: 1981, vetted: true, isPublic: false, source: nil)
        let sourced = try dated(id: "s", kind: "model_wordmark", brand: "Pontiac", family: "Firebird", label: "Firebird",
                                from: 1971, to: 1981, vetted: false, isPublic: true, source: "asset-2")
        let candidates = [VehicleEraMarks.Candidate(mark: sourced, image: cutOut), .init(mark: handTyped, image: nil)]
        XCTAssertEqual(VehicleEraMarks.chipLettering(mark: handTyped, label: "FIREBIRD", year: 1973, candidates: candidates),
                       .ledger(sourced, image: cutOut))
        XCTAssertEqual(VehicleEraMarks.chipLettering(mark: handTyped, label: "FIREBIRD", year: 1970, candidates: candidates),
                       .text("FIREBIRD"))
        // An Impala has no model row at all: the chip is the word.
        XCTAssertEqual(VehicleEraMarks.chipLettering(mark: nil, label: "Impala", year: 1965, candidates: candidates), .text("Impala"))
    }

    func testTheArtworkReadersSelectionBecomesACandidateWithItsCutOut() throws {
        let json = #"""
        {"marks":[{"identity_mark_id":"h","assets":[
            {"id":"a0","asset_kind":"source","label":"reference photo","asset_path":"/stacks/x.jpg","mime_type":"image/jpeg"}]}],
         "presentation":{"roles":[
           {"role":"make","status":"selected","selected":{
              "asset":{"id":"a1","asset_kind":"raster","label":"make reference","asset_path":"/stacks/makes/emblems/example-cut.png","mime_type":"image/png"},
              "catalogue":{"id":"s","brand":"Pontiac","mark_kind":"marque_emblem","display_label":"PONTIAC","year_start":1970,"year_end":1973,
                           "vetted":false,"public_reference":true,"source_asset_id":"src-1","svg_markup":null}}},
           {"role":"model","status":"missing","selected":null}]}}
        """#
        let read = try JSONDecoder().decode(IdentityArtworkRead.self, from: Data(json.utf8))
        let handTyped = try dated(id: "h", brand: "Pontiac", label: "PONTIAC (1959–)", from: 1959, to: 2010, vetted: true, isPublic: false, source: nil)
        let candidates = VehicleEraMarks.candidates(marks: [handTyped], artwork: read)
        XCTAssertEqual(candidates.map(\.mark.id), ["s", "h"])
        XCTAssertEqual(candidates.first?.image, cutOut)
        XCTAssertNil(candidates.last?.image, "a photograph of the source is not a cut-out")
        XCTAssertEqual(VehicleEraMarks.makeLettering(make: "Pontiac", year: 1973, candidates: candidates, bundledApplies: { _, _ in false }),
                       .ledger(candidates[0].mark, image: cutOut))
    }

    // MARK: Market block

    func testTheSellerLinePrintsMeasuredFiguresOnly() {
        XCTAssertNil(VehicleScreenRules.sellerLine(SellerRecord(sales_count: 0, total_hammer_usd: nil, avg_hammer_usd: nil,
                                                                first_sale: nil, last_sale: nil)))
        XCTAssertEqual(VehicleScreenRules.sellerLine(SellerRecord(sales_count: 1, total_hammer_usd: 12_500, avg_hammer_usd: 12_500,
                                                                  first_sale: "2024-03-01", last_sale: "2024-03-01")),
                       "1 sale on record · $12,500 · 2024")
        XCTAssertEqual(VehicleScreenRules.sellerLine(SellerRecord(sales_count: 14, total_hammer_usd: 420_000, avg_hammer_usd: 30_000,
                                                                  first_sale: "2019-06-11", last_sale: "2026-02-20")),
                       "14 sales on record · average $30,000 · 2019 to 2026")
        XCTAssertEqual(VehicleScreenRules.initials("@old_iron"), "OI")
        XCTAssertEqual(VehicleScreenRules.initials("Sample"), "SA")
    }

    func testAZeroFromTheSoldLotTableIsNotPrintedAsNoSale() {
        let none = SellerRecord(sales_count: 0, total_hammer_usd: nil, avg_hammer_usd: nil, first_sale: nil, last_sale: nil)
        let one = SellerRecord(sales_count: 1, total_hammer_usd: 12_500, avg_hammer_usd: 12_500,
                               first_sale: "2020-09-03", last_sale: "2020-09-03")
        // No reader answered, or the sold-lot table holds none for the handle: the handle stands alone. That
        // table is not every sale on record, so its zero is unknown, not "no sale".
        XCTAssertNil(VehicleMarketBlock.sellerWords(record: nil, selling: nil))
        XCTAssertNil(VehicleMarketBlock.sellerWords(record: none, selling: nil))
        // With only that table answering, its count is printed when it has one.
        XCTAssertEqual(VehicleMarketBlock.sellerWords(record: one, selling: nil), "1 sale on record · $12,500 · 2020")

        // The actor read's selling measures are the line when they are there, with their population.
        func measure(_ label: String, _ value: Double, _ unit: String) -> Measure {
            Measure(label: label, value: value, unit: unit, method: "",
                    coverage: Coverage(n: 2, of: 3, grain: "listings with a recorded outcome", as_of: nil), rank: nil)
        }
        let selling = ProfileSection.Measures(
            stack: "selling", title: "Selling",
            coverage: Coverage(n: 2, of: 3, grain: "listings with a recorded outcome", as_of: nil),
            items: [measure("Listings", 3, "listings"), measure("Sell-through", 100, "%")])
        XCTAssertEqual(VehicleScreenRules.sellingLine(selling), "3 listings · 100% sold · 2 of 3 with a recorded outcome")
        XCTAssertEqual(VehicleMarketBlock.sellerWords(record: none, selling: selling),
                       "3 listings · 100% sold · 2 of 3 with a recorded outcome")
        XCTAssertEqual(VehicleMarketBlock.sellerWords(record: one, selling: selling),
                       "3 listings · 100% sold · 2 of 3 with a recorded outcome")
        // A listing with no outcome yet has no sell-through to print; a section with no measure prints nothing.
        let open = ProfileSection.Measures(
            stack: "selling", title: "Selling",
            coverage: Coverage(n: 0, of: 1, grain: "listings with a recorded outcome", as_of: nil),
            items: [measure("Listings", 1, "listings"), measure("Sell-through", 0, "%")])
        XCTAssertEqual(VehicleScreenRules.sellingLine(open), "1 listing · 0 of 1 with a recorded outcome")
        XCTAssertNil(VehicleScreenRules.sellingLine(ProfileSection.Measures(
            stack: "selling", title: "Selling",
            coverage: Coverage(n: 0, of: 0, grain: "listings with a recorded outcome", as_of: nil), items: [])))
        XCTAssertEqual(VehicleScreenRules.initials("@old_iron"), "OI")
        XCTAssertEqual(VehicleScreenRules.initials("Sample"), "SA")
    }

    func testNoBidsIsSaidOnceInTheMarketBlock() throws {
        let json = #"{"vehicle_id":"00000000-0000-4000-8000-0000000000a1","bids":0,"bids_24h":0,"bidders":0,"comments":2,"comments_24h":2,"questions":0,"seller_replies":0,"thread_read_at":"2026-12-04T18:00:00Z","views":273,"watchers":60,"watch_rate":0.22,"page_read_at":"2026-12-04T18:30:00Z"}"#
        let e = try JSONDecoder().decode(CardLotEngagement.self, from: Data(json.utf8))
        XCTAssertEqual(e.pageReadAt, "2026-12-04T18:30:00Z")
        XCTAssertEqual(VehicleMarketBlock.figureCells(e, stateSaysNoBids: true).map(\.key), ["comments", "watchers"])
        XCTAssertEqual(VehicleMarketBlock.figureCells(e, stateSaysNoBids: false).map(\.key), ["bids", "bidders", "comments", "watchers"])
        // A thread that was never read gives no bid, bidder or comment figure: those cells are not drawn.
        let unread = #"{"vehicle_id":"00000000-0000-4000-8000-0000000000a1","bids":0,"bids_24h":0,"bidders":0,"comments":0,"comments_24h":0,"questions":0,"seller_replies":0,"thread_read_at":null,"views":273,"watchers":60,"watch_rate":0.22}"#
        let u = try JSONDecoder().decode(CardLotEngagement.self, from: Data(unread.utf8))
        XCTAssertEqual(VehicleMarketBlock.figureCells(u, stateSaysNoBids: false).map(\.key), ["watchers"])
    }

    func testTheVenueIsNamedOnceAndTheBuyerStepFollowsTheOffer() {
        XCTAssertEqual(VehicleScreenRules.venueName(listingURL: "https://bringatrailer.com/listing/x/"), "Bring a Trailer")
        XCTAssertNil(VehicleScreenRules.venueName(listingURL: "https://example.com/x"))

        // The venue and the seller the market block drew are not drawn again in the actor row.
        let venue = VehicleActorLinks.Link(route: ActorRoute(kind: "organization", id: "o1", name: "Bring a Trailer"),
                                           line: "Listed on", venue: true)
        let seller = VehicleActorLinks.Link(route: ActorRoute(kind: "identity", id: "i1", name: "@sample"), line: "", source: "bat")
        let shop = VehicleActorLinks.Link(route: ActorRoute(kind: "organization", id: "o2", name: "A Shop"), line: "Serviced by")
        XCTAssertEqual(VehicleActorLinks.shown([seller, venue, shop], sellerShownElsewhere: true, venueShownElsewhere: "Bring a Trailer"), [shop])
        XCTAssertEqual(VehicleActorLinks.shown([seller, venue, shop], sellerShownElsewhere: false, venueShownElsewhere: nil).count, 3)

        XCTAssertTrue(VehicleScreenRules.offersBuyerStep(isOwner: false, onOffer: true))
        XCTAssertFalse(VehicleScreenRules.offersBuyerStep(isOwner: true, onOffer: true))
        XCTAssertFalse(VehicleScreenRules.offersBuyerStep(isOwner: false, onOffer: false))
    }
}
