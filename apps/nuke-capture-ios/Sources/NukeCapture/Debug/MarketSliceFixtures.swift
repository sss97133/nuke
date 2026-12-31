// MarketSliceFixtures.swift — market_slice() and market_slice_cars() answered from one small list of made-up sales, cut
// the way the database cuts them, so a test can hold the page's total, bars, map and cars against each other.
#if DEBUG
import Foundation

enum MarketSliceFixtures {
    /// NUKE_FIXTURE_SLICE: "fail-1y" refuses that period; "slow" answers after two seconds; "early" is a day that has not
    /// sold anything yet.
    static func respond(_ name: String, _ args: [String: Any]) -> (Int, Data)? {
        let mode = ProcessInfo.processInfo.environment["NUKE_FIXTURE_SLICE"] ?? ""
        let path = ["p_brand", "p_family_key", "p_model_key"].compactMap { args[$0] as? String }
        switch name {
        case "market_slice":
            let period = args["p_period"] as? String ?? "1w"
            if mode == "fail-1y", period == "1y" { return (500, Data(#"{"message":"fixture"}"#.utf8)) }
            return (200, json(slice(period, path, sold: mode == "early" ? 0 : todays.count)))
        case "market_slice_cars":
            guard let from = MarketSlice.day(args["p_from"]), let to = MarketSlice.day(args["p_to"]) else { return (200, Data("null".utf8)) }
            let limit = Int("\(args["p_limit"] ?? 24)") ?? 24, offset = Int("\(args["p_offset"] ?? 0)") ?? 0
            return (200, json(cars(from, to, path, limit, offset, hour: args["p_hour"] as? String)))
        default: return nil
        }
    }

    struct Sale {
        let id: Int
        let make, family, model: String
        let dollars: Int
        let day: Date
        /// Today's sales have a time, unless their house gave none.
        var at: Date?
        var keys: [String] { [make, family, model] }
    }

    static let through = MarketSlice.day("2026-12-29")!
    static let today = MarketSlice.day("2026-12-30")!

    /// Today in the order it sold: two in the small hours, three at a hall that gives the day and no time, and the afternoon.
    static let todays: [Sale] = {
        let rows: [(make: String, family: String, model: String, dollars: Int, hour: Double?)] = [
            ("Ford", "Mustang", "Mustang GT", 28_250, 5.7), ("Porsche", "Cayenne", "Cayenne S", 24_000, 6.2), ("Packard", "Twelve", "Twelve", 310_000, nil),
            ("Packard", "Twelve", "Twelve", 190_000, nil), ("Ford", "Bronco", "Bronco", 81_000, nil), ("Porsche", "911", "911 Turbo", 148_000, 18.1),
            ("Porsche", "911", "911 GT3", 201_500, 18.4), ("Chevrolet", "Corvette", "Corvette", 57_000, 18.6), ("Ford", "Mustang", "Mustang GT", 33_500, 18.9),
            ("Porsche", "Boxster", "Boxster", 17_250, 19.1), ("Chevrolet", "K5 Blazer", "K5 Blazer", 52_000, 19.5), ("Porsche", "911", "911 Turbo", 96_000, 20.2)
        ]
        return rows.enumerated().map { i, row in
            Sale(id: 9_001 + i, make: row.make, family: row.family, model: row.model, dollars: row.dollars, day: today,
                 at: row.hour.map { today.addingTimeInterval($0 * 3_600) })
        }
    }()

    /// Three makes sold this week. Packard and Duesenberg were last sold years ago: they are in All and not in the week.
    static let sales: [Sale] = {
        let kinds: [(make: String, family: String, model: String, dollars: Int, every: Int, last: Int)] = [
            ("Porsche", "911", "911 Turbo", 152_000, 2, 0), ("Porsche", "911", "911 GT3", 214_000, 5, 1), ("Porsche", "Cayenne", "Cayenne S", 27_000, 3, 0),
            ("Porsche", "Boxster", "Boxster", 18_500, 40, 45), ("Ford", "Mustang", "Mustang GT", 31_000, 1, 0), ("Ford", "Bronco", "Bronco", 74_000, 4, 2),
            ("Chevrolet", "Corvette", "Corvette", 61_000, 2, 1), ("Chevrolet", "K5 Blazer", "K5 Blazer", 48_500, 9, 3),
            ("Packard", "Twelve", "Twelve", 265_000, 600, 1_900), ("Duesenberg", "Model J", "Model J", 1_450_000, 900, 2_500)
        ]
        var out: [Sale] = []
        for kind in kinds {
            var back = kind.last
            while back < 5_000 {
                let day = MarketSlice.calendar.date(byAdding: .day, value: -back, to: through)!
                out.append(Sale(id: out.count + 1, make: kind.make, family: kind.family, model: kind.model, dollars: kind.dollars + (back * 7_919) % 9_000,
                                day: day, at: day.addingTimeInterval(Double(14 + (out.count + 1) % 9) * 3_600 + 720)))
                back += kind.every + back / 40
            }
        }
        return out
    }()

    /// The bars of a period as the database counts them back from the last day: first and last day of each.
    static func bars(_ period: String) -> (unit: String, days: [(Date, Date)]) {
        let calendar = MarketSlice.calendar
        func back(_ days: Int) -> Date { calendar.date(byAdding: .day, value: -days, to: through)! }
        switch period {
        case "1w", "1m": return ("day", (0..<(period == "1w" ? 7 : 30)).reversed().map { (back($0), back($0)) })
        case "3m", "1y": return ("week", (0..<(period == "3m" ? 13 : 52)).reversed().map { (back($0 * 7 + 6), back($0 * 7)) })
        default:
            let unit: Calendar.Component = period == "5y" ? .month : .year
            let this = calendar.dateInterval(of: unit, for: through)!.start
            return (period == "5y" ? "month" : "year", (0..<(period == "5y" ? 60 : 28)).reversed().map { n in
                let first = calendar.date(byAdding: unit, value: -n, to: this)!
                return (first, min(through, calendar.date(byAdding: .day, value: -1, to: calendar.date(byAdding: unit, value: 1, to: first)!)!))
            })
        }
    }

    private static func inside(_ sale: Sale, _ path: [String]) -> Bool { zip(sale.keys, path).allSatisfy(==) }

    /// `sold`: how many of today's sales are in. Before the first, today is the last finished day.
    static func slice(_ period: String, _ path: [String], sold: Int = todays.count) -> [String: Any] {
        guard period != "1d" else {
            let day = sold > 0 ? today : through
            // Bar 0 is what sold without a time.
            let hours: [[Any]] = [[NSNull(), NSNull()]] + (0..<24).map { hour in [hour, hour + 1].map { day.addingTimeInterval(Double($0) * 3_600).formatted(.iso8601) } }
            var answer = cut("1d", "hour", day, hours, path, sold > 0 ? Array(todays.prefix(sold)) : sales.filter { $0.day == day }) { sale in
                sale.at.map { 1 + Int($0.timeIntervalSince(day) / 3_600) } ?? 0
            }
            answer["running"] = sold > 0
            return answer
        }
        let (unit, days) = bars(period)
        return cut(period, unit, through, days.map { [MarketSlice.key($0.0), MarketSlice.key($0.1)] }, path, sales) { sale in
            days.firstIndex { sale.day >= $0.0 && sale.day <= $0.1 }
        }
    }

    private static func cut(_ period: String, _ unit: String, _ through: Date, _ edges: [[Any]], _ path: [String], _ sales: [Sale], bar: (Sale) -> Int?) -> [String: Any] {
        let kept = sales.compactMap { sale in inside(sale, path) ? bar(sale).map { (bar: $0, sale: sale) } : nil }
        func cells(_ rows: [(bar: Int, sale: Sale)]) -> [[Any]] {
            Dictionary(grouping: rows, by: \.bar).sorted { $0.key < $1.key }.map { [$0.key, $0.value.count, $0.value.reduce(0) { $0 + $1.sale.dollars }] }
        }
        // One level below the choice, and what is inside that. A chosen model holds only itself.
        let level = min(path.count, 2), deeper = path.count < 2
        let groups: [[Any]] = Dictionary(grouping: kept) { $0.sale.keys[level] }.sorted { $0.key < $1.key }.map { key, rows in
            [key, key, deeper ? Dictionary(grouping: rows) { $0.sale.keys[level + 1] }.sorted { $0.key < $1.key }.map { [$0.key, $0.key, cells($0.value)] as [Any] }
                : [[NSNull(), NSNull(), cells(rows)] as [Any]]]
        }
        let each: [[Any]] = edges.enumerated().map { i, edge in
            let rows = kept.filter { $0.bar == i }
            return edge + [rows.count, rows.reduce(0) { $0 + $1.sale.dollars }]
        }
        return ["v": 1, "period": period, "unit": unit, "through": MarketSlice.key(through), "as_of": "2026-12-30T10:10:17+00:00",
                "n": kept.count, "usd": kept.reduce(0) { $0 + $1.sale.dollars }, "bars": each, "groups": groups, "unnamed_groups": 0]
    }

    /// `hour`: when it starts, or "-infinity" for what sold without a time.
    static func cars(_ from: Date, _ to: Date, _ path: [String], _ limit: Int, _ offset: Int, hour: String? = nil, sold: Int = todays.count) -> [String: Any] {
        let live = from == today || hour != nil
        let rows = (sales + todays.prefix(sold)).filter { sale in
            guard sale.day >= from, sale.day <= to, inside(sale, path) else { return false }
            guard let hour else { return true }
            guard let start = MarketSlice.time(hour) else { return sale.at == nil }
            return sale.at.map { $0 >= start && $0 < start.addingTimeInterval(3_600) } ?? false
        }.sorted { ($0.dollars, $0.id) > ($1.dollars, $1.id) }
        let prices = rows.map(\.dollars).sorted()
        func at(_ share: Double) -> Int { prices[max(0, Int((share * Double(prices.count)).rounded(.up)) - 1)] }
        return ["v": 1, "n": rows.count, "usd": prices.reduce(0, +), "offset": offset, "middle": prices.isEmpty ? NSNull() : [at(0.25), at(0.5), at(0.75)],
                "cars": rows.dropFirst(offset).prefix(limit).map { sale in
                    var car: [String: Any] = ["id": String(format: "00000000-0000-4000-a000-%012d", sale.id), "year": 1972, "make": sale.make, "model": sale.model,
                                              "usd": sale.dollars, "on": MarketSlice.key(sale.day), "house": sale.at == nil ? "Mecum" : "Bring a Trailer"]
                    if live, let at = sale.at { car["at"] = at.formatted(.iso8601) }
                    return car
                }]
    }

    private static func json(_ value: Any) -> Data { try! JSONSerialization.data(withJSONObject: value) }
}
#endif
