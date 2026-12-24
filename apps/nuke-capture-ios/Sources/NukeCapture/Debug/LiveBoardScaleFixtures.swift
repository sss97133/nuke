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
        case "market_pulse_live_houses": return houses(count("NUKE_FIXTURE_HOUSE_LOTS", 0))
        default: return nil
        }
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
            if ms > 25 { gaps.append(ms) }
        }
        last = now
        guard now - wrote > 1 else { return }
        wrote = now
        let sorted = gaps.sorted(by: >)
        let out: [String: Any] = ["frames": frames, "gaps_over_25ms": gaps.count, "gaps_over_100ms": gaps.filter { $0 > 100 }.count,
                                  "stood_still_ms": Int(gaps.reduce(0) { $0 + $1 - 16.7 }),
                                  "longest_ms": sorted.prefix(5).map { Int($0) }]
        try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys]).write(to: URL(fileURLWithPath: path))
    }
}
#endif
