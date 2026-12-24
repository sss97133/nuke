import XCTest
@testable import NukeCapture

/// The garage's saved day squares: what a good read returned comes back unchanged, for that account only.
final class SavedSquaresTests: XCTestCase {
    private var store = SavedSquares()

    override func setUp() {
        store.file = FileManager.default.temporaryDirectory.appending(path: "squares-\(UUID().uuidString).json")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: store.file) }

    private func car(_ n: Int, days: Int) -> GarageTimeline {
        GarageTimeline(vehicle_id: "car-\(n)", first_day: "2026-01-01", last_day: "2026-12-24", active_days: days,
                       photos: 9, work_days: 2, events: 3, documents: 1,
                       days: (0..<days).map { GarageTimelineDay(day: String(format: "2026-%02d-%02d", $0 / 28 % 12 + 1, $0 % 28 + 1),
                                                                photos: $0, work: 1, events: 2, documents: 3) })
    }

    func testAGoodReadComesBackUnchanged() {
        let map = Dictionary(uniqueKeysWithValues: (0..<128).map { ("car-\($0)", car($0, days: 40)) })
        store.write(map, userId: "Account-A")
        XCTAssertEqual(store.read(userId: "account-a"), map)
    }

    func testAnotherAccountGetsNothing() {
        store.write(["car-1": car(1, days: 3)], userId: "account-a")
        XCTAssertNil(store.read(userId: "account-b"))
    }

    func testAReadReplacesTheWholeCopy() {
        store.write(["car-1": car(1, days: 3), "car-2": car(2, days: 3)], userId: "account-a")
        store.write(["car-2": car(2, days: 1)], userId: "account-a")
        XCTAssertEqual(store.read(userId: "account-a"), ["car-2": car(2, days: 1)])
    }

    func testNothingSavedAndABrokenFileAreNothing() throws {
        XCTAssertNil(store.read(userId: "account-a"))
        try Data("{\"user\":\"account-a\",\"rows\":".utf8).write(to: store.file)
        XCTAssertNil(store.read(userId: "account-a"))
    }

    /// The copy is read on the main actor as the garage opens.
    func testReadingAFullGarageIsQuick() {
        store.write(Dictionary(uniqueKeysWithValues: (0..<128).map { ("car-\($0)", car($0, days: 40)) }), userId: "a")
        let clock = ContinuousClock()
        let took = clock.measure { XCTAssertNotNil(store.read(userId: "a")) }
        print("SavedSquares read of 128 cars, 5,120 days: \(took)")
        XCTAssertLessThan(took, .milliseconds(500))
    }
}
