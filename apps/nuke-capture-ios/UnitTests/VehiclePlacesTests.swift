import XCTest
@testable import NukeCapture

/// What the car page says of a place, from the answer vehicle_place_states gives (PlaceFixtures).
final class VehiclePlacesTests: XCTestCase {
    private func decode(_ body: String) throws -> VehiclePlaces? { try JSONDecoder().decode(VehiclePlaces?.self, from: Data(body.utf8)) }
    private func places() throws -> [VehiclePlaces.Place] { try XCTUnwrap(try decode(PlaceFixtures.body)?.places) }

    func testAPairIsTheTwoPhotographsTheReaderChose() throws {
        let driver = try XCTUnwrap(try places().first)
        XCTAssertEqual(driver.title, "Rocker panel, driver side")
        XCTAssertEqual(driver.pair?.before.image_id.uuidString.lowercased(), PlaceFixtures.image(1))
        XCTAssertEqual(driver.pair?.after.image_id.uuidString.lowercased(), PlaceFixtures.image(2))
        XCTAssertEqual(driver.pair.map { [VehiclePlaces.words($0.before.state), VehiclePlaces.day($0.before.day), VehiclePlaces.words($0.after.state), VehiclePlaces.day($0.after.day)] },
                       ["Rust-through", "Jul 18, 2021", "Body panel replaced", "Jul 23, 2021"])
        XCTAssertEqual(driver.pairNote, "Part bought Apr 29, 2021")
        XCTAssertNil(driver.returned, "rust from before the new panel has not come back")
    }

    func testDamageSeenAgainAfterTheNewPartIsSaid() throws {
        XCTAssertEqual(try places()[1].pairNote, "Part bought Apr 29, 2021\nRust-through seen again May 3, 2024")
    }

    func testAPlaceWithoutANewPartSaysSo() throws {
        let floor = try places()[2]
        XCTAssertNil(floor.pair)
        XCTAssertEqual(floor.latest?.name, "Rust-through", "of two states on the last day, the one in more photographs")
        XCTAssertEqual(floor.lastSeen, ["Rust-through, last seen Jul 18, 2021", "Not seen replaced"])
    }

    func testANewPartWithoutAPairIsNotCalledMissing() throws {
        var driver = try places()[0]
        driver.pair = nil
        XCTAssertEqual(driver.lastSeen, ["Body panel replaced, Jul 23, 2021"])
    }

    func testTheTitleNeedsAPair() throws {
        let all = try places()
        XCTAssertEqual(VehicleBeforeAfterCard.title(all, picked: false), "Before and after")
        XCTAssertEqual(VehicleBeforeAfterCard.title([all[2]], picked: false), "Condition in photos")
        XCTAssertEqual(VehicleBeforeAfterCard.title([], picked: true), "Before and after")
    }

    func testACarTheViewerMayNotOpenOrWithoutPlacesShowsNothing() throws {
        XCTAssertNil(try decode("null"))
        XCTAssertNil(try decode("{}")?.places)
        XCTAssertEqual(try decode(#"{"places":[]}"#)?.places, [])
        // the answer before the pair was in it
        XCTAssertNil(try XCTUnwrap(try decode(#"{"places":[{"place_key":"interior.floor","place":"Floor","side":null,"system_key":"interior","replaced_on":null,"states":[]}]}"#)?.places?.first).pair)
    }
}
