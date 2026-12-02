import XCTest
@testable import NukeCapture

final class WorkingConceptSummaryTests: XCTestCase {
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
}
