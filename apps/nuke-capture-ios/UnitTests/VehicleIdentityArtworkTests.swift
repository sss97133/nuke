import XCTest
@testable import NukeCapture

final class VehicleIdentityArtworkTests: XCTestCase {
    func testCatalogueOnlySelectsExactMakeModelAndDatedEra() {
        let corvette = VehicleIdentityArtwork.catalogue(year: 1963, make: "Chevrolet", model: "Corvette")
        XCTAssertEqual(corvette.make?.url.lastPathComponent, "chevrolet-corvette-brochure-1963.jpg")
        XCTAssertEqual(corvette.model?.url.lastPathComponent, "corvette-script-1963-1965.png")
        XCTAssertNotNil(corvette.model?.sourceURL)
        XCTAssertNil(VehicleIdentityArtwork.catalogue(year: 1966, make: "Chevrolet", model: "Corvette").model)
        XCTAssertNil(VehicleIdentityArtwork.catalogue(year: 1963, make: "Chevrolet", model: "Corvette Tribute").model)
        XCTAssertNil(VehicleIdentityArtwork.catalogue(year: 1963, make: "Ford", model: "Corvette").model)
        XCTAssertNil(VehicleIdentityArtwork.catalogue(year: nil, make: "Chevrolet", model: "Corvette").model)

        XCTAssertEqual(VehicleIdentityArtwork.catalogue(year: 1984, make: "Chevrolet", model: "K5 Blazer").model?.url.lastPathComponent,
                       "chevrolet-k5-blazer-emblem-1981-1988.jpg")
        XCTAssertNil(VehicleIdentityArtwork.catalogue(year: 1984, make: "Chevrolet", model: "S-10 Blazer").model)
    }

    func testUnlinkedReaderNeedsStructuredIdentityAndNeverRestoresKnownIDArtwork() {
        typealias Subject = VehicleIdentityArtwork.Subject
        let unlinked = Subject(vehicleID: nil, year: 1963, make: "Chevrolet", model: "Corvette")
        XCTAssertEqual(unlinked.unlinkedArtwork.model?.url.lastPathComponent, "corvette-script-1963-1965.png")
        XCTAssertFalse(Subject(vehicleID: nil, year: 1963, make: "Chevrolet", model: nil)
            .unlinkedArtwork.allowsBundledMake)
        XCTAssertFalse(Subject(vehicleID: nil, year: nil, make: "Chevrolet", model: "Corvette")
            .unlinkedArtwork.allowsBundledMake)
        let known = Subject(vehicleID: "75f11117-63f8-401f-a600-0315bbe03904", year: 1963,
                            make: "Chevrolet", model: "Corvette")
        XCTAssertNil(known.unlinkedArtwork.model)
        XCTAssertFalse(known.unlinkedArtwork.allowsBundledMake)
    }

    func testUnlinkedArtworkRequiresCompleteStructuredIdentity() {
        let cohort = VehicleIdentityArtwork.Subject(vehicleID: nil, year: 1963, make: "Chevrolet", model: "Corvette")
        XCTAssertNotNil(cohort.unlinkedArtwork.model)
        let missingYear = VehicleIdentityArtwork.Subject(vehicleID: nil, year: nil, make: "Chevrolet", model: "Corvette")
        XCTAssertNil(missingYear.unlinkedArtwork.model)
        XCTAssertFalse(missingYear.unlinkedArtwork.allowsBundledMake)
        let vehicle = VehicleIdentityArtwork.Subject(vehicleID: UUID().uuidString, year: 1963,
                                                     make: "Chevrolet", model: "Corvette")
        XCTAssertNil(vehicle.unlinkedArtwork.model)
        XCTAssertFalse(vehicle.unlinkedArtwork.allowsBundledMake)
    }

    func testRecordedModelSuffixSurvivesCanonicalArtworkQualification() throws {
        let id = UUID()
        let decoder = JSONDecoder()
        var header = try decoder.decode(VehicleHeaderRow.self, from: Data("""
            {"id":"\(id)","year":1984,"make":"Chevrolet","model":"K10 SWB","normalized_model":"K10","trim":"Custom"}
            """.utf8))
        let read = try decoder.decode(VehicleIdentityArtwork.Read.self, from: Data("""
            {"vehicle_id":"\(id)","presentation":{"version":1,"managed":false,
             "identity_snapshot":{"year":1984,"make":"Chevrolet","model":"K10"},"roles":[]}}
            """.utf8))
        XCTAssertTrue(read.artwork(for: header.artworkSubject).allowsBundledMake)
        XCTAssertEqual(header.title, "1984 CHEVROLET K10 SWB CUSTOM")
        XCTAssertEqual(header.printedModelSuffix, "SWB")
        XCTAssertEqual(VehicleIdentity.tokens(.init(year: 1984, make: "Chevrolet", model: "K10 SWB",
                                                    normalized_model: "K10", trim: "Custom")).all,
                       ["1984", "Chevrolet", "K10 SWB", "Custom"])

        let initial = header
        header.normalized_model = nil
        XCTAssertFalse(read.artwork(for: header.artworkSubject).allowsBundledMake)
        XCTAssertFalse(initial.matchesShareTitle(header))
        header.normalized_model = "K1"
        XCTAssertNil(header.printedModelSuffix)
        XCTAssertFalse(read.artwork(for: header.artworkSubject).allowsBundledMake)
    }

    func testManagedAbsenceAndStaleIdentityCannotRestoreCatalogueArt() throws {
        let id = "75f11117-63f8-401f-a600-0315bbe03904"
        let data = Data("""
            {"vehicle_id":"\(id)","presentation":{"version":1,"managed":true,
             "identity_snapshot":{"year":1963,"make":"Chevrolet","model":"Corvette"},"roles":[]}}
            """.utf8)
        let subject = VehicleIdentityArtwork.Subject(vehicleID: id, year: 1963, make: "Chevrolet", model: "Corvette")
        let managed = try JSONDecoder().decode(VehicleIdentityArtwork.Read.self, from: data).artwork(for: subject)
        XCTAssertNil(managed.make)
        XCTAssertNil(managed.model)
        XCTAssertFalse(managed.allowsBundledMake)

        let unmanagedData = Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "true", with: "false").utf8)
        let unmanaged = try JSONDecoder().decode(VehicleIdentityArtwork.Read.self, from: unmanagedData)
        XCTAssertNotNil(unmanaged.artwork(for: subject).model)

        let stale = unmanaged.artwork(for: .init(vehicleID: id, year: 1964, make: "Chevrolet", model: "Corvette"))
        XCTAssertNil(stale.model)
        XCTAssertFalse(stale.allowsBundledMake)
    }
}
