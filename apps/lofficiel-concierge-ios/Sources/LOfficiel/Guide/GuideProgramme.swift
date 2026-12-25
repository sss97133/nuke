import Foundation

/// All dates on the island, including when a reader plans a trip from abroad.
enum IslandDay {
    static let zone = TimeZone(identifier: "America/St_Barthelemy") ?? TimeZone(secondsFromGMT: -14400)!
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        return c
    }()
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = calendar
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone
        f.dateFormat = "yyyy-MM-dd"
        f.isLenient = false
        return f
    }()
    static func key(_ date: Date) -> String { formatter.string(from: date) }
    static func date(_ key: String) -> Date? {
        guard key.count == 10, let d = formatter.date(from: key), self.key(d) == key else { return nil }
        return d
    }
    static func shift(_ day: String, _ amount: Int) -> String {
        guard let d = date(day), let next = calendar.date(byAdding: .day, value: amount, to: d) else { return day }
        return key(next)
    }
    static func clock(_ day: String, _ time: String?) -> Date? {
        guard let time, time.count == 5, time.dropFirst(2).first == ":",
              (time.prefix(2) + time.suffix(2)).allSatisfy({ $0.isASCII && $0.isNumber }),
              let h = Int(time.prefix(2)), let m = Int(time.suffix(2)),
              (0...23).contains(h), (0...59).contains(m), let d = date(day) else { return nil }
        return calendar.date(bySettingHour: h, minute: m, second: 0, of: d)
    }
    static func label(_ key: String, _ pattern: String = "EEE, d MMM") -> String {
        guard let d = date(key) else { return key }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = zone
        f.dateFormat = pattern
        return f.string(from: d)
    }
    static func title(_ day: String) -> String {
        switch day.suffix(5) {
        case "12-31": return "New Year’s Eve"
        case "12-25": return "Christmas Day"
        case "01-01": return "New Year’s Day"
        default: return label(day, "EEEE") + " in St Barth"
        }
    }
}


/// A listing and a location are different things. Count stable venue IDs in the
/// camera, after the day/period/area filters, independent of pin clustering.
struct MapProgrammeSummary: Equatable {
    let count: Int
    let listings: Int
    let area: String?
    let title: String
    let detail: String
    let accessibility: String

    init(events: [GuideEvent], day: String, today: String, evening: Bool) {
        let areas = Set(events.map(\.place.area))
        area = areas.count == 1 ? areas.first : nil
        let n = Set(events.map(\.place.id)).count
        count = n
        listings = events.count
        let date = IslandDay.label(day, "d MMM")
        let when: String
        if evening { when = day == today ? "Tonight" : date + " evening" }
        else if ["12-25","12-31","01-01"].contains(String(day.suffix(5))) { when = IslandDay.title(day) }
        else { when = day == today ? "Today" : IslandDay.label(day, "EEE d MMM") }
        title = area.map { $0 + " · " + (day == today || evening ? when : date) } ?? when
        let noun = n == 1 ? "place" : "places"
        detail = n == 0 ? "No places on this map" : "\(n) \(noun) on map" + (events.count > n ? " · \(events.count) listings" : "")
        accessibility = "\(title), \(detail)"
    }
}

/// Public, selected programme. No private guest, capacity, or sales fields.
struct IslandEdition: Decodable, Equatable {
    let version: Int
    let revision: Int
    let checked: String
    let cover: URL
    let bay: URL
    let places: [Place]
    let programmes: [Programme]

    struct Place: Decodable, Hashable, Identifiable {
        let id, name, area: String
        let orgId, address: String?
        let latitude, longitude: Double?
        let photo, mapSource: URL?
        let instagram: String?
        var usesOpenStreetMap: Bool { mapSource?.host == "www.openstreetmap.org" }
    }

    struct PublicHost: Decodable, Hashable {
        let name: String
        let instagram, detail: String?
        let day, checked: String?
        let source, menu: URL?
        var profile: URL? { IslandEdition.instagram(instagram) }
    }

    /// A named performer. The follower count only orders the biggest names.
    struct Artist: Decodable, Hashable {
        let name: String
        let instagram: String?
        let followers: Int?
    }

    static func instagram(_ handle: String?) -> URL? {
        guard let handle, handle.range(of:"^(?!.*\\.\\.)(?!\\.)(?!.*\\.$)[a-zA-Z0-9._]{1,30}$",options:.regularExpression) != nil else { return nil }
        return URL(string:"https://www.instagram.com/" + handle + "/")
    }

    struct RestaurantMenu: Decodable, Hashable {
        struct Dish: Decodable, Hashable { let name: String; let euros: Int }
        let label, checked: String
        let url: URL
        let dishes: [Dish]?
    }

    struct Programme: Decodable, Hashable, Identifiable {
        let id, venue, title, period, description: String
        let occurrenceKey: String?
        let take, priceNote: String?
        var host: PublicHost?
        var menu: RestaurantMenu?
        let notes: [PublicHost]?
        let artists: [Artist]?
        let days, tags: [String]
        let start, end, series, basis, breakStart, breakEnd, check, checked: String?
        let steps: [[String]]?
        let minTable, price: Int?
        let fromPrice, walkIn, tickets, noTable, nextDay: Bool?
        let article: URL?
        let articleTitle: String?
        let source: URL
        let more: [URL]?
        let photo, artwork, background: URL?
        var offersTables: Bool {
            noTable != true && walkIn != true && tickets != true && !tags.contains("wellness")
        }
        var label: String {
            switch basis {
            case "hours": return "Regular hours"
            case "reported": return "Reported · Check with host"
            default: return "Announced date"
            }
        }
    }

    enum Invalid: Error { case document }
    static func decode(_ data: Data) throws -> IslandEdition {
        // A bad refresh must never replace a good edition or strand saved references.
        guard data.count <= 2_000_000 else { throw Invalid.document }
        let edition = try JSONDecoder().decode(Self.self, from: data)
        let venues = Set(edition.places.map(\.id))
        let revision = String(edition.revision)
        let interests = Set(GuideBrief.interests.map(\.0))
        guard edition.version == 1, IslandDay.date(edition.checked) != nil, revision.count == 10,
              revision.hasPrefix(edition.checked.replacingOccurrences(of:"-",with:"")),
              !edition.places.isEmpty, !edition.programmes.isEmpty,
              venues.count == edition.places.count,
              Set(edition.programmes.map(\.id)).count == edition.programmes.count else { throw Invalid.document }
        var urls = [edition.cover, edition.bay] + edition.places.compactMap(\.photo) + edition.places.compactMap(\.mapSource)
        for v in edition.places {
            guard !v.name.isEmpty, !v.area.isEmpty,
                  v.id.range(of:"^[a-z0-9-]+$",options:.regularExpression) != nil,
                  v.orgId == nil || UUID(uuidString:v.orgId ?? "") != nil,
                  (v.latitude == nil && v.longitude == nil && v.mapSource == nil) ||
                    ((17.85...17.99).contains(v.latitude ?? 0) && (-62.96 ... -62.74).contains(v.longitude ?? 0))
            else { throw Invalid.document }
        }
        var savedIDs = Set<String>()
        for p in edition.programmes {
            if let key = p.occurrenceKey {
                guard edition.programmes.contains(where:{ $0.id == key && $0.occurrenceKey == nil && $0.venue == p.venue })
                else { throw Invalid.document }
            }
            guard venues.contains(p.venue), !p.title.isEmpty, !p.description.isEmpty,
                  !p.tags.isEmpty, Set(p.tags).count == p.tags.count, Set(p.tags).isSubset(of:interests),
                  p.basis == nil || ["hours", "reported"].contains(p.basis ?? ""),
                  (p.article == nil) == (p.articleTitle == nil),
                  p.article == nil || p.article?.host == "www.lofficielstbarth.com",
                  p.id.range(of: "^[a-z0-9-]+$", options: .regularExpression) != nil,
                  p.nextDay != true || (p.start == "00:00" && p.period == "evening"),
                  p.checked == nil || (IslandDay.date(p.checked ?? "") != nil && (p.checked ?? "") <= edition.checked),
                  ["day", "evening", "unknown"].contains(p.period),
                  (p.minTable ?? 1) >= 1, (p.price ?? 0) >= 0,
                  p.minTable == nil || p.offersTables, p.fromPrice != true || p.price != nil,
                  p.end == nil || p.end != p.start,
                  !p.days.isEmpty, Set(p.days).count == p.days.count,
                  p.steps?.allSatisfy({ $0.count == 2 }) ?? true else { throw Invalid.document }
            if let take = p.take {
                guard (1...68).contains(take.count), !take.contains(where:\.isNewline) else { throw Invalid.document }
            }
            if let note = p.priceNote {
                guard (p.price ?? 0) > 0, (1...160).contains(note.count),
                      !note.contains(where:\.isNewline) else { throw Invalid.document }
            }
            if let notes = p.notes {
                guard !notes.isEmpty, Set(notes.compactMap(\.day)).count == notes.count else { throw Invalid.document }
                for note in notes {
                    guard let day = note.day, let checked = note.checked, let source = note.source,
                          p.days.contains(day), IslandDay.date(checked) != nil, checked <= edition.checked,
                          checked <= day, let detail = note.detail, !detail.isEmpty else { throw Invalid.document }
                    urls.append(source)
                    if let url = note.menu { urls.append(url) }
                }
            }
            if let host = p.host, host.source != nil || host.menu != nil || host.day != nil || host.checked != nil {
                throw Invalid.document
            }
            for host in ([p.host].compactMap { $0 } + (p.notes ?? [])) {
                guard (1...80).contains(host.name.count), (host.detail?.count ?? 0) <= 200,
                      host.instagram == nil || host.profile != nil else { throw Invalid.document }
            }
            if let menu = p.menu {
                guard IslandDay.date(menu.checked) != nil, menu.checked <= edition.checked,
                      (1...60).contains(menu.label.count), (1...5).contains(menu.dishes?.count ?? 1),
                      menu.dishes?.allSatisfy({ (1...68).contains($0.name.count) && (1...99999).contains($0.euros) }) ?? true
                else { throw Invalid.document }
                urls.append(menu.url)
            }
            urls += [p.source, p.photo, p.artwork, p.background, p.article].compactMap { $0 }
            urls += p.more ?? []
            for day in p.days {
                guard savedIDs.insert((p.occurrenceKey ?? p.id) + "@" + day).inserted else { throw Invalid.document }
                guard IslandDay.date(day) != nil,
                      p.start == nil || IslandDay.clock(day, p.start) != nil,
                      p.end == nil || (p.start != nil && IslandDay.clock(day, p.end) != nil)
                else { throw Invalid.document }
                if p.breakStart != nil || p.breakEnd != nil {
                    guard let opening = p.start, let close = p.end, let first = p.breakStart, let last = p.breakEnd,
                          opening < first && first < last && last < close,
                          IslandDay.clock(day,first) != nil, IslandDay.clock(day,last) != nil else { throw Invalid.document }
                }
            }
        }
        guard urls.allSatisfy({ $0.scheme == "https" && $0.host != nil && $0.user == nil && $0.password == nil && $0.port == nil }) else { throw Invalid.document }
        return edition
    }

    var occurrences: [GuideEvent] {
        let byKey = Dictionary(uniqueKeysWithValues: places.map { ($0.id, $0) })
        return programmes.flatMap { p -> [GuideEvent] in
            guard let venue = byKey[p.venue] else { return [] }
            return p.days.map { day in
                var listing = p
                if let note = p.notes?.first(where:{ $0.day == day }) {
                    listing.host = note
                    if let url = note.menu, let checked = note.checked {
                        listing.menu = RestaurantMenu(label:"Menu for this date",checked:checked,url:url,dishes:nil)
                    }
                }
                return GuideEvent(day:day,programme:listing,place:venue)
            }
        }.sorted { ($0.day, $0.sortKey, $0.id) < ($1.day, $1.sortKey, $1.id) }
    }
}

/// A public Instagram profile shown beside a listing.
struct GuideProfile: Hashable, Identifiable {
    let name, handle: String
    let url: URL
    var id: String { handle.lowercased() }
}

extension GuideEvent {
    var headliner: IslandEdition.Artist? {
        (programme.artists ?? []).filter { ($0.followers ?? 0) > 0 }.max { $0.followers! < $1.followers! }
    }
    /// A dinner or gala title can leave out its headline act.
    var unnamedAct: String? {
        guard let name = headliner?.name else { return nil }
        return [programme.title,programme.series].compactMap { $0 }.contains { $0.localizedCaseInsensitiveContains(name) } ? nil : name
    }
    /// Performers, then the venue. The host has its own link.
    var profiles: [GuideProfile] {
        var seen = Set([programme.host?.instagram?.lowercased()].compactMap { $0 })
        return ((programme.artists ?? []).map { ($0.name,$0.instagram) } + [(place.name,place.instagram)]).compactMap { name, handle in
            guard let handle, let url = IslandEdition.instagram(handle), seen.insert(handle.lowercased()).inserted else { return nil }
            return GuideProfile(name:name,handle:handle,url:url)
        }
    }
    /// The best-known artists in the coming week, one night each, in date order.
    static func biggest(_ events: [GuideEvent], after day: String, now: Date, count: Int = 6, days: Int = 9) -> [GuideEvent] {
        let last = IslandDay.shift(day,days-1)
        let ranked = events.filter { $0.day > day && $0.day <= last && $0.headliner != nil && !$0.finished(now) }.sorted { a, b in
            let x = a.headliner?.followers ?? 0, y = b.headliner?.followers ?? 0
            let p = a.programme.basis == "reported", q = b.programme.basis == "reported"
            return x != y ? x > y : p != q ? q : (a.day,a.sortKey,a.id) < (b.day,b.sortKey,b.id)
        }
        var names = Set<String>()
        return ranked.filter { names.insert($0.headliner?.name ?? "").inserted }.prefix(count)
            .sorted { ($0.day,$0.sortKey,$0.id) < ($1.day,$1.sortKey,$1.id) }
    }
}

struct GuideEvent: Hashable, Identifiable {
    let day: String
    let programme: IslandEdition.Programme
    let place: IslandEdition.Place
    var id: String { "\(programme.occurrenceKey ?? programme.id)@\(day)" }
    var key: String { "guide:" + id }
    var title: String { programme.title }
    var openingDay: String { programme.nextDay == true ? IslandDay.shift(day, 1) : day }
    var start: Date? { IslandDay.clock(openingDay, programme.start) }
    var end: Date? {
        guard let start, let end = IslandDay.clock(openingDay, programme.end) else { return nil }
        return end > start ? end : IslandDay.calendar.date(byAdding: .day, value: 1, to: end)
    }
    var sortKey: String { programme.nextDay == true ? "24:00" : (programme.start ?? "99:99") }
    var hour: String {
        programme.nextDay == true ? "Late" : (programme.start ?? (programme.period == "day" ? "Day" : programme.period == "evening" ? "Eve" : "TBC"))
    }
    var when: String {
        if programme.nextDay == true { return "Midnight · " + IslandDay.label(openingDay,"EEE, d MMM yyyy") }
        guard let start = programme.start else { return "Time unconfirmed" }
        if let stop = programme.breakStart, let resume = programme.breakEnd, let close = programme.end {
            return "\(start) – \(stop) · \(resume) – \(close)"
        }
        return programme.end.map { start + " – " + $0 } ?? "From " + start
    }
    var cost: String? {
        programme.price.map { (programme.fromPrice == true ? "From " : "") + "€" + $0.formatted(.number.locale(Locale(identifier:"en_GB"))) }
    }
    var priceLine: String? { cost.map { $0 + " per person" } }
    var isParty: Bool { programme.series == "Super Island" }
    // Keep 'when' comparable with times saved by earlier versions. A change to
    // the wording must never trigger a change of time in a reader's plans.
    var listedStart: String { isParty ? "Event " + hour : hour }
    var programmeTime: String { place.id == "petite" ? "Party · " + when + " · Set time unconfirmed" : isParty ? "Festival · " + when + " · Set time unconfirmed" : when }
    var subtitle: String {
        let parts = [place.name, programme.nextDay == true ? when : programme.series ?? place.area, cost, programme.basis == "reported" ? "Reported" : nil].compactMap { $0 }
        return parts.joined(separator: "  ·  ") + (isParty ? "\nEvent start · Set time unconfirmed" : "")
    }
    var terms: String {
        let named: [String?] = [title, place.name, place.area, day, programme.series, programme.articleTitle,
                                programme.host?.name, IslandDay.label(day, "d MMMM EEEE")]
        let artists: [String] = (programme.artists ?? []).map(\.name)
        return (named.compactMap { $0 } + programme.tags + artists).joined(separator:" ")
    }
    var image: URL? { programme.photo ?? place.photo }

    // Only the complete poster for this occurrence has been cleared.
    var hasBarryPortrait: Bool {
        id == "barry-guy-gerber@2026-12-26" && place.id == "barry"
        && programme.artwork?.absoluteString == "https://festive.barrysbh.com/photos/guy-gerber.jpg"
    }
    // Doors announced at midnight belong to the advertised evening.
    // An afternoon set that runs late still starts in the daytime.
    var eveningStart: Bool { programme.period == "evening" }
    func finished(_ now: Date) -> Bool { phase(now) == .ended }
    func matches(_ text: String) -> Bool {
        text.split(separator: " ").allSatisfy { terms.localizedStandardContains(String($0)) }
    }
}

/// A schedule says nothing about actual attendance, entry or whether an
/// artist is on stage. Without a closing time, a past start remains uncertain.
enum GuidePhase { case scheduled, inWindow, intermission, unconfirmed, started, ended }

extension GuideEvent {
    func phase(_ now: Date) -> GuidePhase {
        guard let start else { return openingDay < IslandDay.key(now) ? .ended:.unconfirmed }
        if now < start { return .scheduled }
        guard let end else { return openingDay < IslandDay.key(now) ? .ended:.started }
        if now >= end { return .ended }
        if let stop = IslandDay.clock(openingDay,programme.breakStart),
           let resume = IslandDay.clock(openingDay,programme.breakEnd), now >= stop, now < resume {
            return .intermission
        }
        return .inWindow
    }

    /// The morning portion of a split service ends before its lunch break.
    func windowEnd(_ now: Date) -> String? {
        if let stop = IslandDay.clock(openingDay,programme.breakStart), now < stop { return programme.breakStart }
        return programme.end
    }

    /// A current service has one next change, shared by the programme and its map.
    func serviceBoundary(_ now:Date) -> (label:String,time:String)? {
        switch phase(now) {
        case .inWindow: return windowEnd(now).map { ("Until",$0) }
        case .intermission: return programme.breakEnd.map { ("Returns",$0) }
        default: return nil
        }
    }

    func status(_ now: Date) -> String? {
        switch phase(now) {
        case .ended: return "Past listing"
        case .started: return "Start passed · End unconfirmed"
        case .intermission: return "On break until " + (programme.breakEnd ?? "")
        case .inWindow:
            let label = programme.basis == "reported" ? "Reported" : programme.basis == "hours" ? "Listed hours" : "Scheduled"
            return label + " until " + (windowEnd(now) ?? "")
        case .scheduled, .unconfirmed: return nil
        }
    }

    // At 18:00 change the browsing priority of untimed daytime notices.
    // This is an editorial cutoff, not an assertion about a closing time.
    func daytimeToCheck(_ now: Date) -> Bool {
        programme.period == "day" && programme.start == nil && day == IslandDay.key(now)
            && IslandDay.calendar.component(.hour,from:now) >= 18
    }
}

struct GuideSection: Identifiable {
    let title: String
    let events: [GuideEvent]
    var id: String { title }
}

struct GuideTimeline {
    var sections: [GuideSection] = []
    var earlier: [GuideEvent] = []
    var daytime: [GuideEvent] = []
    var active: [GuideEvent] = []
    var next: GuideEvent?
    var nextTime: String?
    var visible: [GuideEvent] { sections.flatMap(\.events) }

    init(_ events: [GuideEvent], day: String, now: Date) {
        let today = IslandDay.key(now)
        var future: [GuideEvent] = [], uncertain: [GuideEvent] = []
        func add(_ title: String, _ rows: [GuideEvent]) {
            if !rows.isEmpty { sections.append(.init(title:title, events:rows)) }
        }
        for e in events {
            if e.daytimeToCheck(now) { daytime.append(e); continue }
            switch e.phase(now) {
            case .ended where day == today: earlier.append(e)
            case .inWindow where day == today: active.append(e)
            case .started where day == today: uncertain.append(e)
            default: future.append(e)
            }
        }
        let upcoming = future.compactMap { e -> (GuideEvent,Date,String)? in
            let time = e.phase(now) == .intermission ? e.programme.breakEnd : e.programme.start
            guard let time, let start = IslandDay.clock(e.openingDay,time), start > now else { return nil }
            return (e,start,time)
        }.min { $0.1 < $1.1 }
        next = upcoming?.0
        nextTime = upcoming?.2
        let live = day == today && (!active.isEmpty || !earlier.isEmpty || !uncertain.isEmpty)
        let current = active.filter { $0.programme.basis != "reported" }
        add("Now · On the programme",current.filter { $0.programme.basis == nil })
        add("Now · Published hours",current.filter { $0.programme.basis == "hours" })
        add("Reported now · Check first",active.filter { $0.programme.basis == "reported" })
        // Keep the source distinctions, but never put an untimed listing ahead
        // of a start the reader can plan around.
        let timed = future.filter { $0.programme.start != nil }
        add(live ? "Later today" : "",timed.filter { $0.programme.basis == nil })
        add("Reported · Check with the host",timed.filter { $0.programme.basis == "reported" })
        let regular = timed.filter { $0.programme.basis == "hours" }
        if live {
            let later = regular.sorted {
                ($0.phase(now) == .intermission ? $0.programme.breakEnd ?? "" : $0.sortKey) <
                ($1.phase(now) == .intermission ? $1.programme.breakEnd ?? "" : $1.sortKey)
            }
            add("Later · Regular hours",later)
        } else {
            add("Regular hours & weekly programmes",regular)
        }
        let untimed = future.filter { $0.programme.start == nil }
        add("Time unconfirmed",untimed.filter { $0.programme.basis != "hours" })
        add("Time unconfirmed · Regular programme",untimed.filter { $0.programme.basis == "hours" })
        add("Start passed · End unconfirmed",uncertain.reversed())
    }
}

/// User-entered constraints stay on the phone until the reader reviews and submits a request.
struct GuideBrief: Codable, Equatable {
    var from: String
    var through: String
    var people: Int
    var period = "any"
    var tastes: Set<String> = []
    var maximum: Int?
    var area = ""
    var table = false
    func remaining(on today: String) -> Self? {
        guard through >= today, from <= through,
              IslandDay.date(from) != nil, IslandDay.date(through) != nil else { return nil }
        var result = self
        result.from = max(today,from)
        return result
    }

    func evening(_ date: String, area selected: String) -> Self {
        var value = self
        value.from = date
        value.through = date
        value.period = "evening"
        value.area = selected
        return value
    }
    static let interests = [
        ("deep","Deep & Afro-house"), ("disco","Disco & techno"), ("music","Music"),
        ("dance","Dancing"), ("dinner","Dinner"), ("lunch","Lunch"), ("celebration","Celebration"),
        ("beach","Beach"), ("relaxed","Slow pace"), ("culture","Arts"), ("family","Family"), ("wellness","Wellness"),
        ("live","Live performance"), ("sunset","Sunset"), ("sailing","Sailing")
    ]
    var selected: [String] { Self.interests.compactMap { tastes.contains($0.0) ? $0.1 : nil } }
    var criteria: String {
        var choices = [String]()
        if period != "any" { choices.append(period == "day" ? "Daytime" : "Evening") }
        if !area.isEmpty { choices.append(area) }
        if table { choices.append("Table needed") }
        if let maximum { choices.append("Up to €\(maximum) each") }
        return (choices + selected).joined(separator:" · ")
    }
    var caption: String {
        let day = IslandDay.label(from,"d MMM")
        return (through == from ? day : day + " – " + IslandDay.label(through,"d MMM")) + "  ·  \(people) " + (people == 1 ? "guest" : "guests")
    }
    func context(event: GuideEvent?, alternatives: Bool) -> [String:String] {
        let specificDay = alternatives ? nil : event?.day
        let specific = specificDay != nil
        var fields = [
            "guide_version":"1", "from":specificDay ?? from, "through":specificDay ?? through, "party":String(people),
            "period":specific ? "any" : period, "area":specific ? "" : area, "tastes":specific ? "" : tastes.sorted().joined(separator:","),
            "table":String(table), "alternatives":String(alternatives)
        ]
        if let maximum { fields["max_eur_person"] = String(maximum) }
        if let event {
            fields["event"] = event.id
            fields["unit"] = event.place.orgId.map { "org:" + $0 } ?? event.key
            fields["guide_key"] = event.key
            fields["day"] = event.day
            fields["venue"] = event.place.name
            fields["org_id"] = event.place.orgId
            fields["source"] = event.programme.source.absoluteString
        }
        return fields
    }
}

struct GuideMatch: Identifiable {
    enum Fit: Int { case outside, check, suitable }
    var event: GuideEvent
    var id: String { event.id }
    var reasons: [String] = []
    var checks: [String] = []
    var exclusions: [String] = []
    var relevance = 0

    var fit: Fit { !exclusions.isEmpty ? .outside : !checks.isEmpty ? .check : .suitable }
    var verdict: String {
        switch fit {
        case .outside: return "Doesn’t fit your stay"
        case .check: return "Check first"
        case .suitable: return "Fits your stay"
        }
    }
    var explanation: String {
        if !exclusions.isEmpty { return exclusions.joined(separator: " ") }
        return (reasons + checks).joined(separator: " ")
    }
    // A floor on requests is not a rule about entry. No published price means
    // we cannot say a budget fits. Never use demand or partner fees to rank taste.
    static func evaluate(_ event: GuideEvent, _ b: GuideBrief, now: Date) -> Self {
        var m = Self(event:event)
        let p = event.programme
        if event.finished(now) { m.exclusions.append("This date has passed.") }
        if event.daytimeToCheck(now) { m.exclusions.append("Daytime listing without confirmed evening hours.") }
        if event.day < b.from || event.day > b.through { m.exclusions.append("Outside your dates.") }
        if b.period != "any" {
            if p.period == "unknown" { m.checks.append("Check the time first.") }
            else if p.period != b.period { m.exclusions.append("You asked for " + (b.period == "day" ? "daytime." : "an evening.")) }
            else { m.reasons.append(b.period == "day" ? "A daytime start." : "An evening start.") }
        }
        if !b.area.isEmpty && event.place.area != b.area { m.exclusions.append("Outside \(b.area).") }
        if let minimum = p.minTable, b.people < minimum {
            let rule = "Table requests start at \(minimum) guests."
            if b.table { m.exclusions.append(rule) }
            else { m.checks.append(rule + " Ask about other entry.") }
        }
        if b.table && !p.offersTables {
            m.exclusions.append("No table service listed.")
        }
        if let maximum = b.maximum {
            if let price = p.price {
                if price > maximum { m.exclusions.append("Above €\(maximum) per person.") }
                else if p.fromPrice == true { m.checks.append("Only a starting price is listed.") }
                else { m.reasons.append("The listed price fits €\(maximum) per person.") }
            } else { m.checks.append("Ask about the price before committing.") }
        }
        if p.start == nil && !m.checks.contains("Check the time first.") { m.checks.append("Time unconfirmed.") }
        if p.basis == "reported" { m.checks.append("Reported programme. Confirm details with the host.") }
        if let check = p.check { m.checks.append(check) }
        switch event.phase(now) {
        case .started: m.checks.append("Start time passed. Ask if it’s still on before heading out.")
        case .intermission: m.checks.append("Closed for a break. Returns at \(p.breakEnd ?? "").")
        case .inWindow where p.basis != "hours": m.checks.append("Already started. Check late entry.")
        default:
            if p.basis == "hours" { m.reasons.append("On the regular schedule.") }
        }
        let hits = GuideBrief.interests.filter { b.tastes.contains($0.0) && p.tags.contains($0.0) }
        if !b.tastes.isEmpty && hits.isEmpty { m.exclusions.append("None of the interests you chose.") }
        if b.tastes.contains("family") && !p.tags.contains("family") { m.exclusions.append("Family access unconfirmed.") }
        // A DJ is not evidence of dinner, or of a quiet room. A partial
        // match stays available for discussion without becoming our pick.
        if !hits.isEmpty {
            let meals = b.tastes.intersection(["lunch","dinner"])
            if !meals.isEmpty && meals.isDisjoint(with:p.tags) {
                m.checks.append(meals.count == 2 ? "No meal is listed." : meals.contains("lunch") ? "Lunch isn’t listed." : "Dinner isn’t listed.")
            }
            if b.tastes.contains("relaxed") && !p.tags.contains("relaxed") {
                m.checks.append("Check whether the setting suits a slower pace.")
            }
            if b.tastes.contains("music") && Set(["music","disco","deep"]).isDisjoint(with:p.tags) {
                m.checks.append("Music isn’t listed.")
            }
            let sounds = b.tastes.intersection(["deep","disco"])
            if !sounds.isEmpty && sounds.isDisjoint(with:p.tags) {
                m.checks.append("The listing doesn’t mention your preferred sound.")
            }
        }
        m.relevance = hits.reduce(0) { $0 + (["deep","disco"].contains($1.0) ? 3 : 1) }
        if !hits.isEmpty { m.reasons.append("For " + hits.map { $0.1.lowercased() }.joined(separator:", ") + ".") }
        if m.reasons.isEmpty && m.exclusions.isEmpty { m.reasons.append("Within your dates.") }
        return m
    }

    static func ordered(_ events: [GuideEvent], _ brief: GuideBrief, now: Date) -> [Self] {
        events.map { evaluate($0, brief, now: now) }.sorted { a,b in
            if a.fit != b.fit { return a.fit.rawValue > b.fit.rawValue }
            if a.relevance != b.relevance { return a.relevance > b.relevance }
            return (a.event.day, a.event.sortKey, a.id) < (b.event.day, b.event.sortKey, b.id)
        }
    }
}
