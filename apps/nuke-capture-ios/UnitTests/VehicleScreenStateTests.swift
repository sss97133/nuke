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

    func testTheBundledWordmarkAppliesFromTheYearTheCatalogueCites() throws {
        // A wordmark with a cited first year is drawn for a car of that year or later, and for no earlier car.
        let first = try XCTUnwrap(MakeWordmarkCatalogue.era(for: "Ford")?.firstYear)
        XCTAssertTrue(VehicleEraMarks.bundledWordmarkApplies(make: "Ford", year: first))
        XCTAssertTrue(VehicleEraMarks.bundledWordmarkApplies(make: "ford", year: first + 20))
        XCTAssertFalse(VehicleEraMarks.bundledWordmarkApplies(make: "Ford", year: first - 1))
        XCTAssertEqual(VehicleEraMarks.makeLettering(make: "Ford", year: first, candidates: []), .bundled("Ford"))
        XCTAssertEqual(VehicleEraMarks.makeLettering(make: "Ford", year: first - 1, candidates: []), .text("Ford"))
        // A car with no year has no era to break: the catalogue's mark stands. A make with no mark has none.
        XCTAssertTrue(VehicleEraMarks.bundledWordmarkApplies(make: "Ford", year: nil))
        XCTAssertFalse(VehicleEraMarks.bundledWordmarkApplies(make: "Zzyzx Motor Works", year: nil))
        XCTAssertFalse(VehicleEraMarks.bundledWordmarkApplies(make: "Zzyzx Motor Works", year: first))
        // A source-backed dated mark still comes first.
        let sourced = try dated(brand: "Ford", label: "Ford", from: first, to: first + 5, vetted: true, isPublic: true, source: "asset-1")
        XCTAssertEqual(VehicleEraMarks.makeLettering(make: "Ford", year: first, candidates: [.init(mark: sourced, image: cutOut)]),
                       .ledger(sourced, image: cutOut))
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
        // The catalogue cites no first year for this wordmark, so it does not say it applies to a 1965 car.
        XCTAssertNil(MakeWordmarkCatalogue.era(for: "Chevrolet")?.firstYear)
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

        // The actor read's selling measures are the line when they are there: counts while fewer than ten
        // listings have an outcome, so the counts are the population.
        func selling(listings: Double, rate: Double?, withOutcome: Int) -> ProfileSection.Measures {
            let coverage = Coverage(n: withOutcome, of: Int(listings), grain: "listings with a recorded outcome", as_of: nil)
            var items = [Measure(label: "Listings", value: listings, unit: "listings", method: "", coverage: coverage, rank: nil)]
            if let rate { items.append(Measure(label: "Sell-through", value: rate, unit: "%", method: "", coverage: coverage, rank: nil)) }
            return ProfileSection.Measures(stack: "performance", title: "Selling", coverage: coverage, items: items)
        }
        XCTAssertEqual(VehicleScreenRules.sellingLine(selling(listings: 1, rate: 100, withOutcome: 1)), "1 listing · 1 sold")
        XCTAssertEqual(VehicleScreenRules.sellingLine(selling(listings: 3, rate: 100, withOutcome: 2)),
                       "3 listings · 2 sold · 1 no result yet")
        XCTAssertEqual(VehicleScreenRules.sellingLine(selling(listings: 2, rate: 0, withOutcome: 1)),
                       "2 listings · 1 not sold · 1 no result yet")
        XCTAssertEqual(VehicleScreenRules.sellingLine(selling(listings: 9, rate: 66.7, withOutcome: 9)),
                       "9 listings · 6 sold · 3 not sold")
        // A listing with no outcome yet has no sold count to print.
        XCTAssertEqual(VehicleScreenRules.sellingLine(selling(listings: 1, rate: nil, withOutcome: 0)), "1 listing · 1 no result yet")
        // From ten listings with an outcome, the percent with its denominator.
        XCTAssertEqual(VehicleScreenRules.sellingLine(selling(listings: 42, rate: 85.7, withOutcome: 40)),
                       "42 listings · 86% of 40 sold · 2 no result yet")
        XCTAssertEqual(VehicleScreenRules.sellingLine(selling(listings: 10, rate: 90, withOutcome: 10)), "10 listings · 90% of 10 sold")
        // No line is long enough to wrap beside the bubble.
        XCTAssertLessThanOrEqual(VehicleScreenRules.sellingLine(selling(listings: 1_420, rate: 85.7, withOutcome: 1_398))?.count ?? 0, 56)
        // The fuller measure wins over the sold-lot table, whatever that table says.
        XCTAssertEqual(VehicleMarketBlock.sellerWords(record: none, selling: selling(listings: 3, rate: 100, withOutcome: 2)),
                       "3 listings · 2 sold · 1 no result yet")
        XCTAssertEqual(VehicleMarketBlock.sellerWords(record: one, selling: selling(listings: 3, rate: 100, withOutcome: 2)),
                       "3 listings · 2 sold · 1 no result yet")
        // A section with no listing count prints nothing.
        XCTAssertNil(VehicleScreenRules.sellingLine(ProfileSection.Measures(
            stack: "performance", title: "Selling",
            coverage: Coverage(n: 0, of: 0, grain: "listings with a recorded outcome", as_of: nil), items: [])))
    }

    // MARK: Nothing twice: title, chips, table

    func testAChipNeverJoinsTwoFieldsThatHoldTheSameWord() {
        XCTAssertEqual(ProfileVehicleFacets.joinDistinct(["Impala SS Coupe", "Coupe"]), "Impala SS Coupe")
        XCTAssertEqual(ProfileVehicleFacets.joinDistinct(["Impala SS Coupe · Coupe"]), "Impala SS Coupe")
        XCTAssertEqual(ProfileVehicleFacets.joinDistinct(["K10", "Cheyenne Super", "Stepside"]), "K10 · Cheyenne Super · Stepside")
        XCTAssertEqual(ProfileVehicleFacets.joinDistinct(["F-350", "Lariat", "f-350 lariat"]), "F-350 · Lariat")
        XCTAssertEqual(ProfileVehicleFacets.joinDistinct(["K10 (1/2-Ton 4x4)"]), "K10 (1/2-Ton 4x4)")
        XCTAssertEqual(ProfileVehicleFacets(series: "Impala SS Coupe · Coupe", trim_facet: nil, body_facet: nil).hudChips.map(\.label),
                       ["Impala SS Coupe"])
        // Nor do two chips say one thing: a trim recorded as the series' own words, a body the series already names.
        XCTAssertEqual(ProfileVehicleFacets(series: "Impala 327 4-Speed", trim_facet: "Impala 327 4-Speed", body_facet: nil)
                        .hudChips.map(\.kind), [.series])
        XCTAssertEqual(ProfileVehicleFacets(series: "Impala SS Coupe", trim_facet: "SS (Super Sport)", body_facet: "Coupe")
                        .hudChips.map(\.label), ["Impala SS Coupe", "SS (Super Sport)"])
        XCTAssertEqual(ProfileVehicleFacets(series: "K10 (1/2-Ton 4x4)", trim_facet: "Cheyenne Super", body_facet: "Stepside / Flareside")
                        .hudChips.map(\.kind), [.series, .trimFacet, .bodyFacet])
    }

    private typealias TitleToken = VehicleFirstScreen.TitleToken

    func testEachTitleWordStatesItsOwnToken() {
        XCTAssertEqual(VehicleFirstScreen.titleTokens(words: ["1965", "Chevrolet", "Impala"], year: 1965, make: "Chevrolet"),
                       [TitleToken(text: "1965", dimension: "year"), TitleToken(text: "Chevrolet", dimension: "make"),
                        TitleToken(text: "Impala", dimension: "model")])
        // Differentiators after the model: a trim, and a transmission where the title carries one.
        XCTAssertEqual(VehicleFirstScreen.titleTokens(words: ["1987", "Porsche", "911", "Carrera", "5-speed manual"],
                                                      year: 1987, make: "porsche").map(\.dimension),
                       ["year", "make", "model", "trim", "transmission"])
        // A title word is a whole token, so a two-word model or make is one word and one door.
        XCTAssertEqual(VehicleFirstScreen.titleTokens(words: ["1977", "Chevrolet", "K5 Blazer"], year: 1977, make: "Chevrolet"),
                       [TitleToken(text: "1977", dimension: "year"), TitleToken(text: "Chevrolet", dimension: "make"),
                        TitleToken(text: "K5 Blazer", dimension: "model")])
        XCTAssertEqual(VehicleFirstScreen.titleTokens(words: ["1995", "Land Rover", "Defender 90"], year: 1995, make: " Land Rover "),
                       [TitleToken(text: "1995", dimension: "year"), TitleToken(text: "Land Rover", dimension: "make"),
                        TitleToken(text: "Defender 90", dimension: "model")])
        // The words the hero draws for that K5 come from the identity tokens: three words, three tokens.
        let k5 = VehicleIdentity.tokens(year: 1977, make: "Chevrolet", model: "K5 Blazer", normalizedModel: nil, series: nil,
                                        trim: nil, transmission: nil, transmissionModel: nil).all
        XCTAssertEqual(VehicleFirstScreen.titleTokens(words: k5, year: 1977, make: "Chevrolet").map(\.dimension),
                       ["year", "make", "model"])
        // With no year or make on record the first word is the model.
        XCTAssertEqual(VehicleFirstScreen.titleTokens(words: ["Roadster", " "], year: nil, make: nil).map(\.dimension), ["model"])
    }

    func testTheTableDoesNotRepeatTheTitleOrAChip() throws {
        // The screen shows "1965 Chevrolet Impala", each word a door, and the chips Impala SS Coupe, SS (Super Sport).
        let title = VehicleFirstScreen.titleTokens(words: ["1965", "Chevrolet", "Impala"], year: 1965, make: "Chevrolet")
        let chips = ["Impala SS Coupe", "SS (Super Sport)"]
        let on: (String) -> Bool = { ProfileHeaderBlock.isOnScreen($0, titleTokens: title, chipLabels: chips) }
        XCTAssertTrue(on("1965"))
        XCTAssertTrue(on("chevrolet"))
        XCTAssertTrue(on("Impala"))
        XCTAssertTrue(on("Impala SS Coupe"))
        XCTAssertTrue(on("SS (Super Sport)"))
        XCTAssertFalse(on("Blue Over White"))
        XCTAssertFalse(on("Impala 327 4-Speed"), "a fuller model than the title's is a different value: it stays")
        XCTAssertFalse(on("19"), "part of a word is not the word")
        XCTAssertFalse(on(""))
        // A chip that joins two fields covers each of them.
        XCTAssertTrue(ProfileHeaderBlock.isOnScreen("Stepside", titleTokens: [], chipLabels: ["K10 · Stepside"]))

        // The strip's rows, given that title and those chips: only what is not yet on screen.
        let json = """
        {"coverage": {"n": 3, "of": 3, "grain": "facts attributed", "as_of": "2026-10-01T00:00:00Z"},
         "odometer": null,
         "facets": [
           {"dimension": "trim", "label": "SS (Super Sport)",
            "member": {"value": "SS", "unit": null, "source": {"kind": "listing", "label": "BRING A TRAILER"}, "observed_at": "2026-10-01T00:00:00Z", "trust": 0.8}},
           {"dimension": "color", "label": "Blue Over White",
            "member": {"value": "Blue", "unit": null, "source": {"kind": "listing", "label": "BRING A TRAILER"}, "observed_at": "2026-10-01T00:00:00Z", "trust": 0.8}},
           {"dimension": "body_style", "label": "Coupe",
            "member": {"value": "Coupe", "unit": null, "source": {"kind": "listing", "label": "BRING A TRAILER"}, "observed_at": "2026-10-01T00:00:00Z", "trust": 0.8}}
         ]}
        """
        let strip = try JSONDecoder().decode(ProfileSection.Strip.self, from: Data(json.utf8))
        XCTAssertEqual(ProfileHeaderBlock.tableFacets(strip, titleTokens: title, chipLabels: chips).map(\.label),
                       ["Blue Over White", "Coupe"])
        XCTAssertEqual(ProfileHeaderBlock.tableFacets(strip, titleTokens: title, chipLabels: chips + ["Coupe"]).map(\.label),
                       ["Blue Over White"])
        // With no title door and no chip, every row is drawn.
        XCTAssertEqual(ProfileHeaderBlock.tableFacets(strip, titleTokens: [], chipLabels: []).count, 3)
    }

    func testAValueLeftOutOfTheTableStillHasADoor() {
        // The table's rows for a car, as (token, value), with the title and the chips that are on screen.
        let rows: [(token: String, value: String)] = [
            ("year", "1965"), ("make", "Chevrolet"), ("model", "Impala SS Coupe"), ("trim", "SS (Super Sport)"),
            ("paint", "Blue"), ("transmission", "4-speed Manual"), ("body_style", "Coupe"),
        ]
        let title = VehicleFirstScreen.titleTokens(words: ["1965", "Chevrolet", "Impala"], year: 1965, make: "Chevrolet")
        let chips = ["Impala SS Coupe", "SS (Super Sport)"]
        let door: (String, String) -> ProfileHeaderBlock.Door? = {
            ProfileHeaderBlock.door(token: $0, value: $1, titleTokens: title, chipLabels: chips)
        }
        // Every row the rule leaves out has somewhere on screen that opens it; every other row stays in the table.
        var leftOut: [String] = []
        for row in rows {
            let d = door(row.token, row.value)
            let onScreen = ProfileHeaderBlock.isOnScreen(row.value, titleTokens: title, chipLabels: chips)
            XCTAssertEqual(d != nil, onScreen, "\(row.token): a value on screen is left out exactly when it has a door")
            if d != nil { leftOut.append(row.token) }
        }
        XCTAssertEqual(leftOut, ["year", "make", "model", "trim"])
        // The title word opens the row's own token; a value only a chip prints is opened by that chip.
        XCTAssertEqual(door("year", "1965"), .title("year"))
        XCTAssertEqual(door("make", "Chevrolet"), .title("make"))
        XCTAssertEqual(door("model", "Impala SS Coupe"), .title("model"))
        XCTAssertEqual(door("trim", "SS (Super Sport)"), .chip("SS (Super Sport)"))

        // A title that is not a door (the read carries no line items for the word, or the screen has no token
        // sheet) leaves nothing out: the row stays, with its own door.
        XCTAssertNil(ProfileHeaderBlock.door(token: "year", value: "1965", titleTokens: [], chipLabels: []))
        let makeOnly = title.filter { $0.dimension == "make" }
        XCTAssertNil(ProfileHeaderBlock.door(token: "year", value: "1965", titleTokens: makeOnly, chipLabels: []))
        XCTAssertEqual(ProfileHeaderBlock.door(token: "make", value: "Chevrolet", titleTokens: makeOnly, chipLabels: []), .title("make"))
        // A mark chip opens its artwork, not the car's evidence, so the block passes facet chips only: with the
        // make's word in no title door and no facet chip, the Make row stays.
        XCTAssertNil(ProfileHeaderBlock.door(token: "make", value: "Chevrolet", titleTokens: [], chipLabels: ["Impala SS Coupe"]))
    }

    func testAChipDoesNotStateWhatTheReadCallsNotEstablished() {
        func chip(_ kind: ProfileHeaderHUDChip.Kind, _ prefix: String, _ label: String) -> ProfileHeaderHUDChip {
            ProfileHeaderHUDChip(id: "facet:\(kind.rawValue):\(label)", kind: kind, prefix: prefix, label: label,
                                 subLabel: nil, rpoCode: nil, mark: nil)
        }
        let chips = [chip(.series, "SERIES", "Impala 327 4-Speed"), chip(.trimFacet, "TRIM", "327"), chip(.bodyFacet, "BODY", "Coupe / Hardtop")]
        // The read lists body style and trim as not established, with nothing to go on: neither chip prints a value.
        let bare = [ProfileSection.Gap(dimension: "trim", label: "Trim"), ProfileSection.Gap(dimension: "body_style", label: "Body style")]
        XCTAssertEqual(ProfileHeaderBlock.stating(chips, gaps: bare).map(\.kind), [.series])
        // With a lead (a seller's word, a reading), the chip prints that value whole, with its status.
        let lead = ProfileSection.Gap.Lead(key: "body_style", value: .string("Sport Coupe"), status: "claim")
        let led = [ProfileSection.Gap(dimension: "body_style", label: "Body style", lead: lead)]
        let stated = ProfileHeaderBlock.stating(chips, gaps: led)
        XCTAssertEqual(stated.map(\.label), ["Impala 327 4-Speed", "327", "Sport Coupe"])
        XCTAssertEqual(stated.last?.status, "claim")
        XCTAssertNil(stated.first?.status)
        // With no gap for its token (the read states it, or says nothing either way) a chip is unchanged.
        XCTAssertEqual(ProfileHeaderBlock.stating(chips, gaps: []), chips)
        XCTAssertEqual(ProfileHeaderBlock.stating(chips, gaps: [ProfileSection.Gap(dimension: "drivetrain", label: "Drivetrain")]), chips)
    }

    func testAGapAChipStatesIsNotARowToo() throws {
        let json = """
        {"coverage": {"n": 0, "of": 3, "grain": "facts attributed", "as_of": "2026-10-01T00:00:00Z"}, "odometer": null, "facets": [],
         "gaps": [{"dimension": "trim", "label": "Trim"},
                  {"dimension": "body_style", "label": "Body style", "lead": {"key": "body_style", "value": "Sport Coupe", "status": "claim"}},
                  {"dimension": "drivetrain", "label": "Drivetrain"}]}
        """
        let strip = try JSONDecoder().decode(ProfileSection.Strip.self, from: Data(json.utf8))
        let body = ProfileHeaderHUDChip(id: "facet:body_facet:x", kind: .bodyFacet, prefix: "BODY", label: "Coupe / Hardtop",
                                        subLabel: nil, rpoCode: nil, mark: nil)
        let chips = ProfileHeaderBlock.stating([body], gaps: strip.gaps)
        XCTAssertEqual(chips.map(\.label), ["Sport Coupe"])
        // The body's lead is said by its chip; the gaps no chip states stay as rows.
        XCTAssertEqual(ProfileHeaderBlock.tableGaps(strip, chips: chips).map(\.dimension), ["trim", "drivetrain"])
        XCTAssertEqual(ProfileHeaderBlock.tableGaps(strip, chips: []).count, 3)
    }

    func testTrimArtworkKeepsTheGapEvidenceDoor() throws {
        let strip = try JSONDecoder().decode(ProfileSection.Strip.self, from: Data("""
        {"coverage":{"n":0,"of":1,"grain":"facts","as_of":"2026-10-01T00:00:00Z"},"facets":[],
         "gaps":[{"dimension":"trim","label":"Trim","lead":{"key":"trim.recorded","value":"Sport","status":"claim"}}]}
        """.utf8))
        let chip = ProfileHeaderHUDChip(id: "trim", kind: .trimFacet, prefix: "TRIM", label: "Sport",
                                      subLabel: nil, rpoCode: nil, mark: nil)
        let mark = try JSONDecoder().decode(VehicleIdentityMark.self, from: Data(#"{"id":"example","trim_package":"SPORT"}"#.utf8))
        let chips = ProfileHeaderBlock.stating([chip], gaps: strip.gaps)
        XCTAssertEqual(ProfileHeaderBlock.artworkMark(for: chips[0], marks: [mark])?.id, mark.id)
        let artworkOnly = ProfileHeaderBlock.evidenceChips(chips, marks: [mark])
        XCTAssertEqual(ProfileHeaderBlock.tableGaps(strip, chips: artworkOnly).map(\.dimension), ["trim"])
        let evidenceDoor = ProfileHeaderBlock.evidenceChips(chips, marks: [])
        XCTAssertTrue(ProfileHeaderBlock.tableGaps(strip, chips: evidenceDoor).isEmpty)
    }

    // MARK: A conflict is never removed by deduplication

    /// A read whose trim token holds a valued lead beside a conflicting item that carries no value, whose year
    /// token conflicts, and whose engine facet is established with a conflicting item beside it.
    private func conflictedRead() throws -> ProfileRead {
        let json = """
        {"vehicle_id":"v","viewer":"anon","read_at":"2026-12-04T00:00:00Z","sections":[
         {"kind":"masthead","year":1965,"make":"Example","model":"Coupe","identity_source":{"year":1965,"make":"Example","model":"Coupe"},
          "token_items":{
            "year":[{"key":"year.recorded","facet":"current","value":"1965","status":"claim","sources":[]},
                    {"key":"year.decode","facet":"decode","value":null,"status":"conflict","sources":[]}],
            "make":[{"key":"make.recorded","facet":"current","value":"Example","status":"established","sources":[]}],
            "trim":[{"key":"trim.recorded","facet":"current","value":"Sport","status":"claim","sources":[]},
                    {"key":"trim.decode","facet":"decode","value":null,"status":"conflict","sources":[]}],
            "body_style":[{"key":"body_style.recorded","facet":"current","value":"Sport Coupe","status":"claim","sources":[]}],
            "engine":[{"key":"engine.current.family","facet":"current","value":"V8","status":"established","sources":[]},
                      {"key":"engine.as_built.engine","facet":"as_built","value":null,"status":"conflict","sources":[]}]}},
         {"kind":"strip","coverage":{"n":1,"of":3,"grain":"facts attributed","as_of":null},
          "facets":[{"dimension":"engine","label":"V8","member":{"value":"V8","source":{"kind":"legacy","label":"vehicle record"},"observed_at":null,"trust":0.3}}],
          "gaps":[{"dimension":"trim","label":"Trim","lead":{"key":"trim.recorded","value":"Sport","status":"claim"}},
                  {"dimension":"body_style","label":"Body style","lead":{"key":"body_style.recorded","value":"Sport Coupe","status":"claim"}}]}]}
        """
        return try JSONDecoder().decode(ProfileRead.self, from: Data(json.utf8))
    }

    func testAConflictedTokenKeepsItsRowWhateverTheChipsAndTitleSay() throws {
        let read = try conflictedRead()
        let strip = try XCTUnwrap(read.strip)
        let conflicted = ProfileHeaderBlock.conflictedTokens(read: read)
        XCTAssertEqual(conflicted, ["year", "trim", "engine"])

        func chip(_ kind: ProfileHeaderHUDChip.Kind, _ label: String) -> ProfileHeaderHUDChip {
            ProfileHeaderHUDChip(id: "facet:\(kind.rawValue):\(label)", kind: kind, prefix: "X", label: label,
                                 subLabel: nil, rpoCode: nil, mark: nil)
        }
        // Gap rows: the trim has a valued lead and a conflicting item with no value. Its chip is not drawn, so the
        // row that prints "Conflicting evidence" stays; the body style, with no conflict, is said by its chip.
        let chips = ProfileHeaderBlock.stating([chip(.trimFacet, "Sport"), chip(.bodyFacet, "Coupe")], gaps: strip.gaps,
                                               conflicted: conflicted)
        XCTAssertEqual(chips.map(\.kind), [.bodyFacet])
        XCTAssertEqual(chips.first?.label, "Sport Coupe")
        XCTAssertEqual(ProfileHeaderBlock.tableGaps(strip, chips: chips).map(\.dimension), ["trim"])
        // Without the conflict rule the same lead would have replaced the row.
        let unruled = ProfileHeaderBlock.stating([chip(.trimFacet, "Sport")], gaps: strip.gaps)
        XCTAssertEqual(ProfileHeaderBlock.tableGaps(strip, chips: unruled).map(\.dimension), ["body_style"])

        // Identity rows: every title word is a door, yet the conflicted year keeps its row; make and model go.
        let title = VehicleFirstScreen.titleTokens(words: ["1965", "Example", "Coupe"], year: 1965, make: "Example")
        XCTAssertEqual(ProfileHeaderBlock.identityValue("year", read: read).value, "Conflicting evidence")
        XCTAssertTrue(ProfileHeaderBlock.tableIdentityTokens(read: read, titleTokens: title, chipLabels: []).contains("year"))
        XCTAssertFalse(ProfileHeaderBlock.tableIdentityTokens(read: read, titleTokens: title, chipLabels: []).contains("make"))

        // Facet rows: a chip prints the engine's value, yet the conflicted engine keeps its row (and its door to
        // the items that disagree); with no conflict the chip would have stood in for it.
        XCTAssertEqual(ProfileHeaderBlock.tableFacets(strip, titleTokens: [], chipLabels: ["V8"], conflicted: conflicted).map(\.dimension), ["engine"])
        XCTAssertEqual(ProfileHeaderBlock.tableFacets(strip, titleTokens: [], chipLabels: ["V8"]).map(\.dimension), [])
    }

    // MARK: The estimate row's door matches the estimate's grain

    func testTheEstimateRowOpensEvidenceAtTheEstimatesOwnGrain() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let exact = estimate(at: now.addingTimeInterval(-300), bid: 21_000)
        let vehicleLevel = estimate(at: now.addingTimeInterval(-120), bid: 21_000)
        let analogs = [FinishAnalog(url: "https://example.org/lot/1", title: "Example Coupe", closed: "2026-11-01", bid: 20_000,
                                    finalPrice: 31_000, outcome: "sold")]
        // The listing-bound estimate carries the analogs its own reader returned, and opens those.
        let bound = VehicleScreenRules.finishToDraw(episode: exact, episodeAnalogs: analogs, vehicleLevel: vehicleLevel,
                                                    bid: 21_000, now: now)
        XCTAssertEqual(bound.map(VehicleScreenRules.finishEvidence), .listingBound(analogs: analogs))
        // The vehicle-level estimate never borrows the listing's analogs: it opens the heat sheet's own reading,
        // which says the match to this auction is unconfirmed.
        let loose = VehicleScreenRules.finishToDraw(episode: nil, episodeAnalogs: analogs, vehicleLevel: vehicleLevel,
                                                    bid: 21_000, now: now)
        XCTAssertEqual(loose?.analogs, [])
        XCTAssertEqual(loose.map(VehicleScreenRules.finishEvidence), .vehicleLevel)
        // A listing-bound estimate with no analogs is still the listing's: it does not fall to the vehicle's door.
        XCTAssertEqual(VehicleScreenRules.finishEvidence(MarketFinish(estimate: exact, boundToListing: true)), .listingBound(analogs: []))
    }

    // MARK: The header's reader-driven auction form

    /// masthead.header_form in the shape vehicle_profile_read returns (auction_header_v1), with example values.
    private func headerForm(_ form: String, state: String = #"{"offer":"not_established","reported":"upcoming","freshness":"recheck_required","result_kind":"unestablished"}"#,
                            daysUntil: String = "null") throws -> AuctionHeaderForm {
        let json = """
        {"form":"\(form)","version":"auction_header_v1","price_scope":"appearance_only","appearance_id":"a-1",
         "evidence":{"source_url":"https://example.org/auction-cars?auctionid=1","roster_checked_at":"2026-11-16T15:28:05.379+00:00",
                     "source_checked_at":"2026-11-16T13:59:00.098Z","source_listing_id":"example-81:1"},
         "items":[
          {"key":"auctioneer","origin":"vehicle_events.source_organization_id","status":"source_attributed",
           "value":{"name":"Example Auto Auctions","role":"auctioneer","logo_url":null,"organization_id":"00000000-0000-4000-8000-0000000000B1"},
           "action":{"kind":"organization","route":"/org/00000000-0000-4000-8000-0000000000b1"}},
          {"key":"auction_state","origin":"vehicle_events.event_status","status":"source_reported","value":\(state),
           "action":{"kind":"sale_inventory","route":"/org/00000000-0000-4000-8000-0000000000b1#source-inventory"}},
          {"key":"schedule","origin":"vehicle_events.ended_at","status":"source_scheduled",
           "value":{"lot":"452","run_on":"2026-11-22","sale_key":"example-81","precision":"day","days_until":\(daysUntil),"calendar_basis":"UTC","exact_lot_time":null},
           "action":{"kind":"sale_inventory","route":"/org/00000000-0000-4000-8000-0000000000b1#source-inventory"}},
          {"key":"primary_action","origin":"valuation_by_ymm","status":"available",
           "action":{"kind":"market_comparison","route":"/valuation","parameters":{"make":"Example","year":1957,"model":"Coupe","vehicle_id":"v"}}},
          {"key":"hammer_estimate","origin":"compute-vehicle-valuation","status":"not_established","value":null,
           "reason":"qualified_preauction_model_not_connected","action":{"kind":"market_comparison","route":"/valuation"}},
          {"key":42}]}
        """
        return try JSONDecoder().decode(AuctionHeaderForm.self, from: Data(json.utf8))
    }

    func testTheHeaderTakesTheAuctionFormTheReaderQualified() throws {
        let zone = ProfileClock.timeZone
        ProfileClock.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        defer { ProfileClock.timeZone = zone }

        // An elapsed run day the source still reports as upcoming: no sale is inferred from the date passing.
        let awaiting = try headerForm("auction_awaiting_result")
        XCTAssertEqual(awaiting.items.map(\.key), ["auctioneer", "auction_state", "schedule", "primary_action", "hammer_estimate"],
                       "an item that does not decode is left out; the rest stand")
        let line = try XCTUnwrap(VehicleScreenRules.auctionHeaderLine(awaiting))
        XCTAssertEqual(line.state, "Result not reported")
        XCTAssertEqual(line.auctioneer, "Example Auto Auctions")
        XCTAssertNil(line.logo, "a missing logo remains missing")
        XCTAssertEqual(line.organizationId, "00000000-0000-4000-8000-0000000000B1")
        // The run day is a calendar day on the UTC basis the reader declares: lot and day, no time, no countdown.
        XCTAssertEqual(line.schedule, "Lot 452 · Nov 22, 2026")
        // The roster check is its own item, with the reader's freshness word.
        XCTAssertEqual(VehicleScreenRules.auctionRosterRow(awaiting)?.value, "Nov 16, 2026")
        XCTAssertEqual(VehicleScreenRules.auctionRosterRow(awaiting)?.sub, "recheck required")
        // The hammer estimate is an unresolved item: a row that opens the comparison, never a number.
        XCTAssertTrue(VehicleAuctionFormRows.holdsRows(awaiting, canCompare: true))
        XCTAssertEqual(awaiting.item("hammer_estimate")?.status, "not_established")

        // A future run day on the current roster counts whole days, and only for that form.
        let ahead = try headerForm("auction_acquisition", state: #"{"offer":"advertised_for_auction","reported":"upcoming","freshness":"current_roster","result_kind":"unestablished"}"#, daysUntil: "3")
        XCTAssertEqual(VehicleScreenRules.auctionHeaderLine(ahead)?.state, "Advertised for auction")
        XCTAssertEqual(VehicleScreenRules.auctionHeaderLine(ahead)?.schedule, "Lot 452 · Nov 22, 2026 · in 3 days")
        XCTAssertEqual(VehicleScreenRules.auctionRosterRow(ahead)?.sub, "current roster")
        XCTAssertEqual(VehicleScreenRules.auctionHeaderLine(try headerForm("auction_day"))?.state, "Auction day")
        XCTAssertEqual(VehicleScreenRules.auctionHeaderLine(try headerForm("auction_day", daysUntil: "3"))?.schedule, "Lot 452 · Nov 22, 2026")
        XCTAssertEqual(VehicleScreenRules.auctionHeaderLine(try headerForm("auction_context"))?.state, "Current offer not established")

        // Reported results stay distinct, and none of them is a price.
        func result(_ kind: String) throws -> String? {
            VehicleScreenRules.auctionHeaderLine(try headerForm("auction_result_context",
                state: "{\"offer\":\"not_established\",\"reported\":\"x\",\"freshness\":\"current_roster\",\"result_kind\":\"\(kind)\"}"))?.state
        }
        XCTAssertEqual(try result("reported_sale"), "Reported sold")
        XCTAssertEqual(try result("reported_unsuccessful"), "Reported not sold")
        XCTAssertEqual(try result("continued_offer"), "Offer continues")
        XCTAssertEqual(try result("cancelled"), "Cancelled")
        XCTAssertEqual(try result("unestablished"), "Result not established")

        // Several equally ranked appearances: none is chosen, so no auctioneer, day or roster row is drawn.
        let tied = try JSONDecoder().decode(AuctionHeaderForm.self, from: Data(#"{"form":"appearance_selection","price_scope":"withheld","items":[{"key":"appearance","status":"ambiguous","candidates":[{"id":"a"},{"id":"b"},{"id":"c"}]}]}"#.utf8))
        XCTAssertEqual(VehicleScreenRules.auctionHeaderLine(tied), AuctionHeaderLine(state: "3 auction appearances on record"))
        XCTAssertNil(VehicleScreenRules.auctionRosterRow(tied))
        XCTAssertFalse(VehicleAuctionFormRows.holdsRows(tied, canCompare: true))
        // A chosen appearance opens its auctioneer, by the organization the reader names.
        XCTAssertEqual(VehicleScreenRules.auctionBannerDoor(awaiting),
                       .auctioneer(ActorRoute(kind: "organization", id: "00000000-0000-4000-8000-0000000000b1", name: "Example Auto Auctions")))
        XCTAssertEqual(VehicleScreenRules.auctionBannerDoor(nil), AuctionBannerDoor.none)

        // No form, or one this build does not know, leaves the header as it was.
        XCTAssertNil(VehicleScreenRules.auctionHeaderLine(nil))
        XCTAssertNil(VehicleScreenRules.auctionHeaderLine(AuctionHeaderForm(form: "something_new", items: [])))
    }

    func testSeveralAppearancesOpenAListWithOneRowEachAndNoneIsChosen() throws {
        let json = """
        {"version":"auction_header_v1","form":"appearance_selection","price_scope":"withheld","items":[
         {"key":"appearance","status":"ambiguous","origin":"vehicle_events.id","candidates":[
          {"event_id":"00000000-0000-4000-8000-0000000000e1","source_listing_id":"example-81:1",
           "source_url":"https://example.org/auction-cars?auctionid=1",
           "source_organization_id":"00000000-0000-4000-8000-0000000000B1","run_on":"2026-11-22",
           "action":{"kind":"sale_inventory","route":"/org/00000000-0000-4000-8000-0000000000b1#source-inventory"}},
          {"event_id":"00000000-0000-4000-8000-0000000000e2","source_listing_id":"sample-12:7",
           "source_url":"https://sample.example/lots/7",
           "source_organization_id":"00000000-0000-4000-8000-0000000000C2","run_on":"2026-11-22",
           "action":{"kind":"sale_inventory","route":"/org/00000000-0000-4000-8000-0000000000c2#source-inventory"}},
          {"event_id":42,"source_url":"https://third.example/lot/9","run_on":"not a day"},
          "not an object"]}]}
        """
        let form = try JSONDecoder().decode(AuctionHeaderForm.self, from: Data(json.utf8))
        // Every candidate the reader returned is kept, a thin or malformed one included: the count is the reader's.
        XCTAssertEqual(form.item("appearance")?.candidates.count, 4)
        let line = try XCTUnwrap(VehicleScreenRules.auctionHeaderLine(form))
        XCTAssertEqual(line.state, "4 auction appearances on record")
        // None is chosen: the line names no auctioneer, organization or day.
        XCTAssertNil(line.auctioneer); XCTAssertNil(line.organizationId); XCTAssertNil(line.schedule)

        // The line's one door is enabled and lists them, one row per candidate, in the reader's order.
        guard case .appearances(let rows) = VehicleScreenRules.auctionBannerDoor(form) else {
            return XCTFail("an ambiguous selection opens the list of its appearances")
        }
        XCTAssertNotEqual(VehicleScreenRules.auctionBannerDoor(form), AuctionBannerDoor.none)
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(rows.map(\.id), ["00000000-0000-4000-8000-0000000000e1", "00000000-0000-4000-8000-0000000000e2",
                                        "candidate-2", "candidate-3"])
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
        // Each row opens its own inventory action: its own organization, never the first row's.
        XCTAssertEqual(rows[0].inventory, ActorRoute(kind: "organization", id: "00000000-0000-4000-8000-0000000000b1", name: nil))
        XCTAssertEqual(rows[1].inventory, ActorRoute(kind: "organization", id: "00000000-0000-4000-8000-0000000000c2", name: nil))
        XCTAssertEqual(rows[0].title, "Nov 22, 2026")
        XCTAssertEqual(rows[0].detail, "Listing example-81:1 · example.org")
        // A candidate with no inventory action falls back to its source page; one with nothing is still a row.
        XCTAssertNil(rows[2].inventory)
        XCTAssertEqual(rows[2].source, URL(string: "https://third.example/lot/9"))
        XCTAssertEqual(rows[2].title, "Run day not recorded")
        XCTAssertNil(rows[3].inventory); XCTAssertNil(rows[3].source)
        // The rows belong to that form only; the table still holds no rows of its own for it.
        XCTAssertEqual(VehicleScreenRules.appearanceRows(try headerForm("auction_day")), [])
        XCTAssertFalse(VehicleAuctionFormRows.holdsRows(form, canCompare: true))
        // A selection with no candidate to list has no door.
        let empty = AuctionHeaderForm(form: "appearance_selection", items: [.init(key: "appearance", status: "ambiguous")])
        XCTAssertEqual(VehicleScreenRules.auctionBannerDoor(empty), AuctionBannerDoor.none)
    }

    // MARK: The first read of the live board

    /// Runs the follow rule over a sequence of read outcomes, the way `VehicleMarketRead.follow` does: read,
    /// then retry while the rule says so. Returns the waits taken and where it ended.
    private func followPlan(_ outcomes: [MarketBoardOutcome]) -> (waits: [TimeInterval], reads: Int, end: MarketFollowStep) {
        var waits: [TimeInterval] = []
        var reads = 1
        var outcome = outcomes[0]
        var step = VehicleScreenRules.marketFollowStep(outcome, retries: 0)
        while case .retry(let wait) = step {
            waits.append(wait)
            outcome = outcomes[min(reads, outcomes.count - 1)]
            reads += 1
            step = VehicleScreenRules.marketFollowStep(outcome, retries: waits.count)
        }
        return (waits, reads, step)
    }

    func testAFailedFirstBoardReadIsRetriedAndAnEmptyAnswerIsNot() {
        // Failed, failed, then the lot: two waits, each longer than the last, then the lot is followed.
        let recovered = followPlan([.failed, .failed, .open])
        XCTAssertEqual(recovered.waits, [2, 5])
        XCTAssertEqual(recovered.reads, 3)
        XCTAssertEqual(recovered.end, .follow)
        // The board answered with no open lot: that is an answer. No wait, no second read, no loop.
        let empty = followPlan([.noOpenLot])
        XCTAssertEqual(empty.waits, [])
        XCTAssertEqual(empty.reads, 1)
        XCTAssertEqual(empty.end, .rest)
        // A retry that answers "no open lot" ends the retries too.
        XCTAssertEqual(followPlan([.failed, .noOpenLot]).waits, [2])
        XCTAssertEqual(followPlan([.failed, .noOpenLot]).end, .rest)
        // A board that never answers is asked a bounded number of times, with waits that never shrink.
        let never = followPlan([.failed])
        XCTAssertEqual(never.waits, VehicleScreenRules.marketRetryWaits)
        XCTAssertEqual(never.waits, never.waits.sorted())
        XCTAssertEqual(never.reads, VehicleScreenRules.marketRetryWaits.count + 1)
        XCTAssertEqual(never.end, .rest)
        // An open lot on the first read is followed at once.
        XCTAssertEqual(followPlan([.open]).waits, [])
        XCTAssertEqual(followPlan([.open]).end, .follow)
    }

    func testAMalformedHeaderFormNeverFailsTheProfileRead() throws {
        let read: (String) throws -> ProfileRead = { form in
            try JSONDecoder().decode(ProfileRead.self, from: Data("""
            {"vehicle_id":"v","viewer":"anon","read_at":"2026-12-04T00:00:00Z","sections":[
             {"kind":"masthead","year":null,"make":null,"model":null,"identity_source":{},"header_form":\(form)}]}
            """.utf8))
        }
        XCTAssertNil(try read("null").masthead?.headerForm)
        XCTAssertNil(try read("[1,2,3]").masthead?.headerForm)
        XCTAssertNil(try read(#"{"items":"x"}"#).masthead?.headerForm)
        XCTAssertEqual(try read(#"{"form":"auction_day","items":"x"}"#).masthead?.headerForm?.items, [])
        XCTAssertEqual(try read(#"{"form":"auction_day","items":[{"key":"schedule","value":"x"}]}"#).masthead?.headerForm?.item("schedule")?.schedule, nil)
    }

    // MARK: The lot's counts as table rows

    func testTheLotsCountsAreTableRowsAndNoBidsIsSaidOnce() throws {
        let json = #"{"vehicle_id":"00000000-0000-4000-8000-0000000000a1","bids":0,"bids_24h":0,"bidders":0,"comments":2,"comments_24h":2,"questions":0,"seller_replies":0,"thread_read_at":"2026-12-04T18:00:00Z","views":273,"watchers":60,"watch_rate":0.22,"page_read_at":"2026-12-04T18:30:00Z"}"#
        let e = try JSONDecoder().decode(CardLotEngagement.self, from: Data(json.utf8))
        // The banner said "No bids yet": the rows do not answer with Bids 0 and Bidders 0.
        XCTAssertEqual(VehicleMarketBlock.itemRows(e, stateSaysNoBids: true).map(\.key), ["views", "comments", "watchers"])
        XCTAssertEqual(VehicleMarketBlock.itemRows(e, stateSaysNoBids: false).map(\.key), ["views", "bids", "bidders", "comments", "watchers"])
        XCTAssertEqual(VehicleMarketBlock.itemRows(e, stateSaysNoBids: true).first?.value, "273")
        // No counts and no estimate: the table gets no auction rows.
        XCTAssertEqual(VehicleMarketBlock.itemRows(nil, stateSaysNoBids: false), [])
        XCTAssertFalse(VehicleMarketRows.holdsRows(engagement: nil, finish: nil, bannerSaysNoBids: false))
        XCTAssertTrue(VehicleMarketRows.holdsRows(engagement: e, finish: nil, bannerSaysNoBids: true))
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

        XCTAssertTrue(VehicleScreenRules.offersBuyerStep(isOwner: false, onOffer: true, inspectors: true))
        XCTAssertFalse(VehicleScreenRules.offersBuyerStep(isOwner: true, onOffer: true, inspectors: true))
        XCTAssertFalse(VehicleScreenRules.offersBuyerStep(isOwner: false, onOffer: false, inspectors: true))
        XCTAssertFalse(VehicleScreenRules.offersBuyerStep(isOwner: false, onOffer: true))        // no inspector takes orders yet
    }
}
