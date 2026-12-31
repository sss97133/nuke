// VehicleLowerGateTests.swift: the vehicle screen's lower sections start after the header read, never before it,
// never later than the cap, once per car; the comment row and the gallery count each stand on their own.

import os
import Supabase
import XCTest
@testable import NukeCapture

@MainActor
final class VehicleLowerGateTests: XCTestCase {
    private let long: Duration = .seconds(60)

    /// A header read the test finishes by hand.
    @MainActor private final class Read {
        private var waiting: CheckedContinuation<Void, Never>?
        private(set) var started = 0
        func run() async { started += 1; await withCheckedContinuation { waiting = $0 } }
        func finish() { waiting?.resume(); waiting = nil }
    }

    private func until(_ what: String, _ test: () -> Bool) async {
        for _ in 0..<400 where !test() { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(test(), what)
    }

    func testSectionsWaitForTheHeaderReadThenOpen() async {
        let gate = VehicleLowerGate(), read = Read()
        let run = Task { await gate.run("a", cap: long) { await read.run() } }
        await until("the read starts") { read.started == 1 }
        XCTAssertFalse(gate.isOpen("a"), "nothing below starts while the header is loading")
        read.finish()
        await run.value
        XCTAssertTrue(gate.isOpen("a"))
    }

    /// loadProfileRead catches its own error and returns, so a failed read ends the same way.
    func testAFailedReadOpensTheSections() async {
        let gate = VehicleLowerGate()
        await gate.run("a", cap: long) { do { throw URLError(.timedOut) } catch {} }
        XCTAssertTrue(gate.isOpen("a"))
    }

    func testAHungReadOpensAtTheCap() async {
        let gate = VehicleLowerGate(), read = Read()
        let clock = ContinuousClock(), start = clock.now
        let run = Task { await gate.run("a", cap: .milliseconds(200)) { await read.run() } }
        await until("the cap opens the sections") { gate.isOpen("a") }
        XCTAssertGreaterThanOrEqual(clock.now - start, .milliseconds(200))
        read.finish()
        await run.value
        XCTAssertTrue(gate.isOpen("a"), "the late answer changes nothing")
    }

    func testTheCapIsThreeSeconds() { XCTAssertEqual(VehicleLowerGate.cap, .seconds(3)) }

    func testAnotherCarWaitsForItsOwnReadAndALateOneOpensNothing() async {
        let gate = VehicleLowerGate(), first = Read(), second = Read()
        let a = Task { await gate.run("a", cap: long) { await first.run() } }
        await until("a starts") { first.started == 1 }
        a.cancel()
        let b = Task { await gate.run("b", cap: long) { await second.run() } }
        await until("b starts") { second.started == 1 }
        first.finish()
        await a.value
        XCTAssertFalse(gate.isOpen("a")); XCTAssertFalse(gate.isOpen("b"))
        second.finish()
        await b.value
        XCTAssertTrue(gate.isOpen("b")); XCTAssertFalse(gate.isOpen("a"))
    }

    /// A reload of the same car (coming back to the screen, a refresh) neither unloads the sections nor starts them again.
    func testReloadingTheSameCarKeepsItsSectionsAndOpensThemOnce() async {
        let gate = VehicleLowerGate(), read = Read()
        await gate.run("a", cap: long) {}
        let changes = OSAllocatedUnfairLock(initialState: 0)
        withObservationTracking { _ = gate.isOpen("a") } onChange: { changes.withLock { $0 += 1 } }
        XCTAssertFalse(gate.begin("a"), "the same car is not a new one")
        let again = Task { await gate.run("a", cap: .milliseconds(20)) { await read.run() } }
        await until("the second read starts") { read.started == 1 }
        XCTAssertTrue(gate.isOpen("a"), "still open while it reloads")
        try? await Task.sleep(for: .milliseconds(60))
        read.finish()
        await again.value
        XCTAssertEqual(changes.withLock { $0 }, 0, "no second opening for the sections to answer")
    }

    /// Leaving before the read ends opens nothing; coming back runs it again and opens the sections.
    func testLeavingEarlyThenComingBackStillOpens() async {
        let gate = VehicleLowerGate(), read = Read()
        let left = Task { await gate.run("a", cap: long) { await read.run() } }
        await until("the read starts") { read.started == 1 }
        left.cancel(); read.finish()
        await left.value
        XCTAssertFalse(gate.isOpen("a"))
        await gate.run("a", cap: long) {}
        XCTAssertTrue(gate.isOpen("a"))
    }

    // MARK: The gallery count

    func testAShortFirstPageIsItsOwnCountAndAFullOneAsks() {
        XCTAssertEqual(VehicleGalleryCount.afterFirstPage(0, pageSize: 60), .known(0))
        XCTAssertEqual(VehicleGalleryCount.afterFirstPage(44, pageSize: 60), .known(44))
        XCTAssertEqual(VehicleGalleryCount.afterFirstPage(60, pageSize: 60), .ask)
    }

    func testTheCountLineReadsBeforeTheCountArrives() {
        XCTAssertEqual(VehicleGalleryGeometry.countLine(loaded: 60, total: nil, reachedEnd: false), "60 loaded")
        XCTAssertEqual(VehicleGalleryGeometry.countLine(loaded: 60, total: 480, reachedEnd: false), "60 of 480")
        XCTAssertEqual(VehicleGalleryGeometry.countLine(loaded: 44, total: nil, reachedEnd: true), "44 photos")
    }

    // MARK: The comment row

    private final class CommentServer: URLProtocol, @unchecked Sendable {
        static let requests = OSAllocatedUnfairLock<[URL]>(initialState: [])
        static let reply = OSAllocatedUnfairLock<(Int, String)>(initialState: (200, "[]"))
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            Self.requests.withLock { $0.append(request.url!) }
            let (status, body) = Self.reply.withLock { $0 }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    private func commentClient(_ status: Int, _ body: String) -> SupabaseClient {
        CommentServer.requests.withLock { $0 = [] }
        CommentServer.reply.withLock { $0 = (status, body) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CommentServer.self]
        return SupabaseClient(supabaseURL: FixtureBackend.baseURL, supabaseKey: "fixture",
            options: .init(auth: FixtureBackend.clientOptions.auth, global: .init(session: URLSession(configuration: config))))
    }

    func testAMissingCommentRowIsNothingToShowAndIsNotAskedTwice() async throws {
        let row = try await CommentSummary.load(vehicleId: "car", client: commentClient(200, "[]"))
        XCTAssertNil(row)
        XCTAssertEqual(CommentServer.requests.withLock { $0.map(\.path) }, ["/rest/v1/comment_discoveries"])
    }

    func testAFailedCommentReadIsAnErrorNotAMissingRow() async {
        do {
            _ = try await CommentSummary.load(vehicleId: "car", client: commentClient(400, #"{"code":"57014","message":"canceled"}"#))
            XCTFail("a failure must reach the retry line")
        } catch {}
    }

    func testTheCommentRowFeedsTheSummaryAndTheCompass() async throws {
        let body = #"""
        [{"comment_count":59,"model_used":"m","analyzed_at":"2026-11-12T10:00:00.123456+00:00","comments_analyzed":59,
          "key_quotes":["bare",{"quote":"q","author":"someone","is_seller":true}],"community_concerns":[{"concern":"rust"},"smoke"],
          "expert_insights":[{"insight":"correct block"},"date codes"],"price_sentiment":{"overall":"fair"},"vehicles":{"id":"x"}}]
        """#
        let loaded = try await CommentSummary.load(vehicleId: "car", client: commentClient(200, body))
        let row = try XCTUnwrap(loaded)
        XCTAssertEqual(row.quotes.map(\.quote), ["bare", "q"])
        XCTAssertEqual(row.concerns, ["rust", "smoke"])
        XCTAssertEqual(row.expert_insights?.map(\.text), ["correct block", "date codes"])
        XCTAssertEqual(row.price_sentiment?.overall, "fair")
        XCTAssertTrue(row.provenance?.contains("read 59 of 59 comments") == true)
        // The function hides deleted cars and non-vehicle listings; the row read must ask for the same.
        let url = try XCTUnwrap(CommentServer.requests.withLock { $0.first })
        let query = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertTrue(query.contains { $0.name == "vehicles.deleted_at" && $0.value?.lowercased() == "is.null" }, "\(query)")
        XCTAssertTrue(query.contains { $0.name == "vehicles.or" && $0.value?.contains("listing_kind.neq.non_vehicle_item") == true }, "\(query)")
        XCTAssertTrue(query.first { $0.name == "select" }?.value?.contains("vehicles!inner(id)") == true)
    }

    /// What past owners say comes from the reader the web page asks, in the server's order and words (the people are made up).
    func testOwnersWordsComeFromTheirReaderAndSayNothingTwice() async throws {
        let body = #"""
        [{"claim_id":"a","who":"Past owner","years":"2015–2024","words":"I owned it from 2015 to 2024.","author":"person1",
          "said_at":"2026-12-21T18:00:00+00:00","url":"https://example.org/lot/1","comment_text":"Hello all. I owned it from 2015 to 2024."},
         {"claim_id":"b","who":"Commenter's family","years":null,"words":"It came to us with the estate.","author":null,
          "said_at":null,"url":null,"comment_text":" It came to us with the estate. "}]
        """#
        let said = try await OwnerWords.load(vehicleId: "car", client: commentClient(200, body))
        XCTAssertEqual(CommentServer.requests.withLock { $0.map(\.path) }, ["/rest/v1/rpc/vehicle_owner_words"])
        XCTAssertEqual(said.map(\.heading), ["Past owner, 2015–2024", "Commenter's family"])
        XCTAssertEqual(said.map(\.whole), ["Hello all. I owned it from 2015 to 2024.", nil])
    }

    /// The shapes stored by the older writers (made-up text): each must still decode, never blank the page.
    func testEveryStoredShapeOfTheCommentRowDecodes() throws {
        let rows = #"""
        [{"comment_count":4,"key_quotes":[{"quote":"q","significance":"s"}],"community_concerns":[{"quote":"c","red_flag":"r"}],
          "expert_insights":[{"description":"d","type":"t"}],"price_sentiment":{"concerns":["x"],"perceived_value":"v"},"comments_analyzed":null},
         {"comment_count":4,"key_quotes":["q"],"community_concerns":[],"expert_insights":["i"],"price_sentiment":{"overall":{"view":"x"}}},
         {"comment_count":4,"key_quotes":[{"significance":"s"},{"quote":"q"}],"community_concerns":null,"expert_insights":null,"price_sentiment":"fair"},
         {"comment_count":4,"key_quotes":["q"],"price_sentiment":null}]
        """#
        let decoded = try JSONDecoder().decode([CommentSummary].self, from: Data(rows.utf8))
        XCTAssertEqual(decoded.map { $0.quotes.map(\.quote) }, [["q"], ["q"], ["q"], ["q"]])
        XCTAssertEqual(decoded.map(\.concerns), [[], [], [], []])
    }
}
