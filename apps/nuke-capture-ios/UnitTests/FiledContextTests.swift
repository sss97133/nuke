import XCTest
import Supabase
@testable import NukeCapture

@MainActor
final class FiledContextTests: XCTestCase {
    private typealias Photo = AttributionEngine.FiledPhoto
    private typealias Context = AttributionEngine.FiledContext
    private let early = "2020-06-15T12:00:00.125Z"
    private let late = "2026-07-15T12:00:00Z"

    // Let the real SDK construct every request. Missing fixture pages simulate a failed read.
    private actor Server {
        private var pages: [[Photo]]
        private(set) var requests: [[URLQueryItem]] = []

        init(_ pages: [[Photo]]) { self.pages = pages }

        func fetch(_ request: URLRequest) throws -> (Data, URLResponse) {
            let url = request.url!
            requests.append(URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!)
            guard !pages.isEmpty else { throw URLError(.timedOut) }
            let rows = pages.removeFirst().map {
                ["id": $0.id, "vehicle_id": $0.vehicle_id, "taken_at": $0.taken_at!,
                 "latitude": $0.latitude!, "longitude": $0.longitude!] as [String: Any]
            }
            return (try JSONSerialization.data(withJSONObject: rows),
                    HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    private func read(_ dates: [Date], _ server: Server) async -> Context {
        let client = PostgrestClient(url: URL(string: "https://fixture.invalid")!,
                                     fetch: { try await server.fetch($0) })
        return await AttributionEngine.fetchFiledContext(userId: "photographer", around: dates) {
            client.from("vehicle_images")
        }
    }

    private func anchor(_ id: String, _ vehicle: String, _ stamp: String? = nil) -> Photo {
        Photo(id: id, vehicle_id: vehicle, taken_at: stamp ?? early, latitude: 0, longitude: 0)
    }

    private func route(_ photos: [Photo], album: String? = nil) -> AttributionEngine.RouteResult? {
        AttributionEngine.routeCloseUps(
            inputs: [.init(id: "close", takenAt: early, latitude: 0, longitude: 0, labels: ["machine"],
                           isDocument: false, identifierVehicleID: nil)],
            filed: photos, bodyByVehicle: ["a": .truck, "b": .truck],
            albumVehicleByImage: album.map { ["close": $0] } ?? [:],
            timeZone: TimeZone(secondsFromGMT: 0)!)["close"]
    }

    func testMixedYearsSkipGapAndRequireCurrentVisibleEvidence() async {
        let old = LocalDay.parse(early)!, new = LocalDay.parse(late)!
        let current = anchor("current", "b", "2020-06-15T11:58:00Z")
        let server = Server([[current], []])
        let history = await read([new, old, old, old.addingTimeInterval(60)], server)
        let requests = await server.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests.map { $0.filter { $0.name == "taken_at" }.compactMap(\.value) }, [
            ["gte.2020-06-01T12:00:00.125Z", "lte.2020-06-16T12:01:00.125Z"],
            ["gte.2026-07-01T12:00:00.000Z", "lte.2026-07-16T12:00:00.000Z"]
        ])
        for query in requests {
            for (key, value) in [
                "user_id": "eq.photographer", "vehicle_id": "not.is.null", "is_duplicate": "not.is.true",
                "is_superseded": "not.is.true", "superseded_by": "is.NULL", "is_sensitive": "not.is.true",
                "or": "(vision_gate_status.is.null,vision_gate_status.not.in.(rejected_personal,rejected_misattributed))",
                "order": "taken_at.desc.nullslast,id.desc.nullslast", "limit": "500"
            ] {
                XCTAssertTrue(query.contains(URLQueryItem(name: key, value: value)), key)
            }
        }
        XCTAssertTrue(history.covers(old))
        XCTAssertTrue(history.covers(new)) // A successful empty read is evidence of no filed anchors.
        XCTAssertFalse(history.covers(old.addingTimeInterval(61)))
        XCTAssertNil(route([anchor("gap", "a", "2024-01-01T11:00:00Z")]))
        XCTAssertEqual(route([anchor("superseded", "a"), current])?.decision.lead?.0, "a")
        XCTAssertEqual(route(history.photos)?.decision.lead?.0, "b")
        XCTAssertNil(route([anchor("other", "outside-roster")])?.decision.lead)
    }

    func testDenseTiedTimesRestoreCompetitorWithoutStarvingAnotherYear() async {
        let dense = (1...1000).reversed().map { anchor(String(format: "%04d", $0), "a") }
            + [anchor("0000", "b")]
        let server = Server([Array(dense[0..<500]), [], Array(dense[499..<999]), Array(dense[998...])])
        let history = await read([LocalDay.parse(early)!, LocalDay.parse(late)!], server)
        let requests = await server.requests
        XCTAssertEqual(requests.map { $0.first { $0.name == "offset" }?.value }, ["0", "0", "499", "998"])
        XCTAssertEqual(history.photos, dense)
        let oldRoute = route(Array(dense.prefix(1000)), album: "a")
        XCTAssertEqual(oldRoute?.candidateCount, 1)
        XCTAssertEqual(oldRoute?.decision.isClear, true)
        if let lead = oldRoute?.decision.lead {
            let suggestion = AttributionEngine.PhotoSuggestion(id: "close", vehicle_id: nil,
                auto_suggested_vehicle_id: lead.0, auto_suggestion_confidence: lead.1, auto_suggestion_reasons: lead.2)
            XCTAssertTrue(AttributionEngine.photoBackedIDs([suggestion], requestedIDs: ["close"], vehicleId: "a").isEmpty)
        }
        let restored = route(history.photos, album: "a")
        XCTAssertEqual(restored?.candidateCount, 2)
        XCTAssertEqual(restored?.decision.isClear, false)
        XCTAssertEqual(restored?.decision.lead?.0, "a")
    }

    func testShiftedBoundaryOrFailedPageNeverPublishesPartialHistory() async {
        let old = LocalDay.parse(early)!, new = LocalDay.parse(late)!
        let first = (1...500).map { anchor("\($0)", "a") }
        for pages in [[first, []], [first, [], [anchor("shifted", "b")]]] {
            let server = Server(pages)
            let history = await read([old, new], server)
            let requests = await server.requests
            XCTAssertEqual(requests.count, 3)
            XCTAssertTrue(history.photos.isEmpty)
            XCTAssertFalse(history.covers(old))
            XCTAssertTrue(history.covers(new))
        }
    }

    func testNoDatesAndBoundedSparseBacklog() async {
        let server = Server(Array(repeating: [], count: 8))
        _ = await read([], server)
        let initial = await server.requests
        XCTAssertTrue(initial.isEmpty)
        let start = LocalDay.parse(early)!
        let dates = (0..<200).map { start.addingTimeInterval(Double($0) * 16 * 86_400) }
        let history = await read(dates, server)
        let requests = await server.requests
        XCTAssertEqual(requests.count, 8)
        XCTAssertEqual(dates.filter(history.covers).count, 8)
        XCTAssertTrue(history.covers(dates.first!))
        XCTAssertTrue(history.covers(dates.last!))
    }

    func testDenseWindowExhaustingBudgetStaysIncomplete() async {
        let date = LocalDay.parse(early)!
        let rows = (0..<4000).map { anchor("\($0)", "a") }
        let server = Server((0..<8).map { i in Array(rows[(499 * i)...].prefix(500)) })
        let history = await read([date], server)
        let requests = await server.requests
        XCTAssertEqual(requests.count, 8)
        XCTAssertFalse(history.covers(date))
        XCTAssertTrue(history.photos.isEmpty)
    }
}
