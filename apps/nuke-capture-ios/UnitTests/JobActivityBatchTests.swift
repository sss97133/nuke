import Supabase
import XCTest
@testable import NukeCapture

/// The garage feed reads its jobs' activity in one request, and one by one only while the server has no batch reader.
final class JobActivityBatchTests: XCTestCase {
    private actor Calls {
        var batches: [[String]] = []
        var singles: [String] = []
        func batch(_ ids: [String]) { batches.append(ids) }
        func single(_ id: String) { singles.append(id) }
    }

    private let calls = Calls()
    private let jobs = (0..<25).map { String(format: "AAAAAAAA-0000-4000-8000-%012d", $0) }

    private static let event = #"{"kind":"offer","ref_id":"r","at":"2026-12-20T10:00:00+00:00","recorded_at":"2026-12-20T10:00:00+00:00","basis":"authenticated_sign","role":"provider","title":"Tool offered","media":null}"#

    private static func batch(_ ids: [String], refused: Set<String> = []) throws -> JobActivityBatch {
        let orders = ids.map { id in
            refused.contains(id)
                ? #"{"work_order_id":"\#(id.lowercased())","available":false,"events":null}"#
                : #"{"work_order_id":"\#(id.lowercased())","available":true,"events":[\#(event)]}"#
        }
        let json = #"{"as_of":"2026-12-24T00:00:00+00:00","since":null,"orders":[\#(orders.joined(separator: ","))]}"#
        return try JSONDecoder().decode(JobActivityBatch.self, from: Data(json.utf8))
    }

    private static func activity() throws -> JobActivity {
        let json = #"{"events":[\#(event)],"live":{"events_total":1,"version":"v","phase":"booking","poll_after_seconds":30},"viewer":{"party":true}}"#
        return try JSONDecoder().decode(JobActivity.self, from: Data(json.utf8))
    }

    private func read(_ ids: [String], batch: JobLoad<JobActivityBatch>, single: JobLoad<JobActivity>) async -> [(String, [JobActivity.Event])]? {
        let calls = calls
        return await GarageActivityReader.jobReads(
            ids, id: { $0 },
            batch: { await calls.batch($0); return batch },
            single: { await calls.single($0); return single })
    }

    func testEveryListedJobIsReadInOneRequest() async throws {
        let got = await read(jobs, batch: .loaded(try Self.batch(jobs)), single: .loaded(try Self.activity()))
        XCTAssertEqual(got?.map(\.0), jobs)
        XCTAssertEqual(got?.map(\.1.count), Array(repeating: 1, count: 25))
        let (batches, singles) = await (calls.batches, calls.singles)
        XCTAssertEqual(batches, [jobs])
        XCTAssertEqual(singles, [])
    }

    func testAServerWithoutTheBatchReaderGetsTheFirstTenSingleReads() async throws {
        let missing = JobReaders.refusal(ActivityReaders.batchName, PostgrestError(code: "PGRST202", message: "Could not find the function"), signedIn: true)
        XCTAssertEqual(missing.kind, .readerPending)
        let got = await read(jobs, batch: .refused(missing), single: .loaded(try Self.activity()))
        XCTAssertEqual(got.map { Set($0.map(\.0)) }, Set(jobs.prefix(10)))
        XCTAssertEqual(got?.first?.1, try Self.activity().events)
        let (batches, singles) = await (calls.batches, calls.singles)
        XCTAssertEqual(batches.count, 1)
        XCTAssertEqual(singles.sorted(), Array(jobs.prefix(10)))
    }

    func testAnyOtherFailureIsAFailedReadNotTenMoreRequests() async throws {
        let failed = JobRefusal(reader: ActivityReaders.batchName, kind: .failed, title: "", detail: "")
        let got = await read(jobs, batch: .refused(failed), single: .loaded(try Self.activity()))
        XCTAssertNil(got)
        let singles = await calls.singles
        XCTAssertEqual(singles, [])
    }

    func testARefusedOrAbsentJobMakesTheReadIncomplete() async throws {
        let single = JobLoad.loaded(try Self.activity())
        let refused = await read(jobs, batch: .loaded(try Self.batch(jobs, refused: [jobs[3]])), single: single)
        XCTAssertNil(refused)
        let absent = await read(jobs, batch: .loaded(try Self.batch(Array(jobs.dropLast()))), single: single)
        XCTAssertNil(absent)
    }

    func testNoJobsSendNothing() async throws {
        let got = await read([], batch: .loaded(try Self.batch([])), single: .loaded(try Self.activity()))
        XCTAssertEqual(got?.count, 0)
        let batches = await calls.batches
        XCTAssertEqual(batches, [])
    }

    func testAnAnswerWithoutOrdersIsNotAnEmptyOne() {
        XCTAssertThrowsError(try JSONDecoder().decode(JobActivityBatch.self, from: Data(#"{"as_of":"x"}"#.utf8)))
    }
}
