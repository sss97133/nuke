import ImageIO
import UniformTypeIdentifiers
import os
import Supabase
import XCTest
@testable import NukeCapture

@MainActor
final class StartCarTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "StartCarTests.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)!
    }

    func testTheLibraryStaysClosedUntilTheServerSaysOtherwise() async {
        struct Down: Error {}
        let unreachable = PhotoSharing(defaults: defaults(), currentUser: { "a" }, fetch: { throw Down() })
        let unanswered = await unreachable.allowsLibrary()
        XCTAssertFalse(unanswered)
        XCTAssertEqual(unreachable.state, .unknown)
        let guest = PhotoSharing(defaults: defaults(), currentUser: { "a" }, fetch: { .init(way: "by_hand", sends_unpicked: false) })
        let guestAllowed = await guest.allowsLibrary()
        XCTAssertFalse(guestAllowed)
        let signedOut = PhotoSharing(defaults: defaults(), currentUser: { nil }, fetch: { .init(way: "library", sends_unpicked: true) })
        let signedOutAllowed = await signedOut.allowsLibrary()
        XCTAssertFalse(signedOutAllowed)
    }

    func testOneAccountsYesIsNotAnothers() async {
        var user = "owner"
        let sharing = PhotoSharing(defaults: defaults(), currentUser: { user },
                                   fetch: { .init(way: user == "owner" ? "library" : "by_hand", sends_unpicked: user == "owner") })
        let owner = await sharing.allowsLibrary()
        XCTAssertTrue(owner)
        user = "guest"
        XCTAssertEqual(sharing.state, .unknown, "routing sees the switch before anything asks")
        let guest = await sharing.allowsLibrary()
        XCTAssertFalse(guest)
    }

    func testTheGuestTripwireSeesALibraryPhoto() {
        let id = "9F983DBA-EC35-42B8-8773-B597CF782EDD/L0/001"
        let body = try? JSONEncoder().encode(["p_asset": id])
        XCTAssertTrue(LibraryPhotoGuard.namesAPhoto(nil, body), "escaped slashes")
        let query = URL(string: "http://x/rest/v1/vehicle_images?uuid=in.(\(id.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!))")
        XCTAssertTrue(LibraryPhotoGuard.namesAPhoto(query, nil))
        XCTAssertFalse(LibraryPhotoGuard.namesAPhoto(URL(string: "http://x/9F983DBA-EC35-42B8-8773-B597CF782EDD"), nil))
    }

    /// Through a real URLSession, the way the Supabase client sends: the named photo is refused, everything else goes out.
    func testTheGuardRefusesANamedPhotoAndNothingElse() async throws {
        final class Net: URLProtocol, @unchecked Sendable {
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
                client?.urlProtocolDidFinishLoading(self)
            }
            override func stopLoading() {}
        }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LibraryPhotoGuard.self, Net.self]
        let session = URLSession(configuration: config)
        var named = URLRequest(url: URL(string: "http://nuke.test/rest/v1/rpc/get_owner_image_verdicts")!)
        named.httpMethod = "POST"
        named.httpBody = try JSONEncoder().encode(["p_uuids": ["9F983DBA-EC35-42B8-8773-B597CF782EDD/L0/001"]])
        do { _ = try await session.data(for: named); XCTFail("the named photo went out") } catch { XCTAssertEqual((error as? URLError)?.code, .dataNotAllowed) }
        var plain = named
        plain.httpBody = try JSONEncoder().encode(["p_text": "1995 Land Rover Defender 90"])
        _ = try await session.data(for: plain)

        LibraryPhotoGuard.sharingAccount.withLock { $0 = "owner" }
        defer { LibraryPhotoGuard.sharingAccount.withLock { $0 = nil } }
        XCTAssertFalse(LibraryPhotoGuard.refuses(named, account: "owner"))
        XCTAssertTrue(LibraryPhotoGuard.refuses(named, account: "guest"), "one account's yes is not another's")
        XCTAssertTrue(LibraryPhotoGuard.refuses(named, account: nil))
    }

    /// The one thing a by-hand person must always be able to do: bytes, row and filing all pass the guard that refuses the rest.
    func testAPickedPhotoPassesTheGuardAllTheWayToTheCar() async throws {
        final class Server: URLProtocol, @unchecked Sendable {
            static let paths = OSAllocatedUnfairLock<[String]>(initialState: [])
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func stopLoading() {}
            override func startLoading() {
                let path = request.url!.path
                Self.paths.withLock { $0.append(path) }
                let sent = FixtureURLProtocol.body(of: request).flatMap { try? JSONSerialization.jsonObject(with: $0) }
                var reply: Any = ["Key": "k", "Id": UUID().uuidString]
                if path == "/rest/v1/vehicle_images", var row = (sent as? [String: Any]) ?? (sent as? [[String: Any]])?.first {
                    row["is_superseded"] = false; row["superseded_by"] = NSNull(); row["superseded_at"] = NSNull()
                    row["vehicle_id"] = NSNull(); row["is_sensitive"] = row["is_sensitive"] ?? false
                    reply = [row]
                } else if path.hasSuffix("/file_my_photos"), let ids = (sent as? [String: Any])?["p_image_ids"] as? [String] {
                    reply = ["photos": ids.map { ["image_id": $0, "status": "filed"] }]
                }
                client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: reply))
                client?.urlProtocolDidFinishLoading(self)
            }
        }
        LibraryPhotoGuard.sharingAccount.withLock { $0 = nil }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LibraryPhotoGuard.self, Server.self]
        let client = SupabaseClient(supabaseURL: FixtureBackend.baseURL, supabaseKey: "fixture",
            options: .init(auth: FixtureBackend.clientOptions.auth, global: .init(session: URLSession(configuration: config))))
        let me = FixtureBackend.clientId
        let id = try await StartCar.send(try PickedPhoto.ready(try photo(.jpeg)), userId: me, using: client, currentUser: { me })
        let filed = try await StartCar.file([id], on: UUID().uuidString, using: client)
        XCTAssertEqual(filed.onCar, [id])
        let paths = Server.paths.withLock { $0 }
        XCTAssertEqual(paths.count, 3, "\(paths)")
        XCTAssertTrue(paths[0].hasPrefix("/storage/v1/object/"))
        XCTAssertEqual(Array(paths.dropFirst()), ["/rest/v1/vehicle_images", "/rest/v1/rpc/file_my_photos"])
    }

    func testSharingTellsTheGuardWhoseLibraryMaySend() async {
        var user = "owner", told: [String?] = []
        let sharing = PhotoSharing(announce: { told.append($0) }, defaults: defaults(), currentUser: { user },
                                   fetch: { .init(way: "library", sends_unpicked: user == "owner") })
        _ = await sharing.allowsLibrary()
        XCTAssertEqual(told.last, "owner")
        user = "guest"
        _ = await sharing.allowsLibrary()
        XCTAssertEqual(told.last, .some(nil))
    }

    func testSkipsAreNotCarriedToTheNextAccount() {
        var user = "a"
        let reporter = CaptureLedgerReporter(currentUser: { user })
        let reason = CaptureLedgerWords.allowedReasons.sorted()[0]
        reporter.record(assetId: "one", reason: reason, takenAt: nil)
        XCTAssertEqual(reporter.pending.count, 1)
        user = "b"
        reporter.record(assetId: "two", reason: reason, takenAt: nil)
        XCTAssertEqual(reporter.pending.map(\.asset_id), ["two"])
    }

    func testTheLastAnswerHoldsOffline() async {
        struct Down: Error {}
        let store = defaults()
        _ = await PhotoSharing(defaults: store, currentUser: { "o" }, fetch: { .init(way: "library", sends_unpicked: true) }).allowsLibrary()
        let offline = await PhotoSharing(defaults: store, currentUser: { "o" }, fetch: { throw Down() }).allowsLibrary()
        XCTAssertTrue(offline)
    }

    func testAStalledNetworkHoldsTheFirstScreenNoLongerThanTheLimit() async {
        let start = Date()
        let stalled = Task<Void, Never> { try? await Task.sleep(for: .seconds(60)) }
        await GuestRoot.wait(atMost: .milliseconds(50), for: stalled)
        XCTAssertFalse(stalled.isCancelled, "a late answer is still kept")
        stalled.cancel()
        await GuestRoot.wait(atMost: .seconds(60), for: Task {})
        XCTAssertLessThan(Date().timeIntervalSince(start), 20, "an answer ends the wait at once")
    }

    func testAPickedPhotoLosesItsPlaceAndKeepsItsTime() throws {
        for type in [UTType.jpeg, .heic] {
            let original = try photo(type)
            XCTAssertTrue(PickedPhoto.hasPlace(original), type.identifier)
            let ready = try PickedPhoto.ready(original)
            XCTAssertFalse(PickedPhoto.hasPlace(ready.data), type.identifier)
            // Not in the XMP copy of the metadata either.
            let source = try XCTUnwrap(CGImageSourceCreateWithData(ready.data as CFData, nil))
            if let xmp = CGImageSourceCopyMetadataAtIndex(source, 0, nil) {
                XCTAssertNil(CGImageMetadataCopyTagWithPath(xmp, nil, "exif:GPSLatitude" as CFString), type.identifier)
            }
            XCTAssertNotNil(ready.takenAt, type.identifier)
            XCTAssertEqual(ready.cameraMake, "Apple")
            XCTAssertTrue(ready.filename.hasSuffix(".jpg"))
        }
        XCTAssertThrowsError(try PickedPhoto.ready(Data("not a photo".utf8)))
    }

    /// The welcome box takes a link or a VIN, but only a year, make and model can add a car.
    func testOnlyWhatCanAddACarIsCarriedToTheStartPage() {
        for typed in ["https://bringatrailer.com/listing/1995-land-rover-defender-90/", "www.example.com/car", "carsandbids.com/auctions/x",
                      " salls0a45sa123456 ", "Look at this https://example.com/car"] {
            XCTAssertTrue(UniversalSearch.isLinkOrVIN(typed), typed)
            XCTAssertEqual(StartCar.carried(typed), "", typed)
        }
        for typed in ["1995 Land Rover Defender 90", "1968 Mustang GT.390", "911", ""] {
            XCTAssertFalse(UniversalSearch.isLinkOrVIN(typed), typed)
            XCTAssertEqual(StartCar.carried(typed), typed)
        }
    }

    func testRepliesSayWhatIsMissing() {
        XCTAssertEqual(StartCarReply(status: "started", vehicle_id: "v").mine, "v")
        XCTAssertNil(StartCarReply(status: "started", vehicle_id: "v").message)
        XCTAssertNil(StartCarReply(status: "on_record", vehicle_id: "v").mine, "a typed VIN is not ownership")
        for status in ["on_record", "vin_not_found", "needs_year", "needs_make", "needs_model", "too_many", "unreadable"] {
            XCTAssertNotNil(StartCarReply(status: status, vehicle_id: nil).message, status)
        }
    }

    /// record_garage_owner_correction refuses a statement with a key missing or a date that isn't a day or null.
    func testThisIsMyCarSendsOneWholeStatement() throws {
        func sent(replacing earlier: String?) throws -> [String: Any] {
            let claim = StartCar.OwnerClaim(p_user_id: "u", p_vehicle_id: "v", p_request_id: "r", p_supersedes: earlier)
            let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(claim))
            return try XCTUnwrap(json as? [String: Any])
        }
        let first = try sent(replacing: nil)
        XCTAssertEqual(Set(first.keys), ["p_user_id", "p_vehicle_id", "p_request_id", "p_source_excerpt", "p_correction"])
        XCTAssertEqual(first["p_source_excerpt"] as? String, "This is my car")
        let correction = try XCTUnwrap(first["p_correction"] as? [String: Any])
        XCTAssertEqual(correction.count, 1)
        let said = try XCTUnwrap(correction["relationship"] as? [String: Any])
        XCTAssertEqual(Set(said.keys), ["roles", "ownership_denied", "title_status", "disputed", "start_date", "end_date"])
        XCTAssertEqual(said["roles"] as? [String], ["owner_current"])
        XCTAssertEqual(said["title_status"] as? String, "unknown", "saying it is theirs is not a title")
        XCTAssertTrue(said["start_date"] is NSNull)
        XCTAssertTrue(said["end_date"] is NSNull)
        XCTAssertEqual(try sent(replacing: "earlier")["p_supersedes"] as? String, "earlier")
    }

    private func photo(_ type: UTType) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let out = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), [
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 36.1, kCGImagePropertyGPSLatitudeRef: "N",
                                            kCGImagePropertyGPSLongitude: 115.1, kCGImagePropertyGPSLongitudeRef: "W"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2025:06:01 10:00:00"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Apple", kCGImagePropertyTIFFModel: "iPhone"],
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return out as Data
    }
}
