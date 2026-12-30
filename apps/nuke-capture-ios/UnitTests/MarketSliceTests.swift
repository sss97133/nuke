import XCTest
@testable import NukeCapture

/// The Sold page's numbers: every cut of an answer is the same sales as its total, and the page never shows one choice
/// under the name of another.
final class MarketSliceTests: XCTestCase {
    private func slice(_ range: MarketRange, _ path: [String] = []) throws -> MarketSlice {
        let data = try JSONSerialization.data(withJSONObject: MarketSliceFixtures.slice(range.rawValue, path))
        return try MarketSlice.parse(data, range: range, path: path.map { MarketStep(key: $0, name: $0) })
    }

    private func same(_ a: MarketSlice.Sum, _ b: MarketSlice.Sum, _ note: String, line: UInt = #line) {
        XCTAssertEqual(a.cars, b.cars, note, line: line)
        XCTAssertEqual(a.dollars, b.dollars, accuracy: 0.5, note, line: line)
    }

    private func add(_ sums: [MarketSlice.Sum]) -> MarketSlice.Sum { sums.reduce(into: .init()) { $0 += $1 } }

    func testTheTotalTheBarsAndTheBoxesAreTheSameSalesInEveryPeriodAndEveryBox() throws {
        for range in MarketRange.allCases {
            for path in [[], ["Porsche"], ["Porsche", "911"], ["Porsche", "911", "911 GT3"], ["Ford"]] {
                let answer = try slice(range, path), note = range.label + " " + path.joined(separator: " ")
                XCTAssertGreaterThan(answer.total.cars, 0, note)
                same(add(answer.bars.map(\.sum)), answer.total, note)
                same(add(answer.boxes(nil).map(\.sum)), answer.total, note)
                for bar in answer.bars.indices { same(add(answer.boxes(bar).map(\.sum)), answer.sum(bar), note + " bar \(bar)") }
            }
        }
        // The periods are different sales, not one set in different colours.
        XCTAssertEqual(Set(try MarketRange.allCases.map { try slice($0).total.cars }).count, MarketRange.allCases.count)
        XCTAssertFalse(try slice(.w1).boxes(nil).contains { $0.key == "Packard" })
        XCTAssertTrue(try slice(.all).boxes(nil).contains { $0.key == "Packard" })
    }

    func testABoxOpensWithTheNumbersTheReaderGivesForIt() throws {
        for range in MarketRange.allCases {
            let all = try slice(range), porsche = try slice(range, ["Porsche"]), family = try slice(range, ["Porsche", "911"])
            for (known, read) in [(all.inside(.init(key: "Porsche", name: "Porsche")), porsche), (porsche.inside(.init(key: "911", name: "911")), family),
                                  (family.inside(.init(key: "911 GT3", name: "911 GT3")), try slice(range, ["Porsche", "911", "911 GT3"]))] {
                let known = try XCTUnwrap(known)
                XCTAssertEqual(known.bars, read.bars)
                XCTAssertEqual(known.boxes(nil).map(\.key), read.boxes(nil).map(\.key))
                XCTAssertEqual(known.boxes(nil).map(\.sum), read.boxes(nil).map(\.sum))
                XCTAssertEqual(known.path, read.path)
            }
            // Every make's answer holds families, not their models: nothing is made up for them.
            XCTAssertNil(all.inside(.init(key: "Porsche", name: "Porsche"))?.inside(.init(key: "911", name: "911")))
        }
    }

    func testTheRestIsLastAndOpensNothing() throws {
        let wire = """
        {"v":1,"period":"1w","unit":"day","n":6,"usd":1000,"unnamed_groups":41,"bars":[["2026-12-28","2026-12-28",4,900],["2026-12-29","2026-12-29",2,100]],
         "groups":[["BMW","BMW",[["3","3 Series",[[0,1,100]]],["other",null,[[0,1,300]]],["more",null,[[1,1,50]]]]],[null,null,[[null,null,[[0,2,500],[1,1,50]]]]]]}
        """
        let answer = try MarketSlice.parse(Data(wire.utf8), range: .w1, path: [])
        let tiles = MarketTiles(answer, bar: nil)
        XCTAssertEqual(tiles.nodes.map(\.label), ["BMW", "41 smaller makes"])
        XCTAssertEqual(tiles.nodes.map(\.opens), [true, false])
        XCTAssertEqual(tiles.nodes[0].children.map(\.label), ["Other", "3 Series", "Smaller ones"])
        XCTAssertEqual(tiles.path(to: tiles.nodes[0].children[1]), [MarketStep(key: "BMW", name: "BMW"), MarketStep(key: "3", name: "3 Series")])
        XCTAssertEqual(tiles.path(to: tiles.nodes[0].children[0])?.last?.key, "other")
        XCTAssertNil(tiles.path(to: tiles.nodes[1]))
        XCTAssertEqual(tiles.scope.value, 1000)
    }

    func testAnAnswerWithAHoleIsRefused() {
        for wire in ["null", "{}", #"{"v":2}"#,
                     #"{"v":1,"period":"1m","unit":"day","n":0,"usd":0,"bars":[["2026-12-29","2026-12-29",0,0]],"groups":[]}"#,
                     #"{"v":1,"period":"1w","unit":"day","n":1,"usd":5,"bars":[["2026-12-29","2026-12-29",1,5]],"groups":[["A","A",[[null,null,[[3,1,5]]]]]]}"#] {
            XCTAssertThrowsError(try MarketSlice.parse(Data(wire.utf8), range: .w1, path: []), wire)
        }
    }

    func testDaysAreTheReadersDaysInEveryTimeZone() throws {
        let zone = NSTimeZone.default
        defer { NSTimeZone.default = zone }
        for name in ["Pacific/Honolulu", "America/Puerto_Rico", "UTC", "Pacific/Auckland"] {
            NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: name))
            let week = try slice(.w1)
            XCTAssertEqual(MarketSlice.key(try XCTUnwrap(week.bars.last?.last)), "2026-12-29", name)
            XCTAssertTrue(week.dates(nil).contains("23") && week.dates(nil).contains("29"), week.dates(nil))
            XCTAssertTrue(week.dates(6).contains("29"), week.dates(6))
        }
    }

    // MARK: The page's one choice

    @MainActor private final class Desk {
        var refused: Set<MarketRange> = []
        var asked: [String] = []
        var listed: [(String, String, [String], Int)] = []

        lazy var sales = MarketSales(read: { [unowned self] range, path in
            asked.append(([range.rawValue] + path.map(\.key)).joined(separator: "/"))
            if refused.contains(range) { throw URLError(.timedOut) }
            let data = try JSONSerialization.data(withJSONObject: MarketSliceFixtures.slice(range.rawValue, path.map(\.key)))
            return try MarketSlice.parse(data, range: range, path: path)
        }, readCars: { [unowned self] from, to, path, offset in
            listed.append((MarketSlice.key(from), MarketSlice.key(to), path.map(\.key), offset))
            let data = try JSONSerialization.data(withJSONObject: MarketSliceFixtures.cars(from, to, path.map(\.key), MarketSold.page, offset))
            return try JSONDecoder().decode(MarketSold.self, from: data)
        })
    }

    private let porsche = MarketStep(key: "Porsche", name: "Porsche")

    @MainActor func testAPeriodStaysOnTheWayInAndOutAndABarStaysWithinIt() async throws {
        let desk = Desk(), sales = desk.sales
        await sales.follow()
        let week = try XCTUnwrap(sales.shown)
        XCTAssertEqual(week.range, .w1)
        sales.pick(6)
        sales.choose(path: [porsche])
        XCTAssertTrue(sales.waiting)
        await sales.follow()
        XCTAssertFalse(sales.waiting)
        XCTAssertEqual(sales.shown?.path, [porsche])
        XCTAssertEqual(sales.bar, 6, "the chosen day stays chosen inside a make")
        sales.choose(.m1)
        await sales.follow()
        XCTAssertEqual(sales.shown?.range, .m1)
        XCTAssertNil(sales.bar, "another period has other bars")
        sales.up()
        await sales.follow()
        XCTAssertEqual(sales.shown?.path, [])
        XCTAssertEqual(sales.shown?.range, .m1, "back keeps the period")
        XCTAssertGreaterThan(try XCTUnwrap(sales.shown).total.cars, week.total.cars)
    }

    @MainActor func testTheOtherShortPeriodsAreReadAheadAndAMakeOfThemOpensFromThem() async throws {
        let desk = Desk(), sales = desk.sales
        await sales.follow()
        XCTAssertEqual(desk.asked, ["1w", "1m", "3m", "1y"])
        sales.choose(.y1)
        await sales.follow()
        XCTAssertEqual(desk.asked.count, 4, "1Y was already here")
        XCTAssertEqual(sales.shown?.range, .y1)
    }

    @MainActor func testAPeriodThatCannotBeReadIsTakenBack() async throws {
        let desk = Desk(), sales = desk.sales
        desk.refused = [.y5]
        await sales.follow()
        sales.choose(.y5)
        await sales.follow()
        XCTAssertEqual(sales.choice.range, .w1)
        XCTAssertEqual(sales.shown?.range, .w1)
        XCTAssertNotNil(sales.failure)
        await sales.follow()
        XCTAssertNotNil(sales.failure, "the reason stays until something else is chosen")
        sales.choose(.m1)
        XCTAssertNil(sales.failure)
    }

    @MainActor func testTheCarsAreTheCarsOfTheCut() async throws {
        let desk = Desk(), sales = desk.sales
        await sales.follow()
        await sales.list()
        XCTAssertEqual(sales.listed, sales.wanted)
        XCTAssertEqual(sales.cars.map(\.usd), sales.cars.map(\.usd).sorted(by: >))
        while sales.hasMore { await sales.more() }
        XCTAssertEqual(sales.cars.count, sales.shown?.total.cars)
        XCTAssertEqual(Set(sales.cars.map(\.id)).count, sales.cars.count)
        sales.pick(6)
        XCTAssertNotEqual(sales.listed, sales.wanted, "until it is read, the list is not called this day's")
        await sales.list()
        XCTAssertEqual(sales.listed, sales.wanted)
        XCTAssertEqual(sales.cars.count, sales.shown?.sum(6).cars)
        XCTAssertTrue(sales.cars.allSatisfy { $0.on == "2026-12-29" })
        let last = try XCTUnwrap(desk.listed.last)
        XCTAssertEqual([last.0, last.1], ["2026-12-29", "2026-12-29"])
        XCTAssertEqual(sales.middle?.count, 3)
    }
}
