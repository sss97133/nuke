import XCTest
@testable import NukeCapture

@MainActor
final class WorkDayReviewTests: XCTestCase {
    typealias Day = WorkDaySignEngine.WorkDay

    private final class Records {
        var account: String? = "A"
        var days: [Day] = [
            Day(id: "first", vehicleId: "car", sessionDate: "2026-10-28", durationMinutes: 45, vehicleLabel: "Blazer"),
            Day(id: "second", vehicleId: "car", sessionDate: "2026-10-27", durationMinutes: 25, vehicleLabel: "Blazer"),
            Day(id: "third", vehicleId: "truck", sessionDate: "2026-10-27", durationMinutes: 40, vehicleLabel: "K10")
        ]
        var calls: [[String]] = []
        var one: [String] = []
        var failReads = false
        var reading: (() -> Void)?
        var reply: (([String]) throws -> Int)?
    }

    private func local() -> UserDefaults {
        let suite = "WorkDayReviewTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    private func engine(_ data: Records, _ preferences: UserDefaults? = nil) -> WorkDaySignEngine {
        WorkDaySignEngine(defaults: preferences ?? local(), account: { data.account }, read: { _ in
            data.reading?()
            if data.failReads { throw URLError(.notConnectedToInternet) }
            return data.days
        }, confirmOne: { id in
            data.one.append(id)
            return false
        }, confirmBatch: { ids in
            data.calls.append(ids)
            if let reply = data.reply { return try reply(ids) }
            return ids.count
        })
    }

    func testSkipSurvivesReopeningAndOmissionUntilExplicitlyRestoredForSameAccount() async throws {
        let data = Records()
        let defaults = local()
        let initial = engine(data, defaults)
        await initial.load()
        let day = data.days[0]
        initial.skip(day)
        XCTAssertEqual(initial.batch()?.rows.map(\.id), ["second", "third"])
        XCTAssertEqual(initial.batch(vehicleId: "car")?.rows.map(\.id), ["second"])
        let omitted = data.days.removeFirst()
        await initial.load()
        data.days.insert(omitted, at: 0)
        let reopened = engine(data, defaults)
        await reopened.load()
        XCTAssertEqual(reopened.skipped, [day])
        data.account = "B"
        await reopened.load()
        XCTAssertTrue(reopened.skipped.isEmpty)
        data.account = "A"
        await reopened.load()
        XCTAssertEqual(reopened.skipped, [day])
        reopened.restore(day)
        XCTAssertEqual(reopened.batch()?.rows, data.days)
        XCTAssertTrue(data.calls.isEmpty)
        XCTAssertTrue(data.one.isEmpty)
    }

    func testEmptyAndUnreviewedAndWrongCarSelectionsCannotWrite() async throws {
        let data = Records()
        let reader = engine(data)
        await reader.load()
        let car = try XCTUnwrap(reader.batch(vehicleId: "car"))
        await reader.signBatch(car, selected: [])
        await reader.signBatch(car, selected: ["missing"])
        await reader.signBatch(car, selected: ["first", "third"])
        XCTAssertTrue(data.calls.isEmpty)
        await reader.signBatch(car, selected: ["second"])
        XCTAssertEqual(data.calls, [["second"]])
        XCTAssertEqual(reader.pending.map(\.id), ["first", "third"])
    }

    func testSkipInAnotherWindowInvalidatesAnOlderBatchAndSingleAttempt() async throws {
        let data = Records()
        let defaults = local()
        let a = engine(data, defaults)
        let b = engine(data, defaults)
        await a.load()
        await b.load()
        let old = try XCTUnwrap(a.batch())
        b.skip(data.days[0])
        await a.signBatch(old, selected: ["first", "second"])
        let ok = await a.sign(data.days[0])
        XCTAssertFalse(ok)
        XCTAssertTrue(data.calls.isEmpty)
        XCTAssertTrue(data.one.isEmpty)
        XCTAssertEqual(a.skipped.map(\.id), ["first"])
    }

    func testChangingVehicleDateMinutesOrMembershipRequiresANewReview() async throws {
        for change in 0...3 {
            let data = Records()
            let reader = engine(data)
            await reader.load()
            let original = try XCTUnwrap(reader.batch())
            let day = data.days[0]
            data.days[0] = Day(id: day.id, vehicleId: change == 0 ? "other" : day.vehicleId,
                               sessionDate: change == 1 ? "2026-10-20" : day.sessionDate,
                               durationMinutes: change == 2 ? 60 : day.durationMinutes, vehicleLabel: day.vehicleLabel)
            if change == 3 { data.days.removeLast() }
            await reader.signBatch(original, selected: ["first"])
            XCTAssertTrue(data.calls.isEmpty)
            XCTAssertTrue(reader.note?.contains("changed") == true)
        }
    }

    func testAccountChangeDuringRecheckDiscardsDataAndSendsNothing() async throws {
        let data = Records()
        let reader = engine(data)
        await reader.load()
        let original = try XCTUnwrap(reader.batch())
        data.reading = { data.account = "B" }
        defer { data.reading = nil }
        await reader.signBatch(original, selected: ["second"])
        XCTAssertTrue(reader.days.isEmpty)
        XCTAssertNil(reader.batch())
        XCTAssertTrue(data.calls.isEmpty)
    }

    func testCountOnlyPartialRefreshesTheRealRemainingIDsBeforeRetry() async throws {
        let data = Records()
        let reader = engine(data)
        await reader.load()
        reader.skip(data.days[1])
        let target = try XCTUnwrap(reader.batch())
        data.reply = { _ in
            data.days.removeLast() // the *last* one succeeded
            return 1
        }
        await reader.signBatch(target, selected: ["first", "third"])
        data.reply = nil
        XCTAssertEqual(reader.pending.map(\.id), ["first"])
        XCTAssertEqual(reader.skipped.map(\.id), ["second"])
        XCTAssertTrue(reader.note?.contains("1 of 2") == true)
        await reader.signBatch(target, selected: ["first", "third"])
        XCTAssertEqual(data.calls.count, 1)
        let retry = try XCTUnwrap(reader.batch())
        await reader.signBatch(retry, selected: ["first"])
        XCTAssertEqual(data.calls, [["first", "third"], ["first"]])
        XCTAssertTrue(reader.pending.isEmpty)
        XCTAssertEqual(reader.skipped.map(\.id), ["second"])
    }

    func testPartialFollowupFailureDoesNotDropRowsOrAllowAnotherCommitFromStalePage() async throws {
        let data = Records()
        let reader = engine(data)
        await reader.load()
        let batch = try XCTUnwrap(reader.batch())
        data.reply = { _ in data.failReads = true; return 0 }
        await reader.signBatch(batch, selected: ["first"])
        data.reply = nil
        XCTAssertNotNil(reader.loadError)
        XCTAssertEqual(reader.pending, data.days)
        XCTAssertNil(reader.batch())
        await reader.signBatch(batch, selected: ["first"])
        XCTAssertEqual(data.calls.count, 1)
        data.failReads = false
        await reader.load()
        XCTAssertNotNil(reader.batch())
    }

    func testRefusedSingleAndFailedBulkRetainTheDays() async throws {
        let data = Records()
        let reader = engine(data)
        await reader.load()
        let ok = await reader.sign(data.days[0])
        XCTAssertFalse(ok)
        XCTAssertEqual(data.one, ["first"])
        let batch = try XCTUnwrap(reader.batch())
        data.reply = { _ in throw URLError(.timedOut) }
        await reader.signBatch(batch, selected: ["first", "third"])
        XCTAssertEqual(reader.pending, data.days)
        XCTAssertNotNil(reader.note)
        XCTAssertFalse(reader.isSigning)
    }
}
