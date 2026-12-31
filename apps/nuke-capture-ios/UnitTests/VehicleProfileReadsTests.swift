import XCTest
@testable import NukeCapture

@MainActor
final class VehicleProfileReadsTests: XCTestCase {
    private final class World {
        var now = Date(timeIntervalSince1970: 0)
        var viewer: String? = "one"
        var asked: [String] = []
        var answer: (String) async throws -> ProfileRead? = { _ in nil }
    }

    private func document(_ stamp: String) throws -> ProfileRead {
        try JSONDecoder().decode(ProfileRead.self,
            from: Data(#"{"vehicle_id":"car","viewer":"anon","read_at":"\#(stamp)","sections":[]}"#.utf8))
    }

    private func reads(_ w: World, limit: Int = 40) -> VehicleProfileReads {
        VehicleProfileReads(ttl: 600, limit: limit, now: { w.now }, viewer: { w.viewer }) { id in
            w.asked.append(id)
            return try await w.answer(id)
        }
    }

    func testTheCardsDocumentIsHeldAndAFreshReadReplacesIt() async throws {
        let w = World(), r = reads(w), first = try document("first"), second = try document("second")
        XCTAssertNil(r.held("car"))
        w.answer = { _ in first }
        _ = try await r.read("CAR")
        XCTAssertEqual(r.held("car")?.read_at, "first")
        w.answer = { _ in second }
        let fresh = try await r.read("car")
        XCTAssertEqual(fresh?.read_at, "second")
        XCTAssertEqual(r.held("car")?.read_at, "second")
        XCTAssertEqual(w.asked.count, 2, "the screen always asks again")
    }

    func testAnotherViewerNeverSeesTheHeldDocument() async throws {
        let w = World(), r = reads(w), doc = try document("first")
        w.answer = { _ in doc }
        _ = try await r.read("car")
        w.viewer = nil
        XCTAssertNil(r.held("car"))
        w.viewer = "two"
        XCTAssertNil(r.held("car"))
    }

    func testAnAnswerThatArrivesAfterTheViewerChangedIsDropped() async throws {
        let w = World(), r = reads(w), doc = try document("first")
        w.answer = { _ in w.viewer = "two"; return doc }
        do { _ = try await r.read("car"); XCTFail("one viewer's document must not reach another") } catch {}
        XCTAssertNil(r.held("car"))
        w.viewer = "one"
        XCTAssertNil(r.held("car"))
    }

    func testItExpires() async throws {
        let w = World(), r = reads(w), doc = try document("first")
        w.answer = { _ in doc }
        _ = try await r.read("car")
        w.now += 599
        XCTAssertNotNil(r.held("car"))
        w.now += 1
        XCTAssertNil(r.held("car"))
    }

    func testAFailureKeepsTheHeldDocumentAndNothingDropsIt() async throws {
        let w = World(), r = reads(w), doc = try document("first")
        w.answer = { _ in doc }
        _ = try await r.read("car")
        w.answer = { _ in throw URLError(.timedOut) }
        do { _ = try await r.read("car"); XCTFail("the failure must reach the screen") } catch {}
        XCTAssertNotNil(r.held("car"))
        w.answer = { _ in nil }
        _ = try await r.read("car")
        XCTAssertNil(r.held("car"), "a car this viewer may no longer see is not drawn from memory")
    }

    func testTwoAsksAtOnceMakeOneRequestAndAFailedOneCanBeRetried() async throws {
        let w = World(), r = reads(w), doc = try document("first")
        w.answer = { _ in try await Task.sleep(for: .milliseconds(30)); return doc }
        async let a = r.read("car")
        async let b = r.read("car")
        _ = try await (a, b)
        XCTAssertEqual(w.asked.count, 1)
        w.answer = { _ in throw URLError(.timedOut) }
        _ = try? await r.read("car")
        _ = try? await r.read("car")
        XCTAssertEqual(w.asked.count, 3)
    }

    func testTheOldestIsDroppedFirst() async throws {
        let w = World(), r = reads(w, limit: 2), doc = try document("first")
        w.answer = { _ in doc }
        for id in ["a", "b", "c"] { w.now += 1; _ = try await r.read(id) }
        XCTAssertNil(r.held("a"))
        XCTAssertNotNil(r.held("b"))
        XCTAssertNotNil(r.held("c"))
    }

    func testAHeldHeaderOpensTheLowerSectionsAtOnceAndTheFreshReadDoesNotCloseThem() async {
        let gate = VehicleLowerGate()
        gate.begin("car")
        await gate.run("car") {}
        XCTAssertTrue(gate.isOpen("car"))
        await gate.run("car") { XCTAssertTrue(gate.isOpen("car")) }
        XCTAssertTrue(gate.isOpen("car"))
    }
}
