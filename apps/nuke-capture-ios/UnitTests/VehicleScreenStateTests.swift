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
        // One event on record, and it is the open lot's own listing: the list holds nothing.
        let only = [day("2026-11-28", ["auction_listed": 1])]
        XCTAssertTrue(VehicleScreenRules.pastDays(only, live: true).isEmpty)
        // The same record once the lot has closed: it is a past event.
        XCTAssertEqual(VehicleScreenRules.pastDays(only, live: false).map(\.day), ["2026-11-28"])

        // An earlier sale stays; only the latest listing is held out, and other events on its day stay.
        let history = [day("2026-11-28", ["auction_listed": 1, "comment": 3]),
                       day("2019-05-02", ["auction_listed": 1, "sale": 1])]
        let past = VehicleScreenRules.pastDays(history, live: true)
        XCTAssertEqual(past.map(\.day), ["2026-11-28", "2019-05-02"])
        XCTAssertNil(past[0].kinds["auction_listed"])
        XCTAssertEqual(past[0].kinds["comment"], 3)
        XCTAssertEqual(past[1].kinds["auction_listed"], 1)

        // A live lot whose listing the reader did not carry removes nothing.
        let other = [day("2020-01-01", ["sale": 1])]
        XCTAssertEqual(VehicleScreenRules.pastDays(other, live: true).map(\.day), ["2020-01-01"])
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
        XCTAssertEqual(ProfileHeaderBlock.chipContent(chip: unknown, make: "Zzyzx Motor Works", artwork: nil), .text("ZZYZX"))

        // Any other chip draws the artwork bound to it when there is one, else the word.
        let series = chip(nil, label: "F-350 Super Duty", kind: .series)
        XCTAssertFalse(ProfileHeaderBlock.isMakeChip(series, make: "Ford"))
        XCTAssertEqual(ProfileHeaderBlock.chipContent(chip: series, make: "Ford", artwork: nil), .text("F-350 Super Duty"))
        let art = URL(string: "https://example.com/badge.png")!
        XCTAssertEqual(ProfileHeaderBlock.chipContent(chip: series, make: "Ford", artwork: art),
                       .artwork(art, label: "F-350 Super Duty"))
    }

    func testTheMakeChipDrawsTheBundledWordmark() throws {
        try XCTSkipIf(MakeWordmarkCatalogue.entry(for: "Ford") == nil, "the wordmark catalogue is not bundled in this host")
        let ford = chip(try mark(kind: "marque_emblem", brand: "Ford", label: "FORD"), label: "FORD")
        XCTAssertEqual(ProfileHeaderBlock.chipContent(chip: ford, make: "Ford", artwork: nil), .makeMark("Ford"))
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
        // A read that failed is not "no sales": the handle stands alone.
        XCTAssertNil(VehicleMarketBlock.sellerWords(nil))
        XCTAssertEqual(VehicleMarketBlock.sellerWords(SellerRecord(sales_count: 0, total_hammer_usd: nil, avg_hammer_usd: nil,
                                                                   first_sale: nil, last_sale: nil)), "No sale on record")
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
