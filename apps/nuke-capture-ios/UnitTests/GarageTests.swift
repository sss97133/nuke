// GarageTests.swift — the garage's readers decode their live shapes, and ownership stays the server's
// word: an owned vehicle offers "Post a job", a contribution or past car does not.

import XCTest
@testable import NukeCapture

final class GarageTests: XCTestCase {
    private let clock = Date(timeIntervalSince1970: 1_792_400_000)

    private func garage() throws -> [GarageVehicle] {
        try JSONDecoder().decode([GarageVehicle].self, from: Data(GarageFixtures.garage.utf8))
    }

    func testUnorganizedCountAtTheCapReadsAsAtLeast() throws {
        guard case .loaded(let capped) = GarageReaders.unorganizedLoad(from: Data(GarageFixtures.unorganizedAtCap.utf8), readAt: clock) else {
            return XCTFail("a bare integer decodes")
        }
        XCTAssertTrue(capped.atCap)
        XCTAssertEqual(capped.value, "\(1000.formatted())+")
        XCTAssertTrue(capped.coverage.hasPrefix("your uploads from any source, counted to \(1000.formatted()) · as of "))

        guard case .loaded(let some) = GarageReaders.unorganizedLoad(from: Data(GarageFixtures.unorganizedSome.utf8), readAt: clock) else {
            return XCTFail("a bare integer decodes")
        }
        XCTAssertFalse(some.atCap)
        XCTAssertEqual(some.value, "37")
    }

    func testUnorganizedCountThatIsNotANumberRefuses() {
        guard case .refused(let r) = GarageReaders.unorganizedLoad(from: Data(#"{"n":3}"#.utf8), readAt: clock) else {
            return XCTFail("no count is invented")
        }
        XCTAssertEqual(r.reader, "my_unorganized_photo_count")
        XCTAssertEqual(r.kind, .failed)
    }

    func testVehicleRowKeepsIdentityAndVisibilityOnly() throws {
        guard case .loaded(let row) = GarageReaders.vehicleRowLoad(from: Data(GarageFixtures.vehicleRow.utf8)) else {
            return XCTFail("the whole row decodes")
        }
        XCTAssertEqual(row.title, "1966 Fixture Coupe")
        XCTAssertTrue(row.isPublic)
        XCTAssertEqual(GarageCopy.visibility(row), "Public — anyone can open its profile")
        XCTAssertNil(GarageCopy.removal(row))
    }

    func testVehicleRowMissingFlagIsPrivateAndMergeIsSaid() throws {
        guard case .loaded(let row) = GarageReaders.vehicleRowLoad(from: Data(GarageFixtures.vehicleRowPrivateMerged.utf8)) else {
            return XCTFail("the row decodes")
        }
        XCTAssertEqual(row.title, "Fixture Pickup Custom")
        XCTAssertFalse(row.isPublic)
        XCTAssertEqual(GarageCopy.visibility(row), "Private — only you and accounts it's shared with")
        XCTAssertEqual(GarageCopy.removal(row), "Merged into another vehicle record")
    }

    func testHiddenVehicleRowIsUnavailableNotEmpty() {
        guard case .refused(let r) = GarageReaders.vehicleRowLoad(from: Data(GarageFixtures.vehicleRowHidden.utf8)) else {
            return XCTFail("null is a refusal")
        }
        XCTAssertEqual(r.kind, .unavailable)
        XCTAssertEqual(r.title, "Vehicle not available")
    }

    func testSectionsFollowTheServersRelationships() throws {
        let s = GarageSections(try garage())
        XCTAssertEqual(s.owned.map(\.make), ["Fixture"])
        XCTAssertEqual(s.owned.map(\.model), ["Coupe"])
        XCTAssertEqual(s.previouslyOwned.map(\.model), ["Roadster"])
        XCTAssertEqual(s.contributed.map(\.model), ["Hot Rod"])
        XCTAssertTrue(s.other.isEmpty)
        XCTAssertEqual(s.total, 3)
        XCTAssertEqual(s.parts, "1 owned · 1 previously owned · 1 contributed")
        XCTAssertTrue(s.coverage(readAt: clock).hasPrefix("3 vehicles in your garage: 1 owned · 1 previously owned · 1 contributed · as of "))
        XCTAssertTrue(s.coverage(readAt: clock, cachedAt: clock).hasSuffix(", may be out of date"))
        XCTAssertEqual(GarageSections([]).parts, "", "an empty garage counts nothing")
    }

    func testOwnerPostsAJobContributorOrdersAnInspection() throws {
        let rows = try garage()
        let owned = try XCTUnwrap(rows.first { $0.relationship == "owner" })
        let past = try XCTUnwrap(rows.first { $0.relationship == "previously_owned" })
        let contributed = try XCTUnwrap(rows.first { $0.relationship == "contributor" })
        XCTAssertEqual(GarageRelation.postEntry(owned, signedIn: true), .post)
        XCTAssertEqual(GarageRelation.postEntry(past, signedIn: true), .inspect)
        XCTAssertEqual(GarageRelation.postEntry(contributed, signedIn: true), .inspect)
        XCTAssertEqual(GarageRelation.postEntry(owned, signedIn: false), .none)
        XCTAssertEqual(GarageRelation.line(owned), "Owned")
        XCTAssertEqual(GarageRelation.line(contributed), "Your photos or records")
        XCTAssertEqual(GarageRelation.line(past), "Previously owned")
    }

    func testDisputedStatementTakesTheCarOutOfOwned() throws {
        let corrections = try JSONDecoder().decode([GarageOwnerCorrection].self, from: Data(GarageFixtures.disputedOwnerStatement.utf8))
        let rows = GarageVehicle.applying(corrections, to: try garage())
        let s = GarageSections(rows)
        XCTAssertTrue(s.owned.isEmpty)
        XCTAssertEqual(s.other.map(\.relationship), ["claimed_interest"])
        XCTAssertEqual(s.other.first?.label, "Claimed interest")
        XCTAssertEqual(s.parts, "1 other interest · 1 previously owned · 1 contributed")
        let claimed = try XCTUnwrap(s.other.first?.vehicles.first)
        XCTAssertEqual(GarageRelation.postEntry(claimed, signedIn: true), .inspect)
    }

    func testStatementOnlyVehicleJoinsForReview() throws {
        let metadata = [
            GarageReaders.Metadata(id: "00000000-0000-4000-8000-000000000001", year: 1966, make: "Fixture", model: "coupe",
                                   normalized_model: "Coupe", trim: nil, vin: "FIXTUREVIN0000001", primary_image_url: nil, image_count: 1863),
            GarageReaders.Metadata(id: "00000000-0000-4000-8000-000000000009", year: 1972, make: "Fixture", model: "Wagon",
                                   normalized_model: nil, trim: nil, vin: nil, primary_image_url: nil, image_count: nil),
        ]
        let rows = GarageReaders.merging(metadata, into: try garage())
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(rows.first { $0.vehicle_id.hasSuffix("0001") }?.vin, "FIXTUREVIN0000001")
        let review = try XCTUnwrap(rows.first { $0.vehicle_id.hasSuffix("0009") })
        XCTAssertEqual(review.relationship, "relationship_review")
        XCTAssertFalse(GarageRelation.isOwned(review))
    }

    func testGetWorkDoneOffersOnlyOwnedVehicles() throws {
        let targets = try JSONDecoder().decode([SupabaseService.RelinkTarget].self, from: Data(GarageFixtures.garage.utf8))
        XCTAssertEqual(targets.count, 3)
        XCTAssertEqual(ClientFaceSection.postable(targets).map(\.model), ["Coupe"])
    }

    func testOwnerStatementNeverMakesAContributionOwned() throws {
        let corrections = try JSONDecoder().decode([GarageOwnerCorrection].self, from: Data(GarageFixtures.ownerStatementOnContribution.utf8))
        let rows = GarageVehicle.applying(corrections, to: try garage())
        let k20 = try XCTUnwrap(rows.first { $0.vehicle_id.hasSuffix("0003") })
        XCTAssertEqual(k20.relationship, "contributor", "the server's relationship stands")
        XCTAssertFalse(GarageRelation.isOwned(k20))
        XCTAssertEqual(GarageRelation.postEntry(k20, signedIn: true), .inspect)
        XCTAssertEqual(k20.relationshipDetail, "You stated: owner", "the statement is shown as its own fact")
        let s = GarageSections(rows)
        XCTAssertEqual(s.owned.map(\.model), ["Coupe"])
        XCTAssertEqual(s.contributed.map(\.model), ["Hot Rod"])
    }

    func testOwnerStatementOnAServerOwnedCarKeepsItOwned() throws {
        let statement = GarageFixtures.ownerStatementOnContribution
            .replacingOccurrences(of: "000000000003", with: "000000000001")
        let corrections = try JSONDecoder().decode([GarageOwnerCorrection].self, from: Data(statement.utf8))
        let owned = try XCTUnwrap(GarageVehicle.applying(corrections, to: try garage()).first { $0.vehicle_id.hasSuffix("0001") })
        XCTAssertEqual(owned.relationship, "owner")
    }

    func testDocumentingHasItsOwnLabelBesideContributions() throws {
        let rows = try JSONDecoder().decode([GarageVehicle].self, from: Data(GarageFixtures.garageWithDocumenting.utf8))
        let s = GarageSections(rows)
        XCTAssertEqual(s.documenting.map(\.model), ["356C"])
        XCTAssertTrue(s.other.isEmpty, "documenting is not an interest")
        XCTAssertEqual(s.owned.map(\.model), ["Coupe"])
        XCTAssertEqual(s.parts, "1 owned · 1 contributed · 1 documenting")
        let car = try XCTUnwrap(s.documenting.first)
        XCTAssertEqual(car.relationshipLabel, "Documenting")
        XCTAssertEqual(GarageRelation.line(car), "You're documenting it")
        XCTAssertEqual(GarageRelation.postEntry(car, signedIn: true), .inspect)
    }

    func testANewAccountsGarageShowsNoPhotoRowsUntilThereIsSomethingToSort() throws {
        let empty = OwnGarage(vehicles: [], unresolved: [])
        func shows(_ garage: OwnGarage?, failed: Bool = false, _ photos: JobLoad<UnorganizedPhotos>) -> Bool {
            GarageView.showsUtilities(garage: garage, failed: failed, photos: photos)
        }
        XCTAssertFalse(shows(nil, .loading), "nothing is said before the garage is read")
        XCTAssertTrue(shows(nil, failed: true, .loading), "a failed read keeps the way to the photos")
        XCTAssertFalse(shows(empty, .loading))
        XCTAssertFalse(shows(empty, .loaded(UnorganizedPhotos(count: 0, readAt: clock))))
        XCTAssertTrue(shows(empty, .loaded(UnorganizedPhotos(count: 3, readAt: clock))))
        XCTAssertTrue(shows(OwnGarage(vehicles: try garage(), unresolved: []), .loading))
    }

    /// "This is my car" about a car Nuke already held: the garage knows it only by that statement.
    func testACarYouSaidIsYoursReadsAsReportedAndNeverOwned() throws {
        let statement = """
        [{"id":"c9","vehicle_id":"00000000-0000-4000-8000-000000000009",
          "correction":{"relationship":{"roles":["owner_current"],"ownership_denied":false,"title_status":"unknown",
                                        "disputed":false,"start_date":null,"end_date":null}},
          "observed_at":"2026-12-25T00:00:00+00:00","cover_image_url":null}]
        """
        func car(_ json: String) throws -> GarageVehicle {
            let said = try JSONDecoder().decode([GarageOwnerCorrection].self, from: Data(json.utf8))
            let record = GarageReaders.Metadata(id: "00000000-0000-4000-8000-000000000009", year: 1972, make: "Fixture", model: "Wagon",
                                                normalized_model: nil, trim: nil, vin: nil, primary_image_url: nil, image_count: nil)
            return try XCTUnwrap(GarageVehicle.applying(said, to: GarageReaders.merging([record], into: [])).first)
        }
        let mine = try car(statement)
        XCTAssertFalse(GarageRelation.isOwned(mine))
        XCTAssertEqual(GarageRelation.line(mine), "Reported owner")
        XCTAssertEqual(GarageCardText.relationship(mine), "Reported owner", "said once, not again as a statement")
        XCTAssertEqual(GarageSections([mine]).parts, "1 reported as yours")
        XCTAssertEqual(GarageRelation.postEntry(mine, signedIn: true), .inspect)

        let disputed = try car(statement.replacingOccurrences(of: "\"disputed\":false", with: "\"disputed\":true"))
        XCTAssertFalse(GarageRelation.isReported(disputed))
        XCTAssertEqual(GarageSections([disputed]).parts, "1 other interest")
    }

    /// A car the account typed in: the server says "profile_record" today and "owner_reported" once it reads the report.
    func testACarYouAddedIsSaidAsYoursToReportAndNeverOwned() throws {
        func added(_ relationship: String) -> GarageVehicle {
            GarageVehicle(vehicle_id: "added-\(relationship)", year: 1973, make: "Fixture", model: "Coupe", trim_name: nil,
                          image_url: nil, current_value: nil, image_count: 0, relationship: relationship)
        }
        let reported = added("owner_reported"), record = added("profile_record")
        XCTAssertEqual(GarageRelation.line(reported), "Reported owner")
        XCTAssertEqual(GarageRelation.line(record), "Added by you")
        XCTAssertEqual(GarageCardText.relationship(reported), "Reported owner")
        XCTAssertEqual(GarageCardText.relationship(record), "Added by you")
        for car in [reported, record] {
            XCTAssertFalse(GarageRelation.isOwned(car))
            XCTAssertEqual(GarageRelation.postEntry(car, signedIn: true), .inspect)
        }
        XCTAssertEqual(GarageSections([reported]).parts, "1 reported as yours")
        XCTAssertEqual(GarageSections([record]).parts, "1 added by you")
        XCTAssertEqual(GarageSections(try garage() + [reported]).parts,
                       "1 owned · 1 reported as yours · 1 previously owned · 1 contributed")
    }
}
