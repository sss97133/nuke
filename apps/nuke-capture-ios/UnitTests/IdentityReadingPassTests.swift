import Foundation
import Supabase
import XCTest
@testable import NukeCapture

final class IdentityReadingPassTests: XCTestCase {
    /// Answers like the server: any held photo in the call refuses the whole call.
    private final class Server {
        var calls: [[String]] = []
        let held: Set<String>, names: Bool
        init(held: Set<String>, names: Bool) { self.held = held; self.names = names }
        func send(_ ids: [String]) -> IdentityReadingPass.Reply {
            calls.append(ids)
            let hit = held.intersection(ids)
            return hit.isEmpty ? .retained : .refused(reason: "source_changed_or_unqualified", held: names ? hit : [])
        }
    }

    func testAHeldPhotoDoesNotHoldItsGroupOrTheNextGroup() async {
        let server = Server(held: ["b"], names: true)
        var pass = IdentityReadingPass()
        await pass.record(["a", "b", "c"], splitRefused: true) { server.send($0) }
        await pass.record(["d", "e", "f"], splitRefused: true) { server.send($0) }
        XCTAssertEqual(pass.retained, ["a", "c", "d", "e", "f"])
        XCTAssertEqual(pass.refusals, ["source_changed_or_unqualified": 1])
        XCTAssertEqual(server.calls, [["a", "b", "c"], ["a", "c"], ["d", "e", "f"]])
    }

    func testAnUnnamedRefusalIsSentOnePhotoAtATime() async {
        let server = Server(held: ["b"], names: false)
        var pass = IdentityReadingPass()
        await pass.record(["a", "b", "c"], splitRefused: true) { server.send($0) }
        XCTAssertEqual(pass.retained, ["a", "c"])
        XCTAssertEqual(pass.refusals, ["source_changed_or_unqualified": 1])
        XCTAssertEqual(server.calls.count, 4)
    }

    func testAGroupTheServerHoldsWholeIsNotResent() async {
        let server = Server(held: ["a", "b", "c"], names: true)
        var pass = IdentityReadingPass()
        await pass.record(["a", "b", "c"], splitRefused: true) { server.send($0) }
        XCTAssertTrue(pass.retained.isEmpty)
        XCTAssertEqual(pass.refusals, ["source_changed_or_unqualified": 3])
        XCTAssertEqual(server.calls.count, 1)
    }

    func testACaptureFoldIsNeverSplit() async {
        let server = Server(held: ["b"], names: true)
        var pass = IdentityReadingPass()
        await pass.record(["a", "b"], splitRefused: false) { server.send($0) }
        XCTAssertTrue(pass.retained.isEmpty)
        XCTAssertEqual(server.calls.count, 1)
    }

    func testAnOutageStopsThePassAndClaimsNothing() async {
        var calls = 0, pass = IdentityReadingPass()
        for n in 0..<50 { await pass.record(["\(n)a", "\(n)b", "\(n)c"], splitRefused: true) { _ in calls += 1; return .failed(code: 500) } }
        XCTAssertEqual(calls, IdentityReadingPass.maxConsecutiveFailures)
        XCTAssertTrue(pass.stopped && pass.retained.isEmpty)
        var offline = IdentityReadingPass()
        await offline.record(["a", "b"], splitRefused: true) { _ in .unreachable }
        XCTAssertTrue(offline.stopped)
        XCTAssertEqual(offline.refusals, ["unreachable": 2])
    }

    func testARefusalOfEverythingStopsBeingSentSingly() async {
        let server = Server(held: Set((0..<60).map(String.init)), names: false)
        var pass = IdentityReadingPass()
        for n in stride(from: 0, to: 60, by: 3) { await pass.record([n, n + 1, n + 2].map(String.init), splitRefused: true) { server.send($0) } }
        XCTAssertEqual(server.calls.count, 3 * 4 + 17)
        XCTAssertEqual(pass.refusals, ["source_changed_or_unqualified": 60])
    }

    @MainActor
    private func turn(photos: Int, limit: Int, read: @escaping (Int, [IdentityFollowupSource]) -> (completed: Set<String>, stopped: Bool),
                      mayContinue: @escaping (Int) -> Bool = { _ in true }) async -> (left: UploadQueueState, finished: Int, slices: [Int]) {
        var queue = UploadQueueState(), slices: [Int] = []
        for n in 0..<photos { queue.enqueueIdentity(.init(assetID: "a\(n)", sha256: "h\(n)", userID: "u", methodVersion: "m")) }
        let finished = await IdentityFollowupTurn.run(limit: limit, mayContinue: { mayContinue(slices.count) },
            next: { queue.identityBatch(userID: "u", methodVersion: "m", limit: $0, now: Date()) },
            read: { slices.append($0.count); return read(slices.count, $0) },
            finish: { queue.finishIdentity($0) })
        return (queue, finished, slices)
    }

    @MainActor
    func testACutOffTurnKeepsTheSlicesThatFinished() async {
        let result = await turn(photos: 200, limit: 200, read: { n, slice in n < 3 ? (Set(slice.map(\.key)), false) : ([], false) },
                                mayContinue: { $0 < 3 })
        XCTAssertEqual(result.finished, 60)
        XCTAssertEqual(result.left.identityFollowups?.count, 140)
        XCTAssertEqual(result.left.identityFollowups?.filter { $0.lastAttemptAt == nil }.count, 110, "photos never reached are not marked tried")
    }

    @MainActor
    func testATurnStopsOnAnOutageAndNeverRepeatsAPhoto() async {
        let outage = await turn(photos: 200, limit: 200, read: { _, _ in ([], true) })
        XCTAssertEqual(outage.slices, [30])
        let held = await turn(photos: 40, limit: 200, read: { _, _ in ([], false) })
        XCTAssertEqual(held.slices.reduce(0, +), 40, "each held photo is read once per turn")
        XCTAssertEqual(held.left.identityFollowups?.count, 40)
        let foreground = await turn(photos: 40, limit: 2, read: { _, slice in (Set(slice.map(\.key)), false) })
        XCTAssertEqual(foreground.slices, [2])
    }

    func testTheReplyNamesOnlyRequestedPhotosAndTheMostExactReason() throws {
        func reply(_ json: String) throws -> IdentityReadingPass.Reply {
            IdentityReadingPass.reply(try JSONDecoder().decode(AnyJSON.self, from: Data(json.utf8)), imageIDs: ["a", "b"])
        }
        XCTAssertEqual(try reply(#"{"status":"reading_retained","persisted_image_ids":["a","b"]}"#), .retained)
        XCTAssertEqual(try reply(#"{"status":"refused","refusal":"source_changed_or_unqualified","refused_image_ids":["b","z"]}"#),
                       .refused(reason: "source_changed_or_unqualified", held: ["b"]))
        XCTAssertEqual(try reply(#"{"status":"refused","refusal":"source_not_ready","refusal_detail":"subject_privacy_bytes_invalid"}"#),
                       .refused(reason: "subject_privacy_bytes_invalid", held: []))
        XCTAssertEqual(try reply(#"{"status":"reading_retained","persisted_image_ids":["a"]}"#), .refused(reason: "response_invalid", held: []))
    }
}
