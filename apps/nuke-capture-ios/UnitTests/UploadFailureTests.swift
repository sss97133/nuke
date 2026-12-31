// UploadFailureTests.swift — which failures count against a photo. On 2026-10-28 a storage quota hold
// made every upload fail; three passes later the owner's 46 newest frames (the VIN plate among them)
// were "gave up" for good and never left the phone. Only the photo's own failures may count.

import Foundation
import Supabase
import XCTest
@testable import NukeCapture

final class UploadFailureTests: XCTestCase {
    private func http(_ status: Int, body: String = "") -> HTTPError {
        let url = URL(string: "https://qkgaybvrernstplzjaam.supabase.co/storage/v1/object/x")!
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        return HTTPError(data: Data(body.utf8), response: response)
    }

    func testTheWorldsFailuresRetryFree() {
        XCTAssertFalse(SyncEngine.countsAgainstThePhoto(URLError(.notConnectedToInternet)))
        XCTAssertFalse(SyncEngine.countsAgainstThePhoto(URLError(.timedOut)))
        XCTAssertFalse(SyncEngine.countsAgainstThePhoto(URLError(.networkConnectionLost)))
        XCTAssertFalse(SyncEngine.countsAgainstThePhoto(http(503)))
        XCTAssertFalse(SyncEngine.countsAgainstThePhoto(http(429)))
        XCTAssertFalse(SyncEngine.countsAgainstThePhoto(http(402, body: "{\"error\":\"exceed_storage_size_quota\"}")))
        XCTAssertFalse(SyncEngine.countsAgainstThePhoto(OriginalInCloud()))
        XCTAssertFalse(SyncEngine.countsAgainstThePhoto(CancellationError()))
        XCTAssertFalse(SyncEngine.countsAgainstThePhoto(PostgrestError(code: "57014", message: "canceling statement due to statement timeout")))
    }

    /// iOS ending a background task cancels the request in hand; three of those must not give the photo up.
    func testACancelledRequestRetriesFree() {
        XCTAssertFalse(SyncEngine.countsAgainstThePhoto(URLError(.cancelled)))
        XCTAssertTrue(SyncEngine.countsAgainstThePhoto(URLError(.cannotDecodeContentData)))
    }

    func testThePhotosOwnFailuresCount() {
        XCTAssertTrue(SyncEngine.countsAgainstThePhoto(http(400, body: "invalid mime type")))
        XCTAssertTrue(SyncEngine.countsAgainstThePhoto(http(413)))
        XCTAssertTrue(SyncEngine.countsAgainstThePhoto(VisionEngine.TriageFailure.imageUndecodable))
        XCTAssertTrue(SyncEngine.countsAgainstThePhoto(NSError(domain: "NukeCapture", code: 1,
                                                               userInfo: [NSLocalizedDescriptionKey: "no image data returned"])))
        XCTAssertTrue(SyncEngine.countsAgainstThePhoto(URLError(.badURL)))
    }

    func testTransientStatusRule() {
        XCTAssertTrue(SyncEngine.isTransientStatus(500, body: ""))
        XCTAssertTrue(SyncEngine.isTransientStatus(408, body: ""))
        XCTAssertTrue(SyncEngine.isTransientStatus(402, body: "Exceed storage size quota"))
        XCTAssertFalse(SyncEngine.isTransientStatus(402, body: "payment required"))
        XCTAssertFalse(SyncEngine.isTransientStatus(400, body: ""))
        XCTAssertFalse(SyncEngine.isTransientStatus(404, body: ""))
    }

    func testAttemptsCountedByAnOlderRuleStartOverOnce() {
        XCTAssertTrue(SyncEngine.failedAttemptsAreStale(stored: 0, current: Config.failedAttemptsEpoch), "a phone on build 33 has no epoch")
        XCTAssertTrue(SyncEngine.failedAttemptsAreStale(stored: 1, current: 2))
        XCTAssertFalse(SyncEngine.failedAttemptsAreStale(stored: 2, current: 2))
        XCTAssertFalse(SyncEngine.failedAttemptsAreStale(stored: 3, current: 2))
    }

    func testStorageRequestCarriesTheSessionNotTheServiceKey() {
        let request = SupabaseService.storageUploadRequest(path: "users/u/capture-relay/abc/IMG_1.HEIC",
                                                           mimeType: "image/heic", accessToken: "token-123")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/storage/v1/object/vehicle-photos/users/u/capture-relay/abc/IMG_1.HEIC")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token-123")
        XCTAssertEqual(request.value(forHTTPHeaderField: "apikey"), Config.supabaseAnonKey)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "image/heic")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-upsert"), "false")
    }

    func testTheStagedRowIsTheInlineRow() throws {
        let meta = PhotoMeta(assetIdentifier: "asset-1", filename: "IMG_5176.HEIC",
                             creationDate: Date(timeIntervalSince1970: 1_793_000_000), exifCaptureDate: nil,
                             latitude: 36.0, longitude: -115.0, cameraMake: "Apple", cameraModel: "iPhone", sourceType: "user_library")
        let hash = String(repeating: "b", count: 64)
        let row = try SupabaseService.buildImageRow(meta: meta, userId: "user-1", byteCount: 1234, sha256: hash, appleMLLabels: ["car"])
        XCTAssertEqual(row.storage_path, "users/user-1/capture-relay/\(hash)/IMG_5176.HEIC")
        XCTAssertEqual(row.ai_processing_status, "pending")
        XCTAssertEqual(row.file_hash, hash)
        XCTAssertTrue(row.image_url.hasSuffix("/IMG_5176.HEIC"))
        let metadataOnly = try SupabaseService.buildImageRow(meta: meta, userId: "user-1", byteCount: 1234, sha256: nil, appleMLLabels: [])
        XCTAssertEqual(metadataOnly.image_url, "")
        XCTAssertNil(metadataOnly.storage_path)
        XCTAssertEqual(metadataOnly.ai_processing_status, "skipped")
        // The queue stages the encoded row and inserts it as JSON: the round trip keeps every key.
        let encoded = try JSONEncoder().encode(row)
        let json = try JSONDecoder().decode(AnyJSON.self, from: encoded)
        XCTAssertEqual(json.objectValue?["file_hash"]?.stringValue, hash)
        XCTAssertEqual(json.objectValue?["source"]?.stringValue, Config.sourceTag)
    }
}

// Exercise the actual Supabase request builder, decoder and error types. No network or Keychain.
private final class CaptureHTTP: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var responses: [(Int, Data)] = []
    private static var calls: [(URLRequest, Data?)] = []
    static func stub(_ replies: [(Int, Data)]) {
        lock.lock(); defer { lock.unlock() }
        responses = replies
        calls = []
    }
    static var requests: [(URLRequest, Data?)] {
        lock.lock(); defer { lock.unlock() }
        return calls
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.lock.lock()
        Self.calls.append((request, FixtureURLProtocol.body(of: request)))
        let (status, data) = Self.responses.isEmpty ? (400, Data()) : Self.responses.removeFirst()
        Self.lock.unlock()
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

extension UploadFailureTests {
    private var captureClient: SupabaseClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CaptureHTTP.self]
        return SupabaseClient(supabaseURL: FixtureBackend.baseURL, supabaseKey: "fixture",
            options: .init(auth: FixtureBackend.clientOptions.auth, global: .init(session: URLSession(configuration: config))))
    }
    private var account: String { FixtureBackend.clientId }
    private var conflict: (Int, Data) { (409, Data(#"{"code":"23505","message":"constraint conflict"}"#.utf8)) }

    private func capture(_ client: SupabaseClient, asset: String = "fixture/L0/001", user: String = FixtureBackend.clientId,
                         hash: String? = String(repeating: "a", count: 64), size: Int = 123) throws -> VehicleImageRow {
        let meta = PhotoMeta(assetIdentifier: asset, filename: "frame.heic", creationDate: Date(timeIntervalSince1970: 100),
                             exifCaptureDate: nil, latitude: 0.123456789, longitude: nil, cameraMake: "Apple",
                             cameraModel: "fixture", sourceType: "user_library")
        return try SupabaseService.buildImageRow(meta: meta, userId: user, byteCount: size, sha256: hash,
                                                  appleMLLabels: ["vehicle"], using: client)
    }

    private func receipt(_ row: VehicleImageRow) throws -> JSONObject {
        var value = try JSONDecoder().decode(JSONObject.self, from: JSONEncoder().encode(row))
        value["is_superseded"] = .bool(false)
        value["superseded_by"] = .null
        value["superseded_at"] = .null
        value["vehicle_id"] = .null
        value["is_sensitive"] = .bool(row.file_hash == nil)
        value["file_hash"] = row.file_hash.map(AnyJSON.string) ?? .null
        value["storage_path"] = row.storage_path.map(AnyJSON.string) ?? .null
        value["taken_at"] = .string("1970-01-01T00:01:40+00:00")
        value["latitude"] = .double(0.12345679)
        return value
    }

    private func expectUnconfirmed(_ row: VehicleImageRow, client: SupabaseClient, replies: [(Int, Data)],
                                   file: StaticString = #filePath, line: UInt = #line) async {
        CaptureHTTP.stub(replies)
        do {
            try await SupabaseService.insertImageRow(row, using: client, currentUser: { self.account })
            XCTFail("Unproven upload acknowledged", file: file, line: line)
        } catch { }
        XCTAssertEqual(CaptureHTTP.requests.count, replies.count, file: file, line: line)
    }

    func testStableIDSurvivesRestartAndSeparatesSources() throws {
        let client = captureClient
        let photo = try capture(client)
        let staged = try JSONDecoder().decode(VehicleImageRow.self, from: JSONEncoder().encode(photo))
        XCTAssertNotNil(photo.id)
        XCTAssertEqual(try staged.identified().id, photo.id)
        XCTAssertEqual(try capture(client).id, photo.id)
        XCTAssertNotEqual(try capture(client, asset: "other").id, photo.id)
        XCTAssertNotEqual(try capture(client, user: FixtureBackend.providerId).id, photo.id)
        XCTAssertNotEqual(try capture(client, hash: String(repeating: "b", count: 64)).id, photo.id)
        let metadata = try capture(client, hash: nil)
        XCTAssertNotEqual(metadata.id, photo.id)
        XCTAssertEqual(try capture(client, hash: nil).id, metadata.id)
        XCTAssertNotEqual(try capture(client, hash: nil, size: 124).id, metadata.id)
    }

    func testInsertRequiresReturnedRowAndOnlyUniqueSQLStateCanRecover() async throws {
        let client = captureClient, row = try capture(client)
        let good = try JSONEncoder().encode([receipt(row)])
        CaptureHTTP.stub([(201, good)])
        try await SupabaseService.insertImageRow(row, using: client, currentUser: { self.account })
        let request = try XCTUnwrap(CaptureHTTP.requests.first)
        XCTAssertEqual(request.0.httpMethod, "POST")
        XCTAssertEqual(request.0.url?.path, "/rest/v1/vehicle_images")
        XCTAssertEqual(request.0.value(forHTTPHeaderField: "Prefer"), "return=representation")
        let sent = try JSONDecoder().decode(JSONObject.self, from: XCTUnwrap(request.1))
        XCTAssertNil(sent["documented_by_user_id"])
        XCTAssertNil(sent["exif_data"]?.objectValue?["owner_verified"])
        XCTAssertEqual(sent["exif_data"]?.objectValue?["camera_make"], .string("Apple"))
        await expectUnconfirmed(row, client: client, replies: [(201, Data("[]".utf8))])
        await expectUnconfirmed(row, client: client, replies: [(201, Data("[{}]".utf8))])
        await expectUnconfirmed(row, client: client, replies: [(403, Data(#"{"code":"42501","message":"unique or duplicate"}"#.utf8))])
        await expectUnconfirmed(row, client: client, replies: [conflict, (200, Data("[]".utf8))])
        await expectUnconfirmed(row, client: client, replies: [conflict, (403, Data(#"{"code":"42501","message":"refused"}"#.utf8))])
        CaptureHTTP.stub([conflict, (200, good)])
        try await SupabaseService.insertImageRow(row, using: client, currentUser: { self.account })
        XCTAssertEqual(CaptureHTTP.requests.map { $0.0.httpMethod }, ["POST","GET"])
        let url = try XCTUnwrap(CaptureHTTP.requests.last?.0.url)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(items.first { $0.name == "user_id" }?.value, "eq.\(account)")
        XCTAssertEqual(items.first { $0.name == "source" }?.value, "eq.\(Config.sourceTag)")
        XCTAssertEqual(items.first { $0.name == "id" }?.value?.lowercased(), "eq.\(row.id!.uuidString.lowercased())")
    }

    func testWrongAmbiguousOrSupersededReceiptsNeverLand() async throws {
        let client = captureClient, row = try capture(client), good = try receipt(row)
        let changes: JSONObject = ["id": .string(UUID().uuidString), "user_id": .string(FixtureBackend.providerId),
            "source": .string("capture_relay"), "file_hash": .string(String(repeating: "b", count: 64)),
            "image_url": .string(""), "storage_path": .null, "is_superseded": .bool(true),
            "superseded_at": .string("2026-01-01"), "superseded_by": .string(UUID().uuidString),
            "exif_data": try receipt(capture(client, asset: "other"))["exif_data"]!]
        for (field, value) in changes {
            var bad = good
            bad[field] = value
            await expectUnconfirmed(row, client: client, replies: [conflict, (200, try JSONEncoder().encode([bad]))])
        }
        await expectUnconfirmed(row, client: client, replies: [conflict, (200, try JSONEncoder().encode([good, good]))])
        XCTAssertFalse(SyncEngine.countsAgainstThePhoto(ImageLandingError.unconfirmed))
    }

    func testMetadataReceiptRequiresMatchingMetadataWithoutPixels() async throws {
        let client = captureClient, row = try capture(client, hash: nil), good = try receipt(row)
        CaptureHTTP.stub([conflict, (200, try JSONEncoder().encode([good]))])
        try await SupabaseService.insertImageRow(row, using: client, currentUser: { self.account })
        let sent = try JSONDecoder().decode(JSONObject.self, from: XCTUnwrap(CaptureHTTP.requests.first?.1))
        XCTAssertNil(sent["file_hash"])
        XCTAssertNil(sent["storage_path"])
        XCTAssertEqual(sent["image_url"], .string(""))
        XCTAssertEqual(sent["is_sensitive"], .bool(true))
        XCTAssertEqual(sent["ai_processing_status"], .string("skipped"))
        XCTAssertNil(sent["documented_by_user_id"])
        XCTAssertNil(sent["exif_data"]?.objectValue?["owner_verified"])
        let changes: JSONObject = ["file_size": .integer(999), "file_name": .string("other"), "file_hash": .string("x"),
            "image_url": .string("https://fixture.nuke.invalid/other"), "storage_path": .string("other"),
            "ai_processing_status": .string("pending"), "is_sensitive": .bool(false), "vehicle_id": .string(UUID().uuidString),
            "latitude": .double(1), "taken_at": .string("1970-01-01T00:01:41Z"), "apple_ml_labels": .null]
        for (field, value) in changes {
            var bad = good
            bad[field] = value
            await expectUnconfirmed(row, client: client, replies: [conflict, (200, try JSONEncoder().encode([bad]))])
        }
    }

    func testForegroundMetadataRetryUsesOnlyTheRowEndpoint() async throws {
        let client = captureClient, bytes = Data(repeating: 1, count: 123)
        let meta = PhotoMeta(assetIdentifier: "fixture/L0/001", filename: "frame.heic",
                             creationDate: Date(timeIntervalSince1970: 100), exifCaptureDate: nil,
                             latitude: 0.123456789, longitude: nil, cameraMake: "Apple", cameraModel: "fixture",
                             sourceType: "user_library")
        let stored = try receipt(capture(client, hash: nil))
        CaptureHTTP.stub([(201, Data()), conflict, (200, try JSONEncoder().encode([stored]))])
        func send() async throws -> String? {
            try await SupabaseService.uploadPhoto(data: bytes, meta: meta, userId: account, uploadPixels: false,
                appleMLLabels: ["vehicle"], using: client, currentUser: { self.account })
        }
        do {
            _ = try await send()
            XCTFail("No returned row")
        } catch ImageLandingError.unconfirmed { }
        let pixelHash = try await send()
        XCTAssertNil(pixelHash)
        let calls = CaptureHTTP.requests
        XCTAssertEqual(calls.map { $0.0.httpMethod }, ["POST","POST","GET"])
        XCTAssertTrue(calls.allSatisfy { $0.0.url?.path == "/rest/v1/vehicle_images" })
        let bodies = try calls.compactMap { try $0.1.map { try JSONDecoder().decode(JSONObject.self, from: $0) } }
        XCTAssertEqual(bodies.count, 2)
        XCTAssertEqual(bodies.first, bodies.last)
        XCTAssertNil(bodies.first?["file_hash"])
        XCTAssertNil(bodies.first?["storage_path"])
    }

    func testAccountChangeBeforeInsertOrDuringReadCannotSettle() async throws {
        let client = captureClient, row = try capture(client)
        let response = try JSONEncoder().encode([receipt(row)])
        for cutoff in 0...2 {
            CaptureHTTP.stub([conflict, (200, response)])
            var checks = 0
            do {
                try await SupabaseService.insertImageRow(row, using: client) {
                    checks += 1
                    return checks > cutoff ? FixtureBackend.providerId : self.account
                }
                XCTFail("Account changed")
            } catch ImageLandingError.accountChanged { }
            XCTAssertEqual(CaptureHTTP.requests.count, cutoff)
        }
    }

    func testFilenameAndSizeCollisionNeedsCurrentExactAssetBeforeSkipping() async throws {
        let client = captureClient, row = try capture(client)
        CaptureHTTP.stub([(200, Data("[]".utf8))])
        let unseen = try await SupabaseService.previouslyLanded(row, using: client, currentUser: { self.account })
        XCTAssertFalse(unseen)
        let url = try XCTUnwrap(CaptureHTTP.requests.first?.0.url)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(items.first { $0.name == "exif_data->>uuid" }?.value, "eq.\(row.exif_data.uuid)")
        XCTAssertEqual(items.first { $0.name == "limit" }?.value, "2")
        var old = try receipt(row)
        old["id"] = .string(UUID().uuidString)
        CaptureHTTP.stub([(200, try JSONEncoder().encode([old]))])
        let found = try await SupabaseService.previouslyLanded(row, using: client, currentUser: { self.account })
        XCTAssertTrue(found)
        for other in [try capture(client, asset: "other"), try capture(client, hash: nil),
                      try capture(client, hash: String(repeating: "b", count: 64))] {
            CaptureHTTP.stub([(200, try JSONEncoder().encode([receipt(other)]))])
            do {
                _ = try await SupabaseService.previouslyLanded(row, using: client, currentUser: { self.account })
                XCTFail("Existing but different source must stay unresolved")
            } catch ImageLandingError.unconfirmed { }
        }
    }

    private func storedItem(_ row: VehicleImageRow) throws -> UploadItem {
        UploadItem(assetID: row.exif_data.uuid, sha256: try XCTUnwrap(row.file_hash),
                   storagePath: try XCTUnwrap(row.storage_path), fileName: "stage.bin", mimeType: row.mime_type,
                   seenKey: "frame.heic|123", userID: row.user_id, row: try JSONEncoder().encode(row),
                   privacyReceipt: nil, state: .uploaded)
    }

    func testRestartConfirmsMultipleStoredOriginalsInOneAccountReadAndRetainsUnprovenItems() async throws {
        let client = captureClient
        let rows = try (0..<8).map { try capture(client, asset: "fixture/\($0)") }
        var q = UploadQueueState()
        for row in rows { q.enqueue(try storedItem(row)) }
        q = try JSONDecoder().decode(UploadQueueState.self, from: JSONEncoder().encode(q))
        let first = try XCTUnwrap(q.nextStoredRetry(userID: account, inFlight: []))
        let batch = q.storedReceiptBatch(startingWith: first, inFlight: [])
        var replies = try rows.dropLast().map(receipt)
        replies[1]["is_superseded"] = .bool(true)
        replies[2]["user_id"] = .string(FixtureBackend.providerId)
        replies[3]["file_hash"] = .string(String(repeating: "b", count: 64))
        replies[4]["is_sensitive"] = .bool(true)
        replies.append(replies[5]) // Ambiguous receipt
        CaptureHTTP.stub([(200, try JSONEncoder().encode(Array(replies.reversed())))])
        let confirmed = try await SupabaseService.confirmedStoredUploads(batch, userID: account, using: client) { self.account }
        XCTAssertEqual(confirmed.map(\.assetID), ["fixture/0", "fixture/6"])
        XCTAssertEqual(CaptureHTTP.requests.map { $0.0.httpMethod }, ["GET"])
        let url = try XCTUnwrap(CaptureHTTP.requests.first?.0.url)
        let params = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(params.first { $0.name == "user_id" }?.value, "eq.\(account)")
        XCTAssertEqual(params.first { $0.name == "source" }?.value, "eq.\(Config.sourceTag)")
        let ids = try XCTUnwrap(params.first { $0.name == "id" }?.value)
        XCTAssertTrue(ids.hasPrefix("in.("))
        for row in rows { XCTAssertTrue(ids.contains(try XCTUnwrap(row.id).uuidString)) }
        for item in confirmed {
            XCTAssertTrue(q.complete(item, currentUserID: account, dayKey: "day", identityMethodVersion: "method"))
            XCTAssertFalse(q.complete(item, currentUserID: account, dayKey: "day"))
        }
        XCTAssertEqual(q.items.count, 6)
        XCTAssertEqual(q.landedToday, 2)
        XCTAssertEqual(q.identityFollowups?.count, 2)
    }

    func testStoredReceiptBacklogDrainsAcrossRestartsWithoutReplayingInserts() async throws {
        let client = captureClient
        var q = UploadQueueState()
        for i in 0..<90 {
            let row = try capture(client, asset: "fixture/\(i)")
            q.enqueue(try storedItem(row))
        }
        for _ in 0..<4 {
            q = try JSONDecoder().decode(UploadQueueState.self, from: JSONEncoder().encode(q))
            let first = try XCTUnwrap(q.nextStoredRetry(userID: account, inFlight: []))
            let batch = q.storedReceiptBatch(startingWith: first, inFlight: [])
            let replies = try batch.map { try receipt($0.stagedRow()) }
            CaptureHTTP.stub([(200, try JSONEncoder().encode(replies))])
            let confirmed = try await SupabaseService.confirmedStoredUploads(batch, userID: account, using: client) { self.account }
            XCTAssertEqual(CaptureHTTP.requests.map { $0.0.httpMethod }, ["GET"])
            XCTAssertTrue(confirmed.contains(first))
            for item in confirmed {
                XCTAssertTrue(q.complete(item, currentUserID: account, dayKey: "day", identityMethodVersion: "method"))
            }
        }
        XCTAssertTrue(q.items.isEmpty)
        XCTAssertEqual(q.landedByUser?[account], 90)
        XCTAssertEqual(q.identityFollowups?.count, 90)
    }

    func testStoredReadRequiresCurrentAccountAndDeterministicStagedID() async throws {
        let client = captureClient, row = try capture(client)
        var legacy = row, tampered = row
        legacy.id = nil
        tampered.id = UUID()
        let owned = try storedItem(row)
        var queued = owned
        queued.state = .queued
        let other = try storedItem(capture(client, user: FixtureBackend.providerId))
        CaptureHTTP.stub([])
        let excluded = try await SupabaseService.confirmedStoredUploads(
            [try storedItem(legacy), try storedItem(tampered), queued, other], userID: account, using: client) { self.account }
        XCTAssertTrue(excluded.isEmpty)
        XCTAssertTrue(CaptureHTTP.requests.isEmpty)
        CaptureHTTP.stub([(200, try JSONEncoder().encode([receipt(row)]))])
        var checks = 0
        do {
            _ = try await SupabaseService.confirmedStoredUploads([owned], userID: account, using: client) {
                checks += 1
                return checks == 1 ? self.account : FixtureBackend.providerId
            }
            XCTFail("Session changed while awaiting the read")
        } catch ImageLandingError.accountChanged { }
        XCTAssertEqual(CaptureHTTP.requests.map { $0.0.httpMethod }, ["GET"])
    }

    func testLegacyQueueReplaySanitizesClaimsAndChecksForLostResponse() async throws {
        let client = captureClient, row = try capture(client)
        var old = try JSONDecoder().decode(JSONObject.self, from: JSONEncoder().encode(row))
        old.removeValue(forKey: "id")
        old["documented_by_user_id"] = .string(account)
        var exif = try XCTUnwrap(old["exif_data"]?.objectValue)
        exif["owner_verified"] = .bool(true)
        old["exif_data"] = .object(exif)
        let encoded = try JSONEncoder().encode(old)
        func item(_ asset: String, _ hash: String, _ user: String) -> UploadItem {
            UploadItem(assetID: asset, sha256: hash, storagePath: row.storage_path!, fileName: "stage.bin",
                       mimeType: row.mime_type, seenKey: "frame.heic|123", userID: user, row: encoded,
                       privacyReceipt: nil, state: .uploaded)
        }
        let asset = row.exif_data.uuid, hash = try XCTUnwrap(row.file_hash)
        XCTAssertThrowsError(try item(asset, hash, FixtureBackend.providerId).stagedRow())
        XCTAssertThrowsError(try item("other", hash, account).stagedRow())
        XCTAssertThrowsError(try item(asset, "other", account).stagedRow())
        var queue = UploadQueueState()
        queue.enqueue(item(asset, hash, account))
        let saved = try JSONEncoder().encode(queue)
        let stored = try XCTUnwrap(queue.items.first)
        let staged = try stored.stagedRow()
        CaptureHTTP.stub([(200, Data("[]".utf8)), (201, Data("[]".utf8))])
        do {
            try await SupabaseService.insertImageRow(staged, using: client, currentUser: { self.account })
            XCTFail("No insert receipt")
        } catch ImageLandingError.unconfirmed { }
        XCTAssertEqual(CaptureHTTP.requests.map { $0.0.httpMethod }, ["GET","POST"])
        let sent = try JSONDecoder().decode(JSONObject.self, from: XCTUnwrap(CaptureHTTP.requests.last?.1))
        XCTAssertEqual(sent["id"]?.stringValue, row.id?.uuidString)
        XCTAssertNil(sent["documented_by_user_id"])
        XCTAssertNil(sent["exif_data"]?.objectValue?["owner_verified"])
        XCTAssertEqual(sent["exif_data"]?.objectValue?["camera_make"], .string("Apple"))
        var restarted = try JSONDecoder().decode(UploadQueueState.self, from: saved)
        XCTAssertEqual(restarted.landedToday, 0)
        XCTAssertNil(restarted.identityFollowups)
        var server = try receipt(row)
        server["id"] = .string(UUID().uuidString) // older server-generated ID
        CaptureHTTP.stub([(200, try JSONEncoder().encode([server]))])
        let resumed = try XCTUnwrap(restarted.item(for: asset))
        try await SupabaseService.insertImageRow(resumed.stagedRow(), using: client, currentUser: { self.account })
        XCTAssertEqual(CaptureHTTP.requests.map { $0.0.httpMethod }, ["GET"])
        XCTAssertTrue(restarted.complete(resumed, currentUserID: account, dayKey: "day", identityMethodVersion: "method"))
        XCTAssertEqual(restarted.landedToday, 1)
        XCTAssertEqual(restarted.identityFollowups?.first?.sha256, hash)
        XCTAssertTrue(restarted.items.isEmpty)
    }
}

extension UploadFailureTests {
    func testDateRepairGuardsTheOriginalAndSendsNoLocation() async throws {
        let client = captureClient
        let bytes = Data("ABC".utf8)
        let hash = SupabaseService.sha256Hex(bytes)
        let photo = try capture(client, hash: hash, size: bytes.count)
        var row = try receipt(photo)
        row["asset"] = .string(photo.exif_data.uuid)
        let json = try JSONEncoder().encode([row])
        CaptureHTTP.stub([(200, json)])
        let targets = try await SupabaseService.fetchReconcileTargets(user: account, using: client, currentUser: { self.account })
        let t = try XCTUnwrap(targets.first)
        let date = Date(timeIntervalSince1970: 123)
        let answer = Data("[{\"id\":\"\(t.id)\",\"taken_at\":\"1970-01-01T00:02:03+00:00\"}]".utf8)
        CaptureHTTP.stub([(200, answer)])
        let ok = try await SupabaseService.reconcilePhoto(t, original: bytes, takenAt: date, using: client,
                                                           currentUser: { self.account })
        XCTAssertTrue(ok)
        let pair = try XCTUnwrap(CaptureHTTP.requests.first)
        XCTAssertEqual(pair.0.httpMethod, "PATCH")
        let patch = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(pair.1))
        XCTAssertEqual(Array(patch.keys), ["taken_at"])
        let url = try XCTUnwrap(pair.0.url)
        let fields = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        for (key, value) in ["user_id": "eq.\(account)", "source": "eq.\(Config.sourceTag)", "is_sensitive": "eq.false",
                             "is_superseded": "eq.false", "superseded_by": "is.NULL",
                             "exif_data->>uuid": "eq.\(t.asset)", "file_hash": "eq.\(hash)",
                             "taken_at": "eq.1970-01-01T00:01:40+00:00", "storage_path": "eq.\(t.storage_path)"] {
            XCTAssertTrue(fields.contains { $0.name == key && $0.value == value }, key)
        }
        CaptureHTTP.stub([])
        for (data, who) in [(bytes, FixtureBackend.providerId), (Data("XYZ".utf8), account)] {
            do {
                _ = try await SupabaseService.reconcilePhoto(t, original: data, takenAt: date, using: client,
                                                             currentUser: { who })
                XCTFail("Forbidden repair")
            } catch { }
        }
        XCTAssertTrue(CaptureHTTP.requests.isEmpty)
        CaptureHTTP.stub([(200, Data("[]".utf8))])
        do {
            _ = try await SupabaseService.reconcilePhoto(t, original: bytes, takenAt: date, using: client,
                                                         currentUser: { self.account })
            XCTFail("No changed row was returned")
        } catch ImageLandingError.unconfirmed { }
    }
}
