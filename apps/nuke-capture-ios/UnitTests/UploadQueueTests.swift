// UploadQueueTests.swift — the background upload queue's state machine and the response rule.
// On 2026-10-29 the owner's 311 frames landed 40 per open because the upload lived inside the sync
// pass; the queue is what lets a transfer finish after the app is gone.

import XCTest
import GRDB
@testable import NukeCapture

final class UploadQueueTests: XCTestCase {
    private func item(_ id: String, attempts: Int = 0, state: UploadItem.State = .queued, userID: String = "u") -> UploadItem {
        var i = UploadItem(assetID: id, sha256: String(repeating: "a", count: 64), storagePath: "users/u/capture-relay/a/IMG_1.HEIC",
                           fileName: "a.bin", mimeType: "image/heic", seenKey: "IMG_1.HEIC|10", userID: userID,
                           row: Data("{}".utf8), privacyReceipt: nil)
        i.attempts = attempts
        i.state = state
        return i
    }

    func testEnqueueIsOncePerAsset() {
        var q = UploadQueueState()
        XCTAssertTrue(q.enqueue(item("A")))
        XCTAssertFalse(q.enqueue(item("A")))
        XCTAssertTrue(q.isPending(assetID: "A"))
        XCTAssertEqual(q.queued.count, 1)
    }

    func testPassSummarySeparatesDeliveredPhotosFromPrivateMetadataAndQueuedTransfers() {
        XCTAssertEqual(CaptureTransferCounts(uploaded: 2, metadataOnly: 2, queuedForUpload: 3).summary,
                       "0 photos delivered · 2 metadata only · 3 queued")
        XCTAssertEqual(CaptureTransferCounts(uploaded: 5, metadataOnly: 1, queuedForUpload: 0).summary,
                       "4 photos delivered · 1 metadata only · 0 queued")
    }

    func testStoredRetriesRotateAcrossColdStartsAndStayWithTheirAccount() throws {
        var q = UploadQueueState()
        q.enqueue(item("foreign", state: .uploaded, userID: "other"))
        q.enqueue(item("new"))
        q.enqueue(item("busy", state: .uploaded))
        q.enqueue(item("sending", state: .uploading))
        for id in ["A", "B", "C"] { q.enqueue(item(id, state: .uploaded)) }
        for expected in ["A", "B", "C", "A"] {
            let retry = q.nextStoredRetry(userID: "u", inFlight: ["busy"])
            XCTAssertEqual(retry?.assetID, expected)
            // Kill after saving the turn, before any response arrives.
            q = try JSONDecoder().decode(UploadQueueState.self, from: JSONEncoder().encode(q))
        }
        XCTAssertEqual(q.nextStoredRetry(userID: "other", inFlight: [])?.assetID, "foreign")
        XCTAssertEqual(q.queued.map(\.assetID), ["new"])
        XCTAssertEqual(q.inFlight.map(\.assetID), ["sending"])
        XCTAssertEqual(q.landedToday, 0)
        XCTAssertNil(q.identityFollowups)
    }

    func testStoredReceiptBatchIsBoundedAndCannotTakeAnotherTransfersTurn() throws {
        var q = UploadQueueState()
        q.enqueue(item("foreign", state: .uploaded, userID: "other"))
        q.enqueue(item("waiting"))
        q.enqueue(item("sending", state: .uploading))
        q.enqueue(item("busy", state: .uploaded))
        for i in 0..<90 { q.enqueue(item(String(i), state: .uploaded)) }
        let first = try XCTUnwrap(q.nextStoredRetry(userID: "u", inFlight: ["busy"]))
        XCTAssertEqual(first.assetID, "0")
        let batch = q.storedReceiptBatch(startingWith: first, inFlight: ["busy"])
        XCTAssertEqual(batch.map(\.assetID), (0..<24).map(String.init))
        XCTAssertTrue(q.storedReceiptBatch(startingWith: first, inFlight: ["0"]).isEmpty)
        XCTAssertEqual(q.nextStoredRetry(userID: "u", inFlight: ["busy"])?.assetID, "1")
        XCTAssertTrue(q.complete(first, currentUserID: "u", dayKey: "day"))
        XCTAssertTrue(q.storedReceiptBatch(startingWith: first, inFlight: []).isEmpty)
        XCTAssertEqual(q.landedToday, 1)
    }

    /// 2026-12-24: 30 rows that had been on the server for half a day were still waiting on the phone. One
    /// batch settled per wake, and each wake booked the next because the queue was not empty.
    @MainActor
    func testOneWakeSettlesEveryStoredRowTheServerConfirms() async throws {
        let retries = StoredRowRetries()
        var q = UploadQueueState()
        for i in 0..<60 { q.enqueue(item(String(i), state: .uploaded)) }
        var requests = 0
        retries.schedule(userID: "u", next: { q.nextStoredRetry(userID: "u", inFlight: []) }, retry: { first in
            requests += 1
            let owed = q.storedCount(userID: "u")
            await Task.yield()
            for item in q.storedReceiptBatch(startingWith: first, inFlight: []) {
                q.complete(item, currentUserID: "u", dayKey: "day")
            }
            return q.storedCount(userID: "u") < owed
        })
        await retries.finish()
        XCTAssertEqual(q.storedCount(userID: "u"), 0, "the wake waits until nothing is owed")
        XCTAssertEqual(requests, 3)
        XCTAssertEqual(retries.tally.take(), ["started": 1, "drained": 1])
    }

    @MainActor
    func testAnUnconfirmedRowEndsTheWakeAndKeepsItsPlace() async {
        let retries = StoredRowRetries()
        var q = UploadQueueState()
        for id in ["A", "B"] { q.enqueue(item(id, state: .uploaded)) }
        var requests = 0
        retries.schedule(userID: "u", next: { q.nextStoredRetry(userID: "u", inFlight: []) },
                         retry: { _ in requests += 1; return false })
        await retries.finish()
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(q.storedCount(userID: "u"), 2, "a failed read proves nothing")
        XCTAssertEqual(retries.tally.take(), ["started": 1, "no_progress": 1])
    }

    @MainActor
    func testAnExpiredWakeCancelsTheRetryAndDropsNothing() async {
        let retries = StoredRowRetries()
        var q = UploadQueueState()
        for id in ["A", "B"] { q.enqueue(item(id, state: .uploaded)) }
        let started = expectation(description: "request started")
        var requests = 0
        retries.schedule(userID: "u", next: { q.nextStoredRetry(userID: "u", inFlight: []) }, retry: { _ in
            requests += 1
            started.fulfill()
            try? await Task.sleep(for: .seconds(30))
            return true
        })
        let wake = Task { await retries.finish() }
        await fulfillment(of: [started], timeout: 2)
        wake.cancel()
        await wake.value
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(retries.tally.take(), ["started": 1, "cancelled": 1])
        XCTAssertEqual(q.storedCount(userID: "u"), 2)
    }

    func testPassTallyCountsEveryTriggerUntilAReportTakesIt() {
        var tally = ReportTally()
        for t in [SyncTrigger.recentUploads, .recentUploads, .libraryChange] { tally.count(t.rawValue) }
        XCTAssertEqual(tally.take(), ["recent_uploads": 2, "library_change": 1])
        XCTAssertEqual(tally.take(), [:])
    }

    @MainActor
    func testSlowStoredRowCannotBlockFreshStagingOrMultiplyOnWake() async throws {
        let retries = StoredRowRetries()
        var q = UploadQueueState()
        for id in ["slow", "waiting"] { q.enqueue(item(id, state: .uploaded)) }
        let started = expectation(description: "one stored request started")
        let gate = AsyncStream<Void>.makeStream()
        let worker = try XCTUnwrap(retries.schedule(userID: "u", next: {
            q.nextStoredRetry(userID: "u", inFlight: [])
        }, retry: { item in
            XCTAssertEqual(item.assetID, "slow")
            started.fulfill()
            for await _ in gate.stream {}
            return false
        }))
        await fulfillment(of: [started], timeout: 2)
        XCTAssertNil(retries.schedule(userID: "u", next: {
            XCTFail("concurrent wake consumed another turn"); return nil
        }, retry: { _ in XCTFail("concurrent retry"); return false }))
        XCTAssertTrue(q.enqueue(item("fresh")))
        q.markUploading(assetID: "fresh", transferID: "new-transfer")
        XCTAssertEqual(q.activeTransfer("new-transfer")?.assetID, "fresh")
        XCTAssertEqual(q.landedToday, 0)
        gate.continuation.finish()
        await worker.value
        let later = try XCTUnwrap(retries.schedule(userID: "u", next: {
            q.nextStoredRetry(userID: "u", inFlight: [])
        }, retry: { item in XCTAssertEqual(item.assetID, "waiting"); return false }))
        await later.value
        XCTAssertEqual(q.items.count, 3)
        XCTAssertNil(q.identityFollowups)
    }

    func testCompleteLeavesTheQueueAndCountsTheDay() {
        var q = UploadQueueState()
        q.enqueue(item("A")); q.enqueue(item("B"))
        q.markUploading(assetID: "A")
        XCTAssertEqual(q.inFlight.map(\.assetID), ["A"])
        XCTAssertEqual(q.item(for: "A")?.attempts, 1)
        q.acknowledge("A", dayKey: "2026-10-29")
        XCTAssertFalse(q.isPending(assetID: "A"))
        XCTAssertEqual(q.landedToday, 1)
        q.acknowledge("B", dayKey: "2026-10-30")
        XCTAssertEqual(q.landedToday, 1, "a new day starts the count over")
        XCTAssertEqual(q.landedDay, "2026-10-30")
    }

    func testRetryableFailureReturnsToQueuedUntilTheCap() {
        var q = UploadQueueState()
        q.enqueue(item("A"))
        q.markUploading(assetID: "A")
        XCTAssertFalse(q.fail(assetID: "A", error: "HTTP 503", retryable: true, maxAttempts: 3))
        XCTAssertEqual(q.item(for: "A")?.state, .queued)
        XCTAssertEqual(q.item(for: "A")?.lastError, "HTTP 503")
        q.markUploading(assetID: "A"); q.fail(assetID: "A", error: "x", retryable: true, maxAttempts: 3)
        q.markUploading(assetID: "A")
        XCTAssertTrue(q.fail(assetID: "A", error: "x", retryable: true, maxAttempts: 3), "the third attempt is the last")
        XCTAssertFalse(q.isPending(assetID: "A"))
    }

    func testFinalFailureDropsAtOnce() {
        var q = UploadQueueState()
        q.enqueue(item("A"))
        XCTAssertTrue(q.fail(assetID: "A", error: "HTTP 400", retryable: false, maxAttempts: 3))
        XCTAssertTrue(q.items.isEmpty)
    }

    func testOrphansRequeueWhenNoTaskCarriesThem() {
        var q = UploadQueueState()
        q.enqueue(item("A")); q.enqueue(item("B"))
        q.markUploading(assetID: "A"); q.markUploading(assetID: "B")
        q.requeueOrphans(liveTaskIDs: ["B"])
        XCTAssertEqual(q.item(for: "A")?.state, .queued)
        XCTAssertEqual(q.item(for: "B")?.state, .uploading)
    }

    func testStorageCheckpointSurvivesRestartAndOnlyCurrentTransferCanFinish() throws {
        var q = UploadQueueState()
        q.enqueue(item("A"))
        q.markUploading(assetID: "A", transferID: "old")
        let old = try XCTUnwrap(q.activeTransfer("old"))
        q.requeueOrphans(liveTaskIDs: [])
        q.markUploading(assetID: "A", transferID: "new")
        q.markStored(old)
        XCTAssertNil(q.activeTransfer("old"))
        XCTAssertNil(q.activeTransfer("A"))
        let live = try XCTUnwrap(q.activeTransfer("new"))
        XCTAssertFalse(q.complete(live, currentUserID: "u", dayKey: "day"))
        q.markStored(live)
        var restarted = try JSONDecoder().decode(UploadQueueState.self, from: JSONEncoder().encode(q))
        restarted.requeueOrphans(liveTaskIDs: [])
        XCTAssertTrue(restarted.queued.isEmpty, "no second storage upload while waiting for a row")
        XCTAssertNil(restarted.activeTransfer("new"))
        let stored = try XCTUnwrap(restarted.item(for: "A"))
        XCTAssertFalse(restarted.complete(stored, currentUserID: nil, dayKey: "day"))
        XCTAssertFalse(restarted.complete(stored, currentUserID: "other", dayKey: "day"))
        XCTAssertFalse(restarted.complete(item("A", state: .uploaded), currentUserID: "u", dayKey: "day"))
        XCTAssertEqual(restarted.landedToday, 0)
        XCTAssertNil(restarted.identityFollowups)
        XCTAssertTrue(restarted.complete(stored, currentUserID: "u", dayKey: "day", identityMethodVersion: "method"))
        XCTAssertFalse(restarted.complete(stored, currentUserID: "u", dayKey: "day", identityMethodVersion: "method"))
        XCTAssertEqual(restarted.landedToday, 1)
        XCTAssertEqual(restarted.landedByUser, ["u": 1])
        XCTAssertEqual(restarted.identityFollowups?.count, 1)
    }

    func testStateRoundTripsThroughJSON() throws {
        var q = UploadQueueState()
        q.enqueue(item("A", attempts: 2, state: .uploading))
        XCTAssertFalse(q.complete(item("Z", state: .uploaded), currentUserID: "u", dayKey: "2026-10-29"))
        let data = try JSONEncoder().encode(q)
        let back = try JSONDecoder().decode(UploadQueueState.self, from: data)
        XCTAssertEqual(back, q)
    }

    func testResponseClassification() {
        XCTAssertEqual(UploadResponseClass.classify(status: 200, body: "{\"Key\":\"x\"}"), .success)
        XCTAssertEqual(UploadResponseClass.classify(status: 409, body: "Duplicate"), .success)
        XCTAssertEqual(UploadResponseClass.classify(status: 400, body: "The resource already exists"), .success)
        XCTAssertEqual(UploadResponseClass.classify(status: 409, body: #"{"error":"Duplicate","message":"The resource already exists"}"#), .success)
        XCTAssertEqual(UploadResponseClass.classify(status: 400, body: #"{"error":"Duplicate","statusCode":409}"#), .success)
        XCTAssertEqual(UploadResponseClass.classify(status: 409, body: "unrelated conflict"), .rejected)
        XCTAssertEqual(UploadResponseClass.classify(status: 400, body: "duplicate field rejected"), .rejected)
        XCTAssertEqual(UploadResponseClass.classify(status: 401, body: "Invalid JWT"), .refusedSession)
        XCTAssertEqual(UploadResponseClass.classify(status: 503, body: ""), .transient)
        XCTAssertEqual(UploadResponseClass.classify(status: 429, body: ""), .transient)
        XCTAssertEqual(UploadResponseClass.classify(status: 402, body: "exceed_storage_size_quota"), .transient,
                       "the 2026-10-28 quota hold must not count against a photo")
        XCTAssertEqual(UploadResponseClass.classify(status: 400, body: "invalid mime type"), .rejected)
        XCTAssertEqual(UploadResponseClass.classify(status: 413, body: ""), .rejected)
    }

    func testAcknowledgedUploadPersistsIdentityWorkAcrossRestart() throws {
        var q = UploadQueueState()
        q.enqueue(item("plate"))
        q.acknowledge("plate", dayKey: "2026-10-29", identityMethodVersion: "identity-v1")
        XCTAssertFalse(q.isPending(assetID: "plate"), "do not upload the original again")
        var restarted = try JSONDecoder().decode(UploadQueueState.self, from: JSONEncoder().encode(q))
        let work = restarted.identityBatch(userID: "u", methodVersion: "identity-v2", limit: 1, now: Date())
        XCTAssertEqual(work.map(\.assetID), ["plate"])
        XCTAssertEqual(work.first?.methodVersion, "identity-v2", "a new method requires its own qualified read")
        XCTAssertEqual(work.first?.sha256, String(repeating: "a", count: 64))
        XCTAssertEqual(restarted.landedToday, 1)
    }

    func testFinishingOnePassPreservesConcurrentArrivalsAndOtherAccounts() {
        var q = UploadQueueState()
        q.enqueue(item("A")); q.acknowledge("A", dayKey: "day", identityMethodVersion: "identity")
        let batch = q.identityBatch(userID: "u", methodVersion: "identity", limit: 1, now: Date())
        q.enqueue(item("B")); q.acknowledge("B", dayKey: "day", identityMethodVersion: "identity")
        q.identityFollowups?.append(.init(assetID: "foreign", sha256: "hash", userID: "other", methodVersion: "identity"))
        q.finishIdentity(Set(batch.map(\.key)))
        XCTAssertEqual(Set((q.identityFollowups ?? []).map(\.assetID)), ["B", "foreign"])
        XCTAssertEqual(q.identityBatch(userID: "u", methodVersion: "identity", limit: 10, now: Date()).map(\.assetID), ["B"])
    }

    func testIdentityReceiptRequiresExactAccountAssetHashAndMethod() {
        let source = IdentityFollowupSource(assetID: "plate", sha256: "original", userID: "u", methodVersion: "identity")
        XCTAssertTrue(source.matches(assetID: "plate", sha256: "original", userID: "u", methodVersion: "identity"))
        XCTAssertFalse(source.matches(assetID: "plate", sha256: "edited", userID: "u", methodVersion: "identity"))
        XCTAssertFalse(source.matches(assetID: "plate", sha256: "original", userID: "other", methodVersion: "identity"))
        XCTAssertFalse(source.matches(assetID: "plate", sha256: "original", userID: "u", methodVersion: "album"))
        XCTAssertFalse(source.matches(assetID: "different", sha256: "original", userID: "u", methodVersion: "identity"))
    }

    func testBlockedIdentitySourcesRotateWithoutDroppingTheirWork() {
        var q = UploadQueueState()
        for id in ["A", "B", "C"] { q.enqueue(item(id)); q.acknowledge(id, dayKey: "day", identityMethodVersion: "identity") }
        let first = q.identityBatch(userID: "u", methodVersion: "identity", limit: 1, now: Date(timeIntervalSince1970: 10))
        let second = q.identityBatch(userID: "u", methodVersion: "identity", limit: 1, now: Date(timeIntervalSince1970: 20))
        XCTAssertNotEqual(first.first?.key, second.first?.key)
        XCTAssertEqual(q.identityFollowups?.count, 3, "an unavailable original remains owed")
    }

    func testNewArrivalsDoNotTakeEveryTurnFromWaitingRetries() {
        var q = UploadQueueState()
        for id in ["A", "B"] { q.enqueue(item(id)); q.acknowledge(id, dayKey: "day", identityMethodVersion: "identity") }
        _ = q.identityBatch(userID: "u", methodVersion: "identity", limit: 2, now: Date(timeIntervalSince1970: 10))
        for id in ["C", "D", "E", "F"] { q.enqueue(item(id)); q.acknowledge(id, dayKey: "day", identityMethodVersion: "identity") }
        let mixed = q.identityBatch(userID: "u", methodVersion: "identity", limit: 2, now: Date(timeIntervalSince1970: 20))
        XCTAssertEqual(mixed.filter { ["A", "B"].contains($0.assetID) }.count, 1)
        let all = q.identityBatch(userID: "u", methodVersion: "identity", limit: 10, now: Date(timeIntervalSince1970: 30))
        XCTAssertEqual(all.count, 6, "neither share leaves room unused")
        XCTAssertEqual(Set(all.map(\.key)).count, 6)
    }

    func testOldQueueWithoutIdentityFieldStillDecodes() throws {
        let old = Data(#"{"items":[],"landedDay":"day","landedToday":1}"#.utf8)
        let q = try JSONDecoder().decode(UploadQueueState.self, from: old)
        XCTAssertNil(q.identityFollowups)
        XCTAssertEqual(q.landedToday, 1)
    }

    func testStaleRecoveryAndCompletionCannotReplaceANewerOriginal() {
        var q = UploadQueueState()
        let original = IdentityFollowupSource(assetID: "plate", sha256: "old", userID: "u", methodVersion: "identity")
        let edited = IdentityFollowupSource(assetID: "plate", sha256: "new", userID: "u", methodVersion: "identity")
        q.enqueueIdentity(original)
        q.enqueueIdentity(edited)
        q.enqueueIdentity(original, recovering: true)
        q.finishIdentity([original.key])
        XCTAssertEqual(q.identityFollowups?.map(\.sha256), ["new"])
    }

    @MainActor
    func testAlbumReviewCannotSatisfyTheIdentityCache() throws {
        let store = try LocalStore(databaseQueue: DatabaseQueue())
        let photo = LocalAlbumPhoto(localIdentifier: "source", sourceVersion: "original-v1")
        let album = LibraryIngest.albumMethodVersion
        let identity = LibraryIngest.identityMethodVersion
        XCTAssertNotEqual(album, identity)
        func review(_ id: String, method: String) -> LocalAlbumImageReview {
            .init(id: id, localIdentifier: photo.localIdentifier, sourceVersion: photo.sourceVersion,
                  inputSHA256: String(repeating: "a", count: 64), methodVersion: method, analyzedAt: Date(),
                  isVehicle: true, hasPerson: false, labelsJSON: "[]", vinCandidatesJSON: "[]", textLinesJSON: "[]")
        }
        try store.recordAlbumImageReview(review("album", method: album))
        XCTAssertNil(try store.albumImageReview(for: photo, methodVersion: identity))
        try store.recordAlbumImageReview(review("identity", method: identity))
        XCTAssertEqual(try store.albumImageReview(for: photo, methodVersion: identity)?.id, "identity")
        XCTAssertNil(try store.albumImageReview(for: .init(localIdentifier: "source", sourceVersion: "edited-v2"), methodVersion: identity))
    }
}

private extension UploadQueueState {
    mutating func acknowledge(_ id: String, dayKey: String, identityMethodVersion: String? = nil) {
        if item(for: id)?.state == .queued { markUploading(assetID: id) }
        guard let item = item(for: id) else { return }
        markStored(item)
        complete(self.item(for: id)!, currentUserID: item.userID, dayKey: dayKey, identityMethodVersion: identityMethodVersion)
    }
}
