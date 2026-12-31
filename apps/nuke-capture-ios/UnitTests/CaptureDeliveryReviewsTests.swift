import XCTest
import Supabase
@testable import NukeCapture

@MainActor
final class CaptureDeliveryReviewsTests: XCTestCase {
    typealias Reviews = CaptureDeliveryReviews
    private let owner = UUID()

    private func row(_ id: UUID, stage: String = "classified", attached: Bool = false,
                     terminal: String? = nil, car: UUID? = nil) -> CaptureUploadRow {
        var json: [String: Any] = ["image_id": id.uuidString, "stage": stage, "attached": attached]
        if let terminal { json["stage_detail"] = ["terminal": terminal] }
        if let car { json["vehicle_id"] = car.uuidString; json["vehicle_name"] = "Stale attachment" }
        return CaptureUploadRow(json: json)!
    }

    private func record(_ id: UUID, _ state: CaptureLedgerDelivery.State, account: UUID? = nil,
                        review: UUID? = nil, reason: String? = nil, vehicle: UUID? = nil) -> Reviews.Record {
        Reviews.Record(image_id: id, user_id: account ?? owner, state: state, reason: reason,
                       review_id: review, vehicle_id: vehicle)
    }

    private func photo(_ id: UUID) -> VehicleGalleryImage {
        VehicleGalleryImage(id: id, image_url: "https://fixture.invalid/photo", thumbnail_url: nil,
            is_primary: nil, taken_at: nil, labels: nil, ai_processing_status: nil,
            image_category: nil, created_at: nil, vision_gate_agent_reasoning: nil)
    }

    func testArrivalOrderAndOwnerImageKeysOnly() throws {
        let a = UUID(), b = UUID()
        let data = try JSONSerialization.data(withJSONObject: [
            ["user_id": owner.uuidString, "image_id": a.uuidString, "updated_at": "2026-12-01T10:00:00Z"],
            ["user_id": owner.uuidString, "image_id": b.uuidString, "updated_at": "2026-12-03T10:00:00Z"],
            ["user_id": owner.uuidString, "image_id": a.uuidString.lowercased()],
            ["user_id": owner.uuidString, "id": UUID().uuidString],
            ["user_id": UUID().uuidString, "image_id": UUID().uuidString]
        ])
        XCTAssertEqual(Reviews.deliveries(data, account: owner.uuidString)?.map(\.id), [a.uuidString, b.uuidString])
        XCTAssertNil(Reviews.deliveries(Data(), account: owner.uuidString))
    }

    func testLedgerPrecedenceOverridesAttachmentAndEvenStrayReviewFields() async {
        let states = CaptureLedgerDelivery.State.allCases
        let ids = states.map { _ in UUID() }
        let car = UUID(), review = UUID()
        let rows = ids.map { row($0, stage: "attached", attached: true, car: UUID()) }
        let result = await Reviews.read(rows: rows, account: owner, current: { true }) { keys in
            XCTAssertEqual(keys, ids)
            return zip(ids, states).map { self.record($0, $1, review: review, reason: "no_clear_lead", vehicle: car) }
        }
        let names = [car.uuidString.lowercased(): "Actual car"]
        for (row, state) in zip(rows, states) {
            let display = result.display(row, names: names)
            XCTAssertEqual(display.state, state)
            XCTAssertFalse(display.title.contains("Stale attachment"))
            XCTAssertEqual(display.title.contains("Actual car"), state == .onVehicle)
            XCTAssertEqual(result.hold(for: row)?.review, state == .held ? review : nil)
            XCTAssertEqual(result.vehicleID(for: row), state == .onVehicle ? car : nil)
            XCTAssertEqual(result.includes(row, filter: .onVehicle), state == .onVehicle)
            XCTAssertEqual(result.includes(row, filter: .failed), state == .failed)
            if [.keptPrivate, .pulled, .noFile, .duplicate, .unverified, .waiting, .junk, .failed].contains(state) {
                XCTAssertFalse(result.permitsPhoto(row))
            }
        }
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.count(.noLead), 1)
        XCTAssertEqual(result.summary(CaptureIngestSummary(rows: rows)), "\(rows.count) uploaded · 1 on a vehicle · 1 failed")
    }

    func testOnlyQualifiedReviewMembersGroupInReceiptOrder() async {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID(), outside = UUID()
        let first = UUID(), second = UUID()
        let rows = [row(a, attached: true), row(b), row(c), row(d)]
        let result = await Reviews.read(rows: rows, account: owner, current: { true }) { _ in
            [self.record(a, .held, review: first, reason: "no_clear_lead"),
             self.record(b, .held, review: first, reason: "score_below_2.5"),
             self.record(c, .held, review: second, reason: "untrusted_internal_reason"),
             self.record(d, .keptPrivate, review: first)]
        }
        XCTAssertFalse(result.incomplete)
        XCTAssertEqual(result.count(.belowThreshold), 1)
        XCTAssertEqual(result.hold(for: row(c))?.reason.label, "Held for review")
        XCTAssertNil(result.hold(for: row(outside)))
        let available = Dictionary(uniqueKeysWithValues: [a, b, c, d, outside].map { ($0.uuidString.lowercased(), photo($0)) })
        let photos = result.photosByReview(rows: [row(b), row(c), row(a), row(a), row(d), row(outside)], available: available)
        XCTAssertEqual(photos[first]?.map(\.id), [b, a])
        XCTAssertEqual(photos[second]?.map(\.id), [c])
        XCTAssertTrue(result.photosByReview(rows: [row(a)], available: [a.uuidString.lowercased(): photo(b)]).isEmpty)
    }

    func testOneBoundedReadForEveryReceiptIncludingTerminalAndFailed() async {
        let ids = (0...200).map { _ in UUID() }
        var rows = ids.map { row($0) }
        rows[0] = row(ids[0], stage: "uploaded", terminal: "metadata_only")
        rows[1] = row(ids[1], stage: "uploaded", terminal: "duplicate")
        rows[2] = row(ids[2], stage: "failed", attached: true)
        var calls = 0
        let result = await Reviews.read(rows: rows, account: owner, current: { true }) { keys in
            calls += 1
            XCTAssertEqual(keys, Array(ids.prefix(200)))
            return keys.map { self.record($0, .held, review: UUID()) }
        }
        XCTAssertEqual(calls, 1)
        XCTAssertFalse(result.incomplete)
        XCTAssertEqual(result.count, 200)
        XCTAssertNil(result.hold(for: rows[200]))
        XCTAssertFalse(result.permitsPhoto(rows[0]))
        XCTAssertTrue(result.includes(rows[0], filter: .metadata))
        XCTAssertTrue(result.includes(rows[1], filter: .duplicate))
        XCTAssertFalse(result.includes(rows[2], filter: .failed))
        XCTAssertEqual(result.summary(CaptureIngestSummary(rows: Array(rows.prefix(3)))),
                       "1 uploaded · 1 metadata only · 1 repeat")
    }

    func testMissingWrongOwnerAmbiguousAndUnqualifiedRowsCannotGrantAccess() async {
        let ids = (0..<6).map { _ in UUID() }
        let rows = ids.map { row($0, attached: true, car: UUID()) }
        let result = await Reviews.read(rows: rows, account: owner, current: { true }) { _ in
            [self.record(ids[0], .held, review: UUID()), self.record(ids[1], .onVehicle, account: UUID(), vehicle: UUID()),
             self.record(ids[2], .unsorted), self.record(ids[2], .pulled), self.record(UUID(), .held, review: UUID()),
             self.record(ids[3], .held), self.record(ids[4], .onVehicle)]
        }
        XCTAssertTrue(result.incomplete)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.hold(for: rows[0])?.reason, .other)
        for row in rows.dropFirst() {
            XCTAssertFalse(result.permitsPhoto(row))
            XCTAssertNil(result.vehicleID(for: row))
            XCTAssertNil(result.hold(for: row))
        }
    }

    func testAbsentDeniedAndSupersededReadsNeverFallBackToAttachments() async {
        let id = UUID(), receipt = row(id, attached: true, car: UUID())
        let denied = await Reviews.read(rows: [receipt], account: owner, current: { true }) { _ in
            throw URLError(.userAuthenticationRequired)
        }
        let missing = await Reviews.read(rows: [receipt], account: owner, current: { true }) { _ in [] }
        for result in [denied, missing] {
            XCTAssertTrue(result.incomplete)
            XCTAssertNil(result.vehicleID(for: receipt))
            XCTAssertFalse(result.permitsPhoto(receipt))
            XCTAssertFalse(result.summary(CaptureIngestSummary(rows: [receipt])).contains("vehicle"))
        }
        var current = true
        let changed = await Reviews.read(rows: [receipt], account: owner, current: { current }) { _ in
            current = false
            return [self.record(id, .held, review: UUID())]
        }
        XCTAssertEqual(changed.count, 0)
        XCTAssertFalse(changed.permitsPhoto(receipt))
    }

    private func fixtureClient() -> SupabaseClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DeliveryHTTP.self]
        return SupabaseClient(supabaseURL: URL(string: "https://deliveries.invalid")!, supabaseKey: "fixture",
            options: .init(auth: .init(autoRefreshToken: false, accessToken: { "fixture" }),
                           global: .init(session: URLSession(configuration: config))))
    }

    func testStoreUsesLedgerBeforePhotosAndOnlyTheReturnedVehicleThenFailsClosedOnRefresh() async throws {
        let account = owner.uuidString.lowercased()
        let store = CaptureIngestStore(client: fixtureClient(), currentUser: { account })
        let ids = (0..<7).map { _ in UUID().uuidString.lowercased() }
        let vehicle = UUID().uuidString.lowercased(), stale = UUID().uuidString.lowercased()
        let receipts: [[String: Any]] = ids.map { id in
            ["image_id": id, "user_id": account, "attached": true, "vehicle_id": stale, "stage": "classified"]
        }
        let states = ["held", "on_vehicle", "private", "pulled", "duplicate", "no_file"]
        var frames: [[String: Any]] = states.enumerated().map { i, state in
            ["image_id": ids[i], "user_id": account, "state": state, "review_id": NSNull(),
             "vehicle_id": NSNull(), "reason": NSNull()]
        }
        frames[0]["review_id"] = UUID().uuidString
        frames[1]["vehicle_id"] = vehicle
        // Deliberately return extra photos. The gallery must still contain only requested IDs.
        let photos = ids.map { ["id": $0, "image_url": "https://fixture.invalid/photo"] }
        DeliveryHTTP.install([.init(200, receipts), .init(200, frames),
                              .init(200, [["id": vehicle, "make": "Fixture", "model": "Car"]]), .init(200, photos)])
        await store.loadRecent(account: account) { true }
        let requests = DeliveryHTTP.requests
        XCTAssertEqual(requests.map(\.url.lastPathComponent),
                       ["capture_upload_status", "get_capture_ledger_deliveries", "vehicles", "vehicle_images"])
        guard requests.count == 4 else { return }
        XCTAssertEqual(requests[1].method, "POST")
        let params = try JSONDecoder().decode([String: [UUID]].self, from: requests[1].body)
        XCTAssertEqual(params, ["p_image_ids": ids.compactMap(UUID.init(uuidString:))])
        XCTAssertTrue(requests[0].url.query?.contains("limit=200") == true)
        XCTAssertTrue(requests[0].url.query?.contains("created_at=gte.") == true)
        XCTAssertTrue(requests[2].url.absoluteString.lowercased().contains(vehicle))
        XCTAssertFalse(requests[2].url.absoluteString.lowercased().contains(stale))
        let photoQuery = requests[3].url.absoluteString.lowercased()
        XCTAssertTrue(photoQuery.contains("user_id=eq.\(account)"))
        for (index, id) in ids.enumerated() { XCTAssertEqual(photoQuery.contains(id), index < 2) }
        XCTAssertEqual(store.rows.map(\.id), ids)
        XCTAssertTrue(store.deliveries.incomplete)
        XCTAssertEqual(Set(store.photos.keys), Set(ids.prefix(2)))
        let lineup = CapturePhotoLineup.lineup(rows: store.rows, photos: store.photos, selectedId: ids[1])
        XCTAssertEqual(lineup?.photos.map(\.id), ids.prefix(2).compactMap(UUID.init(uuidString:)))

        for failure in [DeliveryHTTP.Reply(403, []), .init(200, []),
                        .init(200, [["image_id": ids[0], "user_id": account, "state": "unknown_state"]])] {
            DeliveryHTTP.install([.init(200, receipts), failure])
            await store.loadRecent(account: account) { true }
            XCTAssertEqual(DeliveryHTTP.requests.count, 2)
            XCTAssertTrue(store.deliveries.incomplete)
            XCTAssertEqual(store.rows.map(\.id), ids)
            XCTAssertTrue(store.photos.isEmpty)
            XCTAssertTrue(store.vehicleNames.isEmpty)
            XCTAssertTrue(store.rows.allSatisfy { store.deliveries.vehicleID(for: $0) == nil })
        }
    }

    func testRetryAfterUnavailablePhotoRechecksLedgerBeforeRestoringPixels() async {
        let account = owner.uuidString.lowercased()
        let store = CaptureIngestStore(client: fixtureClient(), currentUser: { account })
        let id = UUID().uuidString.lowercased()
        let receipt = DeliveryHTTP.Reply(200, [["image_id": id, "user_id": account]])
        DeliveryHTTP.install([receipt, .init(200, [["image_id": id, "user_id": account, "state": "unsorted"]]),
                              .init(403, [])])
        await store.loadRecent(account: account) { true }
        XCTAssertTrue(store.recentPhotosUnavailable)
        XCTAssertTrue(store.photos.isEmpty)
        DeliveryHTTP.install([receipt, .init(200, [["image_id": id, "user_id": account, "state": "private"]])])
        await store.loadRecent(account: account) { true }
        XCTAssertEqual(DeliveryHTTP.requests.count, 2)
        XCTAssertFalse(store.recentPhotosUnavailable)
        XCTAssertFalse(store.deliveries.incomplete)
        XCTAssertTrue(store.photos.isEmpty)
        XCTAssertEqual(store.rows.count, 1)
    }

    func testStoreDropsReceiptsAndSkipsImageLookupsWhenAccountSwitchesDuringRPC() async {
        let account = owner.uuidString.lowercased(), other = UUID().uuidString.lowercased()
        let id = UUID().uuidString
        let store = CaptureIngestStore(client: fixtureClient(), currentUser: {
            DeliveryHTTP.requests.count >= 2 ? other : account
        })
        DeliveryHTTP.install([.init(200, [["user_id": account, "image_id": id]]),
                              .init(200, [["user_id": account, "image_id": id, "state": "held",
                                           "review_id": UUID().uuidString]])])
        await store.loadRecent(account: account) { true }
        XCTAssertEqual(DeliveryHTTP.requests.count, 2)
        XCTAssertTrue(store.recentUnavailable)
        XCTAssertTrue(store.rows.isEmpty)
        XCTAssertTrue(store.photos.isEmpty)
        XCTAssertEqual(store.deliveries.count, 0)
    }

    // 2026-12-31: a Realtime listener had the database decode its write log for as long as the app was open.
    func testFollowsUploadsByAskingAgainOnlyForWhatMoved() async {
        let account = owner.uuidString.lowercased(), id = UUID().uuidString.lowercased(), now = Date()
        func stamp(_ ago: TimeInterval) -> String { CaptureParse.isoString(now.addingTimeInterval(-ago)) }
        let first: [String: Any] = ["image_id": id, "user_id": account, "stage": "uploaded", "created_at": stamp(40), "updated_at": stamp(20)]
        var later = first
        later["stage"] = "attached"; later["updated_at"] = stamp(5)
        var signedIn = true, waits: [TimeInterval] = []
        let store = CaptureIngestStore(client: fixtureClient(), currentUser: { signedIn ? account : nil }, sending: { false },
                                       wait: { waits.append($0); signedIn = waits.count < 8 })
        DeliveryHTTP.install([.init(200, [first]), .init(200, []), .init(200, [later]), .init(200, [])])
        await store.run(userId: account)
        let asked = DeliveryHTTP.requests.filter { $0.url.lastPathComponent == "capture_upload_status" }.map { $0.url.query ?? "" }
        // the photo was moving: asked again after four seconds, for what moved. Then it was filed: left alone for the rest of the minute.
        XCTAssertEqual(asked.count, 2)
        XCTAssertEqual(asked.map { $0.contains("updated_at=gte.") }, [false, true])
        XCTAssertTrue(asked.allSatisfy { $0.contains("user_id=eq.\(account)") && $0.contains("created_at=gte.") })
        XCTAssertEqual(store.rows.map(\.stage), [.attached])
        XCTAssertEqual(waits, Array(repeating: 4, count: 8))
    }

    func testPauseIsShortWhilePhotosMoveAndAMinuteWhenNothingIsOnItsWay() {
        let now = Date()
        func pause(_ stage: String? = nil, ago: TimeInterval = 5, sending: Bool = false) -> TimeInterval {
            let rows = stage.map { [CaptureUploadRow(json: ["image_id": UUID().uuidString, "stage": $0,
                                                            "updated_at": CaptureParse.isoString(now.addingTimeInterval(-ago))])!] } ?? []
            return CaptureIngestStore.pause(rows: rows, sending: sending, now: now)
        }
        XCTAssertEqual(pause(), 60)
        XCTAssertEqual(pause(sending: true), 4)
        XCTAssertEqual(pause("classifying"), 4)
        XCTAssertEqual(pause("uploaded", ago: 600), 15)
        XCTAssertEqual(pause("classified"), 60)
        XCTAssertEqual(pause("uploaded", ago: 7200), 60)
    }
}

/// Synthetic SDK responses only. Every request is intercepted, including an unexpected path.
private final class DeliveryHTTP: URLProtocol {
    struct Reply {
        let status: Int
        let data: Data
        init(_ status: Int, _ json: [[String: Any]]) {
            self.status = status
            data = try! JSONSerialization.data(withJSONObject: json)
        }
    }

    struct Request {
        let url: URL
        let method: String?
        let body: Data
    }

    private static let lock = NSLock()
    private static var responses: [Reply] = []
    private static var history: [Request] = []
    static var requests: [Request] { lock.withLock { history } }
    static func install(_ plan: [Reply]) {
        lock.withLock { responses = plan; history = [] }
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                guard read > 0 else { break }
                body.append(contentsOf: buffer.prefix(read))
            }
        }
        let reply = Self.lock.withLock {
            Self.history.append(Request(url: request.url!, method: request.httpMethod, body: body))
            return Self.responses.isEmpty ? Reply(400, []) : Self.responses.removeFirst()
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
