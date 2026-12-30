// CareerFixtures.swift — an invented photo library for the Photos tab: ten full years, sixteen thin old ones, six places
// and twenty-four cars that exist nowhere. The map is computed from the invented days by the server's own rules (runs
// joined over gaps up to 30 days, places ranked by days, one letter per day), so its numbers agree with each other. So
// are the work records, one per car and UTC day, which cuts an afternoon in two and puts its evening on the next date, and
// the days worked, which are the days the photos were taken on where they were taken.
// Scenarios: career, career-refusal-fails (the same, and every "not right" ends in an error), career-old (a server that
// doesn't send each day's place and takes no names or refusals), career-stale, career-not-built (the phone's days only),
// career-no-index (nor any index to build a map from), career-empty, career-fails.
// career-files answers from NUKE_FIXTURE_CAREER_DIR on the Mac (map, days, sessions, places, cars, phone .json), to look at a
// real library without signing in as anyone. Those files are private: never commit one. Writers still stop here.
// DEBUG only; shared with the unit tests.

#if DEBUG
import UIKit

enum CareerFixtures {
    static var scenario: String { FixtureBackend.scenario }
    static var enabled: Bool { scenario.hasPrefix("career") }
    /// Not a real library read from files. Its cars' photos are drawn here, and it ends on a day of its own.
    static var invented: Bool { enabled && scenario != "career-files" }

    /// All of them lie on the equator, in open sea.
    struct Spot {
        let name: String?, area: String?, unsure: Bool, longitude: Int
        var clock: Int { longitude * 240 }
    }
    static let spots = [
        Spot(name: "Fixture Bay", area: "Sampleton", unsure: false, longitude: -120), Spot(name: nil, area: "Exampleville", unsure: false, longitude: -120),
        Spot(name: "Test Yard", area: "Sampleton", unsure: true, longitude: -120), Spot(name: nil, area: nil, unsure: false, longitude: 0),
        Spot(name: nil, area: "Port Placeholder", unsure: false, longitude: -30), Spot(name: nil, area: "Demo Springs", unsure: false, longitude: -120),
    ]
    static func place(_ n: Int) -> String { "00000000-0000-4000-8000-0000000fa1\(two(n))" }
    static func car(_ n: Int) -> String { "00000000-0000-4000-8000-0000000fc0\(two(n))" }
    /// The last four cars are a duplicate merged into the third, a removed record, one this account can't read, and one whose
    /// record says it was merged into the sixth. The server knows that merge is wrong and keeps its work apart, but its photos
    /// are filed on the sixth.
    static let merged = 21, removed = 22, unread = 23, held = 24
    private static func filed(_ car: Int) -> Int { car == merged ? 2 : car == held ? 5 : car }
    /// A day another person recorded on a car this person can see. It must never be counted or confirmed here.
    static let foreignSession = "00000000-0000-4000-8000-ffffffffffff"
    private static let stranger = "00000000-0000-4000-8000-0000000000d9"
    private static func orNull(_ value: String?) -> Any { value ?? NSNull() }
    private static func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }

    private static let names: [(Int, String, String)] = [
        (1971, "Datsun", "240Z"), (1966, "Volvo", "122S"), (1959, "Edsel", "Ranger"), (1987, "Saab", "900 Turbo"),
        (1974, "Fiat", "124 Spider"), (1970, "Citroën", "DS 21"), (1965, "Rambler", "Marlin"), (1983, "Peugeot", "505"),
        (1968, "Opel", "Kadett Rallye"), (1979, "Subaru", "BRAT"), (1962, "Studebaker", "Lark Daytona"), (1976, "AMC", "Pacer X"),
        (1954, "Hudson", "Hornet"), (1969, "Triumph", "GT6"), (1981, "Renault", "Le Car"), (1972, "Lancia", "Fulvia Coupe"),
        (1964, "Austin-Healey", "3000"), (1957, "Nash", "Metropolitan"), (1985, "Isuzu", "Impulse"), (1978, "Mercury", "Bobcat"),
        (1973, "Jensen", "Interceptor"), (1971, "Datsun", "240Z"), (1967, "Sunbeam", "Alpine"), (1960, "Borgward", "Isabella"),
        (1974, "Bricklin", "SV-1"),
    ]

    struct Library {
        /// Photos by day and place; -1 holds photos without a location.
        var days: [Int: [Int: Int]] = [:]
        /// `shots` are the times of its photos, in seconds since 1970.
        var sessions: [(id: String, user: String, car: Int, place: Int?, shots: [Int], title: String?)] = []
        /// The days each car was photographed at work, by the clock there. What the squares must agree with.
        var worked: [Int: Set<Int>] = [:]
    }

    /// As long as real readings are. Every third day has none, and a few say themselves that they show another car.
    private static let readings = [
        "Carburetor off, gasket faces cleaned, two new jets laid out on the bench",
        "Floor stripped to bare metal, both seams checked from below and one patch traced on card before cutting",
        "Front brakes apart", "New hoses fitted at the radiator, the lower clamp still to be tightened",
    ]
    private static func reading(_ n: Int) -> String? {
        n % 41 == 7 ? "Off-subject: another car on the lift, this one parked behind it" : n % 3 == 0 ? nil : readings[n % readings.count]
    }

    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9e3779b97f4a7c15
            var z = state
            z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
            z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
            return z ^ (z >> 31)
        }
        mutating func chance(_ p: Double) -> Bool { Double.random(in: 0..<1, using: &self) < p }
    }

    /// The screen takes it for today, so pictures and tests don't change with the calendar.
    static let today = BuildBarcode.epochDay(year: 2026, month: 12, day: 28)
    static let library = make(today: today)

    static func make(today: Int) -> Library {
        var out = Library(), dice = Dice(state: 1229), serial = 0
        var records: [Int: [Int: (place: Int?, shots: [Int])]] = [:]   // by UTC day, then car
        let now = CareerDay.year(today)
        for ago in (0..<10).reversed() {
            let jan1 = CareerDay.jan1(now - ago)
            let home = ago > 6 ? 1 : ago > 2 ? 2 : 0
            let present = [0.62, 0.74, 0.8, 0.85, 0.72, 0.64, 0.6, 0.5, 0.46, 0.38][ago]
            let roster = (0..<(ago < 5 ? 14 : 7)).map { ($0 * 5 + ago * 3) % held }
            // Two trips a year, to the places without a home.
            let trips = [(3 + ago % 2, 40 + ago * 9, 6 + ago), (4 + ago % 2, 215 + ago * 6, 12)]
            for offset in 0..<CareerDay.length(now - ago) where jan1 + offset <= today {
                let day = jan1 + offset
                guard dice.chance(present) else { continue }
                if dice.chance(0.05) { out.days[day] = [-1: Int.random(in: 1...9, using: &dice)]; continue }
                let trip = trips.first { offset >= $0.1 && offset < $0.1 + $0.2 }?.0
                // The move from one shop to the next takes a season.
                let moving = (ago == 6 || ago == 2) && offset < 90
                let main = trip ?? (moving && dice.chance(0.6) ? (ago == 6 ? 1 : 2) : dice.chance(0.08) ? 5 : home)
                var here = [main: Int.random(in: 4...60, using: &dice)]
                if trip == nil, dice.chance(0.07) { here[main == 0 ? 2 : 0] = Int.random(in: 1...3, using: &dice) }
                out.days[day] = here
                guard trip == nil, dice.chance(0.46) else { continue }
                var cars: Set<Int> = []
                for _ in 0..<Int.random(in: 1...3, using: &dice) {
                    // The lower of two throws, so a few cars carry most of the year.
                    let a = Int.random(in: 0..<roster.count, using: &dice), b = Int.random(in: 0..<roster.count, using: &dice)
                    cars.insert(roster[min(a, b)])
                }
                for car in cars.sorted() {
                    // Work begins between eight in the morning and eight in the evening, and can run past midnight.
                    let from = Int.random(in: 480...1200, using: &dice) * 60, gap = Int.random(in: 1...15, using: &dice) * 60
                    let place = dice.chance(0.2) ? nil : main
                    for n in 0..<Int.random(in: 1...24, using: &dice) {
                        let there = day * 86_400 + from + n * gap, at = there - spots[main].clock
                        out.worked[car, default: []].insert(there / 86_400)
                        let old = records[at / 86_400]?[car]
                        records[at / 86_400, default: [:]][car] = (old?.place ?? place, (old?.shots ?? []) + [at])
                    }
                }
            }
            // One long night a year on the car with the most days, at home and with nothing else done to it around then: from
            // six in the evening to ten in the morning, which the server keeps as one record.
            let spent = out.worked.filter { $0.key != removed && $0.key != unread }.mapValues { days in days.count { $0 >= jan1 } }
            if let car = spent.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key, let worked = out.worked[car],
               let night = (jan1 + 2..<max(jan1 + 3, min(jan1 + 360, today - 2))).last(where: { day in
                   out.days[day]?[home] != nil && out.days[day + 1]?[home] != nil && !(day - 2...day + 3).contains(where: worked.contains)
               }) {
                for minute in Array(stride(from: 18 * 60, to: 24 * 60, by: 40)) + Array(stride(from: 33 * 60, through: 34 * 60, by: 20)) {
                    let there = night * 86_400 + minute * 60, at = there - spots[home].clock
                    out.worked[car, default: []].insert(there / 86_400)
                    records[at / 86_400, default: [:]][car] = (home, (records[at / 86_400]?[car]?.shots ?? []) + [at])
                }
            }
        }
        for date in records.keys.sorted() {
            for (car, record) in (records[date] ?? [:]).sorted(by: { $0.key < $1.key }) {
                serial += 1
                out.sessions.append((session(serial), FixtureBackend.clientId, car, record.place, record.shots, reading(serial)))
                // The duplicate's records were made from the same photos as the ones of the car it was merged into.
                if car == 2 {
                    serial += 1
                    out.sessions.append((session(serial), FixtureBackend.clientId, merged, record.place, record.shots, reading(serial)))
                }
            }
        }
        // Scans and early cameras: a handful of days a year.
        for ago in 10..<26 {
            for n in 0..<(1 + ago * 5 % 8) { out.days[CareerDay.jan1(now - ago) + 20 + n * 41] = [n % 2 == 0 ? 1 : -1: 1 + n % 3] }
        }
        if let last = out.sessions.last(where: { CareerDay.year($0.shots[0] / 86_400) == now - 1 }) {
            out.sessions.append((foreignSession, stranger, last.car, last.place, last.shots, nil))
        }
        // The two of the wrong merge were worked on together.
        for s in out.sessions.filter({ $0.car == 5 && $0.place != nil && CareerDay.year($0.shots[0] / 86_400) == now - 1 }) {
            serial += 1
            out.sessions.append((session(serial), FixtureBackend.clientId, held, s.place, s.shots, nil))
            for at in s.shots { out.worked[held, default: []].insert((at + spots[s.place ?? 0].clock) / 86_400) }
        }
        return out
    }
    private static func session(_ n: Int) -> String { "00000000-0000-4000-8000-" + String(format: "%012d", 500_000 + n) }

    // MARK: The map, by the server's rules

    private static let lock = NSLock()
    /// Names the person gave during this run.
    nonisolated(unsafe) private static var given: [String: String] = [:]
    /// Days called wrong during this run, with the reason and when, and days called right, with when.
    nonisolated(unsafe) private static var refused: [String: (reason: String, at: String)] = [:]
    nonisolated(unsafe) private static var right: [String: String] = [:]

    static func map(_ library: Library = library, days letters: Bool, status: String = "current", names takesNames: Bool = true) -> [String: Any] {
        var seen: [Int: [Int]] = [:]
        for (day, here) in library.days { for spot in here.keys where spot >= 0 { seen[spot, default: []].append(day) } }
        let spans = seen.mapValues { days in
            days.sorted().reduce(into: [(first: Int, last: Int, days: Int)]()) { runs, day in
                if let run = runs.last, day - run.last <= 31 { runs[runs.count - 1] = (run.first, day, run.days + 1) } else { runs.append((day, day, 1)) }
            }
        }
        var all: Set<Int> = []
        for day in library.days.keys { all.insert(CareerDay.year(day)) }
        let years = all.sorted().map { year -> [String: Any] in
            let jan1 = CareerDay.jan1(year), days = (0..<CareerDay.length(year)).map { library.days[jan1 + $0] ?? [:] }
            var totals: [Int: (days: Int, photos: Int)] = [:]
            for here in days { for (spot, photos) in here where spot >= 0 {
                totals[spot] = ((totals[spot]?.days ?? 0) + 1, (totals[spot]?.photos ?? 0) + photos)
            } }
            let ranked = Array(totals.sorted { ($0.value.days, $0.value.photos, $1.key) > ($1.value.days, $1.value.photos, $0.key) }.prefix(5))
            let rank = Dictionary(uniqueKeysWithValues: ranked.enumerated().map { ($0.element.key, $0.offset + 1) })
            var out: [String: Any] = [
                "year": year, "dated_rows": days.reduce(0) { $0 + $1.values.reduce(0, +) },
                "located_days": days.count { $0.keys.contains { $0 >= 0 } }, "places_seen": totals.count,
                "top_places": ranked.map { spot, total -> [String: Any] in
                    let id = place(spot), mine = lock.withLock { given[id] }
                    var row: [String: Any] = [
                        "place_id": id, "rank": rank[spot] ?? 0, "name": orNull(mine ?? spots[spot].name), "area": orNull(spots[spot].area),
                        "name_ambiguous": mine == nil && spots[spot].unsure, "days_present": total.days, "photos": total.photos,
                        "centroid": [0, spots[spot].longitude],
                        "spans": (spans[spot] ?? []).filter { $0.last >= jan1 && $0.first < jan1 + days.count }.map {
                            ["first_day": CareerDay.key($0.first), "last_day": CareerDay.key($0.last), "days_present": $0.days] as [String: Any]
                        },
                    ]
                    if takesNames { row["named_by"] = orNull(mine != nil ? "person" : spots[spot].name != nil ? "records" : nil) }
                    return row
                },
            ]
            if letters {
                out["days"] = days.map { here in
                    guard let best = here.filter({ rank[$0.key] != nil }).max(by: { ($0.value, rank[$1.key]!) < ($1.value, rank[$0.key]!) }) else {
                        return here.isEmpty ? "." : here.keys.contains { $0 >= 0 } ? "o" : "u"
                    }
                    return String(rank[best.key]!)
                }.joined()
            }
            return out
        }
        return ["user_id": FixtureBackend.clientId, "status": status, "years": years,
                "definitions": ["day": "Fixture wording: the local solar day a photo was taken.",
                                "days": "Fixture wording: the place with the most located photos that day.",
                                "days_present": "Fixture wording: distinct days with at least one located photo at the place."],
                "inherits": ["library_career_map_builds": ["built_at": "\(CareerDay.key(today - 3))T04:10:22.481093+00:00"]]]
    }

    private static var sessionRows: [[String: Any]] {
        let (gone, right) = lock.withLock { (Self.refused, Self.right) }
        return rows(library, right: right).filter { gone[$0["id"] as? String ?? ""] == nil }
    }
    static func rows(_ library: Library, right: [String: String] = [:]) -> [[String: Any]] {
        library.sessions.map { s in
            ["id": s.id, "user_id": s.user, "vehicle_id": car(s.car), "start_time": time(s.shots[0]), "end_time": time(s.shots[s.shots.count - 1]),
             "title": orNull(s.title), "image_count": s.shots.count, "owner_confirmed_at": orNull(right[s.id])]
        }
    }

    /// work_days(), by the server's rules. What overlaps on one car is one visit, a merged car's records with it. A visit
    /// stands on the days its records begin and end on where they were made; one without a place goes by the one before.
    static func days(_ library: Library, without gone: Set<String> = [], right: [String: String] = [:]) -> [[String: Any]] {
        var visits: [Int: [(days: Set<Int>, ids: [String], place: Int?, end: Int)]] = [:], clock = spots[0].clock
        for s in library.sessions.filter({ $0.user == FixtureBackend.clientId && !gone.contains($0.id) }).sorted(by: { ($0.shots[0], $0.id) < ($1.shots[0], $1.id) }) {
            clock = s.place.map { spots[$0].clock } ?? clock
            let start = s.shots[0], end = s.shots[s.shots.count - 1], on = s.car == merged ? 2 : s.car
            let days = Set([start, end].map { CareerDay.at($0 + clock) })
            if let last = visits[on]?.last, start <= last.end {
                visits[on]?.removeLast()
                visits[on]?.append((last.days.union(days), last.ids + [s.id], last.place ?? s.place, max(last.end, end)))
            } else { visits[on, default: []].append((days, [s.id], s.place, end)) }
        }
        return visits.sorted { $0.key < $1.key }.flatMap { on, visits in
            Set(visits.flatMap(\.days)).sorted().map { day -> [String: Any] in
                let here = visits.filter { $0.days.contains(day) }, beside = Set(here.flatMap(\.days)).subtracting([day]).sorted().map(CareerDay.key)
                return ["user_id": FixtureBackend.clientId, "vehicle_id": car(on), "day": CareerDay.key(day), "day_from": "place",
                        "place_id": orNull(here.compactMap(\.place).first.map(place)), "session_ids": here.flatMap(\.ids),
                        "also_days": beside.isEmpty ? NSNull() : beside as Any, "minutes": NSNull(),
                        "confirmed": here.allSatisfy { $0.ids.contains { right[$0] != nil } }]
            }
        }
    }
    private static func time(_ second: Int) -> String {
        "\(CareerDay.key(second / 86_400))T\(two(second / 3600 % 24)):\(two(second / 60 % 60)):\(two(second % 60)).25+00:00"
    }

    /// The person's photos in the order they were taken. Two records can have been made from the same one.
    private static let shots = Set(library.sessions.filter { $0.user == FixtureBackend.clientId }.flatMap { s in s.shots.map { [$0, filed(s.car)] } })
        .sorted { ($0[0], $0[1]) < ($1[0], $1[1]) }

    /// Those from one moment to another, on some cars or wherever they are filed, as vehicle_images returns them.
    private static func photos(_ request: URLRequest) -> [[String: Any]]? {
        let asked = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems ?? []
        func value(_ name: String, _ prefix: String) -> String? {
            asked.first { $0.name == name && $0.value?.hasPrefix(prefix) == true }?.value.map { String($0.dropFirst(prefix.count)) }
        }
        guard value("user_id", "eq.") == FixtureBackend.clientId, let from = value("taken_at", "gte.").flatMap(CareerDay.second),
              let to = value("taken_at", "lt.").flatMap(CareerDay.second) else { return nil }
        let ids = value("vehicle_id", "in.").map { Set($0.trimmingCharacters(in: ["(", ")"]).split(separator: ",").map(String.init)) }
        // One id that isn't one spoils the whole read on the live server too.
        if let ids, !ids.allSatisfy({ UUID(uuidString: $0) != nil }) { return [] }
        return shots.filter { $0[0] >= from && $0[0] < to && ids?.contains(car($0[1])) != false }.map { shot in
            ["id": "00000000-0000-4000-9000-" + String(format: "%02d%010d", shot[1], shot[0]), "taken_at": time(shot[0]), "vehicle_id": car(shot[1]),
             "image_url": "https://fixture.nuke.invalid/career-car-\(shot[1]).png"]
        }
    }

    private static var refusalRows: [[String: Any]] {
        let gone = lock.withLock { refused }
        return library.sessions.filter { gone[$0.id] != nil }.map { s in
            ["session_id": s.id, "user_id": s.user, "vehicle_id": car(s.car), "session_date": CareerDay.key(s.shots[0] / 86_400),
             "place_id": orNull(s.place.map(place)), "reason": orNull(gone[s.id]?.reason), "said_at": orNull(gone[s.id]?.at)]
        }
    }

    /// refuse_work_sessions, for days nobody has closed or answered elsewhere.
    private static func refuse(_ id: String, _ reason: String?, _ at: String) -> String {
        guard library.sessions.contains(where: { $0.id == id && $0.user == FixtureBackend.clientId }) else { return "not_yours" }
        return lock.withLock {
            let before = refused[id]?.reason
            refused[id] = reason.map { ($0, at) }
            guard let reason else { return before == nil ? "not_refused" : "taken_back" }
            return before == nil ? "refused" : before == reason ? "already_refused" : "changed"
        }
    }

    static var carRows: [[String: Any]] {
        names.indices.filter { $0 != unread }.map { n in
            ["id": car(n), "year": names[n].0, "make": names[n].1, "model": names[n].2,
             "primary_image_url": orNull(n % 6 == 5 ? nil : "https://fixture.nuke.invalid/career-car-\(n).png"),
             "deleted_at": orNull([merged, removed, held].contains(n) ? "2020-01-01T00:00:00Z" : nil),
             "merged_into_vehicle_id": orNull(filed(n) != n ? car(filed(n)) : nil)]
        }
    }

    private static func file(_ name: String) -> Data? {
        ProcessInfo.processInfo.environment["NUKE_FIXTURE_CAREER_DIR"].flatMap { try? Data(contentsOf: URL(filePath: $0).appending(path: name)) }
    }

    /// This phone's own photo days: the library's last years again, plus this week, which the server hasn't seen.
    static var phone: PhotoDays? {
        guard enabled else { return nil }
        var days: [(day: Int, photos: Int)] = []
        if scenario == "career-files" {
            let read = file("phone.json").flatMap { try? JSONDecoder().decode([[Int]].self, from: $0) } ?? []
            days = read.map { ($0[0], $0[1]) }
        } else if scenario != "career-empty" {
            for (day, here) in library.days where day > today - 1400 { days.append((day, here.values.reduce(0, +))) }
            for ago in 0..<4 { days.append((today - ago, 6)) }
        }
        let noon = TimeInterval(43_200 - TimeZone.current.secondsFromGMT())
        var facts: [PhotoFact] = []
        for (day, photos) in days {
            let start = PhotoDaysWords.dayDate(day).addingTimeInterval(noon)
            for n in 0..<photos { facts.append(PhotoFact(id: "career-\(day)-\(n)", date: start.addingTimeInterval(Double(n) * 60), lat: nil, lon: nil)) }
        }
        return PhotoDays.fold(facts, sites: [])
    }

    // MARK: The host

    /// A list as the live API returns one: the rows asked for, never more than 1,000, and how many there are in all.
    static func page(_ request: URLRequest, _ data: Data) -> (data: Data, range: String)? {
        guard enabled, let url = request.url, url.path.hasPrefix("/rest/v1/"),
              var rows = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return nil }
        let asked = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        for item in asked {
            guard let list = item.value, list.hasPrefix("in.(") else { continue }
            let ids = Set(list.dropFirst(4).dropLast().split(separator: ",").map(String.init))
            rows = rows.filter { row in ((row as? [String: Any])?[item.name] as? String).map(ids.contains) ?? true }
        }
        func number(_ name: String) -> Int? { asked.first { $0.name == name }?.value.flatMap(Int.init) }
        let from = number("offset") ?? 0, some = Array(rows.dropFirst(from).prefix(min(number("limit") ?? 1000, 1000)))
        let total = request.value(forHTTPHeaderField: "Prefer")?.contains("count=exact") == true ? "\(rows.count)" : "*"
        guard let page = try? JSONSerialization.data(withJSONObject: some) else { return nil }
        return (page, some.isEmpty ? "*/\(total)" : "\(from)-\(from + some.count - 1)/\(total)")
    }

    static func respond(_ request: URLRequest) -> (Int, Data)? {
        let path = request.url?.path ?? ""
        func send(_ value: Any) -> (Int, Data) {
            (200, (try? JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed)) ?? Data())
        }
        let files = ["/rest/v1/rpc/library_career_map": "map.json", "/rest/v1/rpc/work_days": "days.json", "/rest/v1/work_sessions": "sessions.json",
                     "/rest/v1/v_library_places_named": "places.json", "/rest/v1/vehicles": "cars.json"]
        if scenario == "career-files", let name = files[path] {
            return (200, file(name) ?? Data("[]".utf8))
        }
        if path == "/rest/v1/rpc/library_career_map" {
            switch scenario {
            case "career-fails": return (500, Data(#"{"message":"fixture: the map can't be read"}"#.utf8))
            case "career", "career-refusal-fails": return send(map(days: true))
            case "career-old": return send(map(days: false, names: false))
            case "career-stale": return send(map(days: true, status: "stale"))
            default: return send(["user_id": FixtureBackend.clientId, "status": "not_built"])
            }
        }
        guard enabled else { return nil }
        let worked = !["career-not-built", "career-no-index", "career-empty"].contains(scenario)
        // As the live API answers for a table or a function it doesn't have.
        let takesRefusals = !["career-old", "career-files"].contains(scenario)
        func missing(_ code: String) -> (Int, Data) { (404, Data(#"{"code":"\#(code)","message":"fixture: not in the schema cache"}"#.utf8)) }
        switch path {
        case "/rest/v1/work_day_refusals": return takesRefusals ? send(refusalRows) : missing("PGRST205")
        case "/rest/v1/rpc/refuse_work_sessions":
            let args = body(request)
            // It is found by the names it is sent, so a reason left out is another function.
            guard takesRefusals, args["p_reason"] != nil else { return missing("PGRST202") }
            FixtureBackend.log.record(rpc: "refuse_work_sessions", args: args)
            if scenario == "career-refusal-fails" { return (503, Data(#"{"message":"fixture: no refusal is taken"}"#.utf8)) }
            // Every record of one call has one time.
            let at = args["p_said_at"] as? String ?? CareerDay.stamp(Date())
            return send(["sessions": (args["p_session_ids"] as? [String] ?? []).map {
                ["session_id": $0, "status": refuse($0, args["p_reason"] as? String, at)]
            }])
        case "/rest/v1/library_inventory": return send(["career-no-index", "career-empty"].contains(scenario) ? [] : [["user_id": FixtureBackend.clientId]])
        case "/rest/v1/rpc/work_days":
            let (gone, right) = lock.withLock { (Self.refused, Self.right) }
            return send(worked ? days(library, without: Set(gone.keys), right: right) : [])
        case "/rest/v1/work_sessions": return send(worked ? sessionRows : [])
        case "/rest/v1/v_library_places_named":
            let given = lock.withLock { Self.given }
            return send(spots.indices.map { n -> [String: Any] in
                let mine = given[place(n)]
                return ["user_id": FixtureBackend.clientId, "place_id": place(n), "name": orNull(mine ?? spots[n].name), "area": orNull(spots[n].area),
                        "name_ambiguous": mine == nil && spots[n].unsure]
            })
        case "/rest/v1/vehicles": return send(carRows)
        case "/rest/v1/vehicle_images": return invented ? photos(request).map(send) : send([] as [String])
        case "/rest/v1/rpc/confirm_work_sessions_bulk":
            let args = body(request)
            FixtureBackend.log.record(rpc: "confirm_work_sessions_bulk", args: args)
            let ids = args["p_session_ids"] as? [String] ?? [], at = args["p_confirm"] as? Bool == true ? CareerDay.stamp(Date()) : nil
            lock.withLock { for id in ids { right[id] = at.map { right[id] ?? $0 } } }
            return send(ids.count)
        case "/rest/v1/rpc/record_library_place_name":
            let args = body(request), id = (args["p_place_id"] as? String ?? "").lowercased()
            FixtureBackend.log.record(rpc: "record_library_place_name", args: args)
            guard let n = spots.indices.first(where: { place($0) == id }) else {
                return (400, Data(#"{"code":"P0002","message":"not on your map"}"#.utf8))
            }
            let name = CareerWords.clean(args["p_name"] as? String)
            lock.withLock { given[id] = name }
            return send(["place_id": id, "name": orNull(name ?? spots[n].name), "named_by": orNull(name != nil ? "person" : nil),
                         "name_ambiguous": name == nil && spots[n].unsure] as [String: Any])
        default: return nil
        }
    }

    private static func body(_ request: URLRequest) -> [String: Any] {
        FixtureURLProtocol.body(of: request).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    /// A drawn stand-in for a car's photo.
    static func png(_ url: URL?) -> Data? {
        guard invented, let name = url?.lastPathComponent, name.hasPrefix("career-car-"),
              let n = Int(name.dropFirst("career-car-".count).prefix { $0.isNumber }) else { return nil }
        let size = CGSize(width: 480, height: 360)
        return UIGraphicsImageRenderer(size: size).pngData { context in
            UIColor(hue: CGFloat((n * 41) % 100) / 100, saturation: 0.3, brightness: 0.6, alpha: 1).setFill()  // native-first-allow: pixels of a drawn fixture photo, never app UI
            context.fill(CGRect(origin: .zero, size: size))
            let mark = UIImage(systemName: ["car.side.fill", "engine.combustion.fill", "wrench.adjustable.fill"][n % 3],
                               withConfiguration: UIImage.SymbolConfiguration(pointSize: 130))?.withTintColor(.white, renderingMode: .alwaysOriginal)
            mark?.draw(at: CGPoint(x: (size.width - (mark?.size.width ?? 0)) / 2, y: (size.height - (mark?.size.height ?? 0)) / 2))
        }
    }
}
#endif
