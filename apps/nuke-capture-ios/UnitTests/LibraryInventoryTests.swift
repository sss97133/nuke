// LibraryInventoryTests.swift — the whole-library inventory's pure rules: keyset paging never skips an asset
// at a page boundary or a timestamp tie, the gate verdict follows processAsset's order, coordinates leave the
// phone coarsened, run planning, and outcome mapping.

import XCTest
@testable import NukeCapture

final class LibraryInventoryTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private func d(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

    // MARK: paging

    func testFiftyDeviceSkipsDoNotHideTheNextPhotoOrClaimIt() async throws {
        let held = (0..<50).map { "old-\($0)" }
        let inventory = held + ["unseen"]
        var requests: [Range<Int>] = []
        let batch = try await LibraryInventoryPlan.availableBatch(limit: 50, excluding: Set(held), resumeAt: 0) { range in
            requests.append(range)
            return Array(inventory.dropFirst(range.lowerBound).prefix(range.count))
        }
        XCTAssertEqual(requests, [0..<50, 50..<100])
        XCTAssertEqual(batch.ids, ["unseen"])
        XCTAssertNil(LibraryInventoryPlan.outcomeState(.handledLocally))
        XCTAssertNil(LibraryInventoryPlan.outcomeState(.queued))
    }

    func testBlockedInventoryLongerThanRPCCapAdvancesAcrossRefills() async throws {
        let held = (0..<1_100).map { "held-\($0)" }
        let inventory = held + (0..<80).map { "eligible-\($0)" }
        var cursor = 0
        var offsets: [Int] = []
        for expected in [550, 1_050, 0] {
            let batch = try await LibraryInventoryPlan.availableBatch(limit: 50, excluding: Set(held), resumeAt: cursor) { range in
                offsets.append(range.lowerBound)
                XCTAssertLessThanOrEqual(range.count, 500)
                return Array(inventory.dropFirst(range.lowerBound).prefix(range.count))
            }
            cursor = batch.resumeAt
            XCTAssertEqual(cursor, expected)
            if expected == 0 { XCTAssertEqual(batch.ids, (0..<50).map { "eligible-\($0)" }) }
            else { XCTAssertTrue(batch.ids.isEmpty) }
        }
        XCTAssertEqual(offsets, [0, 50, 0, 550, 0, 1050])
    }

    func testInventoryRechecksEarlierWorkAndResetsStaleOffset() async throws {
        let held = Set((0..<50).map(String.init))
        let reopened = try await LibraryInventoryPlan.availableBatch(limit: 50, excluding: held, resumeAt: 550) { range in
            XCTAssertEqual(range.lowerBound, 0)
            return ["new", "0", "1"]
        }
        XCTAssertEqual(reopened.ids, ["new"])
        XCTAssertEqual(reopened.resumeAt, 0)
        let changed = try await LibraryInventoryPlan.availableBatch(limit: 50, excluding: held, resumeAt: 550) { range in
            if range.lowerBound == 0 { return Array(held) }
            XCTAssertEqual(range.lowerBound, 50)
            return []
        }
        XCTAssertTrue(changed.ids.isEmpty)
        XCTAssertEqual(changed.resumeAt, 0, "an exhausted page wraps without creating a receipt")
    }

    func testShortPageEndsTheRun() {
        XCTAssertEqual(LibraryInventoryPlan.step(pageDates: [d(1), d(2)], pageSize: 500, cursor: d(0)), .done)
        XCTAssertEqual(LibraryInventoryPlan.step(pageDates: [], pageSize: 500, cursor: d(0)), .done)
    }

    func testFullPageAdvancesToItsLastDateInclusive() {
        let page = [d(1), d(2), d(3)]
        // Next fetch is creationDate >= d(3): ties at the boundary are re-read, never skipped.
        XCTAssertEqual(LibraryInventoryPlan.step(pageDates: page, pageSize: 3, cursor: d(0)), .advance(to: d(3)))
    }

    func testFullPageOfOneTimestampWidensInsteadOfStalling() {
        let page = [d(5), d(5), d(5)]
        XCTAssertEqual(LibraryInventoryPlan.step(pageDates: page, pageSize: 3, cursor: d(5)), .widen(at: d(5)))
    }

    /// Simulate the whole walk over a library with heavy ties; every asset must be seen exactly once or more.
    func testWalkSeesEveryAssetAcrossTiesAndBoundaries() {
        var library: [(id: Int, date: Date)] = []
        for i in 0..<57 { library.append((i, d(Double(i / 10)))) }   // 10 assets per timestamp
        let pageSize = 4
        var seen = Set<Int>()
        var cursor = Date.distantPast
        var guardCount = 0
        while guardCount < 500 {
            guardCount += 1
            let page = library.filter { $0.date >= cursor }.sorted { $0.date < $1.date }.prefix(pageSize)
            page.forEach { seen.insert($0.id) }
            switch LibraryInventoryPlan.step(pageDates: page.map(\.date), pageSize: pageSize, cursor: cursor) {
            case .done: XCTAssertEqual(seen.count, library.count); return
            case .advance(let to): cursor = to
            case .widen(let at):
                let end = at.addingTimeInterval(LibraryInventoryPlan.tieWindow)
                library.filter { $0.date >= at && $0.date < end }.forEach { seen.insert($0.id) }
                cursor = end
            }
        }
        XCTFail("walk did not terminate")
    }

    // MARK: gate verdict and privacy of the row

    private func facts(source: String = "user_library", screenshot: Bool = false, lat: Double? = 35.9771, lon: Double? = -114.8543) -> InventoryAssetFacts {
        InventoryAssetFacts(localIdentifier: "A/L0/001", creationDate: d(0), mediaSubtypesRaw: 0, sourceType: source,
                            isScreenshot: screenshot, pixelWidth: 4032, pixelHeight: 3024, latitude: lat, longitude: lon)
    }

    func testGateVerdictFollowsProcessAssetOrder() {
        let yes: (Double, Double) -> Bool = { _, _ in true }
        let no: (Double, Double) -> Bool = { _, _ in false }
        XCTAssertEqual(LibraryInventoryPlan.gateVerdict(facts: facts(source: "cloud_shared"), isAtSite: yes), "not_library")
        XCTAssertEqual(LibraryInventoryPlan.gateVerdict(facts: facts(screenshot: true), isAtSite: yes), "screenshot")
        XCTAssertEqual(LibraryInventoryPlan.gateVerdict(facts: facts(lat: nil, lon: nil), isAtSite: yes), "no_location")
        XCTAssertEqual(LibraryInventoryPlan.gateVerdict(facts: facts(), isAtSite: no), "off_site")
        XCTAssertEqual(LibraryInventoryPlan.gateVerdict(facts: facts(), isAtSite: yes), "at_site")
    }

    func testRowCarriesOnlyCoarseCoordinates() {
        let r = LibraryInventoryPlan.row(from: facts(), scope: "limited", deviceID: "dev") { _, _ in false }
        XCTAssertEqual(r.loc_lat_coarse, 35.98)
        XCTAssertEqual(r.loc_lon_coarse, -114.85)
        XCTAssertTrue(r.has_location)
        XCTAssertEqual(r.gate_verdict, "off_site")
        XCTAssertEqual(r.origin_scope, "limited")
    }

    func testRowWithoutLocationHasNoCoordinates() {
        let r = LibraryInventoryPlan.row(from: facts(lat: nil, lon: nil), scope: "full", deviceID: nil) { _, _ in true }
        XCTAssertFalse(r.has_location)
        XCTAssertNil(r.loc_lat_coarse)
        XCTAssertEqual(r.gate_verdict, "no_location")
    }

    // MARK: run planning

    func testPlanStartsFullWhenNeverRun() {
        XCTAssertEqual(LibraryInventoryPlan.plan(activeRun: false, lastFullAt: nil, lastCompletedAt: nil, now: d(0)), .full)
    }

    func testPlanResumesInFlightRunWithoutRestarting() {
        XCTAssertEqual(LibraryInventoryPlan.plan(activeRun: true, lastFullAt: nil, lastCompletedAt: nil, now: d(0)), .none)
    }

    func testPlanIncrementalThenWeeklyFull() {
        let full = d(0)
        let day: TimeInterval = 86_400
        XCTAssertEqual(LibraryInventoryPlan.plan(activeRun: false, lastFullAt: full, lastCompletedAt: full, now: d(3_600)), .none)
        XCTAssertEqual(LibraryInventoryPlan.plan(activeRun: false, lastFullAt: full, lastCompletedAt: full, now: d(day)),
                       .incremental(from: full.addingTimeInterval(-LibraryInventoryPlan.incrementalOverlap)))
        XCTAssertEqual(LibraryInventoryPlan.plan(activeRun: false, lastFullAt: full, lastCompletedAt: d(6 * day), now: d(8 * day)), .full)
    }

    // MARK: outcomes

    func testOutcomeMapping() {
        func s(_ o: SyncEngine.AssetOutcome) -> String? { LibraryInventoryPlan.outcomeState(o)?.state }
        XCTAssertEqual(s(.uploaded(pixels: true)), "uploaded")
        XCTAssertNil(s(.queued), "a transfer can outlive the app without a row receipt")
        XCTAssertNil(s(.handledLocally), "an old device cache entry cannot settle this account's inventory")
        XCTAssertEqual(s(.deduped), "deduped")
        XCTAssertEqual(s(.uploaded(pixels: false)), "uploaded")
        XCTAssertEqual(s(.heldPrivate), "held_private")
        XCTAssertEqual(s(.offSite(reason: "off_site")), "off_site")
        XCTAssertEqual(s(.failed(retry: true)), "retry")
        XCTAssertEqual(s(.failed(retry: false)), "gave_up")
        // Costs the photo nothing: stays pending without an attempt.
        XCTAssertNil(s(.deferred))
        XCTAssertNil(s(.authFailed))
    }

    func testRowEncodesColumnNames() throws {
        let r = LibraryInventoryPlan.row(from: facts(), scope: "full", deviceID: nil) { _, _ in true }
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(r)) as? [String: Any]
        XCTAssertEqual(json?["asset_local_id"] as? String, "A/L0/001")
        XCTAssertEqual(json?["gate_verdict"] as? String, "at_site")
        XCTAssertNil(json?["latitude"])   // exact coordinates have no field to travel in
    }
}
