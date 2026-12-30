// MarketDayFixtures.swift — one real results day (29 December 2026) replayed at three moments: before its first close,
// half way, and finished. Public counts only: closing times, result codes and sales per make.
#if DEBUG
import Foundation

enum MarketDayFixtures {
    /// `NUKE_FIXTURE_DAY`: before, open or closed.
    static func respond(_ name: String, phase: String, args: [String: Any] = [:], now: Date = Date()) -> (Int, Data)? {
        switch name {
        case "market_day_read": return (200, day(phase, now: now, start: launched))
        case "market_day_cars": return ProcessInfo.processInfo.environment["NUKE_FIXTURE_CARS"] == "missing"
            ? (404, json(["code": "PGRST202", "message": "Could not find the function"]))
            : (200, cars(phase, day: args["p_day"] as? String, now: now, start: launched))
        case "treemap_by_brand": return (200, json(makes.map { ["name": $0[0], "count": Int($0[1])!, "value": Int($0[2])!] }))
        case "treemap_brand_market":
            return (200, json(makes.map { ["brand": $0[0], "name": $0[0], "sold": Int($0[1])!, "usd": Int($0[2])!, "sold_12m": Int($0[3])!,
                                           "sold_prior_12m": Int($0[4])!, "dated": Int($0[5])!, "sold_any": Int($0[1])!, "offered": Int($0[1])!,
                                           "usd_12m": 0, "usd_prior_12m": 0] }))
        default: return nil
        }
    }

    /// The day's lots at the moment the phase names: closing time and letter. Both readers start from the same second.
    private static let launched = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded())
    private static func lots(_ phase: String, now: Date, start: Date) -> [(ends: Date, code: String)] {
        let codes: [(TimeInterval, String)] = lots.split(separator: " ").map { (TimeInterval($0.dropLast())!, String($0.last!)) }
        let span = codes.last!.0
        let first = phase == "before" ? start.addingTimeInterval(13_872) : phase == "open" ? start.addingTimeInterval(-span / 2)
            : start.addingTimeInterval(-span - 3_600)
        return codes.map { after, result in
            let ends = first.addingTimeInterval(after)
            return (ends, ends <= now ? result : result == "n" ? "q" : "o")
        }
    }

    private static func date(_ back: Int, _ now: Date) -> String {
        now.addingTimeInterval(-86_400 * Double(back)).formatted(Date.ISO8601FormatStyle(timeZone: MarketDay.zone).year().month().day())
    }

    /// The same lots with made-up cars. Every ninth is one the public may not open, so it has a square and no card.
    static func cars(_ phase: String, day: String?, now: Date, start: Date) -> Data {
        let clock = ISO8601DateFormatter()
        let today = day == nil || day == date(0, now)
        let rows: [[String: Any]] = lots(today ? phase : "closed", now: now, start: start).enumerated().compactMap { i, lot in
            guard i % 9 != 4 else { return nil }
            let name = names[(today ? i : i * 7 + 3) % names.count]
            var row: [String: Any] = ["lot": String(format: "00000000-0000-4000-a000-%012d", i), "id": String(format: "00000000-0000-4000-b000-%012d", i),
                                      "ends": clock.string(from: lot.ends), "code": lot.code, "source": "bat", "year": 1958 + (i * 13) % 66,
                                      "make": name.0, "model": name.1, "image": "https://fixture.nuke.invalid/photo.png"]
            if i % 11 != 5 { row["price"] = 6_500 + (i * 7_919) % 90_000; row["currency"] = "USD" }
            return row
        }
        return json(["v": 1, "as_of": clock.string(from: now), "day": day ?? date(0, now), "cars": rows])
    }
    private static let names = [("Porsche", "911 Carrera Coupe"), ("Chevrolet", "Corvette Convertible 4-Speed"), ("Ford", "Bronco"), ("Toyota", "Land Cruiser FJ40"),
                                ("Mercedes-Benz", "280SL"), ("BMW", "M3 Coupe 6-Speed"), ("Jaguar", "E-Type Series 1 4.2 Roadster"), ("GMC", "K1500 Sierra Classic"),
                                ("Alfa Romeo", "Giulia Sprint GT Veloce"), ("Land Rover", "Defender 90"), ("Honda", "S2000")]

    static func day(_ phase: String, now: Date, start: Date? = nil) -> Data {
        let clock = ISO8601DateFormatter()
        var counts = [String: Int]()
        let rows: [[Any]] = lots(phase, now: now, start: start ?? now).map { ends, code in
            counts[code, default: 0] += 1
            return [clock.string(from: ends), code]
        }
        func date(_ back: Int) -> String { Self.date(back, now) }
        let states = ["U": "up", "u": "up_slight", "n": "normal", "d": "down_slight", "D": "down", "e": "early", "x": "unknown"]
        let past: [[Any]] = days.split(separator: " ").map {
            let part = $0.split(separator: ":").map(String.init)
            return [date(Int(part[0])!), Int(part[1])!, Int(part[2])!, states[part[3]]!]
        }
        let met = counts["s"] ?? 0, unmet = counts["u"] ?? 0
        return json(["v": 1, "day": date(0), "timezone": MarketDay.zone.identifier, "as_of": clock.string(from: now),
                     "weekday": now.formatted(Date.FormatStyle(timeZone: MarketDay.zone).weekday(.wide)),
                     "met": met, "unmet": unmet, "unscored": 0, "no_reserve_sold": counts["n"] ?? 0, "awaiting": 0,
                     "upcoming": counts["o"] ?? 0, "upcoming_no_reserve": counts["q"] ?? 0,
                     "usual_share": 0.6089, "state": met + unmet == 0 ? "unknown" : "down", "houses": [], "lots": rows, "days": past] as [String: Any])
    }

    private static func json(_ value: Any) -> Data { try! JSONSerialization.data(withJSONObject: value) }

    /// Seconds after the first close, then the reader's code.
    private static let lots = """
        0n 113u 146s 277s 397s 545s 555n 642u 683u 725s 736n 736s 739s 823s 992u 1106n 1177u 1229u \
        1303s 1351s 1398s 1454n 1477u 1537u 1537u 1657s 1717s 1741s 1777u 1885n 2027u 2088n 2088n 2096s 2137n 2174s \
        2369n 2694u 2705s 2707n 2737u 2746u 2797u 2834u 2864s 2913n 2917n 2917u 3028n 3172u 3187u 3210n 3301n 3457u \
        3491u 3595n 3606u 3629u 3637u 3699s 3775s 3802u 3823u 3916n 3937n 4109n 4117u 4128u 4192n 4314n 4315s 4318u \
        4334s 4357n 4363u 4419n 4425n 4568s 4588s 4597u 4669u 4858n 4897u 4980u 4992n 5194s 5229n 5374s 5488n 5500s \
        5537n 5551u 5557s 5589u 5617n 5768s 5810s 5822s 5829u 5835s 5846u 6005s 6031u 6069n 6310u 6315s 6338n 6567n \
        6598s 6612u 6757s 6808s 6866u 6930u 6957s 7003s 7021s 7117n 7208u 7237u 7321s 7477n 7527s 7536u 7746s 7796s \
        7848s 7857s 7889u 7928u 8106s 8130n 8132u 8157u 8160u 8231u 8263n 8291u 8377n 8423s 8557s 8617s 8640u 8721s \
        8757u 8785n 8802n 9363s 9536s 9915s\

        """

    /// Days back, met, not met, state.
    private static let days = """
        30:22:9:u 29:65:65:d 28:57:57:d 27:196:79:U 26:246:93:U 25:218:101:u 24:13:5:e 23:11:2:e 22:65:62:d 21:91:61:u \
        20:93:77:d 19:94:69:u 18:85:67:u 17:27:26:d 16:24:7:u 15:65:48:d 14:73:51:u 13:85:70:d 12:76:63:d 11:69:73:d \
        10:39:27:u 9:22:19:d 8:81:50:u 7:105:68:u 6:94:60:u 5:67:36:u 3:46:49:d 1:72:63:d\

        """

    /// Make, confirmed sales, dollars, sales in the last 12 months, in the 12 before, sales with a date.
    private static let makes: [[String]] = """
            Porsche|33461|3218593005|4525|4029|24967
            Ferrari|6634|2952240825|1047|682|5072
            Chevrolet|48632|2723911584|6395|6195|37673
            Ford|37961|2008282108|5585|5381|30983
            Mercedes-Benz|26376|1510659279|3903|3733|21340
            BMW|24326|736857396|2925|2891|17827
            Aston Martin|3288|539867747|315|275|2675
            Dodge|7987|499358720|1277|1210|6560
            Jaguar|7128|419925808|879|762|6066
            Lamborghini|1187|401972463|178|117|847
            Shelby|1965|385068585|276|215|1518
            Toyota|11845|322938853|1932|1769|9367
            Bugatti|229|303540486|13|20|163
            Pontiac|6831|287753847|919|869|5590
            Bentley|2844|265593342|347|323|2216
            McLaren|456|242168624|71|56|320
            Land Rover|6658|237519899|1142|1030|5467
            Cadillac|5571|223749882|841|862|4651
            Plymouth|2869|219600972|343|315|2204
            Rolls-Royce|2088|215114139|153|164|1720
            Alfa Romeo|2977|202676614|317|301|2519
            Maserati|1769|182888855|219|217|1237
            Audi|5057|179774867|727|654|3086
            Volkswagen|6723|145721860|852|911|5328
            Jeep|6019|145612648|1052|938|5071
            Honda|9770|124348816|1596|1489|8506
            Nissan|3957|120324035|313|461|3096
            Duesenberg|70|119425725|5|3|43
            Buick|2667|107660159|309|326|2161
            Oldsmobile|2409|99601238|285|270|1940
            GMC|3166|98225350|563|531|2559
            Lincoln|2490|96958986|386|345|2025
            Lexus|3140|96850140|638|449|2024
            Acura|1577|94380774|212|185|1172
            Packard|826|89723618|82|84|617
            Lotus|1574|76808051|194|146|1337
            Austin-Healey|1357|69903935|142|130|1141
            Lancia|622|68637174|40|54|534
            Fiat|1957|62330135|224|218|1625
            Mazda|3392|59756167|358|368|2301
            Chrysler|1648|59102318|218|246|1359
            MG|2838|57656743|292|315|2663
            Triumph|2834|47009955|373|404|2739
            Mercury|1513|46842410|220|193|1242
            International|1258|44598537|201|171|1182
            Tesla|919|42892942|32|26|156
            Harley-Davidson|2334|41214590|635|463|2212
            De Tomaso|345|40699352|43|29|301
            Volvo|2383|39180421|372|342|1867
            Rivian|438|36483174|3|6|89
            Subaru|1837|35397649|225|216|1015
            Ruf|31|33708917|5|2|14
            AC|206|33700672|7|12|183
            Pagani|10|32738888|1|2|5
            Hummer|681|31637781|110|112|509
            Lagonda|171|27719721|2|8|166
            Citroen|694|26641543|69|55|602
            Delahaye|76|24515355|2|3|55
            Mitsubishi|1249|24382053|141|147|771
            Mini|1564|22982318|290|204|1170
            """.split(separator: "\n").map { $0.split(separator: "|").map(String.init) }
}
#endif
