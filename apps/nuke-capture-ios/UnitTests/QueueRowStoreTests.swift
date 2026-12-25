import XCTest
import GRDB
@testable import NukeCapture

/// The two long backlogs move out of one JSON blob each into rows, and no entry may be lost on the way.
@MainActor
final class QueueRowStoreTests: XCTestCase {
    private let method = "m1"

    private func hash(_ i: Int) -> String { String(format: "%064x", i) }
    private func queue(_ range: Range<Int>) -> SubjectResolutionQueue {
        var q = SubjectResolutionQueue()
        for i in range { q.acknowledge(localIdentifier: "asset/\(i)", sourceHash: hash(i), now: Date(timeIntervalSince1970: Double(i) + 0.123)) }
        return q
    }
    private func source(_ i: Int, sha: Int? = nil) -> IdentityFollowupSource {
        IdentityFollowupSource(assetID: "asset/\(i)", sha256: hash(sha ?? i), userID: "u", methodVersion: method)
    }
    private func defaults() throws -> UserDefaults {
        let name = "queue-rows-" + UUID().uuidString
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }
    private func rowCount(_ db: DatabaseQueue) throws -> Int {
        try db.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM queue_row") ?? 0 }
    }

    func testOldSubjectQueueMovesWholeInOrderAndOnlyThenLeavesDefaults() throws {
        let db = try DatabaseQueue(), old = try defaults(), q = queue(0..<6000)
        old.set(try JSONEncoder().encode(q), forKey: "s")
        XCTAssertEqual(try SubjectResolutionStore(rows: QueueRowStore { db }, legacy: old).load("s"), q)
        XCTAssertNil(old.data(forKey: "s"))
        // A new process reads the same queue from the rows alone.
        XCTAssertEqual(try SubjectResolutionStore(rows: QueueRowStore { db }, legacy: old).load("s"), q)
        XCTAssertEqual(try rowCount(db), 6000)
    }

    func testAStoreThatCannotOpenKeepsTheOldQueueAndRecovers() throws {
        let db = try DatabaseQueue(), old = try defaults(), q = queue(0..<20)
        old.set(try JSONEncoder().encode(q), forKey: "s")
        var locked = true
        let store = SubjectResolutionStore(rows: QueueRowStore { if locked { throw CocoaError(.fileReadNoPermission) }; return db }, legacy: old)
        XCTAssertThrowsError(try store.load("s"))
        XCTAssertThrowsError(try store.save(queue(20..<21), "s"))
        XCTAssertNotNil(old.data(forKey: "s"))
        locked = false
        XCTAssertEqual(try store.load("s"), q)
    }

    func testAnOlderSnapshotCannotDropAnAcknowledgementAndAccountsStaySeparate() throws {
        let db = try DatabaseQueue(), old = try defaults()
        let store = SubjectResolutionStore(rows: QueueRowStore { db }, legacy: old)
        try store.save(queue(0..<3), "a")
        let snapshot = try store.load("a")
        var newer = snapshot
        newer.acknowledge(localIdentifier: "asset/9", sourceHash: hash(9), now: Date(timeIntervalSince1970: 9))
        try store.save(newer, "a")
        try store.save(snapshot, "a")
        try store.save(queue(0..<1), "b")
        let reopened = SubjectResolutionStore(rows: QueueRowStore { db }, legacy: old)
        XCTAssertEqual(try reopened.load("a").uploads.map(\.sourceHash), [0, 1, 2, 9].map(hash))
        XCTAssertEqual(try reopened.load("b").uploads.count, 1)
    }

    func testASaveTouchesOnlyChangedRows() {
        let old = (0..<6000).map { source($0) }
        var new = old
        new[10].lastAttemptAt = Date(timeIntervalSince1970: 1)
        new.remove(at: 4000)
        new.append(source(7000))
        let change = QueueRowStore.change(from: old, to: new, key: \.key)
        XCTAssertEqual(change.removed, [old[4000].key])
        XCTAssertEqual(change.written, [new[10], source(7000)])
        // A key that moves is rewritten, never deleted.
        XCTAssertTrue(QueueRowStore.change(from: [old[0], old[1]], to: [old[1], old[0]], key: \.key).removed.isEmpty)
    }

    func testAHeldPhotoIsStillHeldAfterTheAppRestarts() throws {
        let db = try DatabaseQueue(), now = Date(timeIntervalSince1970: 1_800_000_000)
        var state = UploadQueueState()
        state.identityFollowups = [source(0), source(1)]
        try IdentityFollowupStore(rows: QueueRowStore { db }).save(&state)
        state.holdIdentity([source(0).key: .aboutPhoto], now: now)
        try IdentityFollowupStore(rows: QueueRowStore { db }).save(&state)
        var restarted = state.checkpoint
        try IdentityFollowupStore(rows: QueueRowStore { db }).load(into: &restarted)
        func due(_ time: Date) -> Int {
            var copy = restarted
            return copy.identityBatch(userID: source(0).userID, methodVersion: source(0).methodVersion, limit: 10, now: time).count
        }
        XCTAssertEqual(due(now.addingTimeInterval(3600)), 1)
        XCTAssertEqual(due(now.addingTimeInterval(IdentityFollowupSource.holdInterval)), 2)
        XCTAssertEqual(restarted.identityFollowups?.count, 2)
    }

    func testShortRetriesKeepDoublingAcrossRestarts() throws {
        let db = try DatabaseQueue(), now = Date(timeIntervalSince1970: 1_800_000_000)
        var state = UploadQueueState(), minutes: [Double] = []
        state.identityFollowups = [source(0)]
        for _ in 0..<3 {
            state.holdIdentity([source(0).key: .shortRetry], now: now)
            try IdentityFollowupStore(rows: QueueRowStore { db }).save(&state)
            var restarted = state.checkpoint
            try IdentityFollowupStore(rows: QueueRowStore { db }).load(into: &restarted)
            state = restarted
            minutes.append(try XCTUnwrap(state.identityFollowups?.first?.heldUntil).timeIntervalSince(now) / 60)
        }
        XCTAssertEqual(minutes, [15, 30, 60])
    }

    func testFollowupsLeaveTheCheckpointAndSurviveAKillBetweenTheTwoWrites() throws {
        let db = try DatabaseQueue()
        var state = UploadQueueState()
        state.identityFollowups = (0..<6000).map { source($0) }
        state.landedToday = 4
        let legacy = try JSONEncoder().encode(state)
        try IdentityFollowupStore(rows: QueueRowStore { db }).save(&state)
        XCTAssertLessThan(try JSONEncoder().encode(state.checkpoint).count, 500)
        // Killed before the small file was written: the old file still carries every follow-up, and they fold together.
        var again = try JSONDecoder().decode(UploadQueueState.self, from: legacy)
        try IdentityFollowupStore(rows: QueueRowStore { db }).save(&again)
        XCTAssertEqual(again, state)
        XCTAssertEqual(try rowCount(db), 6000)
        var fresh = state.checkpoint
        try IdentityFollowupStore(rows: QueueRowStore { db }).load(into: &fresh)
        XCTAssertEqual(fresh, state)
    }

    func testARollbackToBeforeTheLoadDeletesNothing() throws {
        let db = try DatabaseQueue()
        var seeded = UploadQueueState()
        seeded.identityFollowups = (0..<5).map { source($0) }
        try IdentityFollowupStore(rows: QueueRowStore { db }).save(&seeded)

        let store = IdentityFollowupStore(rows: QueueRowStore { db })
        let before = UploadQueueState()
        var state = before
        state.enqueueIdentity(source(8))
        try store.save(&state)
        state = before // queue.json could not be written
        store.forget()
        state.enqueueIdentity(source(9))
        try store.save(&state)
        XCTAssertEqual(state.identityFollowups?.map(\.assetID), [0, 1, 2, 3, 4, 8, 9].map { "asset/\($0)" })
        XCTAssertEqual(try rowCount(db), 7)
    }

    func testANewOriginalReplacesStoredWorkForItsAsset() throws {
        let db = try DatabaseQueue()
        var state = UploadQueueState()
        state.identityFollowups = [source(1), source(2)]
        try IdentityFollowupStore(rows: QueueRowStore { db }).save(&state)
        var next = UploadQueueState()
        next.enqueueIdentity(source(1, sha: 50))
        try IdentityFollowupStore(rows: QueueRowStore { db }).save(&next)
        XCTAssertEqual(next.identityFollowups, [source(2), source(1, sha: 50)])
        XCTAssertEqual(try rowCount(db), 2)
    }
}
