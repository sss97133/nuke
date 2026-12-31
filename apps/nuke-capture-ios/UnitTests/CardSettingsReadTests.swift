import XCTest
@testable import NukeCapture

/// Each card settings table is asked for once per start, however many cards ask.
@MainActor
final class CardSettingsReadTests: XCTestCase {
    private struct Down: Error {}

    /// A table that counts its reads and answers when told to.
    private final class Table {
        var reads = 0
        var answer: Result<[Int], Error> = .success([1, 2])
        var clock = Date(timeIntervalSince1970: 0)
        @MainActor func read() -> CardSettingsRead<Int> {
            CardSettingsRead(now: { self.clock }) {
                self.reads += 1
                try await Task.sleep(for: .milliseconds(20))
                return try self.answer.get()
            }
        }
    }

    func testManyCardsShareOneRead() async {
        let t = Table(), read = t.read()
        let cards = (0..<40).map { _ in Task { await read.rows() } }
        for card in cards { let rows = await card.value; XCTAssertEqual(rows, [1, 2]) }
        let later = await read.rows()
        XCTAssertEqual(later, [1, 2])
        XCTAssertEqual(t.reads, 1)
    }

    func testAFailedReadIsNotAskedAgainForTenMinutes() async {
        let t = Table(), read = t.read()
        t.answer = .failure(Down())
        for _ in 0..<5 { let rows = await read.rows(); XCTAssertNil(rows) }
        XCTAssertEqual(t.reads, 1)
        t.answer = .success([3])
        t.clock += 599
        let held = await read.rows()
        XCTAssertNil(held)
        t.clock += 1
        let rows = await read.rows()
        XCTAssertEqual(rows, [3])
        XCTAssertEqual(t.reads, 2)
    }

    func testAnEmptyAnswerIsNotTheTable() async {
        let t = Table(), read = t.read()
        t.answer = .success([])
        let rows = await read.rows()
        XCTAssertNil(rows)
        XCTAssertNil(read.table)
    }

    func testACardThatLeavesDoesNotStopTheRead() async {
        let t = Table(), read = t.read()
        let gone = Task { await read.rows() }
        await Task.yield()
        gone.cancel()
        let rows = await read.rows()
        XCTAssertEqual(rows, [1, 2])
        XCTAssertEqual(t.reads, 1)
    }

    // The two tables that several parts of a card use

    private let steps = #"[{"step_key":"full","min_pt_per_mm":4.60,"max_density_rank":9,"compact_analysis":false,"proven_min_pt_per_mm":null},{"step_key":"thumb","min_pt_per_mm":0.00,"max_density_rank":2,"compact_analysis":true,"proven_min_pt_per_mm":2.86}]"#
    private let zones = #"[{"zone_key":"art","density_rank":1,"photo_fit":"fill"},{"zone_key":"specs","density_rank":6,"photo_fit":null}]"#

    func testOneReadOfEachTableServesEveryPart() throws {
        let s = try JSONDecoder().decode([CardDensityStepRow].self, from: Data(steps.utf8))
        let z = try JSONDecoder().decode([CardZoneDoctrineRow].self, from: Data(zones.utf8))
        let rules = try XCTUnwrap(CardDensity.rules(steps: s, zones: z))
        XCTAssertEqual(rules.steps.map(\.step_key), ["full", "thumb"])
        XCTAssertEqual(rules.ranks, ["art": 1, "specs": 6])
        XCTAssertEqual(CardArtFit.decode(z), .fill)
        XCTAssertEqual(ExploreBrowseFloor.floor(of: s.map(\.proven_min_pt_per_mm)), 2.86)
    }

    func testOneMissingTableKeepsTheBuiltInRules() throws {
        let s = try JSONDecoder().decode([CardDensityStepRow].self, from: Data(steps.utf8))
        XCTAssertNil(CardDensity.rules(steps: s, zones: nil))
        XCTAssertNil(CardDensity.rules(steps: nil, zones: []))
    }

    // The confirmed sites

    func testTheAccountsSitesAreReadOncePerStart() async {
        let once = OncePerAccount()
        var reads = 0
        let work: @MainActor () async -> Bool = {
            reads += 1
            try? await Task.sleep(for: .milliseconds(20))
            return true
        }
        let launch = Task { await once.run(account: "a", work) }
        let sync = Task { await once.run(account: "a", work) }
        await launch.value; await sync.value
        await once.run(account: "a", work)
        XCTAssertEqual(reads, 1)
        await once.run(account: "b", work)
        XCTAssertEqual(reads, 2)
    }

    func testAReadBeforeSignInOrAFailedOneIsDoneAgain() async {
        let once = OncePerAccount()
        var reads = 0, answers = true
        let work: @MainActor () async -> Bool = { reads += 1; return answers }
        await once.run(account: nil, work)
        await once.run(account: nil, work)
        XCTAssertEqual(reads, 2)
        answers = false
        await once.run(account: "a", work)
        answers = true
        await once.run(account: "a", work)
        await once.run(account: "a", work)
        XCTAssertEqual(reads, 4)
    }
}
