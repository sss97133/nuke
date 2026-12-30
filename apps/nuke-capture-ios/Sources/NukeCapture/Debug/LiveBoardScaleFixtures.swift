// LiveBoardScaleFixtures.swift — generated boards at the size the phone meets in use, for the scroll and decode
// timings. Every row is made up from its index: no record of any car, seller or sale.
//   NUKE_FIXTURE_SCENARIO=live-scale
//   NUKE_FIXTURE_BAT_LOTS    Bring a Trailer rows (default 1,100)
//   NUKE_FIXTURE_HOUSE_LOTS  rows from the other houses (default 0)
//   NUKE_FIXTURE_FRAME_LOG   a file path: main-thread frame gaps are written there once a second

#if DEBUG
import Foundation
import QuartzCore

enum LiveBoardScaleFixtures {
    static let scenario = "live-scale"
    /// Three Bring a Trailer lots beside five from two other houses (one of them also on Bring a Trailer's board).
    /// NUKE_FIXTURE_HOUSES=fail refuses the second read; =slow answers it after twenty seconds;
    /// =bad-id gives the £41,500 lot an id that is no vehicle's. NUKE_FIXTURE_BAT=fail refuses the first.
    static let twoHouses = "live-two-houses"
    private static let makes = ["PORSCHE", "FORD", "CHEVROLET", "BMW", "MERCEDES-BENZ", "TOYOTA", "FERRARI", "JAGUAR",
                                "LAND ROVER", "DODGE", "ALFA ROMEO", "VOLKSWAGEN", "HONDA", "NISSAN", "CADILLAC"]
    private static let models = ["Coupe", "Convertible", "Sedan", "Pickup", "Wagon", "Roadster", "Targa"]
    static let houseColumns = ["id", "year", "make", "model", "current_bid", "ends_at", "updated_at", "listed_at",
                               "image_url", "no_reserve", "listing_url", "title", "house", "currency"]

    private static func count(_ key: String, _ fallback: Int) -> Int {
        ProcessInfo.processInfo.environment[key].flatMap(Int.init) ?? fallback
    }

    static func respond(_ name: String) -> Data? {
        FrameGapLog.startIfAsked()
        switch name {
        case "market_pulse_live": return bat(count("NUKE_FIXTURE_BAT_LOTS", 1_100))
        default: return nil
        }
    }

    /// The second read in any scenario: an empty board unless the scenario has one, so no other test meets a failure.
    static func respondHouses(_ scenario: String) -> (Int, Data) {
        if ProcessInfo.processInfo.environment["NUKE_FIXTURE_HOUSES"] == "fail" { return refused }
        switch scenario {
        case Self.scenario: return (200, houses(count("NUKE_FIXTURE_HOUSE_LOTS", 0)))
        case twoHouses: return (200, twoHouseBoard())
        default: return (200, houses(0))
        }
    }

    static func asking(_ args: [String: Any]) -> (Int, Data) {
        let clock = ISO8601DateFormatter()
        let now = Date()
        let hours = args["p_hours"] as? Int ?? 72
        let tier = args["p_tier"] as? String
        let sources = args["p_sources"] as? [String]
        if sources == ["ebay"] && tier == "5k_15k" { return (400, json(["message": "Unavailable"])) }
        let dimensions = [("ebay", "under_5k", 3450), ("craigslist", "under_5k", 4200),
                          ("craigslist", "5k_15k", 9600)]
        let selected = dimensions.prefix(hours == 24 ? 2 : 3)
        let rows: [[String: Any]] = selected.enumerated().compactMap { i, dimension -> [String: Any]? in
            let (site, bucket, price) = dimension
            guard tier == nil || tier == bucket, sources?.contains(site) != false else { return nil }
            return ["event_id": "ask-\(i)", "vehicle_id": "00000000-0000-4000-9000-00000000000\(i + 1)",
                    "year": 1972, "make": "Fixture", "model": "Roadster \(i)", "asking_price": price, "tier": bucket,
                    "source": site, "source_slug": site, "first_seen_at": clock.string(from: now.addingTimeInterval(-3600))]
        }
        let counts: [String: Any] = ["asks": selected.count, "priced": selected.count,
            "by_tier": ["under_5k": 2, "5k_15k": selected.count - 2],
            "by_source": ["ebay": 1, "craigslist": selected.count - 1]]
        return (200, json(["as_of": clock.string(from: now), "window_hours": hours,
                           "population_as_of": clock.string(from: now.addingTimeInterval(-120)),
                           "population": counts, "rows": rows, "matching": rows.count]))
    }

    static func respondTwoHouses(_ name: String, args: [String: Any]) -> (Int, Data)? {
        if name == "classified_ask_board", ProcessInfo.processInfo.environment["NUKE_FIXTURE_ASKS"] == "1" {
            return asking(args)
        }
        if let phase = ProcessInfo.processInfo.environment["NUKE_FIXTURE_DAY"],
           let answer = MarketDayFixtures.respond(name, phase: phase, args: args) { return answer }
        if ProcessInfo.processInfo.environment["NUKE_FIXTURE_WEEK"] == "1" {
            let now = Date()
            let clock = ISO8601DateFormatter()
            switch name {
            case "live_board_share": return (200, pairedWeeks())
            case "live_bid_tape":
                let bid: [String: Any] = [
                    "id": "test-porsche-bid", "event_kind": "bid", "house": "pcarmarket",
                    "vehicle_id": "00000000-0000-4000-9000-000000000002",
                    "source_url": "https://www.pcarmarket.com/auction/fixture-2", "currency": "USD",
                    "amount": 62_000, "bid_at": clock.string(from: now.addingTimeInterval(-240)),
                    "ingested_at": clock.string(from: now.addingTimeInterval(-180))
                ]
                var rows = [bid]
                if ProcessInfo.processInfo.environment["NUKE_FIXTURE_NEXT_BID"] == "1" {
                    var later = bid
                    later["id"] = "test-porsche-later"
                    later["amount"] = 64_000
                    later["bid_at"] = clock.string(from: now.addingTimeInterval(-120))
                    later["ingested_at"] = clock.string(from: now.addingTimeInterval(-90))
                    rows.append(later)
                }
                if ProcessInfo.processInfo.environment["NUKE_FIXTURE_HIGHS"] == "1" {
                    func high(_ id: String, _ amount: Int, _ count: Int, _ ago: Double) -> [String: Any] {
                        ["id": id, "event_kind": "bid_snapshot", "house": "collecting-cars",
                         "vehicle_id": "00000000-0000-4000-9000-000000000001",
                         "source_url": "https://collectingcars.com/for-sale/fixture-1", "currency": "GBP",
                         "clock_basis": "board_read", "bid_count": count, "amount": amount,
                         "bid_at": clock.string(from: now.addingTimeInterval(-ago)),
                         "ingested_at": clock.string(from: now.addingTimeInterval(2 - ago))]
                    }
                    rows += [high("test-jaguar-early", 41_000, 55, 600), high("test-jaguar-high", 41_500, 56, 30)]
                }
                return (200, json(["receipt_version": 2, "minutes": 30, "as_of": clock.string(from: now), "bids": rows]))
            case "market_day_read":
                let date = now.formatted(Date.ISO8601FormatStyle(timeZone: MarketDay.zone).year().month().day())
                return (200, json(["v": 1, "day": date, "timezone": MarketDay.zone.identifier, "as_of": clock.string(from: now),
                                   "met": 0, "unmet": 0, "unscored": 0, "no_reserve_sold": 0, "awaiting": 0,
                                   "state": "unknown", "houses": [], "days": []]))
            case "treemap_by_brand", "treemap_brand_market": return MarketDayFixtures.respond(name, phase: "closed")
            default: break
            }
        }
        guard name == "market_pulse_live" else { return nil }
        return ProcessInfo.processInfo.environment["NUKE_FIXTURE_BAT"] == "fail" ? refused : (200, bat(3))
    }

    /// Optional chart for gesture tests. Keep the ordinary two-house launch without history.
    private static func pairedWeeks() -> Data {
        FrameGapLog.startIfAsked()
        let clock = ISO8601DateFormatter()
        let end = Date()
        var points = [[Any]]()
        let gap = ProcessInfo.processInfo.environment["NUKE_FIXTURE_WEEK_PARTIAL"] == "1"
        for step in 0..<(336 * 4) where step < 48 * 4 || step.isMultiple(of: 4) {
            let at = clock.string(from: end.addingTimeInterval(-900 * Double(step)))
            let first = 25_000 + 500 * ((step / 4) % 31)
            let second = 62_000 + 100 * ((step / 4) % 79)
            points.append([at, "bringatrailer", first, 3, 2, first, gap && step < 3 ? 1 : 0])
            points.append([at, "pcarmarket", second, 2, 1, second, 0])
        }
        return json(["columns": ["taken_at", "house", "bid_usd", "lots", "lots_with_bid", "bid_usd_converted", "lots_unconverted"],
                     "points": points, "week_ago": [String: Any]()])
    }

    private static let refused = (400, Data(#"{"code":"fixture_read_error","message":"fixture read failed","details":null,"hint":null}"#.utf8))

    /// Two houses in the reader's own shape: pounds, euros, dollars, a lot with no bid, a house the board leaves out,
    /// and one lot id Bring a Trailer's `bat(3)` also lists.
    static func twoHouseBoard(now: Date = Date()) -> Data {
        let iso = ISO8601DateFormatter()
        func at(_ hours: Double) -> String { iso.string(from: now.addingTimeInterval(hours * 3_600)) }
        func row(_ id: String, _ year: Int, _ make: String, _ model: String, _ bid: Any, _ ends: Double,
                 _ noReserve: Bool, _ url: String, _ house: String, _ currency: Any) -> [Any] {
            [id, year, make, model, bid, at(ends), at(-0.05), at(-30), "https://fixture.nuke.invalid/lots/\(id)/cover.jpg",
             noReserve, url, "\(year) \(make) \(model)", house, currency]
        }
        let cc = "https://collectingcars.com/for-sale/fixture-", pc = "https://www.pcarmarket.com/auction/fixture-"
        let first = ProcessInfo.processInfo.environment["NUKE_FIXTURE_HOUSES"] == "bad-id" ? "lot-1" : "00000000-0000-4000-9000-000000000001"
        let rows: [[Any]] = [
            row(first, 1973, "Jaguar", "E-Type", 41_500, 0.05, false, cc + "1", "collecting-cars", "GBP"),
            row("00000000-0000-4000-9000-000000000002", 1989, "Porsche", "911", 62_000, 0.1, true, pc + "2", "pcarmarket", "USD"),
            row("00000000-0000-4000-9000-000000000003", 1991, "Lancia", "Delta", 38_250, 5, false, cc + "3", "collecting-cars", "eur"),
            row("00000000-0000-4000-9000-000000000004", 2004, "Porsche", "Boxster", NSNull(), 30, false, pc + "4", "pcarmarket", NSNull()),
            row("00000000-0000-4000-8000-000000000002", 1961, "Ford", "Convertible", 9_000, 40, false, pc + "5", "pcarmarket", "USD"),
            row("00000000-0000-4000-9000-000000000006", 1970, "Ford", "Escort", 12_000, 50, false, "https://fixture.nuke.invalid/6", "off-board-house", "GBP"),
        ]
        func house(_ slug: String, _ label: String, _ lots: Int, _ onBoard: Bool) -> [String: Any] {
            ["house": slug, "label": label, "lots": lots, "read_at": at(0), "on_board": onBoard]
        }
        return json(["columns": houseColumns, "auctions": rows,
                     "houses": [house("collecting-cars", "Collecting Cars", 2, true), house("pcarmarket", "PCARMARKET", 3,
                                    ProcessInfo.processInfo.environment["NUKE_FIXTURE_HOUSES"] != "pcar-withheld"),
                                house("off-board-house", "Off board", 1, false)]])
    }

    private static func json(_ value: Any) -> Data { (try? JSONSerialization.data(withJSONObject: value)) ?? Data("{}".utf8) }

    /// The twelve slots both boards share. Ends are spread over seven days from `now`.
    private static func shared(_ i: Int, of n: Int, id: String, listing: String, now: Date) -> [Any] {
        let iso = ISO8601DateFormatter()
        let make = makes[i % makes.count], model = models[i % models.count], year = 1960 + i % 60
        let ends = now.addingTimeInterval(600 + Double(i) * 7 * 86_400 / Double(max(n, 1)))
        return [id, year, make, model, i % 9 == 0 ? NSNull() : 1_000 + (i * 7_919) % 180_000,
                iso.string(from: ends), iso.string(from: now.addingTimeInterval(-60)),
                iso.string(from: now.addingTimeInterval(-Double(i % 500) * 3_600)),
                "https://fixture.nuke.invalid/lots/\(id)/cover.jpg", i % 3 == 0, listing,
                "\(year) \(make.capitalized) \(model) lot \(i)"]
    }

    static func bat(_ n: Int, now: Date = Date()) -> Data {
        let rows: [[Any]] = (0..<n).map { i in
            let p50 = 5_000 + (i * 6_007) % 150_000
            let row = shared(i, of: n, id: String(format: "00000000-0000-4000-8000-%012d", i + 1),
                             listing: "https://bringatrailer.com/listing/fixture-\(i)/", now: now)
            return row + (i % 2 == 0 ? [p50 * 8 / 10, p50, p50 * 13 / 10, "d", 12 + i % 60] as [Any]
                                     : [NSNull(), NSNull(), NSNull(), NSNull(), NSNull()])
        }
        return json(["v": 2, "columns": BoardContract.columns, "synced_at": ISO8601DateFormatter().string(from: now),
                     "source": "fixture", "auctions": rows])
    }

    /// Collecting Cars (GBP, EUR, AUD), PCarMarket and Cars & Bids (USD), in the shape market_pulse_live_houses returns.
    static func houses(_ n: Int, now: Date = Date()) -> Data {
        let slugs = ["collecting-cars", "pcarmarket", "cars-and-bids"]
        let labels = ["Collecting Cars", "PCarMarket", "Cars & Bids"]
        let hosts = ["https://collectingcars.com/for-sale/fixture-", "https://www.pcarmarket.com/auction/fixture-",
                     "https://carsandbids.com/auctions/fixture-"]
        let rows: [[Any]] = (0..<n).map { i in
            let h = i % 3
            let row = shared(i, of: n, id: String(format: "00000000-0000-4000-9000-%012d", i + 1),
                             listing: hosts[h] + "\(i)", now: now)
            return row + [slugs[h], h == 0 ? ["GBP", "EUR", "AUD"][(i / 3) % 3] : "USD"] as [Any]
        }
        let at = ISO8601DateFormatter().string(from: now)
        let list: [[String: Any]] = n == 0 ? [] : slugs.indices.map { h in
            ["house": slugs[h], "label": labels[h], "lots": rows.filter { $0[12] as? String == slugs[h] }.count,
             "read_at": at, "on_board": true]
        }
        return json(["columns": houseColumns, "houses": list, "auctions": rows])
    }
}

/// Main-thread frame gaps while a fixture screen is used. A gap over one frame is time the screen stood still.
@MainActor final class FrameGapLog: NSObject {
    private static var shared: FrameGapLog?
    private let path: String
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0, wrote: CFTimeInterval = 0
    private var frames = 0
    private var gaps: [Double] = []
    /// Seconds since the log began, for each gap.
    private var at: [Double] = []
    private let began = CACurrentMediaTime()

    nonisolated static func startIfAsked() {
        guard let path = ProcessInfo.processInfo.environment["NUKE_FIXTURE_FRAME_LOG"], !path.isEmpty else { return }
        Task { @MainActor in
            guard shared == nil else { return }
            shared = FrameGapLog(path: path)
        }
    }

    private init(path: String) {
        self.path = path
        super.init()
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        if last > 0 {
            frames += 1
            let ms = (now - last) * 1_000
            if ms > 25 { gaps.append(ms); at.append(now - began) }
        }
        last = now
        guard now - wrote > 1 else { return }
        wrote = now
        let sorted = zip(gaps, at).sorted { $0.0 > $1.0 }
        let out: [String: Any] = ["frames": frames, "gaps_over_25ms": gaps.count, "gaps_over_100ms": gaps.filter { $0 > 100 }.count,
                                  "stood_still_ms": Int(gaps.reduce(0) { $0 + $1 - 16.7 }),
                                  "longest_ms": sorted.prefix(5).map { Int($0.0) },
                                  "longest_at_s": sorted.prefix(5).map { ($0.1 * 10).rounded() / 10 }]
        try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys]).write(to: URL(fileURLWithPath: path))
    }
}
#endif
