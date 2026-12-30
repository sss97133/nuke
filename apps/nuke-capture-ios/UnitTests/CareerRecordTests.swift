import Photos
import Supabase
import XCTest
@testable import NukeCapture

/// The Photos tab's record and fold. Every place, car and day here is invented.
final class CareerRecordTests: XCTestCase {
    private let me = "00000000-0000-4000-8000-0000000000d1", other = "00000000-0000-4000-8000-0000000000d9"
    private func day(_ s: String) -> Int { BuildBarcode.epochDay(s)! }

    private func map(_ json: String) throws -> CareerRecord {
        var record = CareerRecord()
        record.take(try JSONDecoder().decode(CareerMapWire.self, from: Data(json.utf8)))
        return record
    }

    private func place(_ id: String, days: Int, rank: Int, spans: [(String, String)] = [], extra: String = "") -> String {
        let runs = spans.map { #"{"first_day":"\#($0.0)","last_day":"\#($0.1)","days_present":3,"photos":9}"# }.joined(separator: ",")
        return #"{"place_id":"\#(id)","rank":\#(rank),"days_present":\#(days),"photos":\#(days * 10),"spans":[\#(runs)]\#(extra)}"#
    }
    private func year(_ y: Int, located: Int = 0, days: String? = nil, _ places: [String]) -> String {
        #"{"year":\#(y),"dated_rows":100,"located_days":\#(located)\#(days.map { #","days":"\#($0)""# } ?? ""),"top_places":[\#(places.joined(separator: ","))]}"#
    }
    private func current(_ years: [String]) -> String { #"{"user_id":"u","status":"current","years":[\#(years.joined(separator: ","))]}"# }
    /// One car on one day, as work_days() returns it.
    private func work(_ ids: String..., on date: String, car: String = "car", place: String? = "a", also: [String] = [], user: String? = nil,
                      confirmed: Bool = false) -> CareerWorkWire {
        .init(user_id: user ?? me, vehicle_id: car, day: date, place_id: place, session_ids: ids, also_days: also.isEmpty ? nil : also, confirmed: confirmed)
    }
    /// One of the records behind it. Noon in UTC unless its times are given.
    private func session(_ id: String, _ date: String, _ from: String = "12:00", to: String? = nil, car: String = "car", user: String? = nil,
                         photos: Int = 1, title: String? = nil, confirmed: Bool = false) -> CareerSessionWire {
        .init(id: id, user_id: user ?? me, start_time: "\(date)T\(from):00.123456+00:00", end_time: "\(date)T\(to ?? from):30+00:00", vehicle_id: car,
              owner_confirmed_at: confirmed ? "2030-01-01T00:00:00Z" : nil, title: title, image_count: photos)
    }
    private func made(_ rows: [CareerWorkWire], _ sessions: [CareerSessionWire] = [], from old: CareerRecord = CareerRecord()) -> CareerRecord {
        var record = old
        record.take(rows, total: rows.count, user: me)
        record.take(sessions, user: me)
        return record
    }
    private func days(_ record: CareerRecord) -> [CareerYear.WorkDay] { CareerFold.workDays(record.work, in: record) }
    private func refusal(_ id: String, _ date: String, car: String = "car", reason: String = "car", user: String? = nil) -> CareerRefusalWire {
        .init(session_id: id, user_id: user ?? me, vehicle_id: car, session_date: date, reason: reason, place_id: "a")
    }
    private func carRow(_ id: String, into: String? = nil, deleted: Bool = false) -> CareerCarWire {
        .init(id: id, year: 1970, make: "Fixture", model: id, primary_image_url: nil, deleted_at: deleted ? "2030-01-01" : nil, merged_into_vehicle_id: into)
    }

    // MARK: The wire

    func testStatesAndTheKeysThatMayBeMissing() throws {
        let empty = try map(#"{"user_id":"u","status":"not_built","inherits":{"library_inventory":{"rows":0}}}"#)
        XCTAssertEqual(empty.status, .notBuilt)
        XCTAssertTrue(empty.years.isEmpty)
        XCTAssertFalse(empty.canName)

        let stale = try map(#"{"status":"stale","years":[],"definitions":{"day":"words"},"inherits":{"library_career_map_builds":{"built_at":"2031-02-03T04:05:06.123456+00:00"}}}"#)
        XCTAssertEqual(stale.status, .stale)
        XCTAssertEqual(stale.builtAt, ISO8601DateFormatter().date(from: "2031-02-03T04:05:06Z"))
        XCTAssertEqual(stale.definitions, ["day": "words"])
    }

    /// The key says the server takes names, also when no place has one.
    func testNamingShowsOnlyWhenTheServerTakesNames() throws {
        XCTAssertFalse(try map(current([year(2030, [place("a", days: 3, rank: 1)])])).canName)
        XCTAssertTrue(try map(current([year(2030, [place("a", days: 3, rank: 1, extra: #","named_by":null"#)])])).canName)
    }

    func testAPlaceIsItsNameThenItsAreaThenUnnamedAndUnreadIsNotUnnamed() throws {
        var record = try map(current([year(2030, [
            place("a", days: 3, rank: 1, extra: #","name":"Test Yard","area":"Sampleton","name_ambiguous":true"#),
            place("b", days: 2, rank: 2, extra: #","name":" ","area":"Sampleton""#), place("c", days: 1, rank: 3)])]))
        XCTAssertEqual(record.label("a"), "Test Yard")
        XCTAssertEqual(record.places["a"]?.unsure, true)
        XCTAssertEqual(record.label("b"), "Sampleton")
        XCTAssertEqual(record.label("c"), "Unnamed place")
        XCTAssertNil(record.label("d"), "a place that wasn't read is not an unnamed one")
        record.take([.init(user_id: me, place_id: "a", name: "Other words", area: nil, name_ambiguous: false), .init(user_id: me, place_id: "d", name: "Far Shop", area: nil, name_ambiguous: true),
                     .init(user_id: other, place_id: "e", name: "Not mine", area: nil, name_ambiguous: nil)], user: me)
        XCTAssertEqual(record.label("a"), "Test Yard", "the map's own words stay")
        XCTAssertEqual(record.label("d"), "Far Shop")
        XCTAssertEqual(record.places["d"]?.unsure, true)
        XCTAssertNil(record.label("e"))
    }

    // MARK: Whose days

    func testAWorkDayAsTheServerWritesIt() throws {
        let rows = try JSONDecoder().decode([CareerWorkWire].self, from: Data("""
            [{"user_id":"\(me)","vehicle_id":"car","day":"2030-05-02","day_from":"last place","place_id":null,"session_ids":["1","2"],"also_days":null,"minutes":95,"confirmed":true},
             {"user_id":"\(me)","vehicle_id":"car","day":"2030-05-04","day_from":"place","place_id":"a","session_ids":["3"],"also_days":["2030-05-03","2030-05-05"],"minutes":0,"confirmed":false}]
            """.utf8))
        var record = CareerRecord()
        record.take(rows, total: 5, user: me)
        XCTAssertEqual(record.work, [.init(car: "car", day: day("2030-05-02"), place: nil, sessions: ["1", "2"], confirmed: true),
                                     .init(car: "car", day: day("2030-05-04"), place: "a", sessions: ["3"], beside: [day("2030-05-03"), day("2030-05-05")])])
        XCTAssertEqual(record.workUnread, 3)
        // Work over midnight has its minutes on its last day. The days before it were worked all the same.
        XCTAssertEqual(CareerFold.years(record, device: nil, today: day("2030-12-31")).first?.workDays, 2)
        // Nothing was read of the records behind them. The days stand, and an answer still names every record.
        XCTAssertEqual(days(record).map(\.photos), [nil, nil])
        XCTAssertEqual(CareerFold.records(days(record)).map(\.id), ["3", "1", "2"])
        XCTAssertEqual(CareerModel.Answers(days(record)).right.map(\.day), [day("2030-05-02")])
    }

    func testAnotherPersonsDayOnTheSameCarIsNeverMine() {
        var record = CareerRecord()
        record.take([work("mine", on: "2030-05-01"), work("theirs", on: "2030-05-02", user: other), work("mine", on: "2030-05-01")], total: 2, user: me.uppercased())
        record.take([session("mine", "2030-05-01"), session("theirs", "2030-05-02", user: other)], user: me.uppercased())
        XCTAssertEqual(record.work.map(\.sessions), [["mine"]], "and a row that came on two pages counts once")
        XCTAssertEqual(record.workUnread, 0)
        XCTAssertEqual(record.sessions.keys.sorted(), ["mine"])
        XCTAssertEqual(CareerFold.years(record, device: nil, today: day("2030-12-31")).first?.workDays, 1)
    }

    func testACarSaysWhenItIsGoneOrCannotBeReadAndItsPhotosAreFoundWhereTheyAreFiled() {
        var record = made([work("1", on: "2030-05-01", car: "kept"), work("2", on: "2030-05-02", car: "kept"), work("3", on: "2030-05-03", car: "gone"),
                           work("7", on: "2030-05-03", car: "loop"), work("4", on: "2030-05-04", car: "hidden"), work("5", on: "2030-05-05", car: "loop")],
                          [session("1", "2030-05-01", car: "copy"), session("2", "2030-05-02", car: "kept"), session("3", "2030-05-03", car: "gone"),
                           session("7", "2030-05-03", car: "loop"), session("4", "2030-05-04", car: "hidden"), session("5", "2030-05-05", car: "loop")])
        // A refusal names the car as it was filed then.
        record.take([refusal("6", "2030-05-06", car: "copy")], user: me)
        record.take([carRow("copy", into: "middle", deleted: true), carRow("kept"), carRow("gone", deleted: true), carRow("loop", into: "loop")])
        XCTAssertEqual(record.missingCars, ["hidden", "middle"])
        record.take([carRow("middle", into: "kept", deleted: true)])
        XCTAssertEqual(record.owner("copy").id, "kept")
        XCTAssertEqual(record.owner("gone"), .removed)
        XCTAssertEqual(record.owner("hidden"), .unread)
        XCTAssertEqual(record.owner("loop"), .removed)
        let year = CareerFold.years(record, device: nil, today: day("2030-12-31"))[0]
        XCTAssertEqual(year.cars.map(\.id), ["kept", "removed", "unread"], "cars first, then the most days of what can't be opened")
        XCTAssertEqual(year.cars[0].workDays, 2)
        XCTAssertEqual(year.carCount, 1)
        XCTAssertEqual(CareerFold.totals([year]).cars, 1)
        XCTAssertEqual(CareerFold.totals([year]).workDays, 5)
        XCTAssertEqual(year.cars[1].days.map { $0.sessions.map(\.id) }, [["5"], ["3", "7"]], "two removed cars on one day are one row")
        // Photos are asked for by the ids they are filed under; "removed" is none.
        XCTAssertEqual(year.cars.flatMap { car in car.days.map { $0.cars(car.owner) } },
                       [["kept", "copy"], ["kept"], ["kept", "copy"], ["loop"], ["gone", "loop"], ["hidden"]])
    }

    // MARK: Days the person called wrong

    func testARefusedDayCountsNowhereAndItsRowStaysWhereItWas() {
        var record = made([work("1", on: "2030-05-01", car: "a"), work("2", on: "2030-05-02", car: "a"), work("3", on: "2030-05-03", car: "b")])
        record.take([carRow("a"), carRow("b"), carRow("c")])
        record.take([refusal("4", "2030-05-04", car: "b"), refusal("5", "2030-05-05", car: "c", reason: "date"), refusal("6", "2030-05-06", car: "c"),
                     refusal("7", "2030-05-07", car: "c"), refusal("8", "2030-05-08", user: other)], user: me)
        XCTAssertTrue(record.canRefuse)
        let y = CareerFold.years(record, device: nil, today: day("2030-12-31"))[0]
        XCTAssertEqual(y.marks.keys.sorted(), ["2030-05-01", "2030-05-02", "2030-05-03"].map(day))
        XCTAssertEqual(y.workDays, 3)
        XCTAssertEqual(y.carCount, 2)
        XCTAssertEqual(CareerFold.totals([y]).cars, 2)
        XCTAssertEqual(y.cars.map(\.id), ["c", "b", "a"], "a row does not move when its days are refused")
        XCTAssertEqual(y.cars.map(CareerWords.days), ["3 days", "1 work day", "2 work days"])
        XCTAssertTrue(y.marks(of: y.cars[0]).isEmpty)
        XCTAssertEqual(y.only(.place("a"), hues: ["a": 0]).workDays, 3)
    }

    func testARefusalStandsUntilTheServerSaysOtherwise() {
        var record = made([work("1", on: "2030-05-01")])
        record.take([refusal("2", "2030-05-02", reason: "work")], user: me)
        // Only the work days were read again.
        record.take([work("1", on: "2030-05-01")], total: 1, user: me)
        XCTAssertEqual(record.work.map(\.sessions), [["1"], ["2"]])
        XCTAssertEqual(record.refused, ["2": .init(reason: .work)])
        // It was taken back somewhere else: the server lists only what stands.
        record.take([work("1", on: "2030-05-01"), work("2", on: "2030-05-02")], total: 2, user: me)
        XCTAssertEqual(record.work.map(\.sessions), [["1"], ["2"]])
        XCTAssertTrue(record.refused.isEmpty)
        // It landed between the two reads.
        record.take([refusal("2", "2030-05-02")], user: me)
        XCTAssertEqual(record.work.map(\.sessions), [["1"], ["2"]], "one row, not one more for the refusal")
        XCTAssertEqual(record.refused, ["2": .init(reason: .car)])
        record.take(nil as [CareerRefusalWire]?, user: me)
        XCTAssertFalse(record.canRefuse, "a server without the table takes no refusal")
        XCTAssertTrue(record.refused.isEmpty)
    }

    /// The refusals have a record's UTC date and nothing else, so what this phone has seen of the day is kept.
    func testADayRefusedElsewhereKeepsItsRowPhotosAndWords() {
        var record = made([work("1", on: "2030-05-01")], [session("1", "2030-05-02", "02:00", to: "04:00", photos: 7, title: "Front brakes apart")], from: west)
        record.take([refusal("1", "2030-05-02"), refusal("2", "2030-05-09")], user: me)
        record = made([], from: record)
        XCTAssertEqual(days(record).map(\.day), [day("2030-05-09"), day("2030-05-01")], "of the other only its date is known")
        XCTAssertEqual(days(record).map(\.photos), [nil, 7])
        XCTAssertEqual(days(record).map { $0.titles(alone: false) }, [[], ["Front brakes apart"]])
        XCTAssertFalse(days(record).contains(where: \.stands))
        XCTAssertEqual(days(record)[0].hours.from, day("2030-05-09") * 86_400, "its photos are those of the UTC date")
        // Taken back elsewhere, and the work days can't be read: a day known only by its date is no work day.
        record.take([] as [CareerRefusalWire]?, user: me)
        XCTAssertEqual(days(record).map(\.day), [day("2030-05-01")])
        XCTAssertTrue(days(record)[0].stands)
    }

    /// One record of a day refused somewhere else, and one that stands. The day counts by the one that stands; the other
    /// stays under it, read after read, so an answer is still about both.
    func testARecordRefusedElsewhereStaysUnderItsDay() {
        let kept = session("kept", "2030-05-01", "17:00", to: "23:00", photos: 4), gone = session("gone", "2030-05-02", "02:00", to: "22:00", photos: 9)
        var record = made([work("kept", "gone", on: "2030-05-01", also: ["2030-05-02"]), work("gone", on: "2030-05-02", also: ["2030-05-01"])], [kept, gone], from: west)
        XCTAssertEqual(days(record).map(\.photos), [nil, nil])
        for read in 1...2 {
            record.take([refusal("gone", "2030-05-02")], user: me)
            record = made([work("kept", on: "2030-05-01", confirmed: read == 2)], [kept], from: record)
            XCTAssertEqual(days(record).map(\.day), [day("2030-05-02"), day("2030-05-01")], "read \(read)")
            XCTAssertEqual(days(record).map(\.stands), [false, true])
            XCTAssertEqual(days(record).map { Set($0.sessions.map(\.id)) }, [["gone"], ["kept", "gone"]])
            XCTAssertEqual(days(record).map(\.photos), [nil, 4])
            XCTAssertEqual(days(record)[1].hours.to, day("2030-05-01") * 86_400 + 23 * 3600 + 30)
            XCTAssertEqual(CareerFold.also([days(record)[1]]), [], "the second day doesn't count any more")
            XCTAssertEqual(CareerModel.Answers(days(record)).right.count, read - 1)
        }
        // Taken back elsewhere, it is under both days again.
        record.take([] as [CareerRefusalWire]?, user: me)
        record = made([work("kept", "gone", on: "2030-05-01", also: ["2030-05-02"]), work("gone", on: "2030-05-02", also: ["2030-05-01"])], [kept, gone], from: record)
        XCTAssertEqual(record.work.count, 2)
        XCTAssertEqual(days(record).map(\.stands), [true, true])
    }

    // MARK: The days a record stands on

    func testEachPlaceHasItsClockAndTheUsualOneStandsInForTheRest() throws {
        let record = try map(current([
            year(2030, [place("west", days: 9, rank: 1, extra: #","centroid":[40,-120]"#), place("east", days: 5, rank: 2, extra: #","centroid":[0,150]"#),
                        place("bare", days: 1, rank: 3, extra: #","centroid":null"#)]),
            year(2029, [place("east", days: 3, rank: 1, extra: #","centroid":[0,150]"#)])]))
        XCTAssertEqual(record.usual, .init(clock: -28_800, zone: "America/Los_Angeles"), "nine days there, eight in the east over both years")
        XCTAssertEqual(["west", "east", "bare", "unlisted", nil].map(record.clock), [-28_800, 36_000, -28_800, -28_800, -28_800])
        XCTAssertEqual(CareerRecord().clock(nil), 0)
    }

    /// The server has cut the days. A photo a minute before midnight there and one a minute after stay where it put them.
    func testThisPhonesClockNeverMovesADay() {
        let home = NSTimeZone.default
        defer { NSTimeZone.default = home }
        for zone in ["America/Halifax", "Pacific/Auckland", "Pacific/Honolulu"] {
            NSTimeZone.default = TimeZone(identifier: zone)!
            var record = made([work("before", on: "2030-05-01", car: "a"), work("after", on: "2030-05-02", car: "b")],
                              [session("before", "2030-05-02", "07:59", car: "a"), session("after", "2030-05-02", "08:01", car: "b")], from: west)
            record.take([carRow("a"), carRow("b")])
            let year = CareerFold.years(record, device: nil, today: day("2030-12-31"))[0]
            XCTAssertEqual(year.marks.keys.sorted(), [day("2030-05-01"), day("2030-05-02")], zone)
            XCTAssertEqual(year.cars.map { $0.days.map { CareerWords.day($0.day) } }, [["Thu, May 2"], ["Wed, May 1"]], zone)
        }
    }

    /// One UTC day runs from one American afternoon to the next, so two days can rest on one record.
    func testARecordOverMidnightStandsOnBothItsDaysAndIsAnsweredOnce() {
        func years(_ rows: [CareerWorkWire], _ sessions: [CareerSessionWire], refused: Set<String> = []) -> [CareerYear] {
            var record = made(rows, sessions, from: west)
            record.take(Dictionary(uniqueKeysWithValues: refused.map { ($0, WorkDaySkips.Note(reason: .car, at: .now)) }))
            return CareerFold.years(record, device: nil, today: day("2030-12-31"))
        }
        let first = day("2030-05-01"), second = day("2030-05-02"), one = "2030-05-01", two = "2030-05-02"
        // Six in the evening to two the next afternoon there.
        let over = session("over", two, "02:00", to: "22:00", photos: 9, title: "Front brakes apart")
        let both = [work("over", on: one, also: [two]), work("over", on: two, also: [one])]
        let alone = years(both, [over])[0], days = alone.cars[0].days
        XCTAssertEqual(alone.marks.keys.sorted(), [first, second])
        XCTAssertEqual(alone.marks(of: alone.cars[0]), alone.marks)
        XCTAssertEqual([alone.workDays, alone.cars[0].workDays], [2, 2])
        XCTAssertEqual(days.map(\.day), [second, first])
        XCTAssertEqual(days.map { CareerFold.also([$0]) }, [[first], [second]], "an answer on either is about both")
        XCTAssertEqual(days.map(\.photos), [nil, nil], "how many are of each day isn't known")
        XCTAssertEqual(days.map { $0.titles(alone: false) }, [[], ["Front brakes apart"]], "in a list its words stand once, under the first day")
        XCTAssertEqual(days.map { $0.titles(alone: true) }, [["Front brakes apart"], ["Front brakes apart"]])
        let midnight = second * 86_400 + 28_800
        XCTAssertEqual(days.map(\.hours.from), [midnight, second * 86_400 + 7200], "each day opens its own photos")
        XCTAssertEqual(days.map(\.hours.to), [second * 86_400 + 22 * 3600 + 30, midnight - 1])
        // Nothing says what time it is at this place, and by this phone's guess the whole record is on one side of midnight.
        for hour in [0, 23] {
            var lost = made(both, [over])
            lost.usual = .init(clock: -hour * 3600, zone: nil)
            let cut = self.days(lost).map(\.hours), start = second * 86_400 + 7200, end = second * 86_400 + 22 * 3600 + 30
            XCTAssertEqual([cut[1].from, cut[0].to], [start, end])
            XCTAssertEqual(cut[1].to + 1, cut[0].from, "no photo is lost or shown twice")
            XCTAssertTrue(cut.allSatisfy { $0.from <= $0.to }, "each day has its own first or last photo")
        }
        XCTAssertEqual(CareerFold.records(days).map(\.id), ["over"], "it goes to the server once")
        XCTAssertEqual(CareerFold.also(days), [], "both are being answered")
        XCTAssertTrue(years(both, [over], refused: ["over"])[0].marks.isEmpty)

        // The first day also has a record of its own. The server still names it as sharing one; it stands when the second
        // goes, so only the first day's answer says it takes the other along.
        let before = session("before", one, "17:00", to: "23:00")
        let shared = [work("before", "over", on: one, also: [two]), work("over", on: two, also: [one])]
        XCTAssertEqual(years(shared, [before, over])[0].cars[0].days.map { CareerFold.also([$0]) }, [[], [second]])
        XCTAssertEqual(years(shared, [before, over], refused: ["over"])[0].marks.keys.sorted(), [first])
        XCTAssertTrue(years(shared, [before, over], refused: ["before", "over"])[0].marks.isEmpty)
        // Once the second day has a record nobody doubts, it stays.
        let after = session("after", "2030-05-03", "00:30", to: "03:00")
        let three = [work("before", "over", on: one, also: [two]), work("over", "after", on: two, also: [one])]
        XCTAssertEqual(years(three, [before, over, after])[0].cars[0].days.map { CareerFold.also([$0]) }, [[], []])
        XCTAssertEqual(years(three, [before, over, after], refused: ["after"])[0].cars[0].days.map { CareerFold.also([$0]) }, [[], [second]])

        // A day that rests on one record from each side goes only when both are answered.
        let middle = [work("a", on: one, also: [two]), work("a", "b", on: two, also: [one, "2030-05-03"]), work("b", on: "2030-05-03", also: [two])]
        let sides = years(middle, [session("a", two, "02:00", to: "12:00"), session("b", "2030-05-03", "02:00", to: "12:00")])[0].cars[0].days
        XCTAssertEqual(sides.map { CareerFold.also([$0]) }, [[], [first, day("2030-05-03")], []])
        XCTAssertEqual(CareerFold.also([sides[0], sides[2]]), [second])

        // Over New Year each year has its own day, and either names the other.
        let turn = years([work("turn", on: "2029-12-31", also: ["2030-01-01"]), work("turn", on: "2030-01-01", also: ["2029-12-31"])],
                         [session("turn", "2030-01-01", "02:00", to: "22:00", title: "Heads off")])
        XCTAssertEqual(turn.map(\.year), [2030, 2029])
        XCTAssertEqual(turn.map(\.workDays), [1, 1])
        XCTAssertEqual(turn.map { CareerFold.also($0.cars[0].days) }, [[day("2029-12-31")], [day("2030-01-01")]])
        XCTAssertEqual(turn.map { $0.cars[0].days[0].titles(alone: false) }, [["Heads off"], ["Heads off"]], "each year's list has its words")
    }

    /// An afternoon that runs past midnight in UTC is two records, and a car merged into another has its records twice.
    func testEveryRecordUnderASquareIsOneDay() {
        var record = made([work("day", "copy", "evening", on: "2030-05-01")],
                          [session("day", "2030-05-01", "17:00", to: "23:50", photos: 20, title: "Floor stripped"),
                           session("copy", "2030-05-01", "17:00", to: "23:50", car: "copy", photos: 12, title: "Another reading of the same photos"),
                           session("evening", "2030-05-02", "00:10", to: "04:00", photos: 5, title: "Front brakes apart")], from: west)
        XCTAssertEqual(days(record).map { $0.sessions.map(\.id) }, [["copy", "day", "evening"]])
        XCTAssertEqual(days(record)[0].photos, 25, "the same photos are counted once")
        XCTAssertEqual(days(record)[0].titles(alone: false), ["Floor stripped", "Front brakes apart"])

        // One of them refused somewhere else: the others go on counting, and the day still asks.
        record.take(["day": WorkDaySkips.Note(reason: .work, at: .now)])
        XCTAssertTrue(days(record)[0].stands)
        XCTAssertEqual(CareerModel.Answers(days(record)).open.count, 1)
        XCTAssertEqual(days(record)[0].photos, 17)
        record.take(["copy": WorkDaySkips.Note(reason: .work, at: .now), "evening": WorkDaySkips.Note(reason: .work, at: .now)])
        XCTAssertEqual(CareerModel.Answers(days(record)).wrong.map(\.photos), [25], "it still says what it was")
    }

    func testAYesCoversEveryRecordOfTheDayAndCanBeTakenBack() {
        var record = made([work("1", "2", on: "2030-05-01", also: ["2030-05-02"]), work("2", on: "2030-05-02", also: ["2030-05-01"]),
                           work("3", "4", on: "2030-05-03", confirmed: true)],
                          [session("1", "2030-05-01"), session("2", "2030-05-02"), session("3", "2030-05-03", confirmed: true), session("4", "2030-05-03")])
        func right() -> [Int] { CareerModel.Answers(days(record)).right.map(\.day) }
        XCTAssertEqual(right(), [day("2030-05-03")], "the server's yes also covers the other record of the same photos")
        record.confirm(["1"], true)
        XCTAssertEqual(right(), [day("2030-05-03")])
        record.confirm(["2"], true)
        XCTAssertEqual(right(), ["2030-05-03", "2030-05-02", "2030-05-01"].map(day))
        record.confirm(["1", "2"], false)
        XCTAssertEqual(right(), [day("2030-05-03")])
    }

    func testMomentsAsTheApiWritesThem() {
        XCTAssertEqual(CareerDay.second("1970-01-02T00:00:01+00:00"), 86_401)
        XCTAssertEqual(CareerDay.second("1970-01-02T00:00:01.999999+00:00"), 86_401)
        XCTAssertEqual(CareerDay.second("1970-01-01T20:00:01-04:00"), 86_401)
        XCTAssertNil(CareerDay.second("yesterday"))
        XCTAssertEqual(CareerDay.at(-1), -1, "before 1970 too")
    }

    func testWhatThisPhoneHoldsLiesOverTheServersAnswer() {
        var record = made([work("1", on: "2030-05-01"), work("3", on: "2030-05-03")])
        record.take([refusal("2", "2030-05-02")], user: me)
        record.take(["1": .init(reason: .work, at: .now), "2": .init(reason: nil, at: .now)])
        XCTAssertEqual(record.refused, ["1": .init(reason: .work, unsent: true)])
        XCTAssertEqual(days(record).map(\.stands), [true, true, false])
    }

    // MARK: Days and years

    func testAPlaceOverNewYearKeepsItsColourThoughItsRankChanges() throws {
        let run = [("2029-12-20", "2030-01-10")]
        let record = try map(current([
            year(2029, days: String(repeating: ".", count: 364) + "1", [place("a", days: 9, rank: 1, spans: run)]),
            year(2030, days: "21" + String(repeating: ".", count: 363),
                 [place("b", days: 90, rank: 1, spans: [("2030-01-02", "2030-09-01")]), place("a", days: 5, rank: 2, spans: run)])]))
        let years = CareerFold.years(record, device: nil, today: day("2031-06-01"))
        XCTAssertEqual(years.map(\.year), [2030, 2029])
        XCTAssertEqual(years[1].marks, [day("2029-12-31"): .init(spot: .place("a"))])
        XCTAssertEqual(years[0].marks, [day("2030-01-01"): .init(spot: .place("a")), day("2030-01-02"): .init(spot: .place("b"))])
        XCTAssertEqual(CareerFold.hues(record), ["a": 0, "b": 1], "the run began the year before")
    }

    /// Runs join gaps of up to thirty days, so without the letters no single day is claimed.
    func testAnOlderReplyWithoutDaysListsItsPlacesAndDrawsNoDay() throws {
        let y = CareerFold.years(try map(current([year(2030, located: 9, [place("a", days: 9, rank: 1, spans: [("2030-03-01", "2030-06-01")])])])),
                                 device: nil, today: day("2031-06-01"))[0]
        XCTAssertTrue(y.marks.isEmpty)
        XCTAssertEqual(y.known, 9)
        XCTAssertEqual(y.stays.map(\.place), ["a"])
    }

    func testDayLettersPointAtThisYearsPlacesAndALeapYearHas366() throws {
        XCTAssertEqual(CareerDay.length(2032), 366)
        let letters = "12ou" + String(repeating: ".", count: 361) + "1"
        let runs = [("2032-01-01", "2032-01-02")]
        let record = try map(current([year(2032, days: letters, [place("b", days: 4, rank: 2, spans: runs), place("a", days: 9, rank: 1, spans: runs)])]))
        let y = CareerFold.years(record, device: nil, today: day("2033-01-01"))[0]
        let jan1 = day("2032-01-01")
        XCTAssertEqual(y.marks, [jan1: .init(spot: .place("a")), jan1 + 1: .init(spot: .place("b")), jan1 + 2: .init(spot: .elsewhere), jan1 + 3: .init(spot: .unknown),
                                 day("2032-12-31"): .init(spot: .place("a"))], "a letter is a rank in this year's own list")
        // A string of the wrong length would shift every day, so it is not used.
        XCTAssertNil(try map(current([year(2031, days: letters, [])])).years[0].letters)
    }

    func testWorkOutranksPhotosAndThisYearStopsToday() throws {
        var record = try map(current([year(2030, days: "1.1" + String(repeating: ".", count: 361) + "1", [place("a", days: 2, rank: 1)])]))
        record = made([work("1", on: "2030-01-01", place: "b"), work("2", on: "2030-01-01", car: "second", place: "a"), work("3", on: "2030-01-02", place: nil),
                       work("5", on: "2030-01-03", place: nil), work("4", on: "2030-11-30")],
                      [session("1", "2030-01-01", photos: 5), session("2", "2030-01-01", car: "second", photos: 2)], from: record)
        let phone = PhotoDays.fold(["2030-01-02", "2030-01-04"].map { PhotoFact(id: $0, date: PhotoDaysWords.dayDate(day($0)).addingTimeInterval(43_200), lat: nil, lon: nil) },
                                   sites: [], calendar: utc, now: PhotoDaysWords.dayDate(day("2030-06-15")))
        let y = CareerFold.years(record, device: phone, today: day("2030-06-15"))[0]
        XCTAssertEqual(y.marks, [day("2030-01-01"): .init(spot: .place("b"), worked: true), day("2030-01-02"): .init(spot: .unknown, worked: true),
                                 day("2030-01-03"): .init(spot: .place("a"), worked: true), day("2030-01-04"): .init(spot: .unknown)],
                       "work is where most of its photos are, then where the day was, then unknown")
        XCTAssertEqual(y.length, 166)
        XCTAssertEqual(y.workDays, 3)
    }

    func testEachSourceStandsAlone() throws {
        let phone = PhotoDays.fold([PhotoFact(id: "p", date: PhotoDaysWords.dayDate(day("2030-05-05")).addingTimeInterval(43_200), lat: nil, lon: nil)], sites: [], calendar: utc,
                                   now: PhotoDaysWords.dayDate(day("2030-06-15")))
        let device = CareerFold.years(nil, device: phone, today: day("2030-06-15"))
        XCTAssertEqual(device.map(\.known), [1])
        XCTAssertEqual(device[0].cars, [])
        let server = CareerFold.years(try map(current([year(2030, located: 80, [place("a", days: 80, rank: 1)])])), device: nil, today: day("2030-06-15"))
        XCTAssertEqual(server.map(\.known), [80], "located days count before any square is drawn")
        XCTAssertTrue(CareerFold.years(nil, device: nil, today: 0).isEmpty)
    }

    func testThinOldYearsFoldTogetherAndASmallLibraryFoldsNothing() throws {
        let years = [year(2010, located: 9, []), year(2012, located: 40, []), year(2020, located: 5, []), year(2029, located: 200, []), year(2030, located: 100, [])]
        let split = CareerFold.split(CareerFold.years(try map(current(years)), device: nil, today: day("2030-12-31")))
        XCTAssertEqual(split.shown.map(\.year), [2030, 2029, 2020, 2012], "a thin year between full ones keeps its place")
        XCTAssertEqual(split.earlier.map(\.year), [2010])
        let small = CareerFold.split(CareerFold.years(try map(current([year(2029, located: 1, []), year(2030, located: 6, [])])), device: nil, today: day("2030-12-31")))
        XCTAssertTrue(small.earlier.isEmpty)
    }

    func testThreePlacesGetAColourInTheOrderTheyBegan() throws {
        let record = try map(current([
            year(2029, [place("old", days: 50, rank: 1, spans: [("2029-01-01", "2029-06-01")]), place("few", days: 2, rank: 2, spans: [("2029-02-01", "2029-02-02")])]),
            year(2030, [place("new", days: 90, rank: 1, spans: [("2030-02-01", "2030-06-01")]), place("mid", days: 60, rank: 2, spans: [("2029-08-01", "2030-01-01")])])]))
        XCTAssertEqual(CareerFold.hues(record), ["old": 0, "mid": 1, "new": 2])
        XCTAssertTrue(CareerFold.hues(nil).isEmpty)
    }

    func testAPickedColourKeepsOnlyItsOwnDays() {
        let hues = ["a": 0], belongs = { (spot: CareerYear.Spot, picked: CareerYear.Spot?) in CareerFold.belongs(spot, to: picked, hues: hues) }
        XCTAssertTrue(belongs(.unknown, nil))
        XCTAssertTrue(belongs(.place("a"), .place("a")))
        XCTAssertFalse(belongs(.place("b"), .place("a")))
        XCTAssertTrue(belongs(.place("b"), .elsewhere), "a place without its own colour is drawn as elsewhere")
        XCTAssertTrue(belongs(.elsewhere, .elsewhere))
        XCTAssertFalse(belongs(.place("a"), .elsewhere))
        XCTAssertFalse(belongs(.unknown, .elsewhere))
        XCTAssertTrue(belongs(.unknown, .unknown))
        var record = made([work("1", on: "2030-01-01"), work("2", on: "2030-01-02", place: nil)])
        record.take([carRow("car")])
        let y = CareerFold.years(record, device: nil, today: day("2030-12-31"))[0]
        XCTAssertEqual(y.only(nil, hues: hues), y)
        let unknown = y.only(.unknown, hues: hues)
        XCTAssertEqual(unknown.cars.flatMap(\.days).flatMap(\.sessions).map(\.id), ["2"])
        XCTAssertEqual(unknown.marks.keys.sorted(), [day("2030-01-02")])
        XCTAssertEqual(unknown.workDays, 1)
        XCTAssertEqual(CareerFold.totals([unknown]).workDays, 1)
        XCTAssertTrue(y.only(.place("b"), hues: hues).isBlank)
    }

    /// The square says "work at a" when only the day's photos say where it was, so picking a keeps the car.
    func testWorkWithoutAPlaceCountsWhereItsDayWas() throws {
        var record = try map(current([year(2030, days: "1" + String(repeating: ".", count: 364), [place("a", days: 1, rank: 1)])]))
        record = made([work("1", on: "2030-01-01", place: nil)], from: record)
        record.take([carRow("car")])
        let y = CareerFold.years(record, device: nil, today: day("2030-12-31"))[0]
        XCTAssertEqual(y.marks, [day("2030-01-01"): .init(spot: .place("a"), worked: true)])
        XCTAssertEqual(y.only(.place("a"), hues: ["a": 0]).cars.flatMap(\.days).flatMap(\.sessions).map(\.id), ["1"])
        XCTAssertEqual(y.marks(of: y.cars[0]), y.marks, "and its own squares say the same")
        XCTAssertTrue(y.only(.unknown, hues: ["a": 0]).isBlank)
    }

    // MARK: The grid

    func testEveryDayHasOneSquareInEveryYear() {
        for year in 1990...2060 {
            let length = CareerDay.length(year), whole = CareerWeeks.year(CareerDay.jan1(year), length: length)
            XCTAssertLessThanOrEqual(whole.first + length, 54 * 7, "\(year)")
            let halves = CareerWeeks.halves(year, length: length)
            XCTAssertEqual(halves.map(\.count).reduce(0, +), length)
            for half in halves { XCTAssertLessThanOrEqual(half.first + half.count, 28 * 7, "\(year)") }
        }
        XCTAssertEqual(CareerWeeks.halves(2030, length: 40).map(\.count), [40], "a year that has just begun has one half")
        let half = CareerWeeks.halves(2030, length: 365)[1], unit = 280 / (28 - 0.16)
        for day in half.start...half.end {
            let square = half.square(day)!
            XCTAssertEqual(half.day(at: CGPoint(x: (Double(square / 7) + 0.4) * unit, y: (Double(square % 7) + 0.4) * unit), width: 280), day)
        }
        XCTAssertNil(half.square(half.start - 1))
        XCTAssertNil(half.day(at: CGPoint(x: -1, y: 0), width: 280))
    }

    func testWordsAndKeys() {
        XCTAssertEqual(CareerDay.key(day("2032-02-29")), "2032-02-29")
        XCTAssertEqual(CareerWords.name(.removed), "Removed records")
        XCTAssertEqual(CareerWords.workDays(1), "1 work day")
        XCTAssertEqual(CareerWords.short("Test Yard"), "Test Yard")
        XCTAssertEqual(CareerWords.short("A place with a very long name"), "A place with a very lon…")
        XCTAssertNil(CareerDay.instant("yesterday"))
    }

    // MARK: The invented library agrees with itself

    func testTheFixtureMapKeepsTheServersOwnChecks() throws {
        let today = day("2030-10-10"), library = CareerFixtures.make(today: today)
        let data = try JSONSerialization.data(withJSONObject: CareerFixtures.map(library, days: true))
        var record = CareerRecord()
        record.take(try JSONDecoder().decode(CareerMapWire.self, from: data))
        XCTAssertEqual(record.years.count, 26)
        for y in record.years {
            let letters = try XCTUnwrap(y.letters)
            XCTAssertEqual(letters.count, CareerDay.length(y.year))
            XCTAssertEqual(letters.filter { $0.isNumber || $0 == "o" }.count, y.locatedDays, "placed days add up to the year's located days")
        }
    }

    /// Every day a car was photographed at work has its square, and no other day has one, whatever clock the phone has.
    func testTheInventedWorkIsDrawnOnTheDaysItWasPhotographed() throws {
        let today = day("2030-10-10"), library = CareerFixtures.make(today: today)
        var photographed: [String: Set<Int>] = [:]
        for (car, days) in library.worked where car != CareerFixtures.removed && car != CareerFixtures.unread {
            photographed[CareerFixtures.car(car == CareerFixtures.merged ? 2 : car), default: []].formUnion(days.filter { $0 <= today })
        }
        let home = NSTimeZone.default
        defer { NSTimeZone.default = home }
        for zone in ["America/Halifax", "Pacific/Auckland"] {
            NSTimeZone.default = TimeZone(identifier: zone)!
            var record = CareerRecord()
            record.take(try JSONDecoder().decode(CareerMapWire.self, from: JSONSerialization.data(withJSONObject: CareerFixtures.map(library, days: true))))
            let rows = try JSONDecoder().decode([CareerWorkWire].self, from: JSONSerialization.data(withJSONObject: CareerFixtures.days(library)))
            record.take(rows, total: rows.count, user: FixtureBackend.clientId)
            record.take(try JSONDecoder().decode([CareerSessionWire].self, from: JSONSerialization.data(withJSONObject: CareerFixtures.rows(library))), user: FixtureBackend.clientId)
            record.take(try JSONDecoder().decode([CareerCarWire].self, from: JSONSerialization.data(withJSONObject: CareerFixtures.carRows)))
            var drawn: [String: Set<Int>] = [:]
            for car in CareerFold.years(record, device: nil, today: today).flatMap(\.cars) where car.owner.car != nil {
                drawn[car.id, default: []].formUnion(car.days.map(\.day))
            }
            XCTAssertEqual(drawn, photographed, zone)
            let evenings = record.work.count { row in row.sessions.contains { id in record.sessions[id].map { CareerDay.at($0.start) != row.day } ?? false } }
            XCTAssertGreaterThan(evenings, 100, "or this proves nothing: days that aren't their record's UTC date")
            let years = CareerFold.years(record, device: nil, today: today)
            for year in years.prefix(5) {
                let nights = year.cars[0].days.filter { !CareerFold.also([$0]).isEmpty }
                XCTAssertGreaterThanOrEqual(nights.count, 2, "\(year.year): the busiest car worked through a night")
            }
        }
    }

    // MARK: What is kept

    func testTheSavedRecordOpensForItsOwnAccountOnly() {
        let store = SavedCareer(file: URL.temporaryDirectory.appending(path: "career-test-\(UUID().uuidString).json"))
        defer { try? FileManager.default.removeItem(at: store.file) }
        XCTAssertNil(store.read(user: me))
        var record = made([work("1", on: "2030-05-01", also: ["2030-05-02"], confirmed: true)], [session("1", "2030-05-01", confirmed: true)], from: west)
        record.take([refusal("2", "2030-05-03")], user: me)
        store.write(record, user: me.uppercased())
        XCTAssertEqual(store.read(user: me), record)
        XCTAssertNil(store.read(user: other))
    }

    private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = .gmt; return c }
    /// Knows one place, eight hours behind UTC.
    private var west: CareerRecord {
        var record = CareerRecord()
        record.places["a"] = .init(id: "a", name: nil, area: nil, clock: -28_800)
        return record
    }
}

/// "Right" goes through the work-day engine and its recheck. "Not right" waits on the phone until the server answers.
@MainActor
final class CareerAnswerTests: XCTestCase {
    private let me = "00000000-0000-4000-8000-0000000000d1"
    private func rows(_ ids: [String]) -> [WorkDaySignEngine.WorkDay] {
        CareerReader.workDays(ids.enumerated().map { n, id in .init(id: id, car: "car", photos: 1, start: (20_000 - n) * 86_400, end: (20_000 - n) * 86_400) })
    }
    private func defaults() -> UserDefaults {
        let suite = "CareerAnswerTests." + UUID().uuidString, store = UserDefaults(suiteName: suite)!
        addTeardownBlock { store.removePersistentDomain(forName: suite) }
        return store
    }

    func testShownDaysAreCheckedAgainBeforeTheyAreConfirmed() async throws {
        var sent: [[String]] = [], fresh = rows(["a", "b"])
        let engine = WorkDaySignEngine(defaults: defaults(), account: { self.me }, read: { _ in fresh }, confirmBatch: { sent.append($0); return $0.count })
        engine.show(rows(["a", "b"]))
        let first = try XCTUnwrap(engine.batch())
        let ok = await engine.signBatch(first, selected: ["a", "b"])
        XCTAssertTrue(ok)
        XCTAssertEqual(sent, [["a", "b"]])

        // One of the days was confirmed or taken away elsewhere since it was drawn.
        fresh = rows(["a"])
        engine.show(rows(["a", "b"]))
        let second = try XCTUnwrap(engine.batch())
        let changed = await engine.signBatch(second, selected: ["a", "b"])
        XCTAssertFalse(changed)
        XCTAssertEqual(sent.count, 1, "nothing was sent")
        XCTAssertEqual(engine.note, "These days changed. Review the current list before confirming.")
    }

    func testAPartialAnswerIsNotAYes() async throws {
        let engine = WorkDaySignEngine(defaults: defaults(), account: { self.me }, read: { _ in self.rows(["a", "b"]) }, confirmBatch: { _ in 1 })
        engine.show(rows(["a", "b"]))
        let batch = try XCTUnwrap(engine.batch())
        let ok = await engine.signBatch(batch, selected: ["a", "b"])
        XCTAssertFalse(ok)
        XCTAssertEqual(engine.note, "1 of 2 confirmed. Check the remaining days.")
    }

    func testWhatWasSaidWaitsOnThePhoneUntilTheServerAnswers() {
        let store = defaults(), skips = WorkDaySkips()
        let at = (0..<3).map { Date(timeIntervalSince1970: 1_900_000_000 + Double($0) * 60) }
        skips.say(.car, ["A", "b", ""], for: me, in: store, now: at[0])
        skips.say(.work, ["c"], for: me, in: store, now: at[1])
        skips.set(true, id: "d", for: me, in: store)
        XCTAssertEqual(skips.ids(for: me, in: store), ["a", "b", "c", "d"], "the same list the inbox and the work days read")
        XCTAssertEqual(skips.notes(for: me.uppercased(), in: store)["a"], .init(reason: .car, at: at[0]))
        XCTAssertTrue(skips.notes(for: "someone else", in: store).isEmpty)

        skips.say(nil, ["a"], for: me, in: store, now: at[2])
        let unsent = skips.unsent(for: me, in: store)
        XCTAssertEqual(unsent.map(\.ids), [["b"], ["c"], ["a"]], "a plain skip is nobody's word about the day")
        XCTAssertEqual(unsent.map(\.note), [.init(reason: .car, at: at[0]), .init(reason: .work, at: at[1]), .init(reason: nil, at: at[2])])
        XCTAssertEqual(skips.ids(for: me, in: store), ["b", "c", "d"])

        skips.settle(["A", "b"], for: me, in: store)
        XCTAssertEqual(skips.notes(for: me, in: store).keys.sorted(), ["c"])
        XCTAssertEqual(skips.ids(for: me, in: store), ["c", "d"])
        // Put back from the list of skipped days: that takes the word back too.
        skips.set(false, id: "c", for: me, in: store)
        XCTAssertEqual(skips.unsent(for: me, in: store).map(\.note.reason), [nil])
    }

    func testACallHoldsAtMostAThousandDays() {
        let store = defaults(), skips = WorkDaySkips()
        skips.say(.date, (0..<2500).map { "day-\($0)" }, for: me, in: store)
        let unsent = skips.unsent(for: me, in: store)
        XCTAssertEqual(unsent.map(\.ids.count), [1000, 1000, 500])
        XCTAssertEqual(Set(unsent.flatMap(\.ids)).count, 2500)
    }

    /// Without the key the API looks for a function that isn't there, and an Undo would never arrive.
    func testAnUndoIsSentWithItsReasonAsNull() throws {
        let tap = Date(timeIntervalSince1970: 1_900_000_000.25)
        let sent = CareerReader.refusal(["a", "b"], .init(reason: nil, at: tap), now: tap.addingTimeInterval(3600))
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(sent)) as? [String: Any])
        XCTAssertEqual(body.keys.sorted(), ["p_reason", "p_said_at", "p_session_ids"])
        XCTAssertTrue(body["p_reason"] is NSNull)
        XCTAssertEqual(body["p_said_at"] as? String, "2030-03-17T17:46:40.250Z")
        // Sent as it is said: the server's clock decides, as it does for a "right".
        let now = CareerReader.refusal(["a"], .init(reason: .date, at: tap), now: tap.addingTimeInterval(1))
        XCTAssertEqual(now, ["p_session_ids": .array([.string("a")]), "p_reason": .string("date"), "p_said_at": .null])
    }

    /// The recheck compares dates, and the engine's other callers use the record's own.
    func testTheRecheckUsesTheRecordsOwnDate() {
        let evening = CareerRecord.Session(id: "1", car: "car", photos: 1, start: 20_000 * 86_400 + 7200, end: 20_000 * 86_400 + 9000)
        XCTAssertEqual(CareerReader.workDays([evening]).map(\.sessionDate), [CareerDay.key(20_000)])
    }

    func testOnlyARealStatusEndsAnAnswer() {
        let statuses = ["refused", "already_refused", "changed", "older", "finalized", "not_yours", "taken_back", "not_refused", "replaced", "something new", ""]
        XCTAssertEqual(statuses.filter { CareerReader.ends($0, refusing: true) }, ["refused", "already_refused", "changed", "older", "finalized", "not_yours"])
        XCTAssertEqual(statuses.filter { CareerReader.ends($0, refusing: false) }, ["older", "not_yours", "taken_back", "not_refused", "replaced"])
    }

    func testARowSaysWhatItsMarksCannot() {
        func one(_ id: String, day: Int, title: String? = nil, confirmed: Bool = false, refusal: CareerRecord.Refusal? = nil) -> CareerRecord.Session {
            .init(id: id, car: "car", photos: 1, start: day * 86_400 + 43_200, end: day * 86_400 + 43_200, title: title, confirmed: confirmed, refusal: refusal)
        }
        func answers(_ sessions: CareerRecord.Session...) -> CareerModel.Answers {
            var record = CareerRecord()
            record.sessions = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
            record.refused = sessions.reduce(into: [:]) { $0[$1.id] = $1.refusal }
            record.work = Dictionary(grouping: sessions) { CareerDay.at($0.start) }.map { .init(car: "car", day: $0, place: nil, sessions: $1.map(\.id)) }
            return .init(CareerFold.workDays(record.work, in: record))
        }
        let plain = one("1", day: 1, title: "Front brakes apart"), doubted = one("2", day: 2, title: "Off-Subject: another car on the lift")
        let both = answers(plain, doubted)
        XCTAssertEqual(both.offered(together: true).map(\.day), [1], "a day whose reading doubts it is never confirmed along with others")
        XCTAssertEqual(both.offered(together: false).map(\.day), [2, 1], "on its own row the reading can be seen")
        XCTAssertNil(both.line(together: true))
        XCTAssertTrue(answers(doubted, one("3", day: 2)).offered(together: true).isEmpty, "nor is the other record of such a day")
        let left = answers(one("1", day: 1, confirmed: true), doubted)
        XCTAssertTrue(left.offered(together: true).isEmpty)
        XCTAssertEqual(left.line(together: true), "1 left to check")
        XCTAssertEqual(answers(doubted).line(together: true), "1 left to check")
        XCTAssertNil(answers(doubted).line(together: false))
        XCTAssertEqual(answers(one("1", day: 1), one("2", day: 1), one("3", day: 1), one("4", day: 2, confirmed: true)).line(together: true),
                       "1 left to check", "days, not records")

        let sent = one("1", day: 1, refusal: .init(reason: .car)), kept = one("2", day: 2, refusal: .init(reason: .date, unsent: true))
        XCTAssertEqual(answers(sent).line(together: true), "Another car")
        XCTAssertEqual(answers(kept).line(together: true), "Another date · stays on this phone")
        XCTAssertEqual(answers(sent, kept).line(together: true), "Another car · Another date · stays on this phone")
        XCTAssertEqual(answers(sent, one("3", day: 3, confirmed: true)).line(together: true), "1 day not right")
        XCTAssertNil(answers(one("3", day: 3, confirmed: true)).line(together: true))
    }

    func testNamingFailuresSayWhatToDo() {
        XCTAssertEqual(CareerReader.namingFailure(PostgrestError(code: "22001", message: "")), "Use 80 characters or fewer.")
        XCTAssertEqual(CareerReader.namingFailure(PostgrestError(code: "P0002", message: "")), "This place has changed. Pull down to refresh.")
        XCTAssertEqual(CareerReader.namingFailure(URLError(.timedOut)), "Couldn’t save the name. Try again.")
    }
}

/// The phone's own read, by PhotoKit itself: a predicate it doesn't take raises. Runs where the simulator's library may
/// be read (`xcrun simctl privacy <udid> grant photos ag.nuke.capture`).
final class CareerPhoneReadTests: XCTestCase {
    func testPhotoKitLeavesScreenshotsOut() throws {
        try XCTSkipUnless(ProfileLibraryCount.now == .full, "No photo access on this simulator")
        let all = PhotoDaysReader.readLibrary()
        XCTAssertFalse(all.isEmpty)
        var screenshots = 0
        PHAsset.fetchAssets(withLocalIdentifiers: all.map(\.id), options: nil).enumerateObjects { asset, _, _ in
            if asset.mediaSubtypes.contains(.photoScreenshot) { screenshots += 1 }
        }
        XCTAssertEqual(PhotoDaysReader.readLibrary(screenshots: false).count, all.count - screenshots)
    }
}
