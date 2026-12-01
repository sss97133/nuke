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

    func testGapActionLabelsAreConcrete() {
        XCTAssertEqual(FieldGapAction.scanVIN.label, "Scan VIN plate")
        XCTAssertEqual(FieldGapAction.photographTitle.label, "Photograph title")
        XCTAssertEqual(FieldGapAction.addValue(field: "year").label, "Add what you know")
    }
}
