import XCTest
@testable import NukeCapture

final class CardFoilTests: XCTestCase {
    /// A vehicle_card_foil row as PostgREST returns it.
    private func row(tier: String = "uncommon", produced: Int? = 48867, basis: String? = "model_year") -> CardFoilRecipe {
        let p = produced.map(String.init) ?? "null"
        let b = basis.map { "\"\($0)\"" } ?? "null"
        return try! JSONDecoder().decode(CardFoilRecipe.self, from: Data("""
        {"vehicle_id":"907b8ac9-b2d4-45a3-91c6-449d98f107ce","set_key":"wave","set_name":"Wave","pattern":8,
         "set_rule":"r","set_url":"https://en.wikipedia.org/wiki/Muscle_car","ink":"#1F4E9C",
         "ink_name":"Racing blue on white","ink_basis":"country","ink_rule":"r","ink_url":null,
         "cut_deg":231,"cut_x":0.184,"cut_y":0.5,"parallel_key":"refractor","parallel_name":"Refractor",
         "sat":1,"ink_amount":0.15,"gold":0,"strength":0.75,"produced":\(p),"tier":"\(tier)","basis":\(b),
         "production_url":"https://en.wikipedia.org/wiki/Plymouth_Barracuda"}
        """.utf8))
    }

    func testDecodesTheReaderRow() {
        let r = row()
        XCTAssertEqual(r.pattern, 8)
        XCTAssertEqual(r.label, "Wave · Racing blue on white · Refractor")
        XCTAssertEqual(r.builtText, "48,867 built")
        XCTAssertEqual(r.tierLabel, "Uncommon")
    }

    func testUnratedCarStillWearsItsSetButShowsNoCount() {
        let r = row(tier: "unrated", produced: nil, basis: nil)
        XCTAssertNil(r.builtText)
        XCTAssertEqual(r.tierLabel, "Unrated")
        XCTAssertEqual(r.pattern, 8)
    }

    func testTrimRunSaysSo() {
        XCTAssertEqual(row(produced: 4475, basis: "trim").builtText, "4,475 built (trim)")
    }

    func testInkHexParses() {
        let c = CardFoilRecipe.rgb("#D40000")
        XCTAssertEqual(c.x, 212.0 / 255, accuracy: 1e-6)
        XCTAssertEqual(c.y, 0, accuracy: 1e-6)
        XCTAssertEqual(CardFoilRecipe.rgb("nope"), SIMD3(0.75, 0.78, 0.8))
    }

    func testParallelOverrideKeepsTheCarsCutAndSet() throws {
        let gold = try JSONDecoder().decode(CardFoilParallel.self, from: Data("""
        {"tier":"grail","key":"superfractor","name":"Superfractor","pattern":4,"sat":1,"ink_amount":0.2,"gold":0.75,
         "strength":1,"rule":"Under 100 built"}
        """.utf8))
        let r = row().with(parallel: gold)
        XCTAssertEqual(r.pattern, 4)
        XCTAssertEqual(r.parallelName, "Superfractor")
        XCTAssertEqual(r.cutDeg, 231)
        XCTAssertEqual(r.setName, "Wave")
    }

    func testStarlightGrowsTowardTheCloseAndEndsAtTheHammer() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(CardFoilLive.strength(endsAt: now.addingTimeInterval(5 * 86400), now: now) ?? 0, 0.4, accuracy: 1e-9)
        XCTAssertEqual(CardFoilLive.strength(endsAt: now.addingTimeInterval(1), now: now) ?? 0, 1, accuracy: 1e-4)
        XCTAssertNil(CardFoilLive.strength(endsAt: now, now: now))
        XCTAssertNil(CardFoilLive.strength(endsAt: nil, now: now))
    }

    // MARK: The light's motion budget

    func testMotionRunsOnlyWhileActiveCoolAndNotInLowPower() {
        XCTAssertTrue(FoilLight.mayRun(appPaused: false, lowPower: false, thermal: .nominal))
        XCTAssertTrue(FoilLight.mayRun(appPaused: false, lowPower: false, thermal: .fair))
        XCTAssertFalse(FoilLight.mayRun(appPaused: true, lowPower: false, thermal: .nominal))
        XCTAssertFalse(FoilLight.mayRun(appPaused: false, lowPower: true, thermal: .nominal))
        XCTAssertFalse(FoilLight.mayRun(appPaused: false, lowPower: false, thermal: .serious))
        XCTAssertFalse(FoilLight.mayRun(appPaused: false, lowPower: false, thermal: .critical))
    }

    func testCardsNeverReadFasterThan30HzAndSlowDownWhenWarm() {
        XCTAssertLessThanOrEqual(1 / FoilLight.interval(cards: true, thermal: .nominal), 30.0001)
        XCTAssertEqual(FoilLight.interval(cards: true, thermal: .fair), FoilLight.warmCardInterval)
        XCTAssertGreaterThan(FoilLight.interval(cards: true, thermal: .fair), FoilLight.interval(cards: true, thermal: .nominal))
        XCTAssertEqual(FoilLight.interval(cards: false, thermal: .nominal), FoilLight.tiltInterval)
    }

    func testAPhoneHeldStillPublishesNoNewLight() {
        let at = CGPoint(x: -0.35, y: -0.5)
        // Hand tremor and sensor noise (a few hundredths of a degree) stay inside the deadband.
        XCTAssertFalse(FoilLight.shouldPublish(from: at, to: CGPoint(x: at.x + 0.006, y: at.y - 0.006)))
        XCTAssertTrue(FoilLight.shouldPublish(from: at, to: CGPoint(x: at.x + 0.02, y: at.y)))
        XCTAssertTrue(FoilLight.shouldPublish(from: at, to: CGPoint(x: at.x + 0.011, y: at.y + 0.011)))
    }
}
