import XCTest
@testable import NukeCapture

@MainActor
final class CaptureDeliveryReviewsTests: XCTestCase {
    typealias Reviews = CaptureDeliveryReviews
    private let owner = UUID()

    private func row(_ id: UUID, stage: String = "classified", attached: Bool = false,
                     terminal: String? = nil, car: UUID? = nil) -> CaptureUploadRow {
        var json: [String: Any] = ["image_id": id.uuidString, "stage": stage, "attached": attached]
        if let terminal { json["stage_detail"] = ["terminal": terminal] }
        if let car { json["vehicle_id"] = car.uuidString }
        return CaptureUploadRow(json: json)!
    }

    private func record(_ ids: [UUID], reason: String = "no_clear_lead",
                        account: UUID? = nil, status: String = "open") -> Reviews.Record {
        Reviews.Record(id: UUID(), user_id: account ?? owner, status: status, reason: reason, image_ids: ids)
    }

    private func photo(_ id: UUID) -> VehicleGalleryImage {
        VehicleGalleryImage(id: id, image_url: "https://fixture.invalid/photo", thumbnail_url: nil,
            is_primary: nil, taken_at: nil, labels: nil, ai_processing_status: nil,
            image_category: nil, created_at: nil, vision_gate_agent_reasoning: nil)
    }

    func testArrivalOrderAndOwnerImageKeysOnly() throws {
        let a = UUID(), b = UUID()
        let data = try JSONSerialization.data(withJSONObject: [
            ["user_id": owner.uuidString, "image_id": a.uuidString, "updated_at": "2026-12-01T10:00:00Z"],
            ["user_id": owner.uuidString, "image_id": b.uuidString, "updated_at": "2026-12-03T10:00:00Z"],
            ["user_id": owner.uuidString, "image_id": a.uuidString.lowercased()],
            ["user_id": owner.uuidString, "id": UUID().uuidString],
            ["user_id": UUID().uuidString, "image_id": UUID().uuidString]
        ])
        XCTAssertEqual(Reviews.deliveries(data, account: owner.uuidString)?.map(\.id), [a.uuidString, b.uuidString])
        XCTAssertNil(Reviews.deliveries(Data(), account: owner.uuidString))
    }

    func testNewestOpenPerImageWithoutUnioningSets() async throws {
        let a = UUID(), b = UUID(), c = UUID(), outside = UUID()
        let newest = record([a, a, b, outside])
        let older = record([b, c], reason: "score_below_threshold")
        let rows = [row(a), row(b), row(c)]
        let result = await Reviews.read(rows: rows, account: owner, current: { true }) { _, _ in
            [self.record([a], account: UUID()), self.record([c], status: "resolved"), newest, older]
        }
        XCTAssertEqual(result.count, 3)
        XCTAssertEqual(result.count(.noLead), 2)
        XCTAssertEqual(result.count(.belowThreshold), 1)
        XCTAssertNil(result.hold(for: row(outside)))
        let held = try XCTUnwrap(result.hold(for: row(a)))
        XCTAssertEqual(held.review, newest.id)
        let available = Dictionary(uniqueKeysWithValues: [a, b, c, outside].map { ($0.uuidString.lowercased(), photo($0)) })
        let photos = result.photosByReview(rows: [row(b), row(c), row(a), row(a), row(outside)], available: available)
        XCTAssertEqual(photos[held.review]?.map(\.id), [b, a])
        XCTAssertEqual(photos[older.id]?.map(\.id), [c])
        XCTAssertTrue(result.photosByReview(rows: [row(a)], available: [a.uuidString.lowercased(): photo(b)]).isEmpty)
        XCTAssertTrue(result.photosByReview(rows: [row(a, attached: true), row(b)], available: [:]).isEmpty)
    }

    func testBatchesDoNotAwardOtherChunksOrFetchThe201stDelivery() async {
        let ids = (0...200).map { _ in UUID() }
        var calls = 0
        let result = await Reviews.read(rows: ids.map { row($0) }, account: owner, current: { true }) { user, keys in
            XCTAssertEqual(user, self.owner)
            XCTAssertEqual(keys.count, 50)
            calls += 1
            return [self.record(keys + [ids.last!])]
        }
        XCTAssertEqual(calls, 4)
        XCTAssertEqual(result.count, 200)
        XCTAssertNil(result.hold(for: row(ids.last!)))
    }

    func testPartialOfflineKeepsOnlyConfirmedRowsAndStopsReading() async {
        let rows = (0..<120).map { _ in row(UUID()) }
        var calls = 0
        let result = await Reviews.read(rows: rows, account: owner, current: { true }) { _, keys in
            calls += 1
            if calls == 1 { return [self.record(keys)] }
            throw URLError(.notConnectedToInternet)
        }
        XCTAssertEqual(calls, 2)
        XCTAssertTrue(result.incomplete)
        XCTAssertEqual(result.count, 50)
        XCTAssertNil(result.hold(for: rows[50]))
    }

    func testTerminalAndFiledRowsDoNotReadReviewsOrRouteToGuesses() async {
        let car = UUID()
        let filed = row(UUID(), stage: "uploaded", attached: true, car: car)
        let others = [row(UUID(), stage: "uploaded", terminal: "metadata_only", car: car),
                      row(UUID(), stage: "uploaded", terminal: "duplicate", car: car),
                      row(UUID(), stage: "failed", attached: true, car: car),
                      row(UUID(), stage: "classifying")]
        let result = await Reviews.read(rows: [filed] + others, account: owner, current: { true }) { _, _ in
            XCTFail("No review read expected"); return []
        }
        XCTAssertEqual(result.count, 0)
        XCTAssertEqual(filed.filedVehicleID, car)
        XCTAssertTrue(others.allSatisfy { $0.filedVehicleID == nil })
        XCTAssertNil(row(UUID(), car: car).filedVehicleID)
        XCTAssertNil(CaptureUploadRow(json: ["image_id": UUID().uuidString, "stage": "matched",
            "step_detail": ["match_vehicle_id": car.uuidString]])?.filedVehicleID)
    }

    func testDeniedEmptyUnknownAndAccountChangeAreDistinct() async {
        let id = UUID(), rows = [row(id)]
        let denied = await Reviews.read(rows: rows, account: owner, current: { true }) { _, _ in
            throw URLError(.userAuthenticationRequired)
        }
        XCTAssertTrue(denied.incomplete)
        XCTAssertEqual(denied.count, 0)
        let empty = await Reviews.read(rows: rows, account: owner, current: { true }) { _, _ in [] }
        XCTAssertFalse(empty.incomplete)
        let unknown = await Reviews.read(rows: rows, account: owner, current: { true }) { _, _ in
            [self.record([id], reason: "internal_reason")]
        }
        XCTAssertEqual(unknown.hold(for: rows[0])?.reason.label, "Held for review")
        var current = true
        let changed = await Reviews.read(rows: rows, account: owner, current: { current }) { _, _ in
            current = false
            return [self.record([id])]
        }
        XCTAssertEqual(changed.count, 0)
    }
}
