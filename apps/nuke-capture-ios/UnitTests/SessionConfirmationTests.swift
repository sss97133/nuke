import UIKit
import XCTest
@testable import NukeCapture

@MainActor
final class SessionConfirmationTests: XCTestCase {
    private var user: String? = "A"
    private lazy var engine = AttributionEngine(confirmationUser: { [weak self] in self?.user })

    private func session(_ ids: [String]) -> AttributionEngine.OrphanSession {
        .init(session_day: "2026-10-31", gps_cell: "shop", photo_count: ids.count, image_ids: ids,
              sample_url: "https://fixture.nuke.invalid/\(ids[0])", suggested_vehicle_id: "car",
              suggested_vehicle_label: "Fixture")
    }

    private func vehicle(_ owner: String) -> AttributionEngine.OwnerVehicle {
        .init(id: "car", year: 1973, make: owner, model: "Coupe", primary_image_url: nil)
    }

    @discardableResult
    private func load(_ ids: [String]) async throws -> AttributionEngine.Review {
        let account = try XCTUnwrap(engine.review?.account)
        await engine.loadConfirmData(for: account, readSessions: { _ in [self.session(ids)] },
                                     readVehicles: { [self.vehicle($0)] })
        let review = try XCTUnwrap(engine.review)
        XCTAssertTrue(engine.isCurrent(review))
        return review
    }

    func testPrivateThumbnailCannotSeedAnotherReadOrTheSharedCache() async throws {
        let pixel = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).pngData { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        }.base64EncodedString()
        let url = try XCTUnwrap(URL(string: "data:image/png;base64," + pixel))
        let first = try await load(["photo"])
        let retry = try await load(["photo"])
        user = "B"
        engine.refreshConfirmationAccount()
        let other = try await load(["other"])
        // Simulate A's image arriving after the retry and account switch.
        let result = await first.previews.image(url, maxPixel: 300)
        XCTAssertNotNil(result)
        XCTAssertNotNil(first.previews.cached(url, maxPixel: 300))
        XCTAssertNil(retry.previews.cached(url, maxPixel: 300))
        XCTAssertNil(other.previews.cached(url, maxPixel: 300))
        XCTAssertNil(RemoteImageCache.shared.cached(url, maxPixel: 300))
    }

    func testLogoutAndReturnInvalidateEvenIdenticalRows() async throws {
        let first = try await load(["photo"])
        engine.refreshConfirmationAccount() // Same-account token refresh.
        XCTAssertTrue(engine.isCurrent(first))
        user = nil
        XCTAssertFalse(engine.isCurrent(first)) // Before the auth watcher runs.
        engine.refreshConfirmationAccount()
        XCTAssertNil(engine.review)
        user = "A"
        engine.refreshConfirmationAccount()
        let next = try await load(["photo"])
        XCTAssertNotEqual(first.account, next.account)
        XCTAssertFalse(engine.isCurrent(first))
        engine.refreshConfirmationAccount(invalidate: true) // Queued logout, SDK already back on A.
        XCTAssertFalse(engine.isCurrent(next))
        XCTAssertEqual(engine.review?.orphanSessions.count, 0)
    }

    func testNextOwnerCanLoadWhileFirstReadIsSuspendedAndFailClosed() async throws {
        let first = try await load(["private-A"])
        await engine.loadConfirmData(for: first.account, readSessions: { _ in
            self.user = "B"
            self.engine.refreshConfirmationAccount()
            let b = try XCTUnwrap(self.engine.review?.account)
            await self.engine.loadConfirmData(for: b, readSessions: { _ in [self.session(["private-B"])] },
                                               readVehicles: { _ in throw URLError(.notConnectedToInternet) })
            return first.orphanSessions
        }, readVehicles: { _ in XCTFail("Stale load reached roster"); return [] })
        let refused = try XCTUnwrap(engine.review)
        XCTAssertEqual(refused.account.userId, "B")
        XCTAssertNotNil(refused.error)
        XCTAssertFalse(refused.loading)
        XCTAssertFalse(refused.loaded)
        XCTAssertTrue(refused.orphanSessions.isEmpty)
        XCTAssertTrue(refused.ownerVehicles.isEmpty)
        XCTAssertFalse(engine.isCurrent(first))
    }

    func testFailedRetryClearsPrivateRowsAndRejectsLateAccountCallbacks() async throws {
        let first = try await load(["A"])
        await engine.loadConfirmData(for: first.account, readSessions: { _ in throw URLError(.timedOut) },
                                     readVehicles: { _ in XCTFail("No roster after failure"); return [] })
        XCTAssertFalse(engine.isCurrent(first))
        XCTAssertTrue(try XCTUnwrap(engine.review).orphanSessions.isEmpty)
        XCTAssertTrue(try XCTUnwrap(engine.review).ownerVehicles.isEmpty)
        user = "B"
        engine.refreshConfirmationAccount()
        let second = try await load(["B"])
        await engine.loadConfirmData(for: first.account, note: "A's completion",
                                     readSessions: { _ in XCTFail("Late reload"); return [] },
                                     readVehicles: { _ in XCTFail("Late roster"); return [] })
        XCTAssertTrue(engine.isCurrent(second))
        XCTAssertNil(engine.review?.note)
    }

    func testOlderRosterResultAndFailureCannotClobberRetry() async throws {
        for fail in [false, true] {
            let first = try await load(["old"])
            await engine.loadConfirmData(for: first.account, readSessions: { _ in first.orphanSessions },
                                         readVehicles: { _ in
                XCTAssertFalse(self.engine.isCurrent(first))
                try await self.load(["new"])
                if fail { throw URLError(.timedOut) }
                return [self.vehicle("old")]
            })
            XCTAssertEqual(engine.review?.orphanSessions.first?.image_ids, ["new"])
            XCTAssertEqual(engine.review?.ownerVehicles.first?.make, "A")
            XCTAssertNil(engine.review?.error)
        }
    }

    func testRetryRevokesSameDayManualQuickAndBatchActions() async throws {
        let old = try await load(["old"])
        let fresh = try await load(["new"])
        let row = try XCTUnwrap(old.orphanSessions.first)
        XCTAssertEqual(row.id, fresh.orphanSessions.first?.id)
        for snapshot in [old, fresh] {
            do {
                _ = try await engine.confirm(session: row, vehicleId: "car", selectedImageIDs: ["old"], in: snapshot) { _ in
                    XCTFail("Stale selection reached writer"); return 0
                }
                XCTFail("Expected stale review refusal")
            } catch is CancellationError {}
        }
        do {
            _ = try await engine.confirmSuggested(session: row, in: old)
            XCTFail("Expected stale quick action refusal")
        } catch is CancellationError {}
        do {
            _ = try await engine.confirmAllSuggested(in: old)
            XCTFail("Expected stale batch refusal")
        } catch is CancellationError {}
    }

    func testExplicitSelectionPinsOwnerAndStopsAfterSwitchBetweenChunks() async throws {
        let ids = (0..<41).map(String.init)
        let first = try await load(ids)
        let row = try XCTUnwrap(first.orphanSessions.first)
        var calls: [AttributionEngine.ConfirmParams] = []
        let n = try await engine.confirm(session: row, vehicleId: "car", selectedImageIDs: ["1", "1", "outside"], in: first) {
            calls.append($0)
            return $0.p_image_ids.count
        }
        XCTAssertEqual(n, 1)
        XCTAssertEqual(calls.first?.p_image_ids, ["1"])
        XCTAssertEqual(calls.first?.p_owner, "A")
        XCTAssertEqual(calls.first?.p_vehicle_id, "car")
        do {
            _ = try await engine.confirm(session: row, vehicleId: "car", selectedImageIDs: ids, in: first) {
                calls.append($0)
                self.user = "B"
                self.engine.refreshConfirmationAccount()
                try await self.load(["B"])
                return $0.p_image_ids.count
            }
            XCTFail("Must not report A's result to B")
        } catch is CancellationError {}
        XCTAssertEqual(calls.map { $0.p_image_ids.count }, [1, 40])
        XCTAssertEqual(engine.review?.orphanSessions.first?.image_ids, ["B"])
        XCTAssertEqual(engine.review?.ownerVehicles.first?.make, "B")
    }
}
