// MarbleTests.swift: the marble's light, its weight, and which bids may move it.

import XCTest
@testable import NukeCapture

final class MarbleTests: XCTestCase {
    private let room = CGRect(x: 46, y: 46, width: 310, height: 700)
    private func run(_ body: inout MarbleBody, _ seconds: Double) -> Double {
        var hit = 0.0
        for _ in 0..<Int(seconds * 60) { hit = max(hit, body.step(1 / 60, room: room)) }
        return hit
    }

    func testThrownItBouncesAndRestsInsideTheRoom() {
        var body = MarbleBody(); body.place = CGPoint(x: 200, y: 300); body.velocity = CGVector(dx: 2500, dy: 300)
        XCTAssertGreaterThan(run(&body, 5), 0.3)
        XCTAssertTrue(room.insetBy(dx: -0.01, dy: -0.01).contains(body.place)); XCTAssertTrue(body.resting)
    }

    func testSqueezedItSpringsBackRound() {
        var body = MarbleBody(); body.place = CGPoint(x: 200, y: 300); body.pinch(1.6, along: 0.3)
        XCTAssertGreaterThan(body.stretch, 0.2); _ = run(&body, 3); XCTAssertEqual(body.stretch, 0)
    }

    func testItSpringsHomeAndOpensToItsSizeWithoutOvershootingTheScreen() {
        var body = MarbleBody(); body.place = CGPoint(x: 340, y: 90); body.widen(to: 34); body.spanGoal = 385; body.home = CGPoint(x: 196, y: 560)
        var widest = 0.0
        for _ in 0..<180 { _ = body.step(1 / 60, room: room); widest = max(widest, body.span) }
        XCTAssertEqual(body.place, CGPoint(x: 196, y: 560)); XCTAssertEqual(body.span, 385); XCTAssertTrue(body.resting); XCTAssertLessThan(widest, 400)
    }

    @MainActor func testWhatItAsksIsReadFromTheRowsAndMailIsNeverOfferedUnasked() throws {
        let mine = try JSONDecoder().decode(OrbMine.self, from: Data(#"{"abilities":[{"key":"email","kind":"outward","label":"Send an email","symbol":"envelope","rule":"ask"},{"key":"go","kind":"show","label":"Move","symbol":"car","rule":"do"}],"acts":[{"id":"a","ability":"email","by":"agent","chat":"c","car":null,"car_name":null,"args":{"to":"a@example.com","subject":"The 911 & its plate","body":"1 + 1"},"state":"asked","at":"2027-01-01T12:00:00Z","undo":false},{"id":"b","ability":"save_car","by":"hand","chat":null,"car":"x","car_name":"1972 Ford Bronco","args":{"on":true},"state":"done","at":"2027-01-01T12:00:00Z","undo":true}]}"#.utf8))
        XCTAssertEqual(mine.abilities[0].rules, ["ask", "never"]); XCTAssertEqual(mine.abilities[1].rules, ["do", "ask", "never"])
        XCTAssertEqual(mine.acts[0].line, "Email to a@example.com: The 911 & its plate"); XCTAssertEqual(mine.acts[1].line, "Saved 1972 Ford Bronco")
        XCTAssertEqual(OrbLetter.link(mine.acts[0])?.absoluteString, "mailto:a@example.com?subject=The%20911%20%26%20its%20plate&body=1%20%2B%201")
    }

    func testTheFirstQuestionNamesEveryArgumentTheServerLooksFor() throws {
        let ask = ChatWire.Ask(p_chat: nil, p_turn: "t", p_words: "broncos", p_screen: Orb.Screen(place: "Market", car: nil, can: ["go"]))
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(ask)) as? [String: Any])
        XCTAssertEqual(Set(sent.keys), ["p_chat", "p_turn", "p_words", "p_screen"]); XCTAssertTrue(sent["p_chat"] is NSNull)
    }

    func testABiggerJumpMovesTheLightMoreAndOnlyAHotBidHeatsIt() {
        func reach(_ size: Double, hot: Bool = false) -> (Double, Double) {
            var s = MarbleString(), far = 0.0, heat = 0.0
            s.pluck(size, hot: hot)
            for _ in 0..<60 { s.step(1 / 60); far = max(far, abs(s.place[0])); heat = max(heat, s.heat) }
            return (far, heat)
        }
        XCTAssertGreaterThan(reach(0.3).0, reach(0.01).0)
        XCTAssertEqual(reach(0.3).1, MarbleString.restHeat, accuracy: 0.001); XCTAssertGreaterThan(reach(0.3, hot: true).1, 0.5)
    }

    func testTheLightStaysInsideTheGlassAndComesToRest() {
        var s = MarbleString(); for _ in 0..<40 { s.pluck(1, hot: true); s.step(1 / 60) }
        XCTAssertLessThan(s.waves(leanX: 0).map(abs).max() ?? 1, 0.56); XCTAssertLessThanOrEqual(s.heat, 1.12)
        for _ in 0..<(60 * 40) { s.step(1 / 60) }
        XCTAssertLessThan(abs(s.place[0]), 0.01); XCTAssertEqual(s.heat, MarbleString.restHeat, accuracy: 0.01)
    }

    private let now = ISO8601DateFormatter().date(from: "2026-12-31T23:00:00Z")!
    private func row(_ id: String, _ amount: Double, ago: Double, kind: String = "bid", car: String = "v", placed: Double? = nil, left: Double? = nil) -> MarbleBidLedger.Row {
        let f = ISO8601DateFormatter(), at = now.addingTimeInterval(-ago)
        return .init(id: id, vehicle_id: car, amount: amount, currency: "USD", event_kind: kind, bid_at: f.string(from: at),
                     latest_bid_at: placed.map { f.string(from: now.addingTimeInterval(-$0)) }, end_at: left.map { f.string(from: at.addingTimeInterval($0)) })
    }

    func testEachBidArrivesOnceWithItsJump() {
        var ledger = MarbleBidLedger(); let rows = [row("b", 11000, ago: 10), row("a", 10000, ago: 60)]
        let bids = ledger.take(rows, now: now)
        XCTAssertEqual(bids.map(\.amount), [10000, 11000]); XCTAssertEqual(bids[1].jump, 0.1, accuracy: 0.0001)
        XCTAssertTrue(ledger.take(rows, now: now).isEmpty)
    }

    func testOnlyABidInTheLastTwoMinutesIsHot() {
        var ledger = MarbleBidLedger()
        XCTAssertEqual(ledger.take([row("a", 5, ago: 30, car: "a", left: 90), row("b", 5, ago: 20, car: "b", left: 600)], now: now).map(\.hot), [true, false])
    }

    func testALookAtAListingIsABidOnlyWhenItsPriceRose() {
        var ledger = MarbleBidLedger()
        XCTAssertTrue(ledger.take([row("1", 1925, ago: 50, kind: "bid_snapshot", left: 30)], now: now).isEmpty)
        XCTAssertEqual(ledger.take([row("2", 2000, ago: 20, kind: "bid_snapshot", left: 30)], now: now).map(\.hot), [false])
        XCTAssertTrue(ledger.take([row("3", 500, ago: 20, kind: "bid_snapshot", car: "p", placed: 9000)], now: now).isEmpty)
        XCTAssertTrue(ledger.take([row("4", 900, ago: 5, kind: "price_snapshot", car: "q")], now: now).isEmpty)
    }
}
