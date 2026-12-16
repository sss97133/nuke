import XCTest
@testable import NukeCapture

/// The data pane's Postgres groups (Duo step 3): the live shapes of vehicle_graph_edges, cohort_sellers
/// and vehicle_cohort_field_coverage decode, group without double counting, and keep ownership apart
/// from contribution.
final class VehicleGraphGroupsTests: XCTestCase {
    private let car = "0b49ff18-1316-4c05-aeeb-6f730b492376"

    /// vehicle_graph_edges for a 1972 Porsche 914, as the live function answers it (trimmed).
    private let liveEdges = #"""
    {"events": [{"n": 1, "last_at": "2026-09-29", "first_at": "2026-09-29", "event_type": "auction_reserve_not_met"},
                {"n": 1, "last_at": "2026-09-22", "first_at": "2026-09-22", "event_type": "mileage_reading"},
                {"n": 1, "last_at": "2026-09-22", "first_at": "2026-09-22", "event_type": "auction_listed"}],
     "owners": {"n": 0, "current_n": 0, "verified_n": 0},
     "sources": [{"n": 8, "kind": "specification", "name": "Bring a Trailer", "slug": "bat", "latest": "2026-09-29T17:02:11+00:00", "source_id": "5a1"},
                 {"n": 1, "kind": "listing", "name": "Bring a Trailer", "slug": "bat", "latest": "2026-09-22T12:00:00+00:00", "source_id": "5a1"}],
     "contributors": {"n": 50, "top": [{"n": 10, "latest": "2026-09-29T16:40:00+00:00", "username": "Dudley33"},
                                       {"n": 10, "latest": "2026-09-29T16:10:00+00:00", "username": "chefpetere77"}], "comments": 116},
     "organizations": [{"id": "6a1", "name": "Bring a Trailer", "slug": "bat", "status": "active", "logo_url": "https://nuke.ag/source-logos/bat.png",
                        "sale_date": null, "sale_price": null, "relationship_type": "consigner"}]}
    """#

    private func edges() throws -> VehicleGraphEdges {
        try XCTUnwrap(VehicleGraphGroups.decodeEdges(Data(liveEdges.utf8)))
    }

    func testLiveEdgesDecode() throws {
        let e = try edges()
        XCTAssertEqual(e.sources.count, 2)
        XCTAssertEqual(e.events.count, 3)
        XCTAssertEqual(e.organizations.first?.relationship_type, "consigner")
        XCTAssertEqual(e.contributors.comments, 116)
        XCTAssertEqual(e.owners.n, 0)
    }

    func testNullEdgesMeanNotPublic() throws {
        XCTAssertNil(try VehicleGraphGroups.decodeEdges(Data("null".utf8)))
        XCTAssertNil(try VehicleGraphGroups.decodeEdges(Data()))
    }

    func testMissingGroupsDecodeEmpty() throws {
        let e = try XCTUnwrap(VehicleGraphGroups.decodeEdges(Data(#"{"sources":[]}"#.utf8)))
        XCTAssertTrue(e.events.isEmpty)
        XCTAssertTrue(e.organizations.isEmpty)
        XCTAssertEqual(e.owners, .init(n: 0, current_n: 0, verified_n: 0))
        XCTAssertEqual(e.contributors.n, 0)
    }

    func testSourceKeysGroupKindsUnderOneSourceOnce() throws {
        let keys = VehicleGraphGroups.sourceKeys(try edges().sources)
        XCTAssertEqual(keys.count, 1, "one source, two kinds: one key")
        XCTAssertEqual(keys[0].rows, 9)
        XCTAssertEqual(keys[0].kinds.map(\.kind), ["specification", "listing"])
        XCTAssertEqual(keys[0].latest, "2026-09-29T17:02:11+00:00")
        XCTAssertEqual(keys[0].name, "Bring a Trailer")
    }

    func testSourceKeysRankBiggestFirst() {
        let rows: [VehicleGraphEdges.Source] = [
            .init(slug: "a", name: "A", kind: "listing", n: 2, latest: nil),
            .init(slug: "b", name: "B", kind: "listing", n: 5, latest: nil),
            .init(slug: "a", name: "A", kind: "photo", n: 4, latest: nil),
        ]
        XCTAssertEqual(VehicleGraphGroups.sourceKeys(rows).map(\.slug), ["a", "b"], "a has 6 rows across kinds")
    }

    func testSegmentsFoldTheTailIntoOneBlock() {
        let items = (1...7).map { (id: "s\($0)", label: "S\($0)", n: 10 - $0) }
        let segs = VehicleGraphGroups.segments(items, max: 5)
        XCTAssertEqual(segs.count, 5)
        XCTAssertEqual(segs.last?.isRest, true)
        XCTAssertEqual(segs.last?.label, "3 more")
        XCTAssertEqual(segs.last?.n, 5 + 4 + 3, "items 5, 6 and 7 (n 5, 4, 3)")
        XCTAssertEqual(segs.reduce(0) { $0 + $1.n }, items.reduce(0) { $0 + $1.n }, "every row counted once")
        XCTAssertEqual(VehicleGraphGroups.segments([(id: "z", label: "Z", n: 0)]).count, 0)
    }

    func testSharesSumToOneAndKeepSmallCountsVisible() {
        let s = VehicleGraphGroups.shares([10_000, 1])
        XCTAssertEqual(s.reduce(0, +), 1, accuracy: 1e-9)
        XCTAssertEqual(s[1], 0.04, accuracy: 1e-9)
        XCTAssertEqual(VehicleGraphGroups.shares([0, 0]), [0, 0])
        let many = VehicleGraphGroups.shares(Array(repeating: 1, count: 30) + [100_000])
        XCTAssertEqual(many.reduce(0, +), 1, accuracy: 1e-9)
    }

    func testSellersGroupByOrganizationAndNeverSumRoles() throws {
        let json = #"""
        [{"organization_id":"bat","name":"Bring a Trailer","logo_url":"x","relationship_type":"consigner","vehicles":26,"sold":15,"median_price":18000},
         {"organization_id":"bat","name":"Bring a Trailer","logo_url":"x","relationship_type":"sold_by","vehicles":5,"sold":5,"median_price":"20750"},
         {"organization_id":"ag","name":"Avant-Garde Collection","logo_url":null,"relationship_type":"sold_by","vehicles":5,"sold":3,"median_price":86500},
         {"organization_id":"fb","name":"Facebook Marketplace","logo_url":null,"relationship_type":"consigner","vehicles":"3","sold":0,"median_price":null},
         {"organization_id":"none","name":null,"logo_url":null,"relationship_type":null,"vehicles":0,"sold":0,"median_price":null}]
        """#
        let rows = try JSONDecoder().decode([CohortSeller].self, from: Data(json.utf8))
        XCTAssertEqual(rows[1].median_price, 20750, "numeric as a string")
        XCTAssertEqual(rows[3].vehicles, 3, "bigint as a string")
        XCTAssertNil(rows[3].median_price)

        let groups = VehicleGraphGroups.sellerGroups(rows)
        XCTAssertEqual(groups.map(\.id), ["bat", "ag", "fb"], "empty rows dropped, leader first")
        XCTAssertEqual(groups[0].roles.map(\.role), ["consigner", "sold_by"])
        XCTAssertEqual(groups[0].lead, 26, "the bar is the biggest role, not 26 + 5")
    }

    func testOwnershipAndContributionStayApart() throws {
        let e = try edges()
        XCTAssertEqual(VehicleGraphGroups.ownershipLine(e.owners), "No ownership records")
        XCTAssertEqual(VehicleGraphGroups.contributionLine(e.contributors), "50 people · 116 comments")
        let owned = VehicleGraphEdges.Owners(n: 2, current_n: 1, verified_n: 1)
        XCTAssertEqual(VehicleGraphGroups.ownershipLine(owned), "2 ownership records · 1 current · 1 verified")
        XCTAssertFalse(VehicleGraphGroups.ownershipLine(owned).contains("@"), "owners are never named")
        XCTAssertEqual(VehicleGraphGroups.roleWord("consigner"), "Consigned", "a dealing role, not an owner")
    }

    func testWordsAndDays() {
        XCTAssertEqual(VehicleGraphGroups.words("auction_reserve_not_met"), "Auction reserve not met")
        XCTAssertEqual(VehicleGraphGroups.roleWord("supplier_inventory"), "Dealer inventory")
        XCTAssertEqual(VehicleGraphGroups.roleWord(nil), "Listed")
        XCTAssertEqual(VehicleGraphGroups.timeline(try! edges().events).map(\.event_type),
                       ["auction_listed", "auction_reserve_not_met", "mileage_reading"], "ties by name")
        XCTAssertNotNil(VehicleGraphGroups.day("2026-09-29T17:02:11+00:00"))
        XCTAssertNil(VehicleGraphGroups.day("soon"))
    }

    func testUnknownSourcesKeepTheirOwnNames() {
        XCTAssertEqual(VehicleGraphGroups.sourceName("classic-driver"), "Classic Driver")
        XCTAssertNotEqual(VehicleGraphGroups.sourceName("barnfinds"), VehicleGraphGroups.sourceName("classic-driver"))
        XCTAssertEqual(VehicleGraphGroups.sourceName("bat"), EvidenceWords.source(label: nil, slug: "bat"))
    }

    func testGroupRoutesAreOnePagePerGroupPerCar() {
        let keys = VehicleFieldRoute(vehicleId: car, kind: .group(.sources))
        XCTAssertTrue(keys.id.hasSuffix("|group:sources"))
        XCTAssertEqual(keys.title, "Data keys")
        XCTAssertNotEqual(keys, VehicleFieldRoute(vehicleId: car, kind: .group(.people)))
        XCTAssertEqual(Set(VehicleDataGroup.allCases.map { VehicleFieldRoute(vehicleId: car, kind: .group($0)).id }).count,
                       VehicleDataGroup.allCases.count)
        let trail = VehicleFieldTrail.opening(VehicleFieldRoute(vehicleId: car, kind: .group(.sellers)), from: -1, in: [keys])
        XCTAssertEqual(trail.map(\.title), ["Who sells this cohort"], "a group opened from the card replaces the trail")
    }

    func testCohortKeyIgnoresCaseAndMarksAnyYear() {
        XCTAssertEqual(VehicleGraphReads.cohortKey(make: "Porsche", model: "914", year: 1972), "porsche|914|1972")
        XCTAssertEqual(VehicleGraphReads.cohortKey(make: "PORSCHE", model: "914", year: nil), "porsche|914|*")
    }
}
