import XCTest
@testable import NukeCapture

final class WorkingConceptSummaryTests: XCTestCase {
    func testFixtureReadsConceptsWithoutRecordingPublication() throws {
        XCTAssertTrue(FixtureBackend.isReader("vehicle_working_concepts"))
        XCTAssertFalse(FixtureBackend.isReader("publish_vehicle_working_concept"))
        let url = FixtureBackend.baseURL.appendingPathComponent("rest/v1/rpc/vehicle_working_concepts")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Data(#"{"p_vehicle_id":"11111111-1111-4111-a111-111111111111","p_summary_only":true}"#.utf8)
        let (status, body) = FixtureBackend.respond(request)
        XCTAssertEqual(status, 200)
        let result = try JSONDecoder().decode(WorkingConceptSummary.self, from: body)
        XCTAssertFalse(result.can_publish)
        XCTAssertTrue(result.proposals.isEmpty)
    }

    func testEmptyGuestAndPublishedDestinations() throws {
        let vehicle = try XCTUnwrap(UUID(uuidString: "11111111-1111-4111-a111-111111111111"))
        let revision = try XCTUnwrap(UUID(uuidString: "22222222-2222-4222-a222-222222222221"))
        let empty = WorkingConceptSummary(can_publish: true, proposals: [])
        XCTAssertNil(empty.destination(for: vehicle, signedIn: false))
        XCTAssertEqual(empty.destination(for: vehicle, signedIn: true)?.url.fragment, "working-concepts")
        XCTAssertNil(WorkingConceptSummary(can_publish: false, proposals: []).destination(for: vehicle, signedIn: true))

        let study = WorkingConceptSummary.Proposal(id: revision, title: "Working grille study")
        let single = WorkingConceptSummary(can_publish: false, proposals: [study])
        let destination = try XCTUnwrap(single.destination(for: vehicle, signedIn: false))
        XCTAssertEqual(destination.title, study.title)
        XCTAssertEqual(destination.url.path, "/vehicle/" + vehicle.uuidString.lowercased())
        XCTAssertEqual(destination.url.fragment, "working-concept-" + revision.uuidString.lowercased())
        let others = WorkingConceptSummary(can_publish: false, proposals: [study, .init(id: UUID(), title: "Second proposal")])
        XCTAssertEqual(others.destination(for: vehicle, signedIn: false)?.url.fragment, "working-concepts")
    }
    func testOlderZIPResponsesDoNotAdvertiseAnUnpublishedConcept() throws {
        let row = #"{"id":"00000000-0000-4000-8000-000000001984","year":1984,"model":"K10","source":"photo"}"#
        let hit = try JSONDecoder().decode(RecordedZIPSearch.Hit.self, from: Data(row.utf8))
        XCTAssertTrue(hit.workingConcepts.isEmpty)
    }

    func testOnlyMediaWithTheAdvertisedLengthAndDigestIsDisplayed() {
        let media = WorkingConceptMedia(role: "exterior",
            sha256: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", byte_count: 3, content_type: "image/png")
        XCTAssertTrue(media.matches(Data("abc".utf8)))
        XCTAssertFalse(media.matches(Data("abd".utf8)))
        XCTAssertFalse(media.matches(Data("ab".utf8)))
    }

    func testBriefKeepsTheAuthorHeadingAndBulletsWhenThereIsNoBlankLineBetweenThem() {
        let document = WorkingConceptBrief(text: "# Study\n\n## Design direction\n- Original trim\n- Retain the grille", title: "Study")
        XCTAssertEqual(document.blocks.map { String($0.text.characters) }, ["Design direction", "Original trim", "Retain the grille"])
        XCTAssertTrue(document.blocks[0].heading)
        XCTAssertEqual(document.blocks[1].marker, "•")
    }

}
