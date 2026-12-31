import XCTest
@testable import NukeCapture

/// The Sold page's numbers: every cut of an answer is the same sales as its total, and the page never shows one choice
/// under the name of another.
final class MarketSliceTests: XCTestCase {
    private func slice(_ range: MarketPeriod, _ path: [String] = [], sold: Int = MarketSliceFixtures.todays.count) throws -> MarketSlice {
        let data = try JSONSerialization.data(withJSONObject: MarketSliceFixtures.slice(range.rawValue, path, sold: sold))
        return try MarketSlice.parse(data, range: range, path: path.map { MarketStep(key: $0, name: $0) })
    }

    private func same(_ a: MarketSlice.Sum, _ b: MarketSlice.Sum, _ note: String, line: UInt = #line) {
        XCTAssertEqual(a.cars, b.cars, note, line: line)
        XCTAssertEqual(a.dollars, b.dollars, accuracy: 0.5, note, line: line)
    }

    private func add(_ sums: [MarketSlice.Sum]) -> MarketSlice.Sum { sums.reduce(into: .init()) { $0 += $1 } }

    func testTheTotalTheBarsAndTheBoxesAreTheSameSalesInEveryPeriodAndEveryBox() throws {
        for range in MarketPeriod.allCases {
            for path in [[], ["Porsche"], ["Porsche", "911"], ["Porsche", "911", "911 GT3"], ["Ford"]] {
                let answer = try slice(range, path), note = range.label + " " + path.joined(separator: " ")
                XCTAssertGreaterThan(answer.total.cars, 0, note)
                same(add(answer.bars.map(\.sum)), answer.total, note)
                same(add(answer.boxes(nil).map(\.sum)), answer.total, note)
                for bar in answer.bars.indices { same(add(answer.boxes(bar).map(\.sum)), answer.sum(bar), note + " bar \(bar)") }
            }
        }
        // The periods are different sales, not one set in different colours.
        XCTAssertEqual(Set(try MarketPeriod.allCases.map { try slice($0).total.cars }).count, MarketPeriod.allCases.count)
        XCTAssertFalse(try slice(.w1).boxes(nil).contains { $0.key == "Packard" })
        XCTAssertTrue(try slice(.all).boxes(nil).contains { $0.key == "Packard" })
    }

    func testABoxOpensWithTheNumbersTheReaderGivesForIt() throws {
        for range in MarketPeriod.allCases {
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
        {"v":1,"period":"1w","unit":"day","through":"2026-12-29","n":6,"usd":1000,"unnamed_groups":41,"bars":[["2026-12-28","2026-12-28",4,900],["2026-12-29","2026-12-29",2,100]],
         "groups":[["BMW","BMW",[["3","3 Series",[[0,1,100]]],["other",null,[[0,1,300]]],["more",null,[[1,1,50]]]]],[null,null,[[null,null,[[0,2,500],[1,1,50]]]]]]}
        """
        let answer = try MarketSlice.parse(Data(wire.utf8), range: .w1, path: [])
        let tiles = MarketTiles(answer, bar: nil)
        XCTAssertEqual(tiles.nodes.map(\.label), ["BMW", "Other makes"])
        XCTAssertEqual(tiles.nodes.map(\.opens), [true, false])
        XCTAssertEqual(tiles.nodes[0].children.map(\.label), ["Other", "3 Series", "Smaller ones"])
        XCTAssertEqual(tiles.path(to: tiles.nodes[0].children[1]), [MarketStep(key: "BMW", name: "BMW"), MarketStep(key: "3", name: "3 Series")])
        XCTAssertEqual(tiles.path(to: tiles.nodes[0].children[0])?.last?.key, "other")
        XCTAssertNil(tiles.path(to: tiles.nodes[1]))
        XCTAssertEqual(tiles.scope.value, 1000)
    }

    func testAnAnswerWithAHoleIsRefused() {
        func wire(_ period: String, _ unit: String, _ bars: String, _ groups: String = "[]") -> String {
            #"{"v":1,"period":"\#(period)","unit":"\#(unit)","through":"2026-12-29","n":1,"usd":5,"bars":\#(bars),"groups":\#(groups)}"#
        }
        let day = #"[["2026-12-29","2026-12-29",1,5]]"#
        XCTAssertNoThrow(try MarketSlice.parse(Data(wire("1w", "day", day).utf8), range: .w1, path: []))
        for wire in ["null", "{}", #"{"v":2}"#, wire("1m", "day", day), wire("1w", "day", day, #"[["A","A",[[null,null,[[3,1,5]]]]]]"#),
                     // Only an hour may be missing, and not every one of them.
                     wire("1w", "day", "[[null,null,1,5]]"), wire("1w", "hour", "[[null,null,1,5]]"), wire("1w", "hour", day)] {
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

    func testTodayIsTheMarketsDayInThePhonesHours() throws {
        let day = try slice(.today), noon = day.through.addingTimeInterval(43_200)
        XCTAssertEqual(day.bars.count, 25)
        XCTAssertEqual(day.bars.filter { !$0.timed }.map(\.sum.cars), [3])
        XCTAssertTrue(day.dates(nil, now: noon).contains("Wednesday") && day.dates(nil, now: noon).hasSuffix("Dec 30 so far"), day.dates(nil, now: noon))
        XCTAssertTrue(day.dates(nil, now: noon.addingTimeInterval(43_200)).hasSuffix("Dec 30"), "over at midnight UTC")
        XCTAssertEqual(day.dates(0), "Dec 30, no time given")
        // 18:00 to 19:00 UTC, and the first hour of the day, which is the evening before in America.
        for (zone, afternoon, first) in [("America/Puerto_Rico", ["Dec 30", "2", "3", "PM"], ["Dec 29", "8", "9", "PM"]), ("UTC", ["Dec 30", "6", "7", "PM"], ["Dec 30", "12", "1", "AM"]),
                                         ("Asia/Kolkata", ["Dec 30", "11:30", "12:30"], ["Dec 30", "5:30", "6:30", "AM"])] {
            let zone = try XCTUnwrap(TimeZone(identifier: zone))
            for (bar, words) in [(19, afternoon), (1, first)] {
                for word in words { XCTAssertTrue(day.dates(bar, zone: zone).contains(word), "\(zone.identifier): \(day.dates(bar, zone: zone)) without \(word)") }
            }
        }
        // Nothing sold yet: the last finished day, and the page says so.
        let early = try slice(.today, sold: 0)
        XCTAssertFalse(early.running)
        XCTAssertGreaterThan(early.total.cars, 0)
        XCTAssertTrue(early.dates(nil).hasSuffix("Tuesday, Dec 29. Nothing has sold yet today."), early.dates(nil))
    }

    // MARK: The page's one choice

    @MainActor private final class Desk {
        var refused: Set<MarketPeriod> = []
        var asked: [String] = []
        var listed: [(cut: MarketSold.Cut, offset: Int)] = []
        /// How many of today's sales are in, whether the cars can be read, and the time.
        var sold = MarketSliceFixtures.todays.count
        var carsRefused = false
        var clock = Date()

        lazy var sales = MarketSales(read: { [unowned self] range, path in
            asked.append(([range.rawValue] + path.map(\.key)).joined(separator: "/"))
            if refused.contains(range) { throw URLError(.timedOut) }
            let data = try JSONSerialization.data(withJSONObject: MarketSliceFixtures.slice(range.rawValue, path.map(\.key), sold: sold))
            return try MarketSlice.parse(data, range: range, path: path)
        }, readCars: { [unowned self] cut, offset in
            listed.append((cut, offset))
            if carsRefused { throw URLError(.timedOut) }
            let data = try JSONSerialization.data(withJSONObject: MarketSliceFixtures.cars(cut.first, cut.last, cut.path.map(\.key), MarketSold.page, offset, hour: cut.hour, sold: sold))
            return try JSONDecoder().decode(MarketSold.self, from: data)
        }, now: { [unowned self] in clock })
    }

    private let porsche = MarketStep(key: "Porsche", name: "Porsche")

    @MainActor func testAPeriodStaysOnTheWayInAndOutAndABarStaysWithinIt() async throws {
        let desk = Desk(), sales = desk.sales
        sales.choose(.w1)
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
        XCTAssertEqual(desk.asked, ["1d", "1w", "1m", "3m", "1y"])
        sales.choose(.y1)
        await sales.follow()
        XCTAssertEqual(desk.asked.count, 5, "1Y was already here")
        XCTAssertEqual(sales.shown?.range, .y1)
    }

    @MainActor func testAPeriodThatCannotBeReadIsTakenBack() async throws {
        let desk = Desk(), sales = desk.sales
        desk.refused = [.y5]
        sales.choose(.w1)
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
        sales.choose(.w1)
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
        XCTAssertEqual([MarketSlice.key(last.cut.first), MarketSlice.key(last.cut.last), last.cut.hour], ["2026-12-29", "2026-12-29", nil])
        XCTAssertEqual(sales.middle?.count, 3)
    }

    @MainActor func testAnHourOfTodayListsTheCarsOfThatHour() async throws {
        let desk = Desk(), sales = desk.sales
        await sales.follow()
        let day = try XCTUnwrap(sales.shown)
        XCTAssertEqual(day.range, .today)
        var seen = 0
        for bar in day.bars.indices {
            sales.pick(bar)
            await sales.list()
            XCTAssertEqual(sales.cars.count, day.sum(bar).cars, "bar \(bar)")
            XCTAssertEqual(sales.cars.reduce(0) { $0 + $1.usd }, day.sum(bar).dollars, "bar \(bar)")
            for car in sales.cars {
                let at = MarketSlice.time(car.at)
                XCTAssertEqual(at == nil, !day.bars[bar].timed)
                if let at { XCTAssertTrue(at >= day.bars[bar].first && at < day.bars[bar].last) }
            }
            seen += sales.cars.count
        }
        XCTAssertEqual(seen, day.total.cars)
        sales.pick(nil)
        await sales.list()
        XCTAssertEqual(sales.cars.count, day.total.cars)
        // The time where the house gave one, the date where it did not.
        let now = day.through.addingTimeInterval(80_000)
        let hall = try XCTUnwrap(sales.cars.first { $0.at == nil }), timed = try XCTUnwrap(sales.cars.first { MarketSlice.time($0.at).map { Calendar.current.isDate($0, inSameDayAs: now) } ?? false })
        XCTAssertEqual(hall.receipt(now), "Mecum · Dec 30")
        XCTAssertTrue(timed.receipt(now).hasPrefix("Bring a Trailer · ") && timed.receipt(now).contains(":"), timed.receipt(now))
    }

    @MainActor func testTodayGoesOnWithoutMovingThePage() async throws {
        let desk = Desk(), sales = desk.sales
        desk.sold = 8
        await sales.follow()
        // Six in the evening UTC, when three have sold.
        sales.pick(19)
        await sales.list()
        XCTAssertEqual(sales.cars.count, 3)
        let reads = desk.asked.count
        desk.sold = 12
        desk.clock += 30
        await sales.follow()
        XCTAssertEqual(desk.asked.count, reads, "read half a minute ago")
        desk.clock += 30
        await sales.follow()
        XCTAssertEqual(desk.asked.count, reads + 1, "today again, and nothing else")
        XCTAssertEqual(sales.shown?.total.cars, 12)
        XCTAssertEqual(sales.bar, 19, "the chosen hour stays chosen")
        XCTAssertEqual(sales.listed?.cut, sales.wanted?.cut, "the same cars and one more: the list is not greyed out")
        XCTAssertNotEqual(sales.listed, sales.wanted)
        // The new one cannot be read: the three stay, and the next minute tries again.
        desk.carsRefused = true
        await sales.list()
        XCTAssertEqual(sales.cars.count, 3)
        XCTAssertNil(sales.carsFailure)
        desk.carsRefused = false
        await sales.list()
        XCTAssertEqual(sales.cars.count, 4)
        XCTAssertEqual(sales.listed, sales.wanted)
        // Off the air: the last answer stays and the page says so, until the next one comes.
        desk.refused = [.today]
        desk.clock += 60
        await sales.follow()
        XCTAssertNotNil(sales.failure)
        XCTAssertEqual(sales.shown?.total.cars, 12)
        desk.refused = []
        await sales.follow()
        XCTAssertNil(sales.failure)
        // The first sale of a day ends the one before it, and its hours.
        desk.sold = 0
        desk.clock += 60
        await sales.follow()
        XCTAssertEqual(sales.shown?.running, false)
        XCTAssertNil(sales.bar)
    }

    @MainActor func testAListReadFurtherStaysAsLongWhenOneMoreSells() async throws {
        let desk = Desk(), sales = desk.sales
        let shown = MarketSold.page * 2
        var n = shown + 10
        let long = MarketSales(read: { range, path in
            let day = MarketSliceFixtures.through
            let bars: [[Any]] = [[NSNull(), NSNull(), n, n]] + (0..<24).map { [$0, $0 + 1].map { day.addingTimeInterval(Double($0) * 3_600).formatted(.iso8601) as Any } + [0, 0] }
            let answer: [String: Any] = ["v": 1, "period": range.rawValue, "unit": "hour", "through": MarketSlice.key(day), "running": true, "n": n, "usd": n, "bars": bars, "groups": [[Any]]()]
            return try MarketSlice.parse(JSONSerialization.data(withJSONObject: answer), range: range, path: path)
        }, readCars: { cut, offset in
            let rows = (0..<n).reversed().dropFirst(offset).prefix(MarketSold.page).map { ["id": String(format: "00000000-0000-4000-a000-%012d", $0), "usd": $0, "on": "2026-12-29"] as [String: Any] }
            return try JSONDecoder().decode(MarketSold.self, from: JSONSerialization.data(withJSONObject: ["v": 1, "n": n, "offset": offset, "middle": NSNull(), "cars": rows]))
        }, now: { desk.clock })
        await long.follow()
        await long.list()
        await long.more()
        XCTAssertEqual(long.cars.count, shown)
        n += 1
        desk.clock += 60
        await long.follow()
        await long.list()
        XCTAssertEqual(long.cars.count, shown, "as many as were there")
        XCTAssertEqual(long.cars.first?.usd, Double(n - 1), "the new one in its place")
        XCTAssertEqual(Set(long.cars.map(\.id)).count, shown)
        while long.hasMore { await long.more() }
        XCTAssertEqual(long.cars.count, n)
        _ = sales
    }
}
