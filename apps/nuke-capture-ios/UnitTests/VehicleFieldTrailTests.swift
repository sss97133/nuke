import XCTest
@testable import NukeCapture

/// The vehicle's field trail: the pages opened beside the card (split) or pushed (compact). It must
/// survive a fold (same routes, either layout) and open/close one level at a time.
final class VehicleFieldTrailTests: XCTestCase {
    private let car = "6fb54df9-b680-4234-a7c4-df8e78883c83"

    private func provenance(_ field: String) -> VehicleFieldRoute {
        VehicleFieldRoute(vehicleId: car, kind: .provenance(SpecDrill(label: field.capitalized, value: "1965", field: field)))
    }

    func testRouteIdentityIsVehicleAndField() {
        XCTAssertEqual(provenance("year"), provenance("year"))
        XCTAssertNotEqual(provenance("year"), provenance("make"))
        let other = VehicleFieldRoute(vehicleId: "other", kind: .provenance(SpecDrill(label: "Year", value: "1965", field: "year")))
        XCTAssertNotEqual(provenance("year"), other, "the same field on another car is another page")
        XCTAssertTrue(VehicleFieldRoute(vehicleId: car, kind: .overview).id.hasSuffix("|overview"))
    }

    func testOpenFromALevelDropsWhatWasAboveIt() {
        var stored: [VehicleFieldRoute] = []
        func trail() -> VehicleFieldTrail { VehicleFieldTrail(routes: stored, compact: true) { stored = $0 } }

        trail().open(provenance("year"), from: -1)            // the card opens Year
        trail().open(provenance("make"), from: 0)             // Year's page opens Make
        XCTAssertEqual(stored.map(\.id), [provenance("year").id, provenance("make").id])

        trail().open(provenance("model"), from: 0)            // Year's page again: Make is replaced
        XCTAssertEqual(stored.map(\.id), [provenance("year").id, provenance("model").id])

        trail().open(provenance("paint"), from: -1)           // the card again: a new root
        XCTAssertEqual(stored.map(\.id), [provenance("paint").id])
    }

    func testTheSameTrailServesBothLayouts() {
        let routes = [provenance("year"), provenance("make")]
        let split = VehicleFieldTrail(routes: routes, compact: false) { _ in }
        let compact = VehicleFieldTrail(routes: routes, compact: true) { _ in }
        XCTAssertEqual(split.routes.map(\.id), compact.routes.map(\.id), "a fold keeps every open level")
    }

    func testTheModelKeepsTheTrailAcrossARebuiltScene() async {
        await MainActor.run {
            let nav = NukeNavigationModel()
            nav.marketFields.routes = [provenance("year")]
            nav.destination = .garage
            nav.garageFields.routes = [provenance("paint")]
            nav.carFields.routes = [provenance("make")]
            XCTAssertEqual(nav.marketFields.routes.map(\.id), [provenance("year").id])
            XCTAssertEqual(nav.carFields.routes.map(\.id), [provenance("make").id])
            XCTAssertEqual(nav.garageFields.routes.map(\.id), [provenance("paint").id])
            XCTAssertTrue(nav.inboxFields.routes.isEmpty)
            XCTAssertTrue(nav.photoFields.routes.isEmpty)
            XCTAssertTrue(NukeNavigationModel().marketFields.routes.isEmpty)
            XCTAssertEqual(nav.destination, .garage)
        }
    }

    func testCoverageDecodesTheLiveFunctionShape() throws {
        let json = """
        {"source_mix":[{"source":"bat","n":12},{"source":"unknown","n":3}],"population":15,
         "vin_recorded":9,"vin_from_photo":2,"year_sourced":11,"year_conf_median":0.9,"title_recorded":4}
        """
        let c = try JSONDecoder().decode(CohortCoverage.self, from: Data(json.utf8))
        XCTAssertEqual(c.population, 15)
        XCTAssertEqual(c.vin_recorded, 9)
        XCTAssertEqual(c.source_mix?.first, CohortCoverage.Source(source: "bat", n: 12))
    }
}
