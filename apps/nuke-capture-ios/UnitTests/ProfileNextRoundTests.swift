// ProfileNextRoundTests.swift — profile round (2026-12-09): one title-backed owned count, and Latest
// work rows titled by the vehicle.

import XCTest
@testable import NukeCapture

final class ProfileNextRoundTests: XCTestCase {
    private func vehicle(_ id: String, _ cls: String) -> VehicleRelationshipsRead.Vehicle {
        .init(vehicle_id: id, year: nil, make: nil, model: nil, ownership_class: cls, roles: nil)
    }

    func testOwnedCountsOnlyTitleBackedVehicles() {
        // Skylar's builder reader: 4 owner (2 title, 2 purchase document), and the 1984 K10 is ambiguous
        // although an approved title backs it.
        let vehicles = [
            vehicle("k5", "owner"), vehicle("blazer", "owner"),
            vehicle("k2500", "owner"), vehicle("sub95", "owner"),
            vehicle("k10", "ambiguous"),
            vehicle("c1", "contributor"), vehicle("n1", "no_evidence"),
        ]
        let counts = TitleBackedOwnership.classes(vehicles: vehicles, counts: [:],
                                                  titleIds: ["k5", "blazer", "k10"])
        XCTAssertEqual(counts["owner"], 3)
        XCTAssertEqual(counts["ambiguous"], 2, "purchase-document owners without a title are unresolved")
        XCTAssertEqual(counts["contributor"], 1)
        XCTAssertEqual(counts["no_evidence"], 1)
    }

    func testUnknownTitlesLeaveTheReadersClasses() {
        let counts = ["owner": 4, "ambiguous": 40]
        XCTAssertEqual(TitleBackedOwnership.classes(vehicles: [vehicle("a", "owner")], counts: counts, titleIds: nil), counts)
    }

    func testGarageCountsLineMovesUntitledOwnersOutOfOwned() throws {
        let rows = try JSONDecoder().decode([GarageVehicle].self, from: Data(GarageFixtures.garage.utf8))
        var s = GarageSections(rows)
        let serverOwned = s.owned.map { $0.vehicle_id.lowercased() }
        s.titleIds = []
        XCTAssertEqual(s.ownedCount, 0)
        XCTAssertEqual(s.ownedWithoutTitle, serverOwned.count)
        XCTAssertFalse(s.parts.contains("\(serverOwned.count) owned"))
    }

    func testLatestWorkTitleIsYearMakeModelAndDropsWorkSession() {
        XCTAssertEqual(LatestWorkCopy.vehicleTitle(year: 1973, make: "Pontiac", model: "Firebird", fallback: "x"),
                       "1973 Pontiac Firebird")
        XCTAssertEqual(LatestWorkCopy.vehicleTitle(year: nil, make: "Ford", model: "3-Window Coupe (kit)", fallback: "x"),
                       "Ford 3-Window Coupe (kit)")
        XCTAssertEqual(LatestWorkCopy.vehicleTitle(year: nil, make: nil, model: nil, fallback: "VEHICLE"), "VEHICLE")
        XCTAssertNil(LatestWorkCopy.classification("work session"))
        XCTAssertEqual(LatestWorkCopy.classification("engine rebuild"), "engine rebuild")
    }
}
