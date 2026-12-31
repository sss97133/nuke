// MarketSlice.swift — one cut of the market: a stretch of time, and inside it a make, a family or a model.
//
// Owner, 2026-12-30: "if im clicking to see the data change im expecting to see both visualizer change". The total, the
// bars, the map and the cars of the Sold page are all drawn from one of these, so no two of them can be about different
// sales. market_slice() and market_slice_cars() (20261230214500, 20261231071500) count every confirmed sale with a price,
// at every house.
import Foundation
import Supabase

/// The stretches of time the page can be about. Today is the running market day, by the hour.
enum MarketPeriod: String, CaseIterable, Identifiable {
    case today = "1d", w1 = "1w", m1 = "1m", m3 = "3m", y1 = "1y", y5 = "5y", all
    var id: String { rawValue }
    var label: String { self == .today ? "Today" : rawValue.uppercased() }
}

/// One step into the map: a make, then a family of it, then a model of that.
struct MarketStep: Hashable {
    let key: String
    let name: String
}

struct MarketSlice: Equatable {
    struct Sum: Equatable {
        var cars = 0
        var dollars = 0.0

        static func += (a: inout Sum, b: Sum) {
            a.cars += b.cars
            a.dollars += b.dollars
        }
    }

    struct Bar: Equatable {
        /// Calendar days, both included, at midnight UTC and always written out in UTC (MarketSlice.day). Of today: when an
        /// hour starts and ends, written out in the phone's time.
        let first, last: Date
        let sum: Sum
        /// False for what sold today without a time: some houses give the day and no hour.
        var timed = true
    }

    /// The cars of one part in one bar.
    struct Cell: Equatable {
        let bar: Int
        let sum: Sum
    }

    struct Part: Equatable {
        /// "other": no family is recorded. "more": the smaller ones together. nil: the group has no parts.
        let key, name: String?
        let cells: [Cell]
    }

    struct Group: Equatable {
        /// nil: the smaller ones together.
        let key, name: String?
        let parts: [Part]
    }

    enum Unit: String { case hour, day, week, month, year }

    let range: MarketPeriod
    let path: [MarketStep]
    let unit: Unit
    /// The last day it holds.
    let through: Date
    /// Today: false while nothing has sold yet, when the answer is the last finished day.
    let running: Bool
    let total: Sum
    let bars: [Bar]
    let groups: [Group]

    // MARK: Cutting

    /// A box of the map: what one group, or one part of it, sold in the whole stretch or in one bar of it.
    struct Box: Equatable {
        let key, name: String?
        let sum: Sum
        let parts: [Box]
    }

    func sum(_ bar: Int?) -> Sum { bar.map { bars[$0].sum } ?? total }

    /// Largest first. What sold nothing in this bar is not in it.
    func boxes(_ bar: Int?) -> [Box] {
        func add(_ cells: [Cell]) -> Sum {
            cells.reduce(into: Sum()) { sum, cell in if bar == nil || cell.bar == bar { sum += cell.sum } }
        }
        return groups.compactMap { group in
            let parts = group.parts.map { Box(key: $0.key, name: $0.name, sum: add($0.cells), parts: []) }.filter { $0.sum.cars > 0 }
            let sum = parts.reduce(into: Sum()) { $0 += $1.sum }
            guard sum.cars > 0 else { return nil }
            return Box(key: group.key, name: group.name, sum: sum,
                       parts: parts.contains { $0.key != nil } ? parts.sorted { $0.sum.dollars > $1.sum.dollars } : [])
        }
        .sorted { ($0.key != nil ? 1 : 0, $0.sum.dollars) > ($1.key != nil ? 1 : 0, $1.sum.dollars) }
    }

    /// The same stretch inside one of its groups, from what this answer already holds, so a tap shows it at once.
    /// nil when this answer does not know what is inside.
    func inside(_ step: MarketStep) -> MarketSlice? {
        guard path.count < 3, let group = groups.first(where: { $0.key == step.key }) else { return nil }
        let last = path.count == 2
        guard last || group.parts.contains(where: { $0.key != nil }) else { return nil }
        var sums = Array(repeating: Sum(), count: bars.count), total = Sum()
        for cell in group.parts.flatMap(\.cells) {
            sums[cell.bar] += cell.sum
            total += cell.sum
        }
        return MarketSlice(range: range, path: path + [step], unit: unit, through: through, running: running, total: total,
                           bars: zip(bars, sums).map { Bar(first: $0.first, last: $0.last, sum: $1, timed: $0.timed) },
                           groups: last ? [group] : group.parts.map { Group(key: $0.key, name: $0.name, parts: [Part(key: nil, name: nil, cells: $0.cells)]) })
    }

    // MARK: Reading

    static func fetch(_ range: MarketPeriod, _ path: [MarketStep]) async throws -> MarketSlice {
        let res = try await SupabaseService.client.rpc("market_slice", params: arguments(["p_period": range.rawValue], path)).execute()
        return try await Task.detached(priority: .userInitiated) { try parse(res.data, range: range, path: path) }.value
    }

    static func arguments(_ start: [String: String], _ path: [MarketStep]) -> [String: String] {
        zip(["p_brand", "p_family_key", "p_model_key"], path).reduce(into: start) { $0[$1.0] = $1.1.key }
    }

    /// Up to 40,000 small arrays, so it is read by hand and off the main thread. Anything unexpected is an error: a page
    /// with a hole in it would not add up.
    static func parse(_ data: Data, range: MarketPeriod, path: [MarketStep]) throws -> MarketSlice {
        struct Unreadable: Error {}
        func sum(_ cars: Any, _ dollars: Any) throws -> Sum {
            guard let n = cars as? Int, let usd = dollars as? Double, n >= 0, usd.isFinite else { throw Unreadable() }
            return Sum(cars: n, dollars: usd)
        }
        guard let json = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) as? [String: Any],
              json["v"] as? Int == 1, json["period"] as? String == range.rawValue,
              let unit = (json["unit"] as? String).flatMap(Unit.init(rawValue:)), let through = day(json["through"]),
              let days = json["bars"] as? [[Any]], !days.isEmpty, let rows = json["groups"] as? [[Any]] else { throw Unreadable() }
        let bars = try days.map { row in
            guard row.count == 4 else { throw Unreadable() }
            if unit == .hour, row[0] is NSNull { return Bar(first: through, last: through, sum: try sum(row[2], row[3]), timed: false) }
            guard let first = unit == .hour ? time(row[0]) : day(row[0]), let last = unit == .hour ? time(row[1]) : day(row[1]) else { throw Unreadable() }
            return Bar(first: first, last: last, sum: try sum(row[2], row[3]))
        }
        guard bars.contains(where: \.timed) else { throw Unreadable() }
        let groups = try rows.map { row in
            guard row.count == 3, let parts = row[2] as? [[Any]] else { throw Unreadable() }
            return Group(key: row[0] as? String, name: row[1] as? String, parts: try parts.map { part in
                guard part.count == 3, let cells = part[2] as? [[Any]] else { throw Unreadable() }
                return Part(key: part[0] as? String, name: part[1] as? String, cells: try cells.map { cell in
                    guard cell.count == 3, let bar = cell[0] as? Int, bars.indices.contains(bar) else { throw Unreadable() }
                    return Cell(bar: bar, sum: try sum(cell[1], cell[2]))
                })
            })
        }
        return MarketSlice(range: range, path: path, unit: unit, through: through, running: json["running"] as? Bool ?? false,
                           total: try sum(json["n"] ?? 0, json["usd"] ?? 0), bars: bars, groups: groups)
    }

    // MARK: Days and hours

    static func time(_ value: Any?) -> Date? {
        guard let raw = value as? String else { return nil }
        return (try? Date(raw, strategy: .iso8601)) ?? (try? Date(raw, strategy: .iso8601.time(includingFractionalSeconds: true)))
    }

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    /// "2026-12-29" is that day everywhere: read and written in one zone, never in the phone's.
    static func day(_ value: Any?) -> Date? {
        guard let parts = (value as? String)?.split(separator: "-").compactMap({ Int($0) }), parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func key(_ day: Date) -> String {
        day.formatted(Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day())
    }

    static let style = Date.FormatStyle(calendar: calendar, timeZone: .gmt)

    /// The days a total is about: "Dec 23 – 29, 2026", "Tuesday, Dec 29", "December 2026" or "2026". Today with its date,
    /// and its hours as the phone's clock shows them: "Dec 30, 2 – 3 PM".
    func dates(_ bar: Int?, now: Date = ServerClock.now(), zone: TimeZone = .current) -> String {
        if unit == .hour {
            guard let bar else {
                let day = through.formatted(Self.style.weekday(.wide).month(.abbreviated).day())
                return !running ? day + ". Nothing has sold yet today." : isOver(now) ? day : day + " so far"
            }
            guard bars[bar].timed else { return through.formatted(Self.style.month(.abbreviated).day()) + ", no time given" }
            let hours = Date.IntervalFormatStyle(timeZone: zone).month(.abbreviated).day().hour()
            return (bars[bar].first..<bars[bar].last).formatted(Self.startsOnTheHour(zone) ? hours : hours.minute())
        }
        guard let first = (bar.map { bars[$0] } ?? bars.first)?.first, let last = (bar.map { bars[$0] } ?? bars.last)?.last else { return "" }
        if let _ = bar {
            switch unit {
            case .hour: break
            case .day: return first.formatted(Self.style.weekday(.wide).month(.abbreviated).day())
            case .week: break
            case .month: return first.formatted(Self.style.month(.wide).year())
            case .year: return first.formatted(Self.style.year())
            }
        }
        let interval = Date.IntervalFormatStyle(calendar: Self.calendar, timeZone: .gmt)
        switch unit {
        case .hour, .day, .week: return (first..<last).formatted(interval.month(.abbreviated).day().year())
        case .month: return (first..<last).formatted(interval.month(.abbreviated).year())
        case .year: return (first..<last).formatted(interval.year())
        }
    }

    /// The market's day is a UTC one: in New York it ends at 7 PM, in summer at 8.
    func isOver(_ now: Date = ServerClock.now()) -> Bool { bars.last.map { now >= $0.last } ?? true }

    /// In India or Newfoundland an hour of the market's day starts at half past.
    static func startsOnTheHour(_ zone: TimeZone = .current) -> Bool { zone.secondsFromGMT() % 3_600 == 0 }
}

/// The cars of a cut, highest price first, one page at a time.
struct MarketSold: Decodable, Equatable {
    struct Car: Decodable, Identifiable, Equatable {
        let id: UUID
        let year: Int?
        let make, model, title, image, house: String?
        let usd: Double
        let on: String
        /// When it sold, for a car of today whose house said so.
        let at: String?

        var name: String { NukeDisplay.vehicleName(year: year, make: make, model: model.flatMap { make == nil ? nil : $0 }) ?? title ?? "Vehicle" }
        var link: VehicleHeaderRow {
            VehicleHeaderRow(id: id, year: year, make: make, model: model, trim: nil, primary_image_url: image, city: nil, state: nil)
        }
        /// Where and when it sold; the year when it was not this one.
        func receipt(_ now: Date = ServerClock.now()) -> String {
            let day = MarketSlice.day(on).map { day in
                let style = MarketSlice.style.month(.abbreviated).day()
                return day.formatted(MarketSlice.calendar.isDate(day, equalTo: now, toGranularity: .year) ? style : style.year())
            }
            let time = MarketSlice.time(at).map { at in
                at.formatted(Calendar.current.isDate(at, inSameDayAs: now) ? .dateTime.hour().minute() : .dateTime.month(.abbreviated).day().hour().minute())
            }
            return [house, time ?? day].compactMap { $0 }.joined(separator: " · ")
        }
    }

    static let page = 24

    let n, offset: Int
    /// The price a quarter of them stayed under, the middle one, and the one a quarter went over.
    let middle: [Double]?
    let cars: [Car]

    private enum Key: String, CodingKey { case v, n, offset, middle, cars }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        guard try c.decode(Int.self, forKey: .v) == 1 else { throw URLError(.cannotParseResponse) }
        n = try c.decode(Int.self, forKey: .n)
        offset = try c.decode(Int.self, forKey: .offset)
        middle = try c.decodeIfPresent([Double].self, forKey: .middle).flatMap { $0.count == 3 ? $0 : nil }
        cars = try c.decode(LossyArray<Car>.self, forKey: .cars).elements
    }

    /// The cars this list is about: the days, or one hour of a day, inside a box of the map.
    struct Cut: Hashable {
        let first, last: Date
        /// When the hour starts, or "-infinity" for what sold without a time.
        var hour: String?
        let path: [MarketStep]
    }

    static func fetch(_ cut: Cut, offset: Int) async throws -> MarketSold {
        var args = MarketSlice.arguments(["p_from": MarketSlice.key(cut.first), "p_to": MarketSlice.key(cut.last), "p_limit": "\(page)", "p_offset": "\(offset)"], cut.path)
        args["p_hour"] = cut.hour
        let res = try await SupabaseService.client.rpc("market_slice_cars", params: args).execute()
        return try JSONDecoder().decode(Self.self, from: res.data)
    }
}

/// What the Sold page is about. One choice; everything on the page follows it.
@MainActor @Observable
final class MarketSales {
    struct Choice: Hashable {
        var range = MarketPeriod.today
        var path: [MarketStep] = []
    }

    /// What was asked for last. The buttons and the title say this.
    private(set) var choice = Choice()
    /// What the page shows. The total, the bars, the map and the cars are all this answer; it stays until the next is here.
    private(set) var shown: MarketSlice?
    /// One bar of it, or all of them.
    private(set) var bar: Int?
    private(set) var failure: String?

    private(set) var cars: [MarketSold.Car] = []
    private(set) var middle: [Double]?
    private(set) var carsFailure: String?
    /// The cut the list is about, and how far it has been read.
    private(set) var listed: Listed?
    private(set) var next = 0

    struct Listed: Hashable {
        let cut: MarketSold.Cut
        var cars = 0
    }

    private var kept: [Choice: (answer: MarketSlice, at: Date)] = [:]
    private let read: (MarketPeriod, [MarketStep]) async throws -> MarketSlice
    private let readCars: (MarketSold.Cut, Int) async throws -> MarketSold
    private let now: () -> Date

    init(read: @escaping (MarketPeriod, [MarketStep]) async throws -> MarketSlice = MarketSlice.fetch,
         readCars: @escaping (MarketSold.Cut, Int) async throws -> MarketSold = { try await MarketSold.fetch($0, offset: $1) },
         now: @escaping () -> Date = { Date() }) {
        self.read = read
        self.readCars = readCars
        self.now = now
        #if DEBUG
        // Screenshot loop: NUKE_DEBUG_LEDGER_RANGE=1d|1w|1m|3m|1y|5y|all, NUKE_DEBUG_LEDGER_MAKE=Porsche.
        let env = ProcessInfo.processInfo.environment
        choice.range = env["NUKE_DEBUG_LEDGER_RANGE"].flatMap(MarketPeriod.init(rawValue:)) ?? .today
        if let make = env["NUKE_DEBUG_LEDGER_MAKE"], !make.isEmpty { choice.path = [MarketStep(key: make, name: make)] }
        #endif
    }

    /// The next answer is on its way: what is on the page is still about the last choice.
    var waiting: Bool { shown.map { $0.range != choice.range || $0.path != choice.path } ?? (failure == nil) }

    /// What the list should be about.
    var wanted: Listed? {
        guard let shown, let first = (bar.map { shown.bars[$0] } ?? shown.bars.first)?.first,
              let last = (bar.map { shown.bars[$0] } ?? shown.bars.last)?.last else { return nil }
        let cars = shown.sum(bar).cars
        guard shown.unit == .hour else { return Listed(cut: .init(first: first, last: last, path: shown.path), cars: cars) }
        let hour = bar.map { shown.bars[$0].timed ? shown.bars[$0].first.formatted(.iso8601) : "-infinity" }
        return Listed(cut: .init(first: shown.through, last: shown.through, hour: hour, path: shown.path), cars: cars)
    }

    // MARK: Choosing

    /// Opened from the Market page: every make, at the period used last.
    func start() { choose(path: []) }
    func choose(_ range: MarketPeriod) { choice.range = range; failure = nil }
    func choose(path: [MarketStep]) { choice.path = path; failure = nil }
    func up() { if !choice.path.isEmpty { choose(path: choice.path.dropLast()) } }

    func pick(_ bar: Int?) {
        guard bar != self.bar, bar.map({ shown?.bars.indices.contains($0) == true }) ?? true else { return }
        self.bar = bar
    }

    // MARK: Reading

    /// Shows the choice: at once when it is known, else as soon as it is read. A choice that cannot be read is taken back,
    /// so the buttons never name a period the page does not show.
    func follow(_ show: (() -> Void) -> Void = { $0() }) async {
        let wanted = choice
        if let known = kept[wanted]?.answer ?? inside(wanted) { show { self.show(known) } }
        if !isFresh(wanted) {
            do {
                let answer = try await read(wanted.range, wanted.path)
                guard !Task.isCancelled, choice == wanted else { return }
                kept[wanted] = (answer, now())
                failure = nil
                show { self.show(answer) }
            } catch {
                guard !Task.isCancelled, choice == wanted else { return }
                failure = ReadFailure.text(error, fallback: "The answer could not be read.")
                if let shown { choice = Choice(range: shown.range, path: shown.path) }
                return
            }
        }
        // The other short periods, so the next button answers at once.
        for range in [MarketPeriod.today, .w1, .m1, .m3, .y1] {
            let ahead = Choice(range: range)
            guard kept[ahead] == nil else { continue }
            guard let answer = try? await read(range, []), !Task.isCancelled else { return }
            kept[ahead] = (answer, now())
        }
    }

    /// The same, and today goes on: while the page is open, what sold since the last reading comes in every minute.
    func watch(_ show: (() -> Void) -> Void = { $0() }) async {
        await follow(show)
        while choice.range == .today {
            do { try await Task.sleep(for: .seconds(ProcessInfo.processInfo.isLowPowerModeEnabled ? 120 : 60)) } catch { return }
            // First a list that could not be read a minute ago.
            await list()
            await follow(show)
        }
    }

    func refresh() async {
        kept = [:]
        listed = nil
        await follow()
        await list()
    }

    /// Today changes by the minute, the other periods once a night.
    private func isFresh(_ choice: Choice) -> Bool {
        kept[choice].map { now().timeIntervalSince($0.at) < (choice.range == .today ? 50 : 3_600) } ?? false
    }

    /// The make's own numbers are already in the answer for every make, a family's in the make's.
    private func inside(_ choice: Choice) -> MarketSlice? {
        guard let last = choice.path.last else { return nil }
        let above = Choice(range: choice.range, path: choice.path.dropLast())
        return (kept[above]?.answer ?? inside(above))?.inside(last)
    }

    private func show(_ answer: MarketSlice) {
        // The bars of one period are the same days for every make, so a chosen day stays chosen on the way in and out.
        if shown?.range != answer.range || shown?.bars.last?.last != answer.bars.last?.last { bar = nil }
        shown = answer
    }

    /// The cars of what is on the page, from the top. When only their number changed, as many as were there before, so the
    /// page stays where it is read.
    func list() async {
        guard let wanted, wanted != listed else { return }
        guard wanted.cars > 0 else {
            (cars, middle, listed, next, carsFailure) = ([], nil, wanted, 0, nil)
            return
        }
        let upTo = listed?.cut == wanted.cut ? max(next, MarketSold.page) : MarketSold.page
        do {
            var rows: [MarketSold.Car] = [], prices: [Double]?
            for from in stride(from: 0, to: min(upTo, wanted.cars), by: MarketSold.page) {
                let page = try await readCars(wanted.cut, from)
                guard !Task.isCancelled, wanted == self.wanted else { return }
                if from == 0 { prices = page.middle }
                let known = Set(rows.map(\.id))
                rows += page.cars.filter { !known.contains($0.id) }
            }
            (cars, middle, listed, next, carsFailure) = (rows, prices, wanted, upTo, nil)
        } catch {
            // The cars on the page are still cars of this cut: they stay, a minute behind.
            guard !Task.isCancelled, wanted == self.wanted, wanted.cut != listed?.cut else { return }
            (cars, middle, carsFailure) = ([], nil, ReadFailure.text(error, fallback: "The cars could not be read."))
        }
    }

    /// Pages are cut before private cars are left out, so a short page is not the last one.
    var hasMore: Bool { listed.map { next < $0.cars && next <= 6_000 } ?? false }

    func more() async {
        guard let listed, hasMore else { return }
        let from = next
        guard let page = try? await readCars(listed.cut, from), !Task.isCancelled, listed == self.listed, from == next else { return }
        let known = Set(cars.map(\.id))
        cars += page.cars.filter { !known.contains($0.id) }
        next = from + MarketSold.page
    }
}
