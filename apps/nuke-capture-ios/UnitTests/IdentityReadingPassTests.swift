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
