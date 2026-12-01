import XCTest
@testable import NukeCapture

/// Phase 3: the car's art comes from Postgres by make + model + year (+ body, trim), and the data side
/// is a graph whose nodes open folds in the same trail.
final class VehicleGraphAssetsTests: XCTestCase {
    private let car = "ec9f5015-d487-425d-b936-762a10703edb"

    private func rows(_ json: String) throws -> [ResolvedVehicleAsset] {
        try JSONDecoder().decode([ResolvedVehicleAsset].self, from: Data(json.utf8))
    }

    // ─── Assets ──────────────────────────────────────────────────────────────

    func testCurrentMarkIsLabelledAsCurrentNotAsEvidence() throws {
        let r = try rows("""
        [{"vehicle_id":"a","role":"make","file_path":"/stacks/makes/ford-wordmark.svg","mime":"image/svg+xml","tone":"original",
          "viewport":"0 0 100 40","source_width":null,"source_height":null,"match_level":"make_current_mark","match_rank":5,
          "year_start":2025,"year_end":null,"era_basis":"current_at_pin","label":"Ford wordmark","source_url":null,"origin":"catalogue"}]
        """)[0]
        XCTAssertEqual(r.matchLine, "The make's current mark")
        XCTAssertEqual(r.eraLine, "model years 2025+")
        XCTAssertEqual(r.url?.absoluteString, "https://nuke.ag/stacks/makes/ford-wordmark.svg")
        XCTAssertEqual(r.stem, "ford-wordmark")
        XCTAssertNil(r.crop, "an SVG viewBox is not a crop")
    }

    func testNoMatchMeansTypeNotALogo() throws {
        let r = try rows("""
        [{"vehicle_id":"b","role":"make","file_path":null,"mime":null,"tone":null,"viewport":null,"source_width":null,
          "source_height":null,"match_level":"none","match_rank":99,"year_start":null,"year_end":null,"era_basis":null,
          "label":null,"source_url":null,"origin":null}]
        """)[0]
        XCTAssertNil(r.url)
        XCTAssertEqual(r.matchLine, "No dated art")
        XCTAssertNil(r.eraLine)
    }

    func testRasterViewportIsACropAndEvidencedRangesRead() throws {
        let r = try rows("""
        [{"vehicle_id":"c","role":"model","file_path":"/stacks/makes/corvette-1963.jpg","mime":"image/jpeg","tone":null,
          "viewport":"120 40 600 180","source_width":1600,"source_height":1200,"match_level":"model_era","match_rank":3,
          "year_start":1963,"year_end":1967,"era_basis":"evidenced","label":null,"source_url":null,"origin":"catalogue"}]
        """)[0]
        XCTAssertEqual(r.crop, CGRect(x: 120, y: 40, width: 600, height: 180))
        XCTAssertEqual(r.eraLine, "1963–1967")
        XCTAssertEqual(r.matchLine, "Model and year")
    }

    func testEveryMatchLevelHasWords() {
        let levels = ["variant_era", "model_body_era", "model_era", "make_era", "make_current_mark", "none"]
        let lines = levels.map { level -> String in
            let json = """
            {"vehicle_id":"x","role":"make","match_level":"\(level)"}
            """
            return (try? JSONDecoder().decode(ResolvedVehicleAsset.self, from: Data(json.utf8)))?.matchLine ?? ""
        }
        XCTAssertEqual(Set(lines).count, levels.count, "each level reads differently")
        XCTAssertFalse(lines.contains(""))
    }

    func testDatedVectorsAreBundled() {
        for stem in ["ford-oval-print-commons", "porsche-lettering-commons", "k5-blazer-reference-pair-924a1de7d4cb"] {
            XCTAssertNotNil(UIImage(named: "DatedIdentity-" + stem), stem)
        }
    }

    // ─── Graph ───────────────────────────────────────────────────────────────

    func testFoldKeysRoundTrip() {
        let folds: [GraphFold] = [.sources, .events, .organizations, .people, .cohort, .art, .cohortYear(1965),
                                  .person(username: "MayberryMotors")]
        for f in folds { XCTAssertEqual(GraphFold(key: f.key), f, f.key) }
        XCTAssertNil(GraphFold(key: "cohort:sixty-five"))
        XCTAssertNil(GraphFold(key: "nonsense"))
    }

    func testFoldRoutesAreDistinctPagesInTheTrail() {
        let a = VehicleFieldRoute(vehicleId: car, kind: .graph(.cohortYear(1965)))
        let b = VehicleFieldRoute(vehicleId: car, kind: .graph(.cohortYear(1966)))
        let c = VehicleFieldRoute(vehicleId: car, kind: .graph(.cohort))
        XCTAssertNotEqual(a, b)
        XCTAssertNotEqual(a, c)
        XCTAssertEqual(a.title, "1965 sales")
        let org = VehicleFieldRoute(vehicleId: car, kind: .actor(ActorRoute(kind: "organization", id: "o1", name: "Mecum")))
        XCTAssertTrue(org.id.hasSuffix("|actor:organization:o1"))

        var stored: [VehicleFieldRoute] = []
        let trail = VehicleFieldTrail(routes: [c], compact: false) { stored = $0 }
        trail.open(a, from: 0)
        XCTAssertEqual(stored, [c, a], "Cohort → a year folds one level deeper")
        trail.open(org, from: -1)
        XCTAssertEqual(stored, [org], "opened from the card, a node replaces the trail")
    }

    func testDebugTrailParsesChains() {
        let kinds = GraphFold.debugTrail("overview, cohort ,cohort:1965,bogus")
        XCTAssertEqual(kinds.count, 3)
        if case .overview = kinds[0] {} else { XCTFail("overview first") }
        if case .graph(.cohortYear(1965)) = kinds[2] {} else { XCTFail("year fold last") }
    }

    func testEdgesDecodeAndUnreadableGroupsStayNeedsData() throws {
        let json = """
        {"sources":[{"source_id":null,"slug":"bat","name":"Bring a Trailer","kind":"sale_result","n":1,"latest":null},
                    {"slug":"nuke-vision","name":"Nuke Vision","kind":"condition","n":250,"latest":"2026-07-15"}],
         "events":[{"event_type":"pending_analysis","n":1,"first_at":null,"last_at":null}],
         "organizations":null,
         "owners":{"n":2,"current_n":1,"verified_n":0},
         "contributors":{"n":55,"comments":134,"top":[{"username":"MayberryMotors","n":14,"latest":null}]}}
        """
        let e = try JSONDecoder().decode(VehicleGraphEdges.self, from: Data(json.utf8))
        XCTAssertEqual(e.sourceRows, 251)
        XCTAssertEqual(e.eventRows, 1)
        XCTAssertEqual(e.people, 57)
        let nodes = GraphNode.nodes(edges: e, cohort: 92, comparables: 52, art: nil, artResolved: false, year: 1965)
        let org = nodes.first { $0.id == "organizations" }
        XCTAssertNil(org?.count, "not readable is not zero")
        XCTAssertEqual(org?.detail, "Needs data")
        let art = nodes.first { $0.id == "art" }
        XCTAssertNil(art?.count)
        XCTAssertEqual(art?.detail, "Pending resolver")
        XCTAssertEqual(nodes.first { $0.id == "comparables" }?.fold, .cohortYear(1965))
    }

    func testNodeSizeGrowsWithCountAndIsCapped() {
        func d(_ n: Int?) -> CGFloat { GraphNode(id: "x", label: "x", count: n, detail: nil, fold: .sources).diameter }
        XCTAssertEqual(d(nil), 40)
        XCTAssertLessThan(d(1), d(500))
        XCTAssertEqual(d(10_000_000), 84)
    }
}
