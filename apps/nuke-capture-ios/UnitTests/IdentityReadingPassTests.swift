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
    private func turn(photos: Int, limit: Int, read: @escaping (Int, [IdentityFollowupSource]) -> (completed: Set<String>, held: [String: IdentityReadingPass.Hold], stopped: Bool),
                      mayContinue: @escaping (Int) -> Bool = { _ in true }) async -> (left: UploadQueueState, finished: Int, slices: [Int]) {
        var queue = UploadQueueState(), slices: [Int] = []
        for n in 0..<photos { queue.enqueueIdentity(.init(assetID: "a\(n)", sha256: "h\(n)", userID: "u", methodVersion: "m")) }
        let finished = await IdentityFollowupTurn.run(limit: limit, mayContinue: { mayContinue(slices.count) },
            next: { queue.identityBatch(userID: "u", methodVersion: "m", limit: $0, now: Date()) },
            read: { slice, _ in slices.append(slice.count); return read(slices.count, slice) },
            finish: { queue.finishIdentity($0); queue.holdIdentity($1, now: Date()) })
        return (queue, finished.finished, slices)
    }

    @MainActor
    func testACutOffTurnKeepsTheSlicesThatFinished() async {
        let result = await turn(photos: 200, limit: 200, read: { n, slice in n < 3 ? (Set(slice.map(\.key)), [:], false) : ([], [:], false) },
                                mayContinue: { $0 < 3 })
        XCTAssertEqual(result.finished, 60)
        XCTAssertEqual(result.left.identityFollowups?.count, 140)
        XCTAssertEqual(result.left.identityFollowups?.filter { $0.lastAttemptAt == nil }.count, 110, "photos never reached are not marked tried")
    }

    @MainActor
    func testATurnStopsOnAnOutageAndNeverRepeatsAPhoto() async {
        let outage = await turn(photos: 200, limit: 200, read: { _, _ in ([], [:], true) })
        XCTAssertEqual(outage.slices, [30])
        let held = await turn(photos: 40, limit: 200, read: { _, _ in ([], [:], false) })
        XCTAssertEqual(held.slices.reduce(0, +), 40, "each held photo is read once per turn")
        XCTAssertEqual(held.left.identityFollowups?.count, 40)
        let foreground = await turn(photos: 40, limit: 2, read: { _, slice in (Set(slice.map(\.key)), [:], false) })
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

    func testAnOutageOrAGroupRefusalIsOnlyAShortRetry() async {
        for names in [true, false] {
            let server = Server(held: ["b"], names: names)
            var pass = IdentityReadingPass()
            await pass.record(["a", "b", "c"], splitRefused: true) { server.send($0) }
            XCTAssertEqual(pass.held, ["b": .aboutPhoto], "names: \(names)")
        }
        var outage = IdentityReadingPass()
        await outage.record(["a", "b", "c"], splitRefused: true) { _ in .failed(code: 500) }
        XCTAssertEqual(outage.held, ["a": .shortRetry, "b": .shortRetry, "c": .shortRetry])
        var offline = IdentityReadingPass()
        await offline.record(["a", "b"], splitRefused: true) { _ in .unreachable }
        await offline.record(["c"], splitRefused: true) { _ in .retained }
        XCTAssertEqual(offline.held, ["a": .shortRetry, "b": .shortRetry], "a photo never sent sets no hold")
        var fold = IdentityReadingPass()
        await fold.record(["a", "b"], splitRefused: false) { _ in .refused(reason: "source_not_ready", held: []) }
        XCTAssertEqual(fold.held, ["a": .shortRetry, "b": .shortRetry])
    }

    /// The whole turn against a server that names held photos and one that does not.
    @MainActor
    func testAHeldPhotoIsAskedOnceADayAndNeverDropped() async {
        for names in [true, false] {
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            var queue = UploadQueueState(), clock = start
            for n in 0..<9 { queue.enqueueIdentity(.init(assetID: "a\(n)", sha256: "h\(n)", userID: "u", methodVersion: "m")) }
            let server = Server(held: ["a1", "a5"], names: names)
            func turn() async -> IdentityFollowupTurn.Outcome {
                await IdentityFollowupTurn.run(limit: 200, mayContinue: { true },
                    next: { queue.identityBatch(userID: "u", methodVersion: "m", limit: $0, now: clock) },
                    read: { slice, _ in
                        var pass = IdentityReadingPass()
                        let ids = slice.map(\.assetID)
                        for n in stride(from: 0, to: ids.count, by: 3) {
                            await pass.record(Array(ids[n..<min(n + 3, ids.count)]), splitRefused: true) { server.send($0) }
                        }
                        let held = slice.compactMap { source in pass.held[source.assetID].map { (source.key, $0) } }
                        return (Set(slice.filter { pass.retained.contains($0.assetID) }.map(\.key)),
                                Dictionary(uniqueKeysWithValues: held), pass.stopped)
                    },
                    finish: { queue.finishIdentity($0); queue.holdIdentity($1, now: clock) })
            }
            let first = await turn()
            XCTAssertEqual(first.finished, 7)
            XCTAssertEqual(first.heldDay + first.heldSoon, 2)
            XCTAssertEqual(first.end, .queueEmpty)
            XCTAssertEqual(Set((queue.identityFollowups ?? []).map(\.assetID)), ["a1", "a5"])
            server.calls = []
            for hour in 1..<24 { clock = start.addingTimeInterval(Double(hour) * 3600); _ = await turn() }
            XCTAssertTrue(server.calls.isEmpty, "no resend within the day")
            clock = start.addingTimeInterval(IdentityFollowupSource.holdInterval)
            _ = await turn()
            XCTAssertEqual(Set(server.calls.flatMap { $0 }), ["a1", "a5"])
            XCTAssertEqual(queue.identityFollowups?.count, 2)
        }
    }

    func testAHoldEndsAfterADayOrWhenTheClockMovesBack() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var source = IdentityFollowupSource(assetID: "a", sha256: "h", userID: "u", methodVersion: "m")
        source.heldUntil = now.addingTimeInterval(IdentityFollowupSource.holdInterval)
        XCTAssertTrue(source.isHeld(at: now))
        XCTAssertFalse(source.isHeld(at: now.addingTimeInterval(-60)))
        XCTAssertFalse(source.isHeld(at: now.addingTimeInterval(IdentityFollowupSource.holdInterval)))
    }

    func testOnlyAReasonAboutThePhotoWaitsADay() {
        typealias Hold = IdentityReadingPass.Hold
        for reason in ["source_changed_or_unqualified", "subject_privacy_source_held", "subject_privacy_bytes_invalid"] {
            XCTAssertEqual(Hold.after(reason: reason, named: false), .aboutPhoto, reason)
        }
        XCTAssertEqual(Hold.after(reason: "source_not_ready", named: true), .aboutPhoto, "no receipt was sent")
        XCTAssertEqual(Hold.after(reason: "source_not_ready", named: false), .shortRetry)
        for reason in ["subject_privacy_storage_failed", "subject_privacy_read_failed", "subject_privacy_not_ready", "subject_privacy_failed",
                       "subject_privacy_not_qualified", "response_invalid", "reading_missing", "a_reason_added_later"] {
            for named in [true, false] { XCTAssertEqual(Hold.after(reason: reason, named: named), .shortRetry, reason) }
        }
    }

    func testAShortRetryDoublesToFourHoursAndRestartsAfterARefusalAboutThePhoto() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var source = IdentityFollowupSource(assetID: "a", sha256: "h", userID: "u", methodVersion: "m")
        var minutes: [Double] = []
        for _ in 0..<7 { source.hold(.shortRetry, now: now); minutes.append(source.heldUntil!.timeIntervalSince(now) / 60) }
        XCTAssertEqual(minutes, [15, 30, 60, 120, 240, 240, 240])
        source.hold(.aboutPhoto, now: now)
        XCTAssertEqual(source.heldUntil, now.addingTimeInterval(24 * 3600))
        source.hold(.shortRetry, now: now)
        XCTAssertEqual(source.heldUntil, now.addingTimeInterval(15 * 60))
    }

    func testOnlyAGroupThatNeedsEveryPhotoSkipsAWaitingOne() {
        XCTAssertFalse(IdentityReadingPass.shouldSend(["a", "b"], waiting: ["b"], splitRefused: false))
        XCTAssertTrue(IdentityReadingPass.shouldSend(["a", "b"], waiting: ["c"], splitRefused: false))
        XCTAssertTrue(IdentityReadingPass.shouldSend(["a", "b"], waiting: ["b"], splitRefused: true))
    }

    /// Decoded from the server's own reply shape, so a renamed field shows up here.
    func testTheServersReplyDecidesTheWait() async {
        func hold(_ reply: [String: AnyJSON]) async -> IdentityReadingPass.Hold? {
            var pass = IdentityReadingPass()
            await pass.record(["a"], splitRefused: true) { IdentityReadingPass.reply(.object(reply), imageIDs: $0) }
            return pass.held["a"]
        }
        let named: AnyJSON = .array([.string("a")])
        let version = await hold(["status": "refused", "refusal": "source_changed_or_unqualified", "refused_image_ids": named])
        XCTAssertEqual(version, .aboutPhoto)
        let storage = await hold(["status": "refused", "refusal": "source_not_ready", "refusal_detail": "subject_privacy_storage_failed"])
        XCTAssertEqual(storage, .shortRetry)
        let waiting = await hold(["status": "refused", "refusal": "source_not_ready", "refused_image_ids": named,
                                  "refusal_detail": "subject_privacy_not_ready"])
        XCTAssertEqual(waiting, .shortRetry)
    }

    @MainActor
    func testATimedTurnTakesSmallSlicesAndStopsAtItsLimit() async {
        var queue = UploadQueueState(), slices: [Int] = []
        for n in 0..<50 { queue.enqueueIdentity(.init(assetID: "a\(n)", sha256: "h\(n)", userID: "u", methodVersion: "m")) }
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        func turn(secondsPerSlice: TimeInterval) async {
            slices = []
            _ = await IdentityFollowupTurn.run(limit: 20, timeLimit: 60, clock: { clock }, mayContinue: { true },
                next: { queue.identityBatch(userID: "u", methodVersion: "m", limit: $0, now: Date()) },
                read: { slice, _ in slices.append(slice.count); clock += secondsPerSlice; return (Set(slice.map(\.key)), [:], false) },
                finish: { done, _ in queue.finishIdentity(done) })
        }
        await turn(secondsPerSlice: 60)
        XCTAssertEqual(slices, [10])
        await turn(secondsPerSlice: 59)
        XCTAssertEqual(slices, [10, 10])
        XCTAssertEqual(queue.identityFollowups?.count, 20)
    }

    @MainActor
    func testTheTimeLimitStopsBetweenGroupsAndTheNextTurnStartsThere() async {
        var queue = UploadQueueState(), clock = Date(timeIntervalSince1970: 1_800_000_000), sent: [[String]] = []
        let tried = clock.addingTimeInterval(-3600)
        for n in 0..<12 { queue.enqueueIdentity(.init(assetID: "a\(n)", sha256: "h\(n)", userID: "u", methodVersion: "m",
                                                      lastAttemptAt: n < 6 ? tried : nil)) }
        func turn() async -> IdentityFollowupTurn.Outcome {
            sent = []
            return await IdentityFollowupTurn.run(limit: 200, timeLimit: 90, clock: { clock }, mayContinue: { true },
                next: { queue.identityBatch(userID: "u", methodVersion: "m", limit: $0, now: clock) },
                read: { slice, mayStart in
                    var pass = IdentityReadingPass()
                    let ids = slice.map(\.assetID)
                    let groups = stride(from: 0, to: ids.count, by: 3).map { n in
                        (anchor: ids[n], ids: Array(ids[n..<min(n + 3, ids.count)]))
                    }
                    await pass.send(groups, present: Set(ids), waiting: [], splitRefused: true, mayStart: mayStart, mayContinue: { true }) {
                        sent.append($0); clock += 50; return .retained
                    }
                    queue.putBackIdentity(slice.filter { pass.unreached.contains($0.assetID) })
                    return (Set(slice.filter { pass.retained.contains($0.assetID) }.map(\.key)), [:], pass.stopped)
                },
                finish: { done, _ in queue.finishIdentity(done) })
        }
        // The second group starts at 50 s and finishes at 100 s. The third never starts.
        let first = await turn()
        XCTAssertEqual(first, .init(taken: 10, finished: 6, seconds: 100, end: .time))
        XCTAssertEqual(sent.map(\.count), [3, 3])
        let left = queue.identityFollowups ?? []
        XCTAssertEqual(left.count, 6)
        XCTAssertTrue(left.allSatisfy { $0.lastAttemptAt == nil || $0.lastAttemptAt == tried }, "unreached photos keep their place")
        let second = await turn()
        XCTAssertEqual(second, .init(taken: 6, finished: 6, seconds: 100, end: .time))
        XCTAssertEqual(queue.identityFollowups?.count, 0)
    }
}
