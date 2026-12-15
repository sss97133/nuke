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
        var usesOpenStreetMap: Bool { mapSource?.host == "www.openstreetmap.org" }
    }

    struct Programme: Decodable, Hashable, Identifiable {
        let id, venue, title, period, description: String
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
            default: return "Dated programme"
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
        for p in edition.programmes {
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
            urls += [p.source, p.photo, p.artwork, p.background, p.article].compactMap { $0 }
            urls += p.more ?? []
            for day in p.days {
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
            return p.days.map { GuideEvent(day: $0, programme: p, place: venue) }
        }.sorted { ($0.day, $0.sortKey, $0.id) < ($1.day, $1.sortKey, $1.id) }
    }
}

struct GuideEvent: Hashable, Identifiable {
    let day: String
    let programme: IslandEdition.Programme
    let place: IslandEdition.Place
    var id: String { "\(programme.id)@\(day)" }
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
    var programmeTime: String { isParty ? "Festival · " + when + " · Set time unconfirmed" : when }
    var subtitle: String {
        let parts = [place.name, programme.nextDay == true ? when : programme.series ?? place.area, cost, programme.basis == "reported" ? "Reported" : nil].compactMap { $0 }
        return parts.joined(separator: "  ·  ") + (isParty ? "\nEvent start · Set time unconfirmed" : "")
    }
    var terms: String {
        ([title, place.name, place.area, day, programme.series ?? "", programme.articleTitle ?? "", IslandDay.label(day, "d MMMM EEEE")] + programme.tags).joined(separator:" ")
    }
    var image: URL? { programme.photo ?? place.photo }
    // Doors announced at midnight belong to the advertised evening.
    // An afternoon set that runs late still starts in the daytime.
    var eveningStart: Bool { programme.period == "evening" }
    func finished(_ now: Date) -> Bool {
        if let end { return now >= end }
        // A missing finish is not a claim that the event lasts until midnight.
        return openingDay < IslandDay.key(now)
    }
    func matches(_ text: String) -> Bool {
        text.split(separator: " ").allSatisfy { terms.localizedStandardContains(String($0)) }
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
        case .outside: return "Outside the brief"
        case .check: return "Check first"
        case .suitable: return "Fits your brief"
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
        if p.start == nil && !m.checks.contains("Check the time first.") { m.checks.append("Start time unconfirmed.") }
        if p.basis == "reported" { m.checks.append("Reported programme. Confirm details with the host.") }
        if let check = p.check { m.checks.append(check) }
        if p.basis == "hours" {
            if let stop = IslandDay.clock(event.day,p.breakStart), let again = IslandDay.clock(event.day,p.breakEnd),
               now >= stop && now < again { m.checks.append("Closed for a break. Returns at \(p.breakEnd ?? "").") }
            else { m.reasons.append("On the regular schedule.") }
        } else if let start = event.start, now >= start, !event.finished(now) { m.checks.append("Already started. Check late entry.") }
        let hits = GuideBrief.interests.filter { b.tastes.contains($0.0) && p.tags.contains($0.0) }
        if !b.tastes.isEmpty && hits.isEmpty { m.exclusions.append("No stated interest in common.") }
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
