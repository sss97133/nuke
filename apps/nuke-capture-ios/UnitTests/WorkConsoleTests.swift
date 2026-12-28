import XCTest
@testable import NukeCapture

final class WorkConsoleTests: XCTestCase {
    private func orders(_ json: String) throws -> [JobRow] {
        try JobReaders.decode(MyWorkOrders.self, from: Data(json.utf8)).rows
    }

    /// The public reader has no workload. Its as_of changes each time someone visits.
    func testReadTimeCanNeverBecomeAJobEdit() throws {
        let cases = try orders(#"""
        {"rows":[{"work_order_id":"one","as_of":"2026-12-27T14:57:06Z"},
                 {"work_order_id":"two","as_of":"2026-12-27T14:58:06Z","workload":{"updated_at":"unreadable"}},
                 {"work_order_id":"three"}]}
        """#)
        XCTAssertEqual(cases.count, 3)
        XCTAssertEqual(cases[0].clockLabel, "Checked Dec 27, 2026 14:57 UTC")
        XCTAssertEqual(cases[1].clockLabel, "Checked Dec 27, 2026 14:58 UTC")
        XCTAssertNil(cases[2].clockLabel)
        XCTAssertEqual(VehicleWorkCard.ordered(cases).map(\.workOrderId), ["one", "two", "three"])
    }

    func testCompletionEvidenceCanBePartialWithoutAnOrderStatus() throws {
        let cases = try orders(#"{"rows":[{"work_order_id":"one","stage_states":{"completion":"partial"}}]}"#)
        XCTAssertEqual(cases.first?.statusLabel, "Partial completion record")
        XCTAssertEqual(cases.first?.inHistory, false)
    }

    func testCurrentReportAndHistoricalStatusOverrideIncompleteStagesIndependently() throws {
        let cases = try orders(#"""
        {"rows":[
            {"work_order_id":"legacy","stage_states":{"completion":"recorded"}},
            {"work_order_id":"completed","stage_states":{"completion":"status_only"},
             "workload":{"disposition":"history","recorded_status":"completed","updated_at":"2026-08-08T10:15:00Z"}},
            {"work_order_id":"cancel","stage_states":{"completion":"absent"},
             "workload":{"disposition":"history","recorded_status":"cancelled"}},
            {"work_order_id":"report","stage_states":{"completion":"recorded"},
             "workload":{"disposition":"current","recorded_status":"completed","updated_at":"2026-11-10T11:30:00Z"}},
            {"work_order_id":"active","stage_states":{"completion":"absent"},
             "workload":{"disposition":"current","recorded_status":"in_progress","updated_at":"2026-11-10T13:00:00Z"}}
        ]}
        """#)
        XCTAssertEqual(cases.map(\.inHistory), [true, true, true, false, false])
        XCTAssertEqual(cases[1].clockLabel, "Updated Aug 8, 2026 10:15 UTC")
        XCTAssertEqual(cases[2].statusLabel, "Cancelled")
        XCTAssertEqual(cases[3].statusLabel, "Marked completed · still on the current list")
        XCTAssertEqual(cases[4].statusLabel, "In progress")
        XCTAssertEqual(VehicleWorkCard.ordered(cases).map(\.workOrderId), ["active", "report", "completed", "legacy", "cancel"])
    }
}
