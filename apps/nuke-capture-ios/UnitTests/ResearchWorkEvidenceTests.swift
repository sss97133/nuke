import XCTest
@testable import NukeCapture

final class ResearchWorkEvidenceTests: XCTestCase {
    func testExactWorkFieldsAndVisibleVehicleScope() throws {
        let evidence = try JSONDecoder().decode(ResearchWorkEvidence.self, from: Data(ResearchActivityFixtures.work.utf8))
        let car = try XCTUnwrap(UUID(uuidString: FixtureBackend.navigationVehicleId))
        XCTAssertTrue(evidence.selections(titles: [:]).isEmpty)
        let rows = evidence.selections(titles: [car: "Fixture coupe"])
        XCTAssertEqual(rows.map(\.witness.direction), ["for", "against"])
        let requested = try XCTUnwrap(rows.last?.witness)
        let performed = try XCTUnwrap(requested.counterparts.first)
        XCTAssertEqual(requested.jobField(requested.id)?.fragment, "job-specification-00000000-0000-4000-8000-00000000e904")
        XCTAssertEqual(requested.jobField(performed.id)?.absoluteString,
                       "https://nuke.ag/jobs/00000000-0000-4000-8000-00000000e901#job-specification-00000000-0000-4000-8000-00000000e903")
        XCTAssertEqual(ResearchWorkEvidence.words(performed.process_key), "MIG welding")
    }

    func testMalformedOrInaccessibleWitnessesCannotExposeDetails() throws {
        let original = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(ResearchActivityFixtures.work.utf8)) as? [String: Any])
        let rows = try XCTUnwrap(original["witnesses"] as? [[String: Any]])
        var inaccessible = rows[0], noPair = rows[1]
        inaccessible["viewer_is_performer"] = false; inaccessible["public_job"] = false
        noPair["compared_performed"] = []
        let data = try JSONSerialization.data(withJSONObject: ["total_witnesses": 3, "witnesses": [inaccessible, noPair, ["kind": "unknown"]]])
        let evidence = try JSONDecoder().decode(ResearchWorkEvidence.self, from: data)
        let car = try XCTUnwrap(UUID(uuidString: FixtureBackend.navigationVehicleId))
        XCTAssertTrue(evidence.selections(titles: [car: "Fixture coupe"]).isEmpty)
    }
}
