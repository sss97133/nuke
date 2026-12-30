// CareerRecord.swift — a person's photo library as their career: every year, the places in it, the cars worked on there.
//
// What it is made of. Each part can be missing without the others:
//   • library_career_map()     each day's place, and the places of each year with their days and photos
//   • work_days()              the days worked: one row per car and day, cut where the photos were taken, merged cars as one
//   • work_sessions            the records behind those days: how many photos, and what was read from them
//   • work_day_refusals        the days that person said are wrong; the server leaves those out of the two above
//   • v_library_places_named   the names of places outside a year's top places
//   • vehicles                 a car's name and photo, and the record it was merged into
//   • the phone's library      photos per day (PhotoDays), when the person allows it; it never leaves the phone
// Everything here is pure, so it is unit-tested. A number on screen is the server's own or a count of rows it returned.

import Foundation

/// What the screen draws, as last read for one account. The records behind a name stay on the server, and so do
/// coordinates: of where a place lies only its clock is kept.
///
/// Which days were worked is the server's to say, so this screen counts the same ones as every other. Neither this phone's
/// clock nor a rule of its own moves one.
struct CareerRecord: Codable, Equatable, Sendable {
    enum Status: String, Codable, Sendable { case current, stale, notBuilt = "not_built" }

    struct Place: Codable, Equatable, Sendable {
        let id: String
        var name: String?
        let area: String?
        /// Several records could name this place and the first was taken.
        var unsure = false
        /// How many seconds the sun there is ahead of UTC.
        var clock: Int?
    }

    /// The place with the most days. What has no place of its own goes by it.
    struct Usual: Codable, Equatable, Sendable {
        let clock: Int
        /// The time zone there, for the times of photos.
        let zone: String?
    }

    /// One place in one year.
    struct Stay: Codable, Equatable, Sendable {
        let place: String
        let days: Int
        /// Photos taken there.
        let photos: Int
        /// The first day of the earliest run there, which can lie in the year before.
        let first: Int?
    }

    struct Year: Codable, Equatable, Sendable {
        let year: Int
        /// Every dated photo and screenshot of the year.
        let photos: Int
        let locatedDays: Int
        /// Most days first.
        let stays: [Stay]
        /// One letter per day, when the server sends them: "1"–"9" the stay, by its rank this year, with the most photos
        /// that day; "o" another place, "u" photos without a place, "." none. A rank is this year's only: the colour comes
        /// from the place it points at.
        let letters: String?
    }

    /// One car on one day, as work_days() returns it.
    struct Work: Codable, Equatable, Sendable {
        /// The car's surviving record.
        let car: String
        let day: Int
        let place: String?
        /// Every record behind the day.
        var sessions: [String]
        /// The other days those records have photos of.
        var beside: [Int] = []
        var confirmed = false
        /// Read from a refusal, which has nothing but the record's UTC date.
        var dated = false
    }

    /// One of the records behind a day: one car, from its first to its last photo of a UTC day. In America that runs from
    /// one afternoon to the next, so two days can rest on the same record.
    struct Session: Codable, Equatable, Sendable, Identifiable {
        let id: String
        /// The record its photos are filed on, which can have been merged into another since.
        let car: String
        /// Nil when it isn't known.
        let photos: Int?
        /// The first and the last photo, in seconds since 1970.
        let start: Int
        let end: Int
        /// What a model read from the photos. Nobody has checked it.
        var title: String?
        /// When the person said yes.
        var confirmedAt: String?
        var confirmed: Bool { confirmedAt != nil }
        /// Set where a day is put together, while the person's word that it is wrong stands. Such a day counts nowhere.
        var refusal: Refusal?

        /// The reading itself says the photos show something else, so the day is never confirmed along with others.
        var doubted: Bool { title?.localizedCaseInsensitiveContains("off-subject") == true }
    }

    /// What one tap says has one time, here and on the server, so an Undo can take back that answer and none before it,
    /// also after a restart or on another phone. Times are kept as written: in UTC they sort as text.
    struct Refusal: Codable, Equatable, Sendable {
        let reason: WorkDaySkips.Reason?
        var at: String?
        /// The server hasn't answered, so it is only on this phone.
        var unsent = false

        /// Sorts answers by when they were given. One the server doesn't have yet is the later one, whatever its clock says.
        var order: String { (unsent ? "~" : "") + (at ?? "") }
    }

    struct Car: Codable, Equatable, Sendable {
        let id: String
        let year: Int?
        let make: String?
        let model: String?
        let photo: String?
        let mergedInto: String?
        let removed: Bool
    }

    var status: Status = .notBuilt
    var builtAt: Date?
    /// The server takes a name for a place (its places carry `named_by`).
    var canName = false
    /// The server keeps the days a person calls wrong.
    var canRefuse = false
    /// The server has an index of this library. Without one there is no map to wait for.
    var indexed = false
    /// The server's own words for what it counts, by key.
    var definitions: [String: String] = [:]
    var places: [String: Place] = [:]
    var usual: Usual?
    var years: [Year] = []
    var work: [Work] = []
    /// Days the server counted and a read didn't reach.
    var workUnread = 0
    /// The records behind those days, by id.
    var sessions: [String: Session] = [:]
    /// What the person said is wrong, by record.
    var refused: [String: Refusal] = [:]
    var cars: [String: Car] = [:]

    /// The car a day's work is on. Each has its own row and its own answers, also when it can't be opened.
    enum Owner: Equatable {
        case car(Car)
        case removed(Car)
        /// Not returned to this account.
        case unread(String)

        var id: String {
            switch self {
            case .car(let car), .removed(let car): car.id
            case .unread(let id): id
            }
        }
        var car: Car? { if case .car(let car) = self { car } else { nil } }
    }

    /// The cars work_days() named.
    var named: Set<String> { Set(work.lazy.filter { !$0.dated }.map(\.car)) }

    /// The server has followed every merge it accepts and knows of one that is wrong, so a car it `named` stays itself
    /// whatever its record says. A refusal names the car it was said about, which can have been merged since.
    func owner(_ id: String, named: Set<String>) -> Owner {
        var seen: Set<String> = []
        var next = id
        while seen.insert(next).inserted {
            guard let car = cars[next] else { return .unread(next) }
            guard !named.contains(next), let into = car.mergedInto else { return car.removed ? .removed(car) : .car(car) }
            next = into
        }
        return cars[id].map(Owner.removed) ?? .unread(id)   // records merged into each other
    }

    /// The clock at a place, or at the usual one when it isn't known: it cuts the photos of a record that runs over midnight.
    func clock(_ place: String?) -> Int { place.flatMap { places[$0]?.clock } ?? usual?.clock ?? 0 }

    /// Nil when the place itself wasn't read, which is not the same as a place without a name.
    func label(_ place: String?) -> String? {
        guard let row = place.flatMap({ places[$0] }) else { return nil }
        return row.name ?? row.area ?? "Unnamed place"
    }
}

// MARK: The wire

/// library_career_map() as it arrives. Unknown keys are ignored and missing ones tolerated, so the function can grow.
struct CareerMapWire: Decodable {
    struct Span: Decodable { let first_day: String }
    struct Place: Decodable {
        let place_id: String
        let name, area: String?
        let name_ambiguous: Bool?
        let days_present, photos: Int
        let rank: Int?
        let spans: [Span]?
        let centroid: (latitude: Double, longitude: Double)?
        /// The key's presence, whatever its value, says the server takes names.
        let takesNames: Bool

        private enum Key: String, CodingKey {
            case place_id, name, area, name_ambiguous, days_present, photos, rank, spans, centroid, named_by
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            place_id = try c.decode(String.self, forKey: .place_id)
            name = try c.decodeIfPresent(String.self, forKey: .name)
            area = try c.decodeIfPresent(String.self, forKey: .area)
            name_ambiguous = try c.decodeIfPresent(Bool.self, forKey: .name_ambiguous)
            days_present = try c.decode(Int.self, forKey: .days_present)
            photos = try c.decode(Int.self, forKey: .photos)
            rank = try c.decodeIfPresent(Int.self, forKey: .rank)
            spans = try c.decodeIfPresent([Span].self, forKey: .spans)
            let pair = (try? c.decodeIfPresent([Double].self, forKey: .centroid)) ?? []
            centroid = pair.count == 2 ? (pair[0], pair[1]) : nil
            takesNames = c.contains(.named_by)
        }
    }
    struct Year: Decodable {
        let year, dated_rows: Int
        let located_days: Int?
        let days: String?
        let top_places: [Place]?
    }
    struct Inherits: Decodable {
        struct Build: Decodable { let built_at: String? }
        let library_career_map_builds: Build?
    }
    let status: String
    let years: [Year]?
    let definitions: [String: String]?
    let inherits: Inherits?
}

/// One of the person's places, by v_library_places_named. The map lists only the top ones of each year.
struct CareerPlaceWire: Decodable {
    let user_id, place_id: String
    let name, area: String?
    let name_ambiguous: Bool?
}

/// One row of work_days(). Its minutes are not shown here.
struct CareerWorkWire: Decodable {
    let user_id, vehicle_id, day: String
    let place_id: String?
    let session_ids: [String]
    let also_days: [String]?
    let confirmed: Bool?
}

struct CareerSessionWire: Decodable {
    let id, user_id, start_time, end_time: String
    let vehicle_id, owner_confirmed_at, title: String?
    let image_count: Int?
}

/// A standing row of work_day_refusals. It has the record's UTC date, not its times, photos or words.
struct CareerRefusalWire: Decodable {
    let session_id, user_id, vehicle_id, session_date, reason: String
    let place_id, said_at: String?
}

/// When one of the person's photos was taken, the car it is filed on, and the photo it is a copy of.
struct CareerShotWire: Decodable {
    let id: UUID
    let taken_at: String
    let vehicle_id: String?
    var duplicate_of: UUID? = nil
}

struct CareerCarWire: Decodable {
    let id: String
    let year: Int?
    let make, model, primary_image_url, deleted_at, merged_into_vehicle_id: String?
}

extension CareerRecord {
    mutating func take(_ map: CareerMapWire) {
        status = Status(rawValue: map.status) ?? .current
        builtAt = map.inherits?.library_career_map_builds?.built_at.flatMap(CareerDay.instant)
        definitions = map.definitions ?? [:]
        let wires = map.years ?? []
        canName = wires.contains { ($0.top_places ?? []).contains(where: \.takesNames) }
        years = wires.map { y in
            let ranked = (y.top_places ?? []).sorted { ($0.rank ?? .max) < ($1.rank ?? .max) }
            for p in ranked {
                places[p.place_id] = Place(id: p.place_id, name: CareerWords.clean(p.name), area: CareerWords.clean(p.area),
                                           unsure: p.name_ambiguous ?? false, clock: p.centroid.map { Int($0.longitude * 240) })
            }
            return Year(year: y.year, photos: y.dated_rows, locatedDays: y.located_days ?? 0,
                        stays: ranked.map { p in
                            Stay(place: p.place_id, days: p.days_present, photos: p.photos,
                                 first: (p.spans ?? []).compactMap { BuildBarcode.epochDay($0.first_day) }.min())
                        },
                        letters: y.days.flatMap { $0.utf8.count == CareerDay.length(y.year) ? $0 : nil })
        }
        let stood = Dictionary(grouping: wires.flatMap { $0.top_places ?? [] }.filter { $0.centroid != nil }, by: \.place_id)
        let most = stood.max { a, b in
            let days = (a.value.reduce(0) { $0 + $1.days_present }, b.value.reduce(0) { $0 + $1.days_present })
            return days.0 != days.1 ? days.0 < days.1 : a.key > b.key
        }
        usual = most?.value[0].centroid.map {
            Usual(clock: Int($0.longitude * 240), zone: PhotoFact(id: "", date: nil, lat: $0.latitude, lon: $0.longitude).placeZoneKey)
        }
    }

    /// Places the map already describes keep its words.
    mutating func take(_ rows: [CareerPlaceWire], user: String) {
        for row in rows where Self.same(row.user_id, user) && places[row.place_id] == nil {
            places[row.place_id] = Place(id: row.place_id, name: CareerWords.clean(row.name), area: CareerWords.clean(row.area), unsure: row.name_ambiguous ?? false)
        }
    }

    /// Comes before the work days: those leave a refused day out, and one this phone has seen keeps its row. Nil when the
    /// server has nowhere to keep refusals.
    mutating func take(_ refusals: [CareerRefusalWire]?, user: String) {
        canRefuse = refusals != nil
        let standing = (refusals ?? []).filter { Self.same($0.user_id, user) }
        refused = Dictionary(standing.map { ($0.session_id, Refusal(reason: .init(rawValue: $0.reason), at: $0.said_at)) }) { a, _ in a }
        work.removeAll(where: \.dated)
        let listed = Set(work.flatMap(\.sessions))
        work += standing.filter { !listed.contains($0.session_id) }.compactMap { row in
            BuildBarcode.epochDay(row.session_date).map {
                Work(car: row.vehicle_id, day: $0, place: row.place_id, sessions: [row.session_id], dated: true)
            }
        }
    }

    mutating func take(_ rows: [CareerWorkWire], total: Int, user: String) {
        var seen: Set<String> = []   // a row can come on two pages when one lands between them
        let read = rows.filter { seen.insert("\($0.vehicle_id) \($0.day)").inserted }
        workUnread = max(0, total - read.count)
        let fresh = read.filter { Self.same($0.user_id, user) }.compactMap { row in
            BuildBarcode.epochDay(row.day).map {
                Work(car: row.vehicle_id, day: $0, place: row.place_id, sessions: row.session_ids,
                     beside: (row.also_days ?? []).compactMap(BuildBarcode.epochDay), confirmed: row.confirmed ?? false)
            }
        }
        for id in fresh.flatMap(\.sessions) { refused[id] = nil }   // what the server lists stands
        work = fresh + work.compactMap { old in
            var row = old
            row.sessions.removeAll { refused[$0] == nil }
            return row.sessions.isEmpty ? nil : row
        }
    }

    /// Row security also returns records other people made on a car this person can see. Those are not theirs. A refused
    /// record isn't returned to anyone, so what was known of it is kept.
    mutating func take(_ rows: [CareerSessionWire], user: String) {
        let kept = sessions.filter { refused[$0.key] != nil }
        sessions = Dictionary(rows.filter { Self.same($0.user_id, user) }.compactMap { row -> (String, Session)? in
            guard let car = row.vehicle_id, let start = CareerDay.second(row.start_time), let end = CareerDay.second(row.end_time) else { return nil }
            return (row.id, Session(id: row.id, car: car, photos: row.image_count, start: start, end: max(start, end),
                                    title: CareerWords.clean(row.title), confirmedAt: row.owner_confirmed_at))
        }) { a, _ in a }.merging(kept) { fresh, _ in fresh }
    }

    /// What the server has just confirmed, or taken back.
    mutating func confirm(_ ids: [String], _ yes: Bool, now: Date = Date()) {
        let ids = Set(ids), at = yes ? CareerDay.stamp(now) : nil
        for id in ids { sessions[id]?.confirmedAt = at }
        for i in work.indices where !ids.isDisjoint(with: work[i].sessions) {
            work[i].confirmed = yes && work[i].sessions.allSatisfy { ids.contains($0) || sessions[$0]?.confirmed == true || refused[$0] != nil }
        }
    }

    /// Lays what was said on this phone, and not answered yet, over what the server returned.
    mutating func take(_ notes: [String: WorkDaySkips.Note]) {
        for (id, note) in notes { refused[id] = note.reason.map { Refusal(reason: $0, at: CareerDay.stamp(note.at), unsent: true) } }
    }

    mutating func take(_ rows: [CareerCarWire]) {
        for r in rows {
            cars[r.id] = Car(id: r.id, year: r.year, make: r.make, model: r.model, photo: r.primary_image_url,
                             mergedInto: r.merged_into_vehicle_id, removed: r.deleted_at != nil)
        }
    }

    /// Cars named by a work day or a merge whose own row hasn't been read.
    var missingCars: [String] {
        Set(work.map(\.car)).union(cars.values.compactMap(\.mergedInto)).subtracting(cars.keys).sorted()
    }

    private static func same(_ a: String, _ b: String) -> Bool { a.lowercased() == b.lowercased() }
}

/// Days as whole numbers since 1970-01-01, the way the rest of the app's squares count them.
enum CareerDay {
    static func jan1(_ year: Int) -> Int { BuildBarcode.epochDay(year: year, month: 1, day: 1) }
    static func length(_ year: Int) -> Int { jan1(year + 1) - jan1(year) }
    static func year(_ day: Int) -> Int { PhotoDaysWords.year(day) }

    static func today(_ now: Date = Date(), calendar: Calendar = .current) -> Int {
        let c = calendar.dateComponents([.year, .month, .day], from: now)
        return BuildBarcode.epochDay(year: c.year ?? 2000, month: c.month ?? 1, day: c.day ?? 1)
    }

    /// The UTC day of a moment.
    static func at(_ second: Int) -> Int { Int((Double(second) / 86_400).rounded(.down)) }

    /// A moment in seconds since 1970. The API writes UTC, which needs no formatter: there are thousands of these.
    static func second(_ raw: String) -> Int? {
        let clock = raw.dropFirst(11).prefix(8).split(separator: ":").compactMap { Int($0) }
        guard raw.hasSuffix("+00:00") || raw.hasSuffix("Z"), clock.count == 3, let day = BuildBarcode.epochDay(String(raw.prefix(10)))
        else { return instant(raw).map { Int($0.timeIntervalSince1970) } }
        return day * 86_400 + clock[0] * 3600 + clock[1] * 60 + clock[2]
    }

    /// Postgres sends up to six fraction digits, which ISO8601DateFormatter doesn't take.
    static func instant(_ raw: String) -> Date? {
        ISO8601DateFormatter().date(from: raw.replacing(#/\.\d+/#, with: ""))
    }

    /// A moment on this phone, written as the API writes one.
    static func stamp(_ moment: Date) -> String { moment.ISO8601Format(.init(includingFractionalSeconds: true)) }

    static func key(_ day: Int) -> String {
        PhotoDaysWords.dayDate(day).formatted(Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day())
    }
}

/// Week columns, Monday first, for any run of days: a year (54 columns fit every one) or half of one (28 do).
struct CareerWeeks: Equatable {
    let start: Int
    let count: Int
    let columns: Int

    static func year(_ jan1: Int, length: Int) -> CareerWeeks { .init(start: jan1, count: length, columns: YearSquares.columns) }

    /// January to June and July to December, cut at today in the current year.
    static func halves(_ year: Int, length: Int) -> [CareerWeeks] {
        let jan1 = CareerDay.jan1(year), split = BuildBarcode.epochDay(year: year, month: 7, day: 1) - jan1
        return [.init(start: jan1, count: min(length, split), columns: 28),
                .init(start: jan1 + split, count: length - split, columns: 28)].filter { $0.count > 0 }
    }

    var end: Int { start + count - 1 }
    var first: Int { GarageAxis.weekday(start) }
    func square(_ day: Int) -> Int? { day >= start && day <= end ? day - start + first : nil }
    /// A day's place along the weeks, for the months over the squares.
    func position(_ day: Int) -> Double { Double(day - start + first) / 7 }

    func day(at point: CGPoint, width: CGFloat) -> Int? {
        let unit = width / (CGFloat(columns) - 0.16)
        guard unit > 0, point.x >= 0, point.y >= 0 else { return nil }
        let column = Int(point.x / unit), row = Int(point.y / unit)
        guard column < columns, row < 7 else { return nil }
        let day = start + column * 7 + row - first
        return day >= start && day <= end ? day : nil
    }
}

// MARK: The fold

/// One year as the screen draws it.
struct CareerYear: Identifiable, Equatable {
    /// Where a day was. `elsewhere` is a known place outside the year's list; as a pick it is every place without its
    /// own colour.
    enum Spot: Equatable {
        case place(String), elsewhere, unknown

        /// Part of a row's key.
        var id: String { switch self { case .place(let id): id; case .elsewhere: "elsewhere"; case .unknown: "unknown" } }
    }

    /// What a day's square says.
    struct Mark: Equatable { let spot: Spot; var worked = false }

    /// One car on one day. Its records are answered together, or the ones left would go on counting.
    struct WorkDay: Identifiable, Equatable {
        let day: Int
        let place: String?
        /// The clock there.
        let clock: Int
        /// In the order of their times.
        let sessions: [CareerRecord.Session]
        /// The other days these records have photos of, each with the records that stand there.
        let beside: [Int: Set<String>]
        /// Records whose words already stand under the day before.
        let told: Set<String>
        /// The person has said yes to all of it.
        let confirmed: Bool
        /// Only read as refused, on another phone say. `day` is then the record's UTC date, which can be the day after.
        let dated: Bool

        var id: String { CareerDay.key(day) + (dated ? ".refused" : "") }
        /// The records the person hasn't said are wrong. While there is one, the day is a work day.
        var standing: [CareerRecord.Session] { sessions.filter { $0.refusal == nil } }
        var stands: Bool { !standing.isEmpty }
        /// It has a square and counts. Not by a UTC date: once its refusal is taken back, the server says which day it is.
        var worked: Bool { stands && !dated }
        var doubted: Bool { standing.contains(where: \.doubted) }
        /// The records that speak for the day: the standing ones, or every one once none is left.
        private var heard: [CareerRecord.Session] { stands ? standing : sessions }

        /// Records whose times meet were made from the same photos, so the fullest of them speaks for the rest.
        private var runs: [[CareerRecord.Session]] {
            heard.reduce(into: []) { runs, s in
                if let end = runs.last?.map(\.end).max(), s.start <= end { runs[runs.count - 1].append(s) } else { runs.append([s]) }
            }
        }
        /// What was read from the photos. In a list of days a reading stands once, under the first of its days; a day
        /// shown `alone` has all of its own.
        func titles(alone: Bool) -> [String] {
            runs.compactMap { run in
                run.filter { $0.title != nil && (alone || !told.contains($0.id)) }.max { ($0.photos ?? 0) < ($1.photos ?? 0) }?.title
            }
        }
        /// The records its photos are kept on: the car's own first, then any merged into it. Work on a car that can't be
        /// opened has only the ones it names.
        func cars(_ owner: CareerRecord.Owner) -> [String] {
            let own = owner.car.map { [$0.id] } ?? []
            return own + Set(sessions.map(\.car)).subtracting(own).sorted()
        }
        /// From the first to the last photo its records can have of this day, in seconds since 1970. A record it shares with
        /// the day before or after is cut at midnight there. The server knows the clock of every place and this phone only
        /// those on the map, so the cut stays between that record's first and last photo: each day has one of them.
        var hours: (from: Int, to: Int) {
            func midnight(_ day: Int, in run: [CareerRecord.Session]?) -> Int {
                min(max(day * 86_400 - clock, (run?.map(\.start).min() ?? 0) + 1), run?.map(\.end).max() ?? 0)
            }
            let runs = runs
            return (beside[day - 1] == nil ? heard.map(\.start).min() ?? 0 : midnight(day, in: runs.first),
                    beside[day + 1] == nil ? heard.map(\.end).max() ?? 0 : midnight(day + 1, in: runs.last) - 1)
        }
    }

    struct Car: Identifiable, Equatable {
        let owner: CareerRecord.Owner
        /// Newest first.
        let days: [WorkDay]
        var id: String { owner.id }
        /// Days with work, without the ones the person said are wrong.
        var workDays: Int { days.count(where: \.worked) }

        /// Work without a car to open goes last; then the most days, then the newest. A refused day still counts here,
        /// so a row stays where it was answered.
        static func before(_ a: Car, _ b: Car) -> Bool {
            if (a.owner.car == nil) != (b.owner.car == nil) { return b.owner.car == nil }
            return a.days.count != b.days.count ? a.days.count > b.days.count : (a.days[0].day, a.id) > (b.days[0].day, b.id)
        }
    }

    let year: Int
    let jan1: Int
    /// Days drawn: the whole year, or through today in the current one.
    let length: Int
    let marks: [Int: Mark]
    /// Most days first.
    let stays: [CareerRecord.Stay]
    let cars: [Car]
    let workDays: Int
    let locatedDays: Int

    var id: Int { year }
    var carCount: Int { cars.count { $0.owner.car != nil && $0.workDays > 0 } }
    /// Days this year is known by, from whichever source knows more.
    var known: Int { max(marks.count, locatedDays) }

    var isBlank: Bool { marks.isEmpty && cars.isEmpty }

    /// Work on cars that can't be opened, one line for each reason. Which car it was stands on the day.
    var closed: [(words: String, days: [WorkDay])] {
        let removed = cars.filter { if case .removed = $0.owner { true } else { false } }
        let unread = cars.filter { if case .unread = $0.owner { true } else { false } }
        return [("Removed records", removed), ("Cars you can’t open", unread)].filter { !$0.1.isEmpty }.map { ($0.0, $0.1.flatMap(\.days)) }
    }

    /// Where a car was worked on. A day of work without a place of its own counts where its square is drawn.
    private func spot(_ work: WorkDay) -> Spot { work.place.map(Spot.place) ?? marks[work.day]?.spot ?? .unknown }

    /// One car's days, as squares.
    func marks(of car: Car) -> [Int: Mark] {
        car.days.filter(\.worked).reduce(into: [:]) { $0[$1.day] = Mark(spot: spot($1), worked: true) }
    }

    /// The same year with only what belongs to one colour: its days, the cars worked on there and their days. The
    /// places stay, so another can be picked.
    func only(_ picked: Spot?, hues: [String: Int]) -> CareerYear {
        guard let picked else { return self }
        let fits = { (spot: Spot) in CareerFold.belongs(spot, to: picked, hues: hues) }
        let kept = cars.compactMap { car -> Car? in
            let days = car.days.filter { fits(spot($0)) }
            return days.isEmpty ? nil : Car(owner: car.owner, days: days)
        }.sorted(by: Car.before)
        let work = kept.flatMap(\.days).filter(\.worked)
        // On a day with work at two places the square has the colour of the other one. Here the day counts, so it is drawn.
        let drawn = work.reduce(into: marks.filter { fits($0.value.spot) }) { $0[$1.day] = Mark(spot: spot($1), worked: true) }
        return CareerYear(year: year, jan1: jan1, length: length, marks: drawn, stays: stays, cars: kept, workDays: CareerFold.count(work), locatedDays: 0)
    }
}

/// One car on one day: a row, and the photos it opens.
struct CareerOpenedDay: Identifiable {
    let owner: CareerRecord.Owner
    let work: CareerYear.WorkDay
    var id: String { "\(owner.id).\(work.id)" }
    /// What its sheet asks for: photos on these records of the car, from one second to another.
    struct Shots: Hashable, Sendable { let cars: [String]; let from: Int; let to: Int }
    var shots: Shots {
        let hours = work.hours
        return .init(cars: work.cars(owner), from: hours.from, to: hours.to)
    }
}

enum CareerFold {
    /// Newest year first. `device` is this phone's own photo days, when it may read them.
    static func years(_ record: CareerRecord?, device: PhotoDays?, today: Int) -> [CareerYear] {
        let worked: [(owner: CareerRecord.Owner, years: [Int: [CareerYear.WorkDay]])] = record.map { record in
            let named = record.named
            return Dictionary(grouping: record.work) { record.owner($0.car, named: named).id }.values.map { rows in
                (owner: record.owner(rows[0].car, named: named),
                 years: Dictionary(grouping: workDays(rows, in: record).filter { $0.day <= today }) { CareerDay.year($0.day) })
            }
        } ?? []
        let mapped = Dictionary((record?.years ?? []).map { ($0.year, $0) }) { a, _ in a }
        let phone = Dictionary((device?.years ?? []).map { ($0.year, $0) }) { a, _ in a }
        let now = CareerDay.year(today)
        return Set(worked.flatMap(\.years.keys)).union(mapped.keys).union(phone.keys).filter { $0 <= now }.sorted(by: >).map { year in
            let jan1 = CareerDay.jan1(year)
            let length = year == now ? today - jan1 + 1 : CareerDay.length(year)
            let end = jan1 + length - 1
            var marks: [Int: CareerYear.Mark] = [:]
            // Weakest first: a photo on this phone, then where the server saw the person, then work on record.
            for d in phone[year]?.days ?? [] where d.photos > 0 && d.day <= end { marks[d.day] = .init(spot: .unknown) }
            if let map = mapped[year], let letters = map.letters {
                for (i, letter) in letters.utf8.enumerated() where i < length {
                    switch letter {
                    case UInt8(ascii: "1")...UInt8(ascii: "9"):
                        let rank = Int(letter - UInt8(ascii: "1"))
                        marks[jan1 + i] = .init(spot: map.stays.indices.contains(rank) ? .place(map.stays[rank].place) : .elsewhere)
                    case UInt8(ascii: "o"): marks[jan1 + i] = .init(spot: .elsewhere)
                    case UInt8(ascii: "u"): marks[jan1 + i] = .init(spot: .unknown)
                    default: break
                    }
                }
            }
            let cars = worked.compactMap { car in car.years[year].map { CareerYear.Car(owner: car.owner, days: $0) } }
            let work = Dictionary(grouping: cars.flatMap(\.days).filter(\.worked), by: \.day)
            for (day, cars) in work {
                // Work without a place of its own was where the day's photos were.
                marks[day] = .init(spot: place(of: cars).map(CareerYear.Spot.place) ?? marks[day]?.spot ?? .unknown, worked: true)
            }
            return CareerYear(
                year: year, jan1: jan1, length: length, marks: marks, stays: mapped[year]?.stays ?? [],
                cars: cars.sorted(by: CareerYear.Car.before),
                workDays: work.count, locatedDays: mapped[year]?.locatedDays ?? 0)
        }
    }

    /// One car's days, newest first, each with what is known of the records behind it.
    static func workDays(_ rows: [CareerRecord.Work], in record: CareerRecord) -> [CareerYear.WorkDay] {
        func known(_ rows: [CareerRecord.Work]) -> (rows: [CareerRecord.Work], sessions: [CareerRecord.Session]) {
            var seen: Set<String> = []
            let sessions = rows.flatMap { row in
                row.sessions.filter { seen.insert($0).inserted }.map { id in
                    let from = row.day * 86_400 - (row.dated ? 0 : record.clock(row.place))
                    var one = record.sessions[id] ?? .init(id: id, car: row.car, photos: nil, start: from, end: from + 86_399)
                    one.refusal = record.refused[id]
                    return one
                }
            }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
            // A record called wrong says nothing about a day that stands without it.
            let standing = rows.filter { $0.sessions.contains { record.refused[$0] == nil } }
            return (standing.isEmpty ? rows : standing, sessions)
        }
        // What was refused of a day that was read again is in a row of its own, so a day can have two.
        let on = Dictionary(grouping: rows.filter { !$0.dated }, by: \.day).mapValues(known)
        // A UTC date is not one of these days: it keeps its own row, with its own Undo, beside them.
        let apart = Dictionary(grouping: rows.filter(\.dated), by: \.day).mapValues(known).map { day, at in
            let place = at.rows.lazy.compactMap(\.place).first
            return CareerYear.WorkDay(day: day, place: place, clock: record.clock(place), sessions: at.sessions, beside: [:], told: [], confirmed: false, dated: true)
        }
        return (apart + on.map { day, at -> CareerYear.WorkDay in
            let ids = Set(at.sessions.map(\.id)), place = at.rows.lazy.compactMap(\.place).first
            let beside = Set(at.rows.flatMap(\.beside)).map { other in
                (other, Set((on[other]?.sessions ?? []).filter { $0.refusal == nil }.map(\.id)))
            }
            // A list ends with its year, so a record over New Year has its words in both.
            let before = day == CareerDay.jan1(CareerDay.year(day)) ? [] : on[day - 1]?.sessions ?? []
            return .init(day: day, place: place, clock: record.clock(place), sessions: at.sessions,
                         beside: Dictionary(uniqueKeysWithValues: beside), told: ids.intersection(before.map(\.id)),
                         confirmed: at.rows.allSatisfy(\.confirmed) || at.sessions.allSatisfy { $0.refusal != nil || $0.confirmed }, dated: false)
        }).sorted { ($0.day, $0.dated ? 0 : 1) > ($1.day, $1.dated ? 0 : 1) }
    }

    /// Days, however many cars share one.
    static func count(_ work: [CareerYear.WorkDay]) -> Int { Set(work.map(\.day)).count }

    /// Each record once, though it can stand on two of the days.
    static func records(_ work: [CareerYear.WorkDay]) -> [CareerRecord.Session] {
        var seen: Set<String> = []
        return work.flatMap(\.sessions).filter { seen.insert($0.id).inserted }
    }

    /// What "not right" is about: the records that still stand. One refused before keeps the answer it has.
    static func standing(_ work: [CareerYear.WorkDay]) -> [String] { records(work).filter { $0.refusal == nil }.map(\.id) }

    /// The records the last answer about these days was about, for its Undo.
    static func last(_ work: [CareerYear.WorkDay], _ said: (CareerRecord.Session) -> String?) -> [String] {
        let records = records(work)
        guard let last = records.compactMap(said).max() else { return [] }
        return records.filter { said($0) == last }.map(\.id)
    }

    /// How many photos each day's sheet shows. A day whose car has none left has no number, whatever its records counted:
    /// its sheet shows photos filed elsewhere, or nothing. Nor has one with more than a sheet holds.
    static func photos(_ asked: [CareerOpenedDay.Shots], among shots: [CareerShotWire], most: Int) -> [CareerOpenedDay.Shots: Int] {
        let filed = Dictionary(grouping: shots.compactMap { shot in CareerDay.second(shot.taken_at).map { (photo: shot, at: $0) } }) { $0.photo.vehicle_id ?? "" }
        return asked.reduce(into: [:]) { counts, day in
            let here = day.cars.flatMap { filed[$0] ?? [] }.filter { $0.at >= day.from && $0.at <= day.to }.map(\.photo)
            if !here.isEmpty, here.count <= most { counts[day] = once(here, \.id, \.duplicate_of).count }
        }
    }

    /// Each photo once, the first of its copies. A copy points at another one, which can be a copy too, or point back at it.
    static func once<Photo>(_ photos: [Photo], _ id: (Photo) -> UUID, _ original: (Photo) -> UUID?) -> [Photo] {
        let here = Set(photos.map(id))
        var same: [UUID: UUID] = [:]
        func first(_ id: UUID) -> UUID {
            var id = id
            while let next = same[id] { id = next }
            return id
        }
        for photo in photos {
            guard let of = original(photo), here.contains(of) else { continue }
            let a = first(id(photo)), b = first(of)
            if a != b { same[a] = b }
        }
        var shown: Set<UUID> = []
        return photos.filter { shown.insert(first(id($0))).inserted }
    }

    /// The other days that go or stay with an answer about these: nothing stands there but the records it is about.
    static func also(_ work: [CareerYear.WorkDay]) -> [Int] {
        let ids = Set(work.flatMap(\.sessions).map(\.id))
        let clear = work.flatMap { $0.beside.filter { !$0.value.isEmpty && $0.value.isSubset(of: ids) }.keys }
        return Set(clear).subtracting(work.map(\.day)).sorted()
    }

    /// The place most of the day's photos are from. Work at two places in a day is still one square.
    static func place(of cars: [CareerYear.WorkDay]) -> String? {
        let photos = cars.reduce(into: [String: Int]()) { sum, car in
            if let place = car.place { sum[place, default: 0] += max(1, car.standing.reduce(0) { $0 + ($1.photos ?? 0) }) }
        }
        return photos.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }

    /// Whether a day belongs to what the person picked: everything, one place, every place without its own colour, or
    /// the days whose place isn't known.
    static func belongs(_ spot: CareerYear.Spot, to picked: CareerYear.Spot?, hues: [String: Int]) -> Bool {
        guard let picked else { return true }
        if picked == .elsewhere, case .place(let id) = spot { return hues[id] == nil }
        return spot == picked
    }

    /// The oldest years that hold next to nothing (scans, a camera with the wrong date) fold into one row. A year keeps
    /// its own row from a tenth of the fullest year's days, so a small library folds nothing.
    static func split(_ years: [CareerYear]) -> (shown: [CareerYear], earlier: [CareerYear]) {
        let most = years.map(\.known).max() ?? 0
        let thin = years.reversed().prefix { $0.known * 10 < most }.count
        return (Array(years.dropLast(thin)), Array(years.suffix(thin)))
    }

    /// The three places with the most days get their own colour, oldest first, so a colour stays with its place as days
    /// are added. With the one for "elsewhere" that is as many as stay apart for every pair in light, dark and
    /// colour-blind sight.
    static func hues(_ record: CareerRecord?) -> [String: Int] {
        guard let record else { return [:] }
        var days: [String: Int] = [:], first: [String: Int] = [:]
        for stay in record.years.flatMap(\.stays) {
            days[stay.place, default: 0] += stay.days
            if let f = stay.first { first[stay.place] = min(first[stay.place] ?? f, f) }
        }
        for work in record.work where !work.dated && work.sessions.contains(where: { record.refused[$0] == nil }) {
            guard let place = work.place else { continue }
            if record.years.isEmpty { days[place, default: 0] += 1 }
            first[place] = min(first[place] ?? work.day, work.day)
        }
        let top = days.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(3).map(\.key)
        let steady = top.sorted { (first[$0] ?? .max, $0) < (first[$1] ?? .max, $1) }
        return Dictionary(uniqueKeysWithValues: steady.enumerated().map { ($0.element, $0.offset) })
    }

    /// Cars worked on and days with work, over every year shown.
    static func totals(_ years: [CareerYear]) -> (cars: Int, workDays: Int) {
        (Set(years.flatMap(\.cars).filter { $0.owner.car != nil && $0.workDays > 0 }.map(\.id)).count, years.reduce(0) { $0 + $1.workDays })
    }
}

// MARK: Words

enum CareerWords {
    static func clean(_ raw: String?) -> String? {
        let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }

    static func days(_ n: Int) -> String { PhotoDaysWords.count(n, "day") }
    static func workDays(_ n: Int) -> String { PhotoDaysWords.count(n, "work day") }
    /// The days that count as work. When the person has called every one wrong, only how many there are.
    static func days(_ work: [CareerYear.WorkDay]) -> String {
        let worked = CareerFold.count(work.filter(\.worked))
        return worked > 0 ? workDays(worked) : days(CareerFold.count(work))
    }
    static func cars(_ n: Int) -> String { PhotoDaysWords.count(n, "car") }
    static func photos(_ n: Int) -> String { PhotoDaysWords.count(n, "photo") }

    /// "2017–2026", or one year.
    static func range(_ years: [CareerYear]) -> String? {
        guard let first = years.last?.year, let last = years.first?.year else { return nil }
        return first == last ? String(first) : "\(first)–\(last)"
    }

    /// "Mar 3", or "Mar 3 – Jun 20": the row already stands under its year.
    static func dates(_ work: [CareerYear.WorkDay]) -> String {
        guard let first = work.map(\.day).min(), let last = work.map(\.day).max() else { return "" }
        return first == last ? day(first, "MMMd") : "\(day(first, "MMMd")) – \(day(last, "MMMd"))"
    }

    /// "Tue, Mar 4"
    static func day(_ day: Int, _ template: String = "EEEMMMd") -> String {
        let f = DateFormatter()
        f.timeZone = .gmt
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: PhotoDaysWords.dayDate(day))
    }

    /// "Tue, Mar 4 and Thu, Mar 6"
    static func list(_ days: [Int]) -> String { ListFormatter.localizedString(byJoining: days.map { day($0) }) }

    static func name(_ owner: CareerRecord.Owner) -> String {
        switch owner {
        case .car(let car), .removed(let car): NukeDisplay.vehicleName(year: car.year, make: car.make, model: car.model) ?? "Car without a name"
        case .unread: "A car you can’t open"
        }
    }

    /// Where a day's photos are, when its own car has none of them.
    static func filed(under cars: [CareerRecord.Owner], loose: Bool) -> String {
        if cars.isEmpty { return "Not filed under a car" }
        let names = Set(cars.map { if case .unread = $0 { "a car you can’t open" } else { name($0) } }).sorted()
        return "Filed under \(ListFormatter.localizedString(byJoining: names))" + (loose ? ", and some under no car" : "")
    }

    /// A legend holds five names at once; the open year prints them whole.
    static func short(_ label: String) -> String { label.count > 24 ? label.prefix(23).trimmingCharacters(in: .whitespaces) + "…" : label }

    /// What VoiceOver says for a year.
    static func spoken(_ year: CareerYear, record: CareerRecord?) -> String {
        [String(year.year), year.carCount > 0 ? cars(year.carCount) : nil,
         year.workDays > 0 ? workDays(year.workDays) : days(year.known),
         year.stays.first.flatMap { record?.label($0.place) }.map { "mostly \($0)" }].compactMap { $0 }.joined(separator: ", ")
    }

    /// The map's own terms for what this screen shows, in the order a person meets them.
    static let terms: [(key: String, title: String)] = [
        ("days", "A day’s place"), ("day", "A day"), ("days_present", "Days at a place"), ("name", "A place’s name"),
    ]
}
