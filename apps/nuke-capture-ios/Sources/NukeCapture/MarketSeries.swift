// MarketSeries.swift — live_board_share, the quarter-hour open auction readings.
// These are the sums of high bids on open lots. A close can take money off the board.
import Foundation
import Supabase

struct MarketSeries {
    /// Offset in the reader's UTC timeline. Both traces retain their original source times.
    static let weekLength: TimeInterval = 7 * 86400

    struct Point: Identifiable, Equatable {
        let time: Date
        let dollars: Double
        let lots: Int
        let segment: Int
        /// Already counted in the lots. Missing high bids have no USD equivalent.
        /// Nil is a legacy reading without the coverage field.
        var omitted: Int? = nil
        var partial: Bool { (omitted ?? 0) > 0 }
        var omission: String? {
            guard let omitted, omitted > 0 else { return nil }
            return NukeDisplay.count(omitted, "bid") + " left out"
        }
        var id: Date { time }

        func value(lots: Bool) -> Double { lots ? Double(self.lots) : dollars }
    }

    struct Line: Equatable {
        let houses: [String]
        let points: [Point]
        let earlier: [Point]
        let week: Point?
        var last: Point { points[points.count - 1] }  // a line is made only for a house in the last reading

        func point(at time: Date) -> Point? { points.last { $0.time == time } }

        /// Prefer the same time seven days ago, falling back to the reader’s reference at the head. History can be sparse
        /// (hourly vs quarter-hourly). Never fill in a reference across a missing reading.
        func reference(at time: Date) -> Point? {
            if time == last.time { return week }
            let wanted = time.addingTimeInterval(-weekLength)
            return earlier.last { $0.time == wanted }
        }

        func replacingReference(_ reference: Point?) -> Line {
            Line(houses: houses, points: points, earlier: earlier, week: reference)
        }

        func comparison(at time: Date) -> Comparison {
            Comparison(previous: reference(at: time), current: point(at: time))
        }

        func change(inLots: Bool, at point: Point? = nil) -> Double? {
            comparison(at: (point ?? last).time).change(inLots: inLots)
        }

        // A line mark needs a neighbor. Keep a single confirmed reading between two gaps visible.
        static func isolated(in readings: [Point]) -> [Point] {
            readings.indices.compactMap { i in
                let point = readings[i]
                if i > 0 && readings[i - 1].segment == point.segment { return nil }
                if i + 1 < readings.count && readings[i + 1].segment == point.segment { return nil }
                return point
            }
        }

        // Pin a real sample, never a point between readings or on the other side of a gap.
        func nearest(to cursor: Date) -> Point? {
            let closest = points.min { abs($0.time.timeIntervalSince(cursor)) < abs($1.time.timeIntervalSince(cursor)) }
            guard let closest, abs(closest.time.timeIntervalSince(cursor)) <= 1800 else { return nil }
            return closest
        }
    }

    struct Comparison {
        let previous: Point?
        let current: Point?

        var bidGap: String? {
            if let note = current?.omission { return note }
            return previous?.partial == true ? "Prior total partial" : nil
        }

        func difference(inLots: Bool) -> Double? {
            guard let previous, let current, inLots || bidGap == nil else { return nil }
            return current.value(lots: inLots) - previous.value(lots: inLots)
        }

        func change(inLots: Bool) -> Double? {
            guard let previous, let current, inLots || bidGap == nil else { return nil }
            let prior = previous.value(lots: inLots)
            guard prior > 0 else { return nil }
            return current.value(lots: inLots) / prior - 1
        }
    }

    let total: Line
    let byHouse: [String: Line]
    var ordered: [String] {
        total.houses.sorted {
            let a = byHouse[$0]?.last.dollars ?? 0, b = byHouse[$1]?.last.dollars ?? 0
            return a == b ? $0 < $1 : a > b
        }
    }

    private struct Response: Decodable {
        let columns: [String]
        let points: [Row]
        let week_ago: [String: Week]
    }
    private struct Week: Decodable {
        let at: String
        let lots: Int
        let bid_usd_converted: Double?
        let lots_unconverted: Int?
    }
    private struct Row: Decodable {
        let at, house: String
        let lots: Int
        let usd: Double?
        let omitted: Int?

        init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            at = try c.decode(String.self)
            house = try c.decode(String.self)
            _ = try c.decode(AnyValue.self)
            lots = try c.decode(Int.self)
            _ = try c.decode(AnyValue.self)
            usd = try c.decodeIfPresent(Double.self)
            omitted = c.isAtEnd ? nil : try? c.decodeIfPresent(Int.self)
        }
    }

    init(data: Data, retaining prior: Self? = nil) throws {
        let wire = try JSONDecoder().decode(Response.self, from: data)
        let fields = ["taken_at", "house", "bid_usd", "lots", "lots_with_bid", "bid_usd_converted"]
        let invalid = URLError(.cannotParseResponse)
        guard wire.columns.starts(with: fields) else { throw invalid }
        let hasCoverage = wire.columns.dropFirst(fields.count).first == "lots_unconverted"
        func omissions(_ all: [Int?]) -> Int? {
            let known = all.compactMap { $0 }
            let missed = known.reduce(0, +)
            return missed > 0 || known.count == all.count ? missed : nil
        }
        let grouped = Dictionary(grouping: wire.points, by: \.at)
        var readings: [(Date, [String: Row])] = []
        for (at, rows) in grouped {
            guard let time = ProfileClock.date(at) else { throw invalid }
            var keyed = [String: Row]()
            for row in rows {
                guard !row.house.isEmpty, (0...Int(Int32.max)).contains(row.lots),
                      !hasCoverage || row.omitted.map({ (0...row.lots).contains($0) }) != false,
                      keyed.updateValue(row, forKey: row.house) == nil else { throw invalid }
            }
            readings.append((time, keyed))
        }
        readings.sort { $0.0 < $1.0 }
        guard let (end, current) = readings.last, !current.isEmpty else { throw invalid }

        // week_ago is relative to the request clock. It can advance before the next snapshot.
        // Prefer a complete historical match for the reading itself, across the entire roster.
        let split = end.addingTimeInterval(-Self.weekLength)
        let exact = readings.first { $0.0 == split }?.1
        let sameClock = current.keys.allSatisfy { house in
            guard let amount = exact?[house]?.usd else { return false }
            return amount.isFinite && amount >= 0
        }

        // Hold the current houses fixed for the whole line. A missing house breaks the line instead of
        // producing a drop. Only the server's converted-dollar column can cross currencies.
        func line(_ houses: [String]) throws -> Line {
            var points = [Point]()
            var segment = 0
            var interrupted = false
            for (time, bucket) in readings {
                let rows = houses.compactMap { bucket[$0] }
                let bids = rows.compactMap(\.usd).filter { $0.isFinite && $0 >= 0 }
                guard bids.count == houses.count else { interrupted = true; continue }
                // The server retains quarter-hours for two days, then one observation per hour.
                if let prev = points.last?.time {
                    let step: TimeInterval = end.timeIntervalSince(prev) < 47 * 3600 ? 900 : 3600
                    if interrupted || time.timeIntervalSince(prev) > step * 1.25 { segment += 1 }
                }
                interrupted = false
                let dollars = bids.reduce(0, +)
                guard Int(exactly: dollars.rounded()) != nil else { throw invalid }
                points.append(Point(time: time, dollars: dollars, lots: rows.map(\.lots).reduce(0, +),
                                    segment: segment, omitted: hasCoverage ? omissions(rows.map(\.omitted)) : nil))
            }
            guard points.last?.time == end else { throw invalid }
            let previous: [Point] = houses.compactMap { house in
                guard let w = wire.week_ago[house], let at = ProfileClock.date(w.at),
                      abs(end.timeIntervalSince(at) - Self.weekLength) <= 5400,
                      let dollars = w.bid_usd_converted, dollars.isFinite, dollars >= 0,
                      (0...Int(Int32.max)).contains(w.lots),
                      w.lots_unconverted.map({ (0...w.lots).contains($0) }) != false else { return nil }
                return Point(time: at, dollars: dollars, lots: w.lots, segment: 0, omitted: w.lots_unconverted)
            }
            var week: Point?
            // Never compare this week's whole roster to a subset or a mixture of different clocks.
            if let time = previous.first?.time, previous.count == houses.count, previous.allSatisfy({ $0.time == time }) {
                let dollars = previous.map(\.dollars).reduce(0, +)
                if Int(exactly: dollars.rounded()) != nil {
                    week = Point(time: time, dollars: dollars,
                                 lots: previous.map(\.lots).reduce(0, +), segment: 0,
                                 omitted: omissions(previous.map(\.omitted)))
                }
            }
            let current = points.filter { $0.time > split }
            let start = split.addingTimeInterval(-Self.weekLength)
            let earlier = points.filter { $0.time > start && $0.time <= split }
            return Line(houses: houses, points: current, earlier: earlier, week: sameClock ? earlier.last : week)
        }
        let keys = current.keys.sorted()
        let all = try line(keys)
        let venues = try Dictionary(uniqueKeysWithValues: keys.map { ($0, try line([$0])) })
        // Checking again within a quarter-hour can move week_ago while the board stands still.
        // Keep a closer comparison already read for this instant, only with the same full roster
        // and a valid reference on both reads. Always accept corrections to the same timestamp.
        if let prior, prior.total.houses == keys, prior.total.last.time == end,
           let old = prior.total.week, let next = all.week, old.time != next.time,
           abs(old.time.timeIntervalSince(split)) <= abs(next.time.timeIntervalSince(split)) {
            total = all.replacingReference(old)
            byHouse = Dictionary(uniqueKeysWithValues: venues.map { key, venue in
                (key, venue.replacingReference(prior.byHouse[key]?.week))
            })
        } else {
            total = all
            byHouse = venues
        }
    }

    static func fetch(retaining prior: Self? = nil) async throws -> Self {
        let res = try await SupabaseService.client.rpc("live_board_share", params: ["p_hours": 336]).execute()
        return try Self(data: res.data, retaining: prior)
    }
}
