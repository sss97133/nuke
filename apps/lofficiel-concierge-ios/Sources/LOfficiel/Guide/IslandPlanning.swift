import Foundation

/// One reading of the island clock. A date without a start never becomes
/// midnight. A start without an end never gets a countdown to closing.
struct EventClock: Equatable {
    enum Tone: String { case later, today, soon, window, past, verify }
    let tone: Tone
    let short: String
    let title: String

    private init(_ tone: Tone, _ short: String, _ title: String) {
        self.tone = tone; self.short = short; self.title = title
    }
    private static func interval(_ seconds: TimeInterval) -> String {
        let n = max(1,Int(ceil(seconds / 60)))
        if n >= 1440 { return "\(n / 1440)d" + (n % 1440 >= 60 ? " \((n / 60) % 24)h":"") }
        if n >= 60 { return "\(n / 60)h" + (n % 60 == 0 ? "" : " \(n % 60)m") }
        return "\(n)m"
    }
    static func read(_ event: GuideEvent, _ now: Date) -> Self {
        let p = event.programme
        let phase = event.phase(now)
        switch phase {
        case .ended: return Self(.past,"Past","Past listing")
        case .unconfirmed:
            let base = IslandDay.calendar.startOfDay(for:now)
            let days = IslandDay.calendar.dateComponents([.day],from:base,to:IslandDay.date(event.openingDay) ?? base).day ?? 0
            let when = days > 1 ? "In \(days) days" : days == 1 ? "Tomorrow" : "Today"
            let qualifier = event.hasBarryPortrait ? "Set time unconfirmed" : "Time unconfirmed"
            return Self(days > 1 ? .later:.verify,days > 1 ? "\(days)d":when,when + " · " + qualifier)
        case .started: return Self(.verify,"Check","Start passed · End unconfirmed")
        case .inWindow:
            let stop = IslandDay.clock(event.openingDay,p.breakStart)
            let end = stop.flatMap { $0 > now ? $0 : nil } ?? event.end
            let left = interval(end?.timeIntervalSince(now) ?? 0)
            let label = p.basis == "reported" ? "Reported hours" : p.basis == "hours" ? "Listed hours" : "Scheduled"
            return Self(p.basis == "reported" ? .verify:.window,left + " left",label + " · " + left + " left")
        case .scheduled,.intermission:
            let time = phase == .intermission ? IslandDay.clock(event.openingDay,p.breakEnd) : event.start
            let seconds = (time ?? now).timeIntervalSince(now)
            let span = interval(seconds)
            let kind = phase == .intermission ? "Reopens" : event.hasBarryPortrait ? "Doors" : event.place.id == "petite" ? "Party" :
                event.isParty ? "Festival" : p.basis == "hours" ? "Opens" : "Starts"
            let text = (p.basis == "reported" ? "Reported · " : "") + kind + " in " + span
            return Self(seconds <= 7200 ? .soon : seconds <= 86400 ? .today:.later,
                        seconds >= 86400 ? "\(Int(seconds / 86400))d":"In " + span,text)
        }
    }

    /// The original enquiry can have been moved to a different venue.
    static func booking(_ event: GuideEvent, _ requests: [IslandRequest]) -> (String,Bool)? {
        for r in requests where r.isGuide && r.context["desk_event"] == event.id &&
            r.context["desk_day"] == event.day && r.placement != nil {
            if r.status == "delivered" { return ("Arrival reported",true) }
            return ("Confirmed for you",true)
        }
        guard let r = requests.first(where:{
            $0.isGuide && $0.context["guide_key"] == event.key && $0.context["desk_event"] == nil
        }) else { return nil }
        switch r.status {
        case "requested","connecting","connected","confirming","claimed": return ("Requested · Awaiting confirmation",false)
        case "unsent": return ("Request not delivered",false)
        case "closed_no_stock": return ("Request unavailable",false)
        default: return nil
        }
    }
}

struct PartyPrice: Equatable {
    let each: Int
    let people: Int
    let from: Bool
    let dishes: [String]
    var total: Int { people * each }
    var prefix: String { from ? "From " : "" }
    var label: String { prefix + "€\(total) for \(people)" }
    var formula: String { "€\(each) × \(people) " + (people == 1 ? "guest":"guests") }
    var example: Bool { !dishes.isEmpty }
    var basis: String { example ? dishes.joined(separator:" + ") + " each" : (from ? "Starting price":"Published price") }
    static func estimate(_ e: GuideEvent, people: Int) -> Self? {
        guard (1...40).contains(people) else { return nil }
        let p = e.programme
        if let n = p.price, (1...999999).contains(n) {
            return Self(each:n,people:people,from:p.fromPrice == true,dishes:[])
        }
        // Only pair the named dishes we reviewed. Never infer a menu from the
        // cheapest item, reuse a dish on a replaced menu or turn an example into a fee.
        guard let items = p.menu?.dishes else { return nil }
        let order: [String]
        switch e.place.id {
        case "beefbar": order = ["Wagyu carpaccio","Black Angus fillet · 200 g"]
        case "lecafe": order = ["Onion soup with Beaufort","Royans ravioli with Parmesan"]
        case "nao": order = ["Dashi eggplant","Yasai roll","Coconut sorbet"]
        case "barry-roof": order = ["Miso black cod"]
        case "petite": order = ["Beef carpaccio with truffle","Beef fillet with pepper sauce"]
        default: return nil
        }
        let prices = order.compactMap { name in items.first { $0.name == name }?.euros }
        guard prices.count == order.count, prices.allSatisfy({ (1...99999).contains($0) }) else { return nil }
        return Self(each:prices.reduce(0,+),people:people,from:false,dishes:order)
    }
}

/// A locality anchor is a reference point, never a routing result.
struct IslandArea: Codable, Hashable, Identifiable {
    var id: String { name }
    let name: String
    let lat,lon: Double
    let hint: String?
    static let map: [Self] = {
        guard let url = Bundle.main.url(forResource:"IslandAreas",withExtension:"json"),
              let data = try? Data(contentsOf:url) else { return [] }
        return (try? JSONDecoder().decode([Self].self,from:data)) ?? []
    }()
    static func nearIsland(lat:Double,lon:Double) -> Bool {
        (17.874...17.943).contains(lat) && (-62.898 ... -62.769).contains(lon)
    }
    func distance(to other:Self) -> Double {
        let scale = Double.pi / 180
        let a = pow(sin((lat-other.lat)*scale/2),2)
            + cos(lat*scale)*cos(other.lat*scale)*pow(sin((lon-other.lon)*scale/2),2)
        return 12_742 * asin(sqrt(min(1,a)))
    }
    func matches(_ text:String) -> Bool {
        let term = text.trimmingCharacters(in:.whitespacesAndNewlines)
            .replacingOccurrences(of:"St. ",with:"Saint ",options:.caseInsensitive)
            .replacingOccurrences(of:"St ",with:"Saint ",options:.caseInsensitive)
            .replacingOccurrences(of:"-",with:" ")
        return term.isEmpty || (name + " " + (hint ?? "")).replacingOccurrences(of:"-",with:" ").localizedStandardContains(term)
    }
    static func sorted(_ areas:[Self], counts:[String:Int], from:Self?) -> [Self] {
        areas.sorted { a,b in
            if let from {
                let x = a.distance(to:from),y = b.distance(to:from)
                if x != y { return x < y }
            } else if (counts[a.name] != nil) != (counts[b.name] != nil) { return counts[a.name] != nil }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
}

struct IslandSuggestions {
    let events: [GuideEvent]
    let brief: GuideBrief
    let now: Date
    var single: Bool { brief.from == brief.through }
    var today: Bool { single && brief.from == IslandDay.key(now) }

    /// Keep a deliberate filter even if an editor, the clock or a new party
    /// size removed its last result. Never quietly edit a guest's choices.
    var periodOptions: [GuideEvent] {
        let b = brief
        return events.filter { e in
            e.day >= b.from && e.day <= b.through && !e.finished(now) && !e.daytimeToCheck(now)
            && (b.period == "any" || b.period == e.programme.period || e.programme.period == "unknown")
        }
    }
    var options: [GuideEvent] {
        periodOptions.filter { e in
            (brief.area.isEmpty || e.place.area == brief.area) &&
            (!brief.table || (e.programme.offersTables && (e.programme.minTable ?? 1) <= brief.people))
        }
    }

    var ranked: [GuideMatch] {
        GuideMatch.ordered(options,brief,now:now).filter { $0.fit != .outside }
    }

    var tastes: [(String,String)] {
        let onDay = today
        var strength = [String:Int]()
        let hour = IslandDay.calendar.component(.hour,from:now)
        for e in options {
            let priority:Int
            switch e.phase(now) {
            case .inWindow: priority = 6
            case .scheduled: priority = onDay && (e.start?.timeIntervalSince(now) ?? 86400) < 7200 ? 5:3
            case .intermission: priority = 2
            case .unconfirmed,.started: priority = 1
            case .ended: continue
            }
            for tag in e.programme.tags {
                if onDay && ((tag == "sunset" && hour >= 19) || (tag == "lunch" && hour >= 18)) { continue }
                if onDay && priority == 1 && ["lunch","beach","family","wellness"].contains(tag) && hour >= 18 { continue }
                let old = strength[tag] ?? 0
                strength[tag] = max(priority*100,old) + 1
            }
        }
        let preferences = brief.tastes
        return GuideBrief.interests.enumerated()
            .filter { strength[$0.element.0] != nil || preferences.contains($0.element.0) }
            .sorted {
                let a = strength[$0.element.0] ?? 0,b = strength[$1.element.0] ?? 0
                return a == b ? $0.offset < $1.offset : a > b
            }.map(\.element)
    }

    var preview: [GuideMatch] {
        var seen = Set<String>()
        let list = ranked
        guard let best = list.first else { return [] }
        let priced = list.first { result in
            result.fit == best.fit && PartyPrice.estimate(result.event,people:brief.people) != nil
        }
        return ([best] + [priced].compactMap{$0} + list)
            .filter { seen.insert($0.event.place.id).inserted }.prefix(2).map{$0}
    }
}
