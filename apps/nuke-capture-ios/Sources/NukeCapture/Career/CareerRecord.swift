// CareerRecord.swift — a person's photo library as their career: every year, the places in it, the cars worked on there.
//
// What it is made of. Each part can be missing without the others:
//   • library_career_map()     each day's place, and the places of each year with their days and photos
//   • work_sessions            one car on one day; only the signed-in person's own rows count
//   • work_day_refusals        the days that person said are wrong; the server takes those off work_sessions
//   • v_library_career_work    the names of work places outside a year's top places
//   • vehicles                 a car's name and photo, and the record it was merged into
//   • the phone's library      photos per day (PhotoDays), when the person allows it; it never leaves the phone
// Everything here is pure, so it is unit-tested. A number on screen is the server's own or a count of rows it returned.

import Foundation

/// What the screen draws, as last read for one account. Coordinates and the records behind a name stay on the server.
struct CareerRecord: Codable, Equatable, Sendable {
    enum Status: String, Codable, Sendable { case current, stale, notBuilt = "not_built" }

    struct Place: Codable, Equatable, Sendable {
        let id: String
        var name: String?
        let area: String?
        /// Several records could name this place and the first was taken.
        var unsure = false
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

    struct Session: Codable, Equatable, Sendable, Identifiable {
        let id: String
        let day: Int
        let car: String
        let place: String?
        let photos: Int
        /// What a model read from the photos. Nobody has checked it.
        var title: String?
        var confirmed: Bool
        /// Set while the person's word that the day is wrong stands. Such a day counts nowhere.
        var refusal: Refusal?

        /// The reading itself says the photos show something else, so the day is never confirmed along with others.
        var doubted: Bool { title?.localizedCaseInsensitiveContains("off-subject") == true }
    }

    struct Refusal: Codable, Equatable, Sendable {
        let reason: WorkDaySkips.Reason?
        /// The server hasn't answered, so it is only on this phone.
        var unsent = false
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
    /// The server's own words for what it counts, by key.
    var definitions: [String: String] = [:]
    var places: [String: Place] = [:]
    var years: [Year] = []
    var sessions: [Session] = []
    /// Rows the server counted and a read didn't reach.
    var sessionsUnread = 0
    var cars: [String: Car] = [:]

    /// Where a car's work belongs now. A duplicate's work follows it into the record it was merged into.
    enum Owner: Equatable {
        case car(Car)
        case removed
        /// Not returned to this account.
        case unread

        var id: String {
            switch self {
            case .car(let car): car.id
            case .removed: "removed"
            case .unread: "unread"
            }
        }
        var car: Car? { if case .car(let car) = self { car } else { nil } }
    }

    func owner(_ id: String) -> Owner {
        var seen: Set<String> = []
        var next = id
        while seen.insert(next).inserted {
            guard let car = cars[next] else { return .unread }
            guard let into = car.mergedInto else { return car.removed ? .removed : .car(car) }
            next = into
        }
        return .removed   // records merged into each other
    }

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
        /// The key's presence, whatever its value, says the server takes names.
        let takesNames: Bool

        private enum Key: String, CodingKey {
            case place_id, name, area, name_ambiguous, days_present, photos, rank, spans, named_by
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

/// One row of v_library_career_work: only its place is used, the numbers come from the sessions themselves.
struct CareerWorkWire: Decodable {
    let user_id: String
    let place_id, place, area: String?
}

struct CareerSessionWire: Decodable {
    let id, user_id, session_date: String
    let vehicle_id, place_id, owner_confirmed_at, title: String?
    let image_count: Int?
}

/// A standing row of work_day_refusals. How many photos the day has stays with its emptied session.
struct CareerRefusalWire: Decodable {
    let session_id, user_id, vehicle_id, session_date, reason: String
    let place_id: String?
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
                                           unsure: p.name_ambiguous ?? false)
            }
            return Year(year: y.year, photos: y.dated_rows, locatedDays: y.located_days ?? 0,
                        stays: ranked.map { p in
                            Stay(place: p.place_id, days: p.days_present, photos: p.photos,
                                 first: (p.spans ?? []).compactMap { BuildBarcode.epochDay($0.first_day) }.min())
                        },
                        letters: y.days.flatMap { $0.utf8.count == CareerDay.length(y.year) ? $0 : nil })
        }
    }

    /// Places the map already describes keep its words.
    mutating func take(_ work: [CareerWorkWire], user: String) {
        for row in work where Self.same(row.user_id, user) {
            guard let id = row.place_id, places[id] == nil else { continue }
            places[id] = Place(id: id, name: CareerWords.clean(row.place), area: CareerWords.clean(row.area))
        }
    }

    /// Row security also returns sessions other people recorded on a car this person can see. Those are not their days.
    mutating func take(_ rows: [CareerSessionWire], total: Int, user: String) {
        var seen: Set<String> = []   // a row can come on two pages when one lands between them
        let read = rows.filter { seen.insert($0.id).inserted }
        sessionsUnread = max(0, total - read.count)
        sessions = read.filter { Self.same($0.user_id, user) }.compactMap { row in
            guard let car = row.vehicle_id, let day = BuildBarcode.epochDay(row.session_date) else { return nil }
            return Session(id: row.id, day: day, car: car, place: row.place_id, photos: row.image_count ?? 0,
                           title: CareerWords.clean(row.title), confirmed: row.owner_confirmed_at != nil)
        } + sessions.filter { $0.refusal != nil && !seen.contains($0.id) }
    }

    /// Nil when the server has nowhere to keep them yet.
    mutating func take(_ refusals: [CareerRefusalWire]?, user: String) {
        canRefuse = refusals != nil
        let refused = (refusals ?? []).filter { Self.same($0.user_id, user) }.compactMap { row in
            BuildBarcode.epochDay(row.session_date).map {
                Session(id: row.session_id, day: $0, car: row.vehicle_id, place: row.place_id, photos: 0, confirmed: false,
                        refusal: Refusal(reason: .init(rawValue: row.reason)))
            }
        }
        let ids = Set(refused.map(\.id))
        sessions = sessions.filter { $0.refusal == nil && !ids.contains($0.id) } + refused
    }

    /// Lays what was said on this phone, and not answered yet, over what the server returned.
    mutating func take(_ notes: [String: WorkDaySkips.Note]) {
        guard !notes.isEmpty else { return }
        for i in sessions.indices {
            guard let note = notes[sessions[i].id.lowercased()] else { continue }
            sessions[i].refusal = note.reason.map { Refusal(reason: $0, unsent: true) }
        }
    }

    mutating func take(_ rows: [CareerCarWire]) {
        for r in rows {
            cars[r.id] = Car(id: r.id, year: r.year, make: r.make, model: r.model, photo: r.primary_image_url,
                             mergedInto: r.merged_into_vehicle_id, removed: r.deleted_at != nil)
        }
    }

    /// Cars named by a session or a merge whose own row hasn't been read.
    var missingCars: [String] {
        Set(sessions.map(\.car)).union(cars.values.compactMap(\.mergedInto)).subtracting(cars.keys).sorted()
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

    /// Postgres sends up to six fraction digits, which ISO8601DateFormatter doesn't take.
    static func instant(_ raw: String) -> Date? {
        ISO8601DateFormatter().date(from: raw.replacing(#/\.\d+/#, with: ""))
    }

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

    struct Car: Identifiable, Equatable {
        let owner: CareerRecord.Owner
        /// Newest first.
        let sessions: [CareerRecord.Session]
        var id: String { owner.id }
        /// Days with work, without the ones the person said are wrong.
        var days: Int { CareerFold.days(sessions.filter { $0.refusal == nil }) }

        /// Work without a car to open goes last; then the most days, then the newest. A refused day still counts here,
        /// so a row stays where it was answered.
        static func before(_ a: Car, _ b: Car) -> Bool {
            if (a.owner.car == nil) != (b.owner.car == nil) { return b.owner.car == nil }
            let days = (CareerFold.days(a.sessions), CareerFold.days(b.sessions))
            return days.0 != days.1 ? days.0 > days.1 : (a.sessions[0].day, a.id) > (b.sessions[0].day, b.id)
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
    var carCount: Int { cars.count { $0.owner.car != nil && $0.days > 0 } }
    /// Days this year is known by, from whichever source knows more.
    var known: Int { max(marks.count, locatedDays) }

    var isBlank: Bool { marks.isEmpty && cars.isEmpty }

    /// Where a car was worked on. A day of work without a place of its own counts where its square is drawn.
    private func spot(_ session: CareerRecord.Session) -> Spot {
        session.place.map(Spot.place) ?? marks[session.day]?.spot ?? .unknown
    }

    /// One car's days, as squares.
    func marks(of car: Car) -> [Int: Mark] {
        Dictionary(car.sessions.filter { $0.refusal == nil }.map { ($0.day, Mark(spot: spot($0), worked: true)) }) { a, _ in a }
    }

    /// The same year with only what belongs to one colour: its days, the cars worked on there and their days. The
    /// places stay, so another can be picked.
    func only(_ picked: Spot?, hues: [String: Int]) -> CareerYear {
        guard let picked else { return self }
        let fits = { (spot: Spot) in CareerFold.belongs(spot, to: picked, hues: hues) }
        let kept = cars.compactMap { car -> Car? in
            let sessions = car.sessions.filter { fits(spot($0)) }
            return sessions.isEmpty ? nil : Car(owner: car.owner, sessions: sessions)
        }.sorted(by: Car.before)
        return CareerYear(year: year, jan1: jan1, length: length, marks: marks.filter { fits($0.value.spot) }, stays: stays, cars: kept,
                          workDays: CareerFold.days(kept.flatMap(\.sessions).filter { $0.refusal == nil }), locatedDays: 0)
    }
}

enum CareerFold {
    /// Newest year first. `device` is this phone's own photo days, when it may read them.
    static func years(_ record: CareerRecord?, device: PhotoDays?, today: Int) -> [CareerYear] {
        let sessions = Dictionary(grouping: (record?.sessions ?? []).filter { $0.day <= today }) { CareerDay.year($0.day) }
        let mapped = Dictionary((record?.years ?? []).map { ($0.year, $0) }) { a, _ in a }
        let phone = Dictionary((device?.years ?? []).map { ($0.year, $0) }) { a, _ in a }
        let now = CareerDay.year(today)
        return Set(sessions.keys).union(mapped.keys).union(phone.keys).filter { $0 <= now }.sorted(by: >).map { year in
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
            let work = sessions[year] ?? [], standing = work.filter { $0.refusal == nil }
            for (day, rows) in Dictionary(grouping: standing, by: \.day) {
                // Work without a place of its own was where the day's photos were.
                marks[day] = .init(spot: place(of: rows).map(CareerYear.Spot.place) ?? marks[day]?.spot ?? .unknown, worked: true)
            }
            let cars = Dictionary(grouping: work) { record?.owner($0.car).id ?? "unread" }.values.map { rows in
                CareerYear.Car(owner: record?.owner(rows[0].car) ?? .unread,
                               sessions: rows.sorted { ($0.day, $1.id) > ($1.day, $0.id) })
            }
            return CareerYear(
                year: year, jan1: jan1, length: length, marks: marks, stays: mapped[year]?.stays ?? [],
                cars: cars.sorted(by: CareerYear.Car.before),
                workDays: days(standing), locatedDays: mapped[year]?.locatedDays ?? 0)
        }
    }

    /// Two records of one day are one day.
    static func days(_ sessions: [CareerRecord.Session]) -> Int { Set(sessions.map(\.day)).count }

    /// The place most of the day's photos are from. Work at two places in a day is still one square.
    static func place(of rows: [CareerRecord.Session]) -> String? {
        let photos = rows.reduce(into: [String: Int]()) { sum, row in
            if let place = row.place { sum[place, default: 0] += max(1, row.photos) }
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
        for s in record.sessions where s.refusal == nil {
            guard let place = s.place else { continue }
            if record.years.isEmpty { days[place, default: 0] += 1 }
            first[place] = min(first[place] ?? s.day, s.day)
        }
        let top = days.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(3).map(\.key)
        let steady = top.sorted { (first[$0] ?? .max, $0) < (first[$1] ?? .max, $1) }
        return Dictionary(uniqueKeysWithValues: steady.enumerated().map { ($0.element, $0.offset) })
    }

    /// Cars worked on and days with work, over every year shown.
    static func totals(_ years: [CareerYear]) -> (cars: Int, workDays: Int) {
        (Set(years.flatMap(\.cars).filter { $0.owner.car != nil && $0.days > 0 }.map(\.id)).count, years.reduce(0) { $0 + $1.workDays })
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
    /// A car's days that count as work. When the person has called every one wrong, only how many there are.
    static func days(_ car: CareerYear.Car) -> String { car.days > 0 ? workDays(car.days) : days(CareerFold.days(car.sessions)) }
    static func cars(_ n: Int) -> String { PhotoDaysWords.count(n, "car") }
    static func photos(_ n: Int) -> String { PhotoDaysWords.count(n, "photo") }

    /// "2017–2026", or one year.
    static func range(_ years: [CareerYear]) -> String? {
        guard let first = years.last?.year, let last = years.first?.year else { return nil }
        return first == last ? String(first) : "\(first)–\(last)"
    }

    /// "Mar 3", or "Mar 3 – Jun 20": the row already stands under its year.
    static func dates(_ sessions: [CareerRecord.Session]) -> String {
        guard let first = sessions.map(\.day).min(), let last = sessions.map(\.day).max() else { return "" }
        return first == last ? day(first, "MMMd") : "\(day(first, "MMMd")) – \(day(last, "MMMd"))"
    }

    static func day(_ day: Int, _ template: String = "EEEMMMd") -> String {
        let f = DateFormatter()
        f.timeZone = .gmt
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: PhotoDaysWords.dayDate(day))
    }

    static func name(_ owner: CareerRecord.Owner) -> String {
        switch owner {
        case .car(let car): NukeDisplay.vehicleName(year: car.year, make: car.make, model: car.model) ?? "Car without a name"
        case .removed: "Removed records"
        case .unread: "Cars you can't open"
        }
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
