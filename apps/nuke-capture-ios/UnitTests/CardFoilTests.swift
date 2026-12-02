import XCTest
@testable import NukeCapture

/// The foil ladder: which finish a card wears and what earns it (CardFoil.swift, vehicle_card_scarcity).
final class CardFoilTests: XCTestCase {
    private func row(_ tier: String, _ n: Int = 500) -> CardScarcity {
        try! JSONDecoder().decode(CardScarcity.self, from: Data("""
        {"vehicle_id":"907b8ac9-b2d4-45a3-91c6-449d98f107ce","produced":\(n),"tier":"\(tier)","basis":"model_year",
         "production_row_id":"907b8ac9-b2d4-45a3-91c6-449d98f107ce","source_url":"https://example.org/production"}
        """.utf8))
    }

    func testScarcityTiersMapToTheLadder() {
        XCTAssertEqual(CardFinish.scarcity(row("uncommon")), .refractor)
        XCTAssertEqual(CardFinish.scarcity(row("rare")), .crackedIce)
        XCTAssertEqual(CardFinish.scarcity(row("ultra")), .etchedGold)
        XCTAssertEqual(CardFinish.scarcity(row("grail")), .superfractor)
        XCTAssertEqual(CardFinish.scarcity(row("one_off")), .superfractor)
    }

    func testCommonAndUnratedCarsStayPlain() {
        XCTAssertNil(CardFinish.scarcity(row("common")))
        XCTAssertNil(CardFinish.scarcity(nil))
        XCTAssertNil(CardFinish.card(isLive: false, endsAt: nil, scarcity: nil))
    }

    func testLiveLotWearsStarlightUntilTheHammerThenItsRung() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let open = CardFinish.card(isLive: true, endsAt: now.addingTimeInterval(3600), scarcity: row("ultra"), now: now)
        if case .starlight = open {} else { XCTFail("an open lot wears starlight, got \(String(describing: open))") }
        XCTAssertEqual(CardFinish.card(isLive: true, endsAt: now.addingTimeInterval(-60), scarcity: row("ultra"), now: now), .etchedGold)
        XCTAssertEqual(CardFinish.card(isLive: false, endsAt: nil, scarcity: row("rare")), .crackedIce)
    }

    func testStarlightGrowsTowardTheClose() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        XCTAssertEqual(CardFinish.live(endsAt: now.addingTimeInterval(5 * 86400), now: now)?.strength ?? 0, 0.4, accuracy: 1e-9)
        XCTAssertEqual(CardFinish.live(endsAt: now.addingTimeInterval(1), now: now)?.strength ?? 0, 1, accuracy: 1e-4)
        XCTAssertNil(CardFinish.live(endsAt: now, now: now))
    }

    func testBuiltTextCitesTheRun() {
        XCTAssertEqual(row("rare", 4475).builtText, "4,475 built")
        XCTAssertEqual(row("rare", 4475).tierLabel, "Rare")
    }
}
