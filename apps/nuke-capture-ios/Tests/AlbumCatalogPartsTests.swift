import XCTest
import GRDB
@testable import NukeAlbumLedger

/// The compact form of the library history: nothing lost at any interruption, small writes, and a sync
/// that catches up. All data is synthetic.
final class AlbumCatalogPartsTests: XCTestCase {
    private func photos(_ range: Range<Int>, version: String = "1") -> [LocalAlbumPhoto] {
        range.map { LocalAlbumPhoto(localIdentifier: "synthetic-\($0 &* 7919)", sourceVersion: "\(version).25",
            captureAt: $0 % 3 == 0 ? nil : "2026-01-01T00:00:00Z", latitude: $0 % 2 == 0 ? 0.1 + Double($0) / 7 : nil, longitude: nil) }
    }
    private func album(_ id: String, _ name: String?, _ photos: [LocalAlbumPhoto]) -> LocalPhotoAlbum {
        LocalPhotoAlbum(id: id, name: name, folderPath: ["Folder \"é\" / 1"], sourceKind: "user_album", photos: photos)
    }
    private func catalog(_ albums: [LocalPhotoAlbum], scope: String = "full", photos: [LocalAlbumPhoto]? = nil) -> LocalAlbumCatalog {
        LocalAlbumCatalog(accessScope: scope, observedAt: Date(), albums: albums, photos: photos)
    }
    private func json(_ catalog: LocalAlbumCatalog?) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(catalog), as: UTF8.self)
    }
    /// A row exactly as the earlier app versions wrote it.
    private func insertPayload(_ payload: String, _ queue: DatabaseQueue) throws {
        try queue.write { try $0.execute(sql: "INSERT INTO photo_album_catalog(id,digest,payload,observedAt) VALUES (?,?,?,?)",
            arguments: [UUID().uuidString, UUID().uuidString, payload, Date()]) }
    }
    private func history() -> [LocalAlbumCatalog] {
        let a = album("a", "One", photos(0..<300)), b = album("b", nil, [])
        return [catalog([a, b], photos: photos(0..<2000)),
                catalog([a, b], photos: photos(0..<1000) + photos(5000..<5001) + photos(1000..<2000)),
                catalog([], scope: "limited", photos: []),
                catalog([album("a", "Two", Array(photos(0..<300).reversed()))], photos: nil),
                catalog([a, b], photos: photos(0..<2000))]
    }
    private func fileQueue() throws -> (DatabaseQueue, String) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("test.sqlite").path
        return (try DatabaseQueue(path: path), path)
    }
    private func send(_ store: LocalStore, _ user: String, collapseAfter: Int = 32) throws -> [NativeAlbumCaptureRequest] {
        var sent: [NativeAlbumCaptureRequest] = []
        while let request = try store.nextNativeAlbumCapture(userId: user, collapseAfter: collapseAfter) {
            sent.append(request)
            try store.acknowledgeNativeAlbumCapture(request, setId: "set", captureId: request.requestId)
        }
        return sent
    }
    private func names(_ requests: [NativeAlbumCaptureRequest]) throws -> [String] {
        try requests.map {
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.payloadJSON.utf8)) as? [String: Any])
            return try XCTUnwrap((json["album"] as? [String: Any])?["name"] as? String)
        }
    }

    func testConversionInterruptedAtEveryStepKeepsEveryStateReadable() throws {
        let (queue, path) = try fileQueue()
        var store = try LocalStore(databaseQueue: queue)
        let expected = try history().map(json)
        for payload in expected { try insertPayload(payload, queue) }
        func check(_ note: String) throws {
            for (index, payload) in expected.enumerated() {
                XCTAssertEqual(try json(store.albumCatalog(rowId: Int64(index + 1))), payload, "\(note), event \(index + 1)")
            }
            XCTAssertEqual(try json(store.latestAlbumCatalog()), expected.last, note)
        }
        try check("before")
        while let row = try store.nextUnconvertedAlbumCatalog() {
            XCTAssertTrue(try store.writeAlbumCatalogParts(rowId: row))
            store = try LocalStore(databaseQueue: DatabaseQueue(path: path))   // killed after the parts, before the check
            try check("parts written \(row)")
            XCTAssertEqual(try store.nextUnconvertedAlbumCatalog(), row)
            XCTAssertTrue(try store.writeAlbumCatalogParts(rowId: row))
            try store.retireAlbumCatalogPayload(rowId: row)
            store = try LocalStore(databaseQueue: DatabaseQueue(path: path))
            try check("retired \(row)")
        }
        XCTAssertFalse(try store.convertNextAlbumCatalog())
        XCTAssertEqual(try queue.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM photo_album_catalog WHERE payload<>''") }, 0)
    }

    func testAbortedWriteLeavesNothingBehind() throws {
        let queue = try DatabaseQueue(), store = try LocalStore(databaseQueue: queue)
        let payload = try json(history()[0])
        try insertPayload(payload, queue)
        try queue.write { try $0.execute(sql: "CREATE TRIGGER stop BEFORE INSERT ON photo_album_catalog_manifest BEGIN SELECT RAISE(ABORT,'stop'); END") }
        XCTAssertThrowsError(try store.convertNextAlbumCatalog())
        XCTAssertEqual(try queue.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM photo_album_catalog_part") }, 0)
        try queue.write { try $0.execute(sql: "DROP TRIGGER stop; CREATE TRIGGER stop BEFORE UPDATE ON photo_album_catalog BEGIN SELECT RAISE(ABORT,'stop'); END") }
        XCTAssertThrowsError(try store.convertNextAlbumCatalog())
        XCTAssertEqual(try json(store.latestAlbumCatalog()), payload)
        try queue.write { try $0.execute(sql: "DROP TRIGGER stop") }
        XCTAssertTrue(try store.convertNextAlbumCatalog())
        XCTAssertEqual(try json(store.latestAlbumCatalog()), payload)
    }

    func testPayloadThatPartsCannotReproduceIsKept() throws {
        let queue = try DatabaseQueue(), store = try LocalStore(databaseQueue: queue)
        let good = try json(history()[0])
        let unknownKey = good.replacingOccurrences(of: "\"accessScope\"", with: "\"aFutureKey\":1,\"accessScope\"")
        for payload in [unknownKey, "not a catalog", good] { try insertPayload(payload, queue) }
        XCTAssertTrue(try store.writeAlbumCatalogParts(rowId: 3))
        try queue.write { try $0.execute(sql: "UPDATE photo_album_catalog_part SET body='[]' WHERE id=(SELECT MIN(id) FROM photo_album_catalog_part)") }
        while try store.convertNextAlbumCatalog() {}
        XCTAssertEqual(try queue.read { try String.fetchAll($0, sql: "SELECT payload FROM photo_album_catalog ORDER BY rowid") },
                       [unknownKey, "not a catalog", good])
        XCTAssertEqual(try json(store.latestAlbumCatalog()), good)
        XCTAssertEqual(try store.reclaimAlbumCatalogSpace(minimumFree: 0), 0)   // in memory: nothing to return
    }

    func testASecondConverterCannotUndoAFinishedEvent() throws {
        let queue = try DatabaseQueue(), store = try LocalStore(databaseQueue: queue)
        let payload = try json(history()[0])
        try insertPayload(payload, queue)
        XCTAssertTrue(try store.convertNextAlbumCatalog())
        XCTAssertFalse(try store.writeAlbumCatalogParts(rowId: 1))
        try store.retireAlbumCatalogPayload(rowId: 1)
        XCTAssertEqual(try json(store.latestAlbumCatalog()), payload)
        XCTAssertNil(try store.nextUnconvertedAlbumCatalog())
    }

    func testOnePhotoInTheMiddleWritesKilobytesAndNothingWhenUnchanged() throws {
        let queue = try DatabaseQueue(), store = try LocalStore(databaseQueue: queue)
        let all = photos(0..<20_000)
        try store.recordAlbumCatalog(catalog([album("a", "One", Array(all[0..<4000]))], photos: all))
        func size() throws -> Int {
            try queue.read { try Int.fetchOne($0, sql: """
                SELECT (SELECT SUM(LENGTH(body)) FROM photo_album_catalog_part)+(SELECT SUM(LENGTH(body)) FROM photo_album_catalog_manifest)
                +(SELECT SUM(LENGTH(payload)) FROM photo_album_catalog)
                """)! }
        }
        let before = try size()
        try store.recordAlbumCatalog(catalog([album("a", "One", Array(all[0..<4000]))], photos: all))
        XCTAssertEqual(try size(), before)
        var changed = all; changed.insert(contentsOf: photos(90_000..<90_001), at: 2000)
        let next = catalog([album("a", "One", Array(changed[0..<4001]))], photos: changed)
        try store.recordAlbumCatalog(next)
        XCTAssertLessThan(try size() - before, 100_000)
        XCTAssertEqual(try json(store.latestAlbumCatalog()), try json(next))
    }

    func testReclaimShrinksTheFileAndKeepsRowNumbers() throws {
        let (queue, path) = try fileQueue()
        let store = try LocalStore(databaseQueue: queue)
        let expected = try history().map(json)
        for payload in expected { try insertPayload(payload, queue) }
        try queue.write { db in
            try db.execute(sql: "UPDATE photo_album_catalog SET rowid=rowid+10 WHERE rowid>3")   // a gap in the numbers
        }
        XCTAssertEqual(try store.reclaimAlbumCatalogSpace(minimumFree: 0), 0)   // refused while anything is unconverted
        while try store.convertNextAlbumCatalog() {}
        let before = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: path)[.size] as? Int)
        XCTAssertGreaterThan(try store.reclaimAlbumCatalogSpace(minimumFree: 0), 0)
        XCTAssertLessThan(try XCTUnwrap(FileManager.default.attributesOfItem(atPath: path)[.size] as? Int), before)
        for (row, payload) in zip([1, 2, 3, 14, 15], expected) { XCTAssertEqual(try json(store.albumCatalog(rowId: Int64(row))), payload) }
    }

    func testRequestsAreTheSameBeforeAndAfterConversion() throws {
        let (queue, path) = try fileQueue()
        let store = try LocalStore(databaseQueue: queue)
        for state in history() { try insertPayload(json(state), queue) }
        try queue.write { try $0.execute(sql: "INSERT INTO native_album_account_cursor(userId,catalogRowId) VALUES ('u',0)") }
        let copy = path + ".copy"
        try FileManager.default.copyItem(atPath: path, toPath: copy)
        let converted = try LocalStore(databaseQueue: DatabaseQueue(path: copy))
        while try converted.convertNextAlbumCatalog() {}
        let sent = try send(store, "u")
        XCTAssertGreaterThan(sent.count, 3)
        XCTAssertEqual(try send(converted, "u").map(\.payloadJSON), sent.map(\.payloadJSON))
    }

    func testLongBacklogGoesToTheNewestFullStateAndALostReplyKeepsItsRequest() throws {
        let queue = try DatabaseQueue(), store = try LocalStore(databaseQueue: queue)
        func record(_ name: String, _ other: String = "Still") throws {
            try store.recordAlbumCatalog(catalog([album("a", name, []), album("b", other, [])]))
        }
        try record("Start")
        XCTAssertEqual(try names(send(store, "u")), ["Start", "Still"])
        for index in 1...40 { try record("Name \(index)", "Other \(index)") }
        try store.recordAlbumCatalog(catalog([], scope: "limited"))
        let first = try XCTUnwrap(store.nextNativeAlbumCapture(userId: "u"))
        XCTAssertEqual(try names([first]), ["Name 40"])
        try record("Later")                                           // the reply was lost and the library moved on
        XCTAssertEqual(try store.nextNativeAlbumCapture(userId: "u")?.payloadJSON, first.payloadJSON)
        XCTAssertEqual(try names(send(store, "u")), ["Name 40", "Other 40", "Later", "Still"])
        XCTAssertNil(try store.nextNativeAlbumCapture(userId: "u"))
    }

    /// A step is decided outside the database, so the account can move before it is recorded.
    func testAStepDecidedBeforeTheAccountMovedIsNotRecorded() throws {
        let queue = try DatabaseQueue(), store = try LocalStore(databaseQueue: queue)
        func cursor() throws -> [Int64?] {
            try queue.read { let row = try Row.fetchOne($0, sql: "SELECT catalogRowId,targetRowId FROM native_album_account_cursor")!
                return [row["catalogRowId"], row["targetRowId"]] }
        }
        for name in ["A", "B"] { try store.recordAlbumCatalog(catalog([album("a", name, []), album("b", "Still", [])])) }
        try queue.write { try $0.execute(sql: "INSERT INTO native_album_account_cursor(userId,catalogRowId) VALUES ('u',0)") }

        let stale = try XCTUnwrap(store.prepareNativeAlbumCapture(userId: "u"))
        let request = try XCTUnwrap(stale.request)
        try store.acknowledgeNativeAlbumCapture(request, setId: "s", captureId: request.requestId)   // another run delivered it
        XCTAssertFalse(try store.commitNativeAlbumCapture(stale))
        XCTAssertEqual(try store.nextNativeAlbumCapture(userId: "u")?.albumId, "b")

        let both = try XCTUnwrap(store.nextNativeAlbumCapture(userId: "u"))
        try store.acknowledgeNativeAlbumCapture(both, setId: "s", captureId: both.requestId)
        let settled = try XCTUnwrap(store.prepareNativeAlbumCapture(userId: "u"))
        XCTAssertNil(settled.request)
        try store.recordAlbumCatalog(catalog([album("a", "C", []), album("b", "Still", [])]))   // a new event moves nothing
        XCTAssertTrue(try store.commitNativeAlbumCapture(settled))
        XCTAssertEqual(try cursor(), [1, nil])
        XCTAssertFalse(try store.commitNativeAlbumCapture(settled))                              // the cursor is past it now

        let pinning = try XCTUnwrap(store.prepareNativeAlbumCapture(userId: "u", collapseAfter: 1))
        XCTAssertTrue(pinning.pinsTarget)
        try queue.write { try $0.execute(sql: "UPDATE native_album_account_cursor SET targetRowId=2") }   // another run chose first
        XCTAssertFalse(try store.commitNativeAlbumCapture(pinning))
        XCTAssertEqual(try cursor(), [1, 2])
        XCTAssertEqual(try names(send(store, "u")), ["B", "C"])
    }

    func testLostReplyFromAnEarlierEventIsAdoptedOnlyWhenItIsOurs() throws {
        let queue = try DatabaseQueue(), store = try LocalStore(databaseQueue: queue)
        for name in ["A", "B", "C"] { try store.recordAlbumCatalog(catalog([album("a", name, [])])) }
        try queue.write { try $0.execute(sql: "INSERT INTO native_album_account_cursor(userId,catalogRowId) VALUES ('u',0)") }
        let first = try XCTUnwrap(store.nextNativeAlbumCapture(userId: "u"))   // landed, but its reply was lost
        let target = try XCTUnwrap(store.nextNativeAlbumCapture(userId: "u", collapseAfter: 1))
        XCTAssertEqual(try names([first, target]), ["A", "C"])
        XCTAssertFalse(try store.adoptNativeAlbumCapture(after: target, currentCaptureId: UUID().uuidString, setId: "s"))
        XCTAssertTrue(try store.adoptNativeAlbumCapture(after: target, currentCaptureId: first.requestId.lowercased(), setId: "s"))
        let next = try XCTUnwrap(store.nextNativeAlbumCapture(userId: "u"))
        XCTAssertEqual(next.requestId, target.requestId)
        XCTAssertTrue(next.payloadJSON.lowercased().contains(first.requestId.lowercased()))
    }

    /// The part of bulk_add_to_image_set that decides: a known request is accepted again, a wrong
    /// predecessor is answered with the capture the server holds.
    private final class Server {
        var current: [String: String] = [:], accepted: [NativeAlbumCaptureRequest] = [], requests = 0
        func receive(_ request: NativeAlbumCaptureRequest) throws -> NativeAlbumReceipt {
            requests += 1
            let id = request.requestId.lowercased()
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(request.payloadJSON.utf8)) as? [String: Any])
            if !accepted.contains(where: { $0.requestId.lowercased() == id }) {
                guard (json["previous_capture_id"] as? String)?.lowercased() == current[request.albumId] else {
                    return NativeAlbumReceipt(status: "predecessor_conflict", current_capture_id: current[request.albumId], current_set_id: "s")
                }
                accepted.append(request); current[request.albumId] = id
            }
            return NativeAlbumReceipt(status: "retained", image_set_id: "s", capture_id: id, is_current: current[request.albumId] == id)
        }
    }

    /// Two copies of one phone's record; `ahead` has delivered an event later than the target `behind` remembers.
    @MainActor private func adoptLater(_ later: [LocalPhotoAlbum], then: [LocalPhotoAlbum]) async throws -> (Server, LocalStore, Int) {
        let queue = try DatabaseQueue(), store = try LocalStore(databaseQueue: queue), server = Server()
        try store.recordAlbumCatalog(catalog([album("a", "Start", []), album("b", "Still", [])]))
        _ = await NativeAlbumCatchUp.run(store: store, userId: "u", budget: 9, isCurrent: { true }, send: server.receive)
        for index in 1...40 { try store.recordAlbumCatalog(catalog([album("a", "Name \(index)", []), album("b", "Still", [])])) }
        XCTAssertEqual(try names([XCTUnwrap(store.nextNativeAlbumCapture(userId: "u"))]), ["Name 40"])   // now the target
        try store.recordAlbumCatalog(catalog(later))
        let ahead = try DatabaseQueue(); try queue.backup(to: ahead)
        try await ahead.write { try $0.execute(sql: "UPDATE native_album_account_cursor SET targetRowId=NULL,catalogRowId=(SELECT MAX(rowid)-1 FROM photo_album_catalog)") }
        let first = await NativeAlbumCatchUp.run(store: try LocalStore(databaseQueue: ahead), userId: "u", budget: 9, isCurrent: { true }, send: server.receive)
        XCTAssertEqual(first.captured, 1)
        try store.recordAlbumCatalog(catalog(then))
        let before = server.requests
        let outcome = await NativeAlbumCatchUp.run(store: store, userId: "u", budget: 9, isCurrent: { true }, send: server.receive)
        XCTAssertNil(outcome.error); XCTAssertFalse(outcome.needsReview)
        XCTAssertNil(try store.nextNativeAlbumCapture(userId: "u"))
        return (server, store, server.requests - before)
    }

    @MainActor func testAdoptingACaptureLaterThanTheTargetNeverSendsTheOlderStateOverIt() async throws {
        let still = album("b", "Still", [])
        let (server, _, requests) = try await adoptLater([album("a", "Later", []), still], then: [album("a", "Latest", []), still])
        XCTAssertEqual(try names(server.accepted), ["Start", "Still", "Later", "Latest"])
        XCTAssertEqual(requests, 2)                                   // the conflict, then the newest state
    }

    @MainActor func testAdoptingALaterRemovalDoesNotBringTheAlbumBack() async throws {
        let still = album("b", "Still", [])
        let (server, _, requests) = try await adoptLater([still], then: [still, album("c", "New", [])])
        XCTAssertEqual(try names(server.accepted), ["Start", "Still", "Start", "New"])
        XCTAssertTrue(server.accepted[2].payloadJSON.contains("\"present\":false"))
        XCTAssertEqual(requests, 2)
    }

    @MainActor func testEveryAdoptedConflictUsesTheBudget() async throws {
        let queue = try DatabaseQueue(), store = try LocalStore(databaseQueue: queue)
        for index in 1...20 { try store.recordAlbumCatalog(catalog([album("a", "Name \(index)", [])])) }
        // A server that always answers with yet another of this phone's captures.
        let probe = try DatabaseQueue(); try queue.backup(to: probe)
        try await probe.write { try $0.execute(sql: "INSERT INTO native_album_account_cursor(userId,catalogRowId) VALUES ('u',0)") }
        let ids = try send(LocalStore(databaseQueue: probe), "u").map(\.requestId)
        XCTAssertEqual(ids.count, 20)
        var requests = 0
        let outcome = await NativeAlbumCatchUp.run(store: store, userId: "u", budget: 5, isCurrent: { true }) { _ in
            requests += 1
            return NativeAlbumReceipt(status: "predecessor_conflict", current_capture_id: ids[requests - 1], current_set_id: "s")
        }
        XCTAssertEqual(requests, 5)
        XCTAssertEqual(outcome.captured, 0); XCTAssertFalse(outcome.needsReview); XCTAssertNil(outcome.error)
    }

    @MainActor func testARefusalEndsTheRunAndTheSameRequestIsSentNextTime() async throws {
        struct Refused: Error {}
        let store = try LocalStore(databaseQueue: DatabaseQueue()), server = Server()
        try store.recordAlbumCatalog(catalog([album("a", "One", []), album("b", "Two", [])]))
        var refused: [String] = []
        let outcome = await NativeAlbumCatchUp.run(store: store, userId: "u", budget: 8, isCurrent: { true }) {
            refused.append($0.requestId); throw Refused()
        }
        XCTAssertTrue(outcome.error is Refused); XCTAssertEqual(refused.count, 1)
        _ = await NativeAlbumCatchUp.run(store: store, userId: "u", budget: 8, isCurrent: { true }, send: server.receive)
        XCTAssertEqual(server.accepted.first?.requestId, refused[0])
        XCTAssertEqual(try names(server.accepted), ["One", "Two"])
    }

    /// A refusal (400) writes nothing; a conflict naming a capture that is not ours writes nothing either.
    func testRefusedOrConflictingRequestKeepsTheCaptureAndIsRetriedWithTheSameId() throws {
        let (queue, path) = try fileQueue()
        var store = try LocalStore(databaseQueue: queue)
        try store.recordAlbumCatalog(catalog([album("a", "One", photos(0..<5))]))
        _ = try send(store, "u")
        let changed = catalog([album("a", "Two", photos(0..<9))])
        try store.recordAlbumCatalog(changed)
        func ledger() throws -> [String] {
            try queue.read { db in
                try ["native_album_sync_receipt", "native_album_account_cursor"].flatMap {
                    try Row.fetchAll(db, sql: "SELECT * FROM \($0) ORDER BY 1,2").map(\.description) }
            }
        }
        let refused = try XCTUnwrap(store.nextNativeAlbumCapture(userId: "u")), before = try ledger()
        XCTAssertFalse(try store.adoptNativeAlbumCapture(after: refused, currentCaptureId: UUID().uuidString, setId: "s"))
        store = try LocalStore(databaseQueue: DatabaseQueue(path: path))             // the app was closed in between
        let retry = try XCTUnwrap(store.nextNativeAlbumCapture(userId: "u"))
        XCTAssertEqual(retry.requestId, refused.requestId)
        XCTAssertEqual(retry.payloadJSON, refused.payloadJSON)
        XCTAssertEqual(try ledger(), before)
        XCTAssertEqual(try json(store.latestAlbumCatalog()), try json(changed))
        XCTAssertEqual(try send(store, "u").map(\.requestId), [refused.requestId])   // accepted later
    }

    func testTwoAccountsKeepTheirOwnCursorTargetAndReceipts() throws {
        let queue = try DatabaseQueue(), store = try LocalStore(databaseQueue: queue)
        try store.recordAlbumCatalog(catalog([album("a", "Start", [])]))
        let one = try send(store, "one")
        for index in 1...40 { try store.recordAlbumCatalog(catalog([album("a", "Name \(index)", [])])) }
        XCTAssertEqual(try names([XCTUnwrap(store.nextNativeAlbumCapture(userId: "one"))]), ["Name 40"])
        let two = try send(store, "two")                              // a new account starts at the present state
        XCTAssertEqual(try names(two), ["Name 40"])
        XCTAssertNotEqual(two[0].requestId, one[0].requestId)
        XCTAssertFalse(two[0].payloadJSON.contains(one[0].requestId))
        XCTAssertEqual(try names(send(store, "one")), ["Name 40"])
    }
}
