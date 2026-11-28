import XCTest
@testable import NukeCapture

final class ListingBidPathTests: XCTestCase {
    private let vehicle = "00000000-0000-4000-8000-000000000101"
    private let event = "00000000-0000-4000-8000-000000000201"
    private let listing = "https://bringatrailer.com/listing/fixture/"

    private func receipt(_ change: (inout [String: Any]) -> Void = { _ in }) throws -> ListingBidPath {
        var value: [String: Any] = [
            "state": "partial", "reason": "retained_keyed_known_inputs_only", "contract_version": 1,
            "method_id": "captured_bid_path", "method_version": 1, "vehicle_id": vehicle, "auction_event_id": event,
            "source_url": listing, "measured_at": "2026-11-28T12:00:00Z", "snapshot_hash": String(repeating: "a", count: 32),
            "knowledge_mode": "current_recorded_state", "complete_external_capture": false,
            "historical_forecast_receipt": false, "final_sale_price_used_as_input": false,
            "event_cutoff": "2026-11-28T12:00:00Z", "recorded_cutoff": "2026-11-28T12:00:00Z",
            "close_at_as_currently_recorded": "2026-12-01T12:00:00Z", "window_from": "2026-11-17T12:00:00Z",
            "window_basis": "recorded_close_minus_14_days_not_observed_opening",
            "amount_context": ["basis": "current_lot_fields_not_historical_qualification", "currency_state": "unknown", "currency_code": NSNull(), "currency_source": NSNull()],
            "summary": ["bid_count": 2], "coverage": ["eligible_bid_states": 2],
            "states": [
                ["seq": 1, "bid_comment_id": "00000000-0000-4000-8000-000000000301", "native_comment_id": "123",
                 "source_url": listing + "#comment-123", "posted_at": "2026-11-27T10:00:00Z",
                 "db_recorded_at": "2026-11-27T10:00:01Z", "amount": "2500.50"],
                ["seq": 2, "bid_comment_id": "00000000-0000-4000-8000-000000000302", "native_comment_id": NSNull(),
                 "source_url": listing, "posted_at": "2026-11-27T11:00:00Z",
                 "db_recorded_at": "2026-11-27T11:00:01Z", "amount": "3000"]
            ]
        ]
        change(&value)
        return try JSONDecoder().decode(ListingBidPath.self, from: JSONSerialization.data(withJSONObject: value))
    }

    private var scope: ListingDiscussionScope {
        ListingDiscussionScope(vehicleId: vehicle, listingURL: URL(string: listing))!
    }
    private var eventID: UUID { UUID(uuidString: event)! }

    func testOnlySourceAnchoredPointsAreShownAndUnknownCurrencyStaysUnknown() throws {
        let result = try XCTUnwrap(receipt().display(scope: scope, event: eventID))
        XCTAssertEqual(result.retainedCount, 2)
        XCTAssertEqual(result.points.count, 1)
        XCTAssertEqual(result.points[0].amount, Decimal(string: "2500.50"))
        XCTAssertEqual(result.points[0].source.absoluteString, listing + "#comment-123")
        XCTAssertNil(result.currency)
    }

    func testRecordedCurrencyRequiresCodeAndSource() throws {
        let verified = try receipt { $0["amount_context"] = ["basis": "current_lot_fields_not_historical_qualification", "currency_state": "recorded_claim", "currency_code": "USD", "currency_source": "source"] }
        XCTAssertEqual(verified.display(scope: scope, event: eventID)?.currency, "USD")
        let unsupported = try receipt { $0["amount_context"] = ["basis": "current_lot_fields_not_historical_qualification", "currency_state": "recorded_claim", "currency_code": "USD", "currency_source": ""] }
        XCTAssertNil(unsupported.display(scope: scope, event: eventID))
        let wrongBasis = try receipt { $0["amount_context"] = ["basis": "historical_proof", "currency_state": "recorded_claim", "currency_code": "USD", "currency_source": "source"] }
        XCTAssertNil(wrongBasis.display(scope: scope, event: eventID))
    }

    func testDifferentVehicleEpisodeListingOrIncompleteContractIsRejected() throws {
        let cases: [(String, Any)] = [("vehicle_id", event), ("auction_event_id", vehicle),
            ("source_url", "https://bringatrailer.com/listing/other/"), ("complete_external_capture", true),
            ("truncated", true), ("snapshot_hash", "invalid"), ("method_version", 2),
            ("event_cutoff", "2026-12-02T12:00:00Z"), ("window_basis", "observed_opening")]
        for (key, value) in cases {
            let candidate = try receipt { $0[key] = value }
            XCTAssertNil(candidate.display(scope: scope, event: eventID), key)
        }
    }

    func testForgedAnchorInvalidAmountAndDuplicatePointAreRejected() throws {
        let row: [String: Any] = ["seq": 1, "bid_comment_id": "00000000-0000-4000-8000-000000000301",
            "native_comment_id": "123", "source_url": listing + "#comment-123",
            "posted_at": "2026-11-27T10:00:00Z", "db_recorded_at": "2026-11-27T10:00:01Z", "amount": "2500"]
        for (key, value) in [("source_url", "https://example.com/#comment-123"), ("amount", "NaN"),
                             ("amount", "1000000000000000001"), ("posted_at", "not-a-date")] {
            let candidate = try receipt { data in
                var bad = row; bad[key] = value; data["states"] = [bad]
                data["summary"] = ["bid_count": 1]; data["coverage"] = ["eligible_bid_states": 1]
            }
            XCTAssertNil(candidate.display(scope: scope, event: eventID), key)
        }
        let duplicate = try receipt { data in var second = row; second["seq"] = 2; data["states"] = [row, second] }
        XCTAssertNil(duplicate.display(scope: scope, event: eventID))
    }

    func testOutOfOrderFutureAndUnreconciledInputsAreRejected() throws {
        let row: [String: Any] = ["seq": 1, "bid_comment_id": "00000000-0000-4000-8000-000000000301",
            "native_comment_id": "123", "source_url": listing + "#comment-123",
            "posted_at": "2026-11-27T10:00:00Z", "db_recorded_at": "2026-11-27T10:00:01Z", "amount": "2500"]
        let reversed = try receipt { data in
            var second = row; second["seq"] = 2; second["bid_comment_id"] = "00000000-0000-4000-8000-000000000302"
            second["native_comment_id"] = "124"; second["source_url"] = listing + "#comment-124"
            second["posted_at"] = "2026-11-27T09:00:00Z"; data["states"] = [row, second]
        }
        XCTAssertNil(reversed.display(scope: scope, event: eventID))
        let lateRecording = try receipt { data in
            var late = row; late["db_recorded_at"] = "2026-11-29T10:00:00Z"; data["states"] = [late]
            data["summary"] = ["bid_count": 1]; data["coverage"] = ["eligible_bid_states": 1]
        }
        XCTAssertNil(lateRecording.display(scope: scope, event: eventID))
        let wrongCount = try receipt { $0["summary"] = ["bid_count": 1] }
        XCTAssertNil(wrongCount.display(scope: scope, event: eventID))
    }
}
