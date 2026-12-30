// MarketSlice.swift — one cut of the market: a stretch of time, and inside it a make, a family or a model.
//
// Owner, 2026-12-30: "if im clicking to see the data change im expecting to see both visualizer change". The total, the
// bars, the map and the cars of the Sold page are all drawn from one of these, so no two of them can be about different
// sales. market_slice() and market_slice_cars() (20261230214500) count every confirmed sale with a price, at every house.
import Foundation
import Supabase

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
        /// Calendar days, both included, at midnight UTC. Always written out in UTC (MarketSlice.day).
        let first, last: Date
        let sum: Sum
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
        /// nil: the smaller ones together (`unnamed` of them).
        let key, name: String?
        let parts: [Part]
    }

    enum Unit: String { case day, week, month, year }

    let range: MarketRange
    let path: [MarketStep]
    let unit: Unit
    let total: Sum
    let bars: [Bar]
    let groups: [Group]
    let unnamed: Int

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
        return MarketSlice(range: range, path: path + [step], unit: unit, total: total,
                           bars: zip(bars, sums).map { Bar(first: $0.first, last: $0.last, sum: $1) },
                           groups: last ? [group] : group.parts.map { Group(key: $0.key, name: $0.name, parts: [Part(key: nil, name: nil, cells: $0.cells)]) },
                           unnamed: 0)
    }

    // MARK: Reading

    static func fetch(_ range: MarketRange, _ path: [MarketStep]) async throws -> MarketSlice {
        let res = try await SupabaseService.client.rpc("market_slice", params: arguments(["p_period": range.rawValue], path)).execute()
        return try await Task.detached(priority: .userInitiated) { try parse(res.data, range: range, path: path) }.value
    }

    static func arguments(_ start: [String: String], _ path: [MarketStep]) -> [String: String] {
        zip(["p_brand", "p_family_key", "p_model_key"], path).reduce(into: start) { $0[$1.0] = $1.1.key }
    }

    /// Up to 40,000 small arrays, so it is read by hand and off the main thread. Anything unexpected is an error: a page
    /// with a hole in it would not add up.
    static func parse(_ data: Data, range: MarketRange, path: [MarketStep]) throws -> MarketSlice {
        struct Unreadable: Error {}
        func sum(_ cars: Any, _ dollars: Any) throws -> Sum {
            guard let n = cars as? Int, let usd = dollars as? Double, n >= 0, usd.isFinite else { throw Unreadable() }
            return Sum(cars: n, dollars: usd)
        }
        guard let json = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) as? [String: Any],
              json["v"] as? Int == 1, json["period"] as? String == range.rawValue,
              let unit = (json["unit"] as? String).flatMap(Unit.init(rawValue:)),
              let days = json["bars"] as? [[Any]], !days.isEmpty, let rows = json["groups"] as? [[Any]] else { throw Unreadable() }
        let bars = try days.map { row in
            guard row.count == 4, let first = day(row[0]), let last = day(row[1]) else { throw Unreadable() }
            return Bar(first: first, last: last, sum: try sum(row[2], row[3]))
        }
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
        return MarketSlice(range: range, path: path, unit: unit, total: try sum(json["n"] ?? 0, json["usd"] ?? 0), bars: bars,
                           groups: groups, unnamed: json["unnamed_groups"] as? Int ?? 0)
    }

    // MARK: Days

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

    /// The days a total is about: "Dec 23 – 29, 2026", "Tuesday, Dec 29", "December 2026" or "2026".
    func dates(_ bar: Int?) -> String {
        guard let first = (bar.map { bars[$0] } ?? bars.first)?.first, let last = (bar.map { bars[$0] } ?? bars.last)?.last else { return "" }
        if let _ = bar {
            switch unit {
            case .day: return first.formatted(Self.style.weekday(.wide).month(.abbreviated).day())
            case .week: break
            case .month: return first.formatted(Self.style.month(.wide).year())
            case .year: return first.formatted(Self.style.year())
            }
        }
        let interval = Date.IntervalFormatStyle(calendar: Self.calendar, timeZone: .gmt)
        switch unit {
        case .day, .week: return (first..<last).formatted(interval.month(.abbreviated).day().year())
        case .month: return (first..<last).formatted(interval.month(.abbreviated).year())
        case .year: return (first..<last).formatted(interval.year())
        }
    }
}

/// The cars of a cut, highest price first, one page at a time.
struct MarketSold: Decodable, Equatable {
    struct Car: Decodable, Identifiable, Equatable {
        let id: UUID
        let year: Int?
        let make, model, title, image, house: String?
        let usd: Double
        let on: String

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
            return [house, day].compactMap { $0 }.joined(separator: " · ")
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

    static func fetch(from first: Date, to last: Date, _ path: [MarketStep], offset: Int) async throws -> MarketSold {
        let args = MarketSlice.arguments(["p_from": MarketSlice.key(first), "p_to": MarketSlice.key(last), "p_limit": "\(page)", "p_offset": "\(offset)"], path)
        let res = try await SupabaseService.client.rpc("market_slice_cars", params: args).execute()
        return try JSONDecoder().decode(Self.self, from: res.data)
    }
}

/// What the Sold page is about. One choice; everything on the page follows it.
@MainActor @Observable
final class MarketSales {
    struct Choice: Hashable {
        var range = MarketRange.w1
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
        let first, last: Date
        let path: [MarketStep]
        var cars = 0
    }

    private var kept: [Choice: MarketSlice] = [:]
    private var readAt = Date.distantPast
    private let read: (MarketRange, [MarketStep]) async throws -> MarketSlice
    private let readCars: (Date, Date, [MarketStep], Int) async throws -> MarketSold

    init(read: @escaping (MarketRange, [MarketStep]) async throws -> MarketSlice = MarketSlice.fetch,
         readCars: @escaping (Date, Date, [MarketStep], Int) async throws -> MarketSold = { try await MarketSold.fetch(from: $0, to: $1, $2, offset: $3) }) {
        self.read = read
        self.readCars = readCars
        #if DEBUG
        // Screenshot loop: NUKE_DEBUG_LEDGER_RANGE=1w|1m|3m|1y|5y|all, NUKE_DEBUG_LEDGER_MAKE=Porsche.
        let env = ProcessInfo.processInfo.environment
        choice.range = env["NUKE_DEBUG_LEDGER_RANGE"].flatMap(MarketRange.init(rawValue:)) ?? .w1
        if let make = env["NUKE_DEBUG_LEDGER_MAKE"], !make.isEmpty { choice.path = [MarketStep(key: make, name: make)] }
        #endif
    }

    /// The next answer is on its way: what is on the page is still about the last choice.
    var waiting: Bool { shown.map { $0.range != choice.range || $0.path != choice.path } ?? (failure == nil) }

    /// What the list should be about.
    var wanted: Listed? {
        guard let shown, let first = (bar.map { shown.bars[$0] } ?? shown.bars.first)?.first,
              let last = (bar.map { shown.bars[$0] } ?? shown.bars.last)?.last else { return nil }
        return Listed(first: first, last: last, path: shown.path, cars: shown.sum(bar).cars)
    }

    // MARK: Choosing

    /// Opened from the Market page: every make, at the period used last.
    func start() { choose(path: []) }
    func choose(_ range: MarketRange) { choice.range = range; failure = nil }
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
        if Date().timeIntervalSince(readAt) > 3_600 { kept = [:] }
        if let known = kept[wanted] ?? inside(wanted) { show { self.show(known) } }
        if kept[wanted] == nil {
            do {
                let answer = try await read(wanted.range, wanted.path)
                guard !Task.isCancelled, choice == wanted else { return }
                keep(answer, wanted)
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
        for range in [MarketRange.w1, .m1, .m3, .y1] {
            let ahead = Choice(range: range)
            guard kept[ahead] == nil else { continue }
            guard let answer = try? await read(range, []), !Task.isCancelled else { return }
            keep(answer, ahead)
        }
    }

    func refresh() async {
        kept = [:]
        listed = nil
        await follow()
        await list()
    }

    private func keep(_ answer: MarketSlice, _ choice: Choice) {
        if kept.isEmpty { readAt = Date() }
        kept[choice] = answer
    }

    /// The make's own numbers are already in the answer for every make, a family's in the make's.
    private func inside(_ choice: Choice) -> MarketSlice? {
        guard let last = choice.path.last else { return nil }
        let above = Choice(range: choice.range, path: choice.path.dropLast())
        return (kept[above] ?? inside(above))?.inside(last)
    }

    private func show(_ answer: MarketSlice) {
        // The bars of one period are the same days for every make, so a chosen day stays chosen on the way in and out.
        if shown?.range != answer.range || shown?.bars.first?.first != answer.bars.first?.first { bar = nil }
        shown = answer
    }

    /// The cars of what is on the page, from the top.
    func list() async {
        guard let wanted, wanted != listed else { return }
        guard wanted.cars > 0 else {
            (cars, middle, listed, next, carsFailure) = ([], nil, wanted, 0, nil)
            return
        }
        do {
            let page = try await readCars(wanted.first, wanted.last, wanted.path, 0)
            guard !Task.isCancelled, wanted == self.wanted else { return }
            (cars, middle, listed, next, carsFailure) = (page.cars, page.middle, wanted, MarketSold.page, nil)
        } catch {
            guard !Task.isCancelled, wanted == self.wanted else { return }
            (cars, middle, carsFailure) = ([], nil, ReadFailure.text(error, fallback: "The cars could not be read."))
        }
    }

    /// Pages are cut before private cars are left out, so a short page is not the last one.
    var hasMore: Bool { listed.map { next < $0.cars && next <= 6_000 } ?? false }

    func more() async {
        guard let listed, hasMore else { return }
        let from = next
        guard let page = try? await readCars(listed.first, listed.last, listed.path, from),
              !Task.isCancelled, listed == self.listed, from == next else { return }
        let known = Set(cars.map(\.id))
        cars += page.cars.filter { !known.contains($0.id) }
        next = from + MarketSold.page
    }
}
