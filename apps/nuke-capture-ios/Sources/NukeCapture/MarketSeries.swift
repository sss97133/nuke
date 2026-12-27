// MarketSeries.swift — live_board_share, the quarter-hour open auction readings.
// These are the sums of high bids on open lots. A close can take money off the board.
import Foundation
import Supabase

struct MarketSeries {
    struct Point: Identifiable {
        let time: Date
        let dollars: Double
        let lots: Int
        let segment: Int
        var id: Date { time }
    }

    struct Line {
        let houses: [String]
        let points: [Point]
        let week: Point?
        var last: Point { points[points.count - 1] }  // a line is made only for a house in the last reading

        func change(inLots: Bool) -> Double? {
            guard let week else { return nil }
            let prior = inLots ? Double(week.lots) : week.dollars
            guard prior > 0 else { return nil }
            return (inLots ? Double(last.lots) : last.dollars) / prior - 1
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
    }
    private struct Row: Decodable {
        let at, house: String
        let lots: Int
        let usd: Double?

        init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            at = try c.decode(String.self)
            house = try c.decode(String.self)
            _ = try c.decode(AnyValue.self)
            lots = try c.decode(Int.self)
            _ = try c.decode(AnyValue.self)
            usd = try c.decodeIfPresent(Double.self)
        }
    }

    init(data: Data) throws {
        let wire = try JSONDecoder().decode(Response.self, from: data)
        let fields = ["taken_at", "house", "bid_usd", "lots", "lots_with_bid", "bid_usd_converted"]
        let invalid = URLError(.cannotParseResponse)
        guard wire.columns.starts(with: fields) else { throw invalid }
        let grouped = Dictionary(grouping: wire.points, by: \.at)
        var readings: [(Date, [String: Row])] = []
        for (at, rows) in grouped {
            guard let time = ProfileClock.date(at) else { throw invalid }
            var keyed = [String: Row]()
            for row in rows {
                guard !row.house.isEmpty, (0...Int(Int32.max)).contains(row.lots),
                      keyed.updateValue(row, forKey: row.house) == nil else { throw invalid }
            }
            readings.append((time, keyed))
        }
        readings.sort { $0.0 < $1.0 }
        guard let (end, current) = readings.last, !current.isEmpty else { throw invalid }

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
                points.append(Point(time: time, dollars: bids.reduce(0, +), lots: rows.map(\.lots).reduce(0, +), segment: segment))
            }
            guard points.last?.time == end else { throw invalid }
            let previous: [Point] = houses.compactMap { house in
                guard let w = wire.week_ago[house], let at = ProfileClock.date(w.at),
                      abs(end.timeIntervalSince(at) - 7 * 86400) <= 5400,
                      let dollars = w.bid_usd_converted, dollars.isFinite, dollars >= 0,
                      (0...Int(Int32.max)).contains(w.lots) else { return nil }
                return Point(time: at, dollars: dollars, lots: w.lots, segment: 0)
            }
            var week: Point?
            // Never compare this week's whole roster to a subset or a mixture of different clocks.
            if let time = previous.first?.time, previous.count == houses.count, previous.allSatisfy({ $0.time == time }) {
                week = Point(time: time, dollars: previous.map(\.dollars).reduce(0, +),
                             lots: previous.map(\.lots).reduce(0, +), segment: 0)
            }
            return Line(houses: houses, points: points, week: week)
        }
        let keys = current.keys.sorted()
        total = try line(keys)
        byHouse = try Dictionary(uniqueKeysWithValues: keys.map { ($0, try line([$0])) })
    }

    static func fetch() async throws -> Self {
        let res = try await SupabaseService.client.rpc("live_board_share", params: ["p_hours": 168]).execute()
        return try Self(data: res.data)
    }
}
