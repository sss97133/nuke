import XCTest
import GRDB
@testable import NukeCapture

final class TransferPlanTests: XCTestCase {
    func testAllPlacementsRespectExistingPrivacyRule() {
        for p in [SyncEngine.Placement.atSite, .offSite, .noLocation] {
            for held in [true, false] {
                for eligible in [true, false] {
                    for vehicle in [true, false] {
                        let plan = SyncEngine.transferPlan(placement: p, contributorHold: held, pixelsEligible: eligible, isVehicle: vehicle)
                        let actual = SyncEngine.landing(placement: p, contributorHold: held, pixelsEligible: eligible, isVehicle: vehicle)
                        let old = eligible && !held && (p == .atSite || vehicle)
                        XCTAssertEqual(actual.pixels, old)
                        XCTAssertEqual(actual.coarsePlace, !old && p == .offSite)
                        XCTAssertEqual(plan == .photo, old)
                        if held { XCTAssertEqual(plan, .contributor) }
                        else if !eligible { XCTAssertEqual(plan, .filter) }
                        else if !old { XCTAssertEqual(plan, p == .offSite ? .away : .noLocation) }
                    }
                }
            }
        }
    }

    func testRecentLatestCheckPerItemAndScopeStaysOffWire() throws {
        let q = try DatabaseQueue()
        let log = try VisionDecisionLog(q)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let cutoff = now.addingTimeInterval(-7 * 86400)
        func record(_ key: String, _ plan: CaptureTransferPlan?, _ uid: String?, _ at: Date, source: String = "sync") {
            log.record(.init(assetId: key, source: source, category: "work", reason: "car", decidedAt: at),
                       plan: plan, account: uid)
        }
        record("a", .photo, "A", now)
        record("a", .away, "a", now)
        record("a", .noLocation, "A", now, source: "library")
        record("b", .photo, "a", cutoff)
        record("c", .contributor, "a", cutoff.addingTimeInterval(-1))
        record("d", .filter, "B", now)
        record("e", nil, nil, now)
        log.record(.init(assetId:"f", source:"sync", category:"sensitive", reason:"personal_face", decidedAt:now),
                   plan:.filter, account:"a")
        XCTAssertEqual(log.transfers(account: "a", since: cutoff), [.away:1, .photo:1, .filter:1])
        XCTAssertEqual(log.transfers(account: "b", since: cutoff), [.filter:1])
        XCTAssertNil(log.transfers(account: nil, since: cutoff))
        XCTAssertEqual(log.transfers(account: "unseen", since: cutoff), [:])
        XCTAssertTrue(VisionRejectUpload.payload(log.records()).isEmpty)
        let json = String(decoding: try JSONEncoder().encode(log.records()), as: UTF8.self)
        XCTAssertFalse(json.contains("transferPlan"))
        XCTAssertFalse(json.contains("transferAccount"))
        record("a", nil, nil, now)
        let reopened = try VisionDecisionLog(q)
        XCTAssertEqual(reopened.transfers(account: "A", since: cutoff), [.photo:1, .filter:1])
    }
}

