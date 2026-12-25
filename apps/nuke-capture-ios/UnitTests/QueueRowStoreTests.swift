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

    // MARK: rows read off the main thread

    func testFollowupsReadAheadLoadTheSameAsADirectLoad() async throws {
        let db = try DatabaseQueue()
        var seeded = UploadQueueState()
        seeded.identityFollowups = (0..<6000).map { source($0) }
        try IdentityFollowupStore(rows: QueueRowStore { db }).save(&seeded)
        let store = IdentityFollowupStore(rows: QueueRowStore { db })
        var state = UploadQueueState()
        state.enqueueIdentity(source(3, sha: 9000)) // arrived before the rows were in
        await store.readAhead()
        try store.load(into: &state)
        var direct = UploadQueueState()
        direct.enqueueIdentity(source(3, sha: 9000))
        try IdentityFollowupStore(rows: QueueRowStore { db }).load(into: &direct)
        XCTAssertEqual(state, direct)
        XCTAssertEqual(state.identityFollowups?.count, 6000)
    }

    func testASaveBeforeTheReadAheadFinishesLosesNothing() async throws {
        let db = try DatabaseQueue()
        var seeded = UploadQueueState()
        seeded.identityFollowups = (0..<3000).map { source($0) }
        try IdentityFollowupStore(rows: QueueRowStore { db }).save(&seeded)
        let store = IdentityFollowupStore(rows: QueueRowStore { db })
        var state = UploadQueueState()
        let reading = Task { await store.readAhead() }
        await Task.yield() // the read is under way
        state.enqueueIdentity(source(4000))
        try store.save(&state)
        store.forget() // and a later checkpoint failed, so the next load must not use that older read
        await reading.value
        var after = UploadQueueState()
        try store.load(into: &after)
        XCTAssertEqual(after.identityFollowups?.count, 3001)
        XCTAssertEqual(after.identityFollowups?.last, source(4000))
        XCTAssertEqual(try rowCount(db), 3001)
    }

    func testSubjectQueueReadAheadMatchesAndNeverReplacesANewerQueue() async throws {
        let db = try DatabaseQueue(), old = try defaults()
        var seeded = queue(0..<3000)
        seeded.deferSources([hash(0)], now: Date(timeIntervalSince1970: 1), reason: "head")
        try SubjectResolutionStore(rows: QueueRowStore { db }, legacy: old).save(seeded, "s")
        let direct = try SubjectResolutionStore(rows: QueueRowStore { db }, legacy: old).load("s")

        let calm = SubjectResolutionStore(rows: QueueRowStore { db }, legacy: old)
        await calm.readAhead("s")
        XCTAssertEqual(try calm.load("s"), direct)

        let store = SubjectResolutionStore(rows: QueueRowStore { db }, legacy: old)
        let reading = Task { await store.readAhead("s") }
        await Task.yield()
        var newer = try store.load("s")
        newer.acknowledge(localIdentifier: "asset/4000", sourceHash: hash(4000), now: Date(timeIntervalSince1970: 2))
        try store.save(newer, "s")
        await reading.value
        XCTAssertEqual(try store.load("s"), newer)
        XCTAssertEqual(try rowCount(db), 3001)
    }

    func testReadAheadLeavesTheOldBlobForLoadToMove() async throws {
        let db = try DatabaseQueue(), old = try defaults(), q = queue(0..<50)
        old.set(try JSONEncoder().encode(q), forKey: "s")
        let store = SubjectResolutionStore(rows: QueueRowStore { db }, legacy: old)
        await store.readAhead("s")
        XCTAssertNotNil(old.data(forKey: "s"))
        XCTAssertEqual(try store.load("s"), q)
    }

    func testAReadAheadThatCannotOpenIsRetried() async throws {
        let db = try DatabaseQueue()
        var seeded = UploadQueueState()
        seeded.identityFollowups = [source(1)]
        try IdentityFollowupStore(rows: QueueRowStore { db }).save(&seeded)
        var locked = true
        let store = IdentityFollowupStore(rows: QueueRowStore { if locked { throw CocoaError(.fileReadNoPermission) }; return db })
        var state = UploadQueueState()
        await store.readAhead()
        XCTAssertThrowsError(try store.load(into: &state))
        locked = false
        await store.readAhead()
        try store.load(into: &state)
        XCTAssertEqual(state, seeded)
    }
}
