import Foundation

/// A fact about an action, never an assertion of attendance or a reservation.
enum GuideAction: String, Codable, CaseIterable {
    case seen, open, save, remove, map, menu, source, venue, social, tables, ask, compare, story, shop, musicLink
    // Deliberate local feedback never leaves this device.
    case more, less, undo
    var localOnly: Bool { self == .more || self == .less || self == .undo }
    var weight: Int {
        switch self {
        case .more: 6
        case .save: 5
        case .menu, .tables, .map, .venue, .ask, .musicLink: 2
        case .open: 1
        default: 0
        }
    }
}

enum GuideSurface: String, Codable {
    case guide, feature, pulse, map, search, matches, plans, suggestion, detail, related, link
}

struct GuidePreference: Codable, Equatable {
    let listing: String
    let programme: String
    let action: GuideAction
    let tags: [String]
    let at: Date
}

/// There is no implicit import of old bookmarks. A glance, a scroll or an
/// accidental double tap cannot outweigh a deliberate save or a different brief.
struct ReaderTaste: Codable, Equatable {
    private(set) var notes: [GuidePreference] = []
    private static let lifetime: TimeInterval = 30 * 86400
    static let maxNotes = 120
    static let interests = GuideBrief.interests.filter { !["wellness","family"].contains($0.0) }

    mutating func expire(at now:Date) {
        notes = Array(notes.filter { now.timeIntervalSince($0.at) >= 0 && now.timeIntervalSince($0.at) < Self.lifetime }
            .suffix(Self.maxNotes))
    }
    mutating func accept(_ action:GuideAction, _ event:GuideEvent, now:Date) {
        if action == .musicLink && event.musicLink == nil { return }
        guard action.weight > 0 || action.localOnly || action == .remove else { return }
        expire(at:now)
        let key = event.programme.occurrenceKey ?? event.programme.id
        if action.localOnly {
            notes.removeAll { $0.programme == key && $0.action.localOnly }
        } else if action == .remove || action == .save {
            notes.removeAll { $0.listing == event.id && $0.action == .save }
        } else {
            notes.removeAll { $0.programme == key && $0.action == action }
        }
        guard action != .remove, action != .undo else { return }
        let tags = Self.interests.compactMap { event.programme.tags.contains($0.0) ? $0.0:nil }
        guard !tags.isEmpty || action == .less else { return }
        notes.append(GuidePreference(listing:event.id,programme:key,action:action,tags:tags,at:now))
        if notes.count > Self.maxNotes { notes.removeFirst(notes.count-Self.maxNotes) }
    }
    func choice(for event:GuideEvent) -> GuideAction? {
        let key = event.programme.occurrenceKey ?? event.programme.id
        return notes.last { $0.programme == key && $0.action.localOnly }?.action
    }
    private var strongest: [GuidePreference] {
        let groups = Dictionary(grouping:notes,by:\.programme)
        return groups.keys.sorted().compactMap { key in
            guard let group = groups[key], !group.contains(where:{$0.action == .less}) else { return nil }
            return group.max { $0.action.weight < $1.action.weight }
        }
    }
    // A meal link says something about dining, even when the listing is a DJ set.
    private func cues(_ note:GuidePreference) -> [String] {
        if note.action == .musicLink {
            return note.tags.filter { ["music","dance","deep","disco"].contains($0) }
        }
        if note.action == .menu || note.action == .tables {
            return note.tags.filter { $0 == "lunch" || $0 == "dinner" }
        }
        return note.tags
    }

    // Match the activity behind a choice. A setting or soundtrack on its own
    // is too broad (a dance set, a recital and a dinner can all say "music").
    private func activity(_ tags:[String]) -> String? {
        if tags.contains("music") && tags.contains("dance") { return "Music & dancing" }
        if tags.contains("dinner") { return "Dinner" }
        if tags.contains("lunch") { return "Lunch" }
        if tags.contains("culture") { return tags.contains("music") ? "Performing arts" : "Arts" }
        if tags.contains("sailing") { return "Sailing" }
        if tags.contains("beach") && tags.contains("sunset") { return "Beach at sunset" }
        if tags.contains("live") && tags.contains("music") { return "Live music" }
        return nil
    }
    private func compatible(_ a:[String], _ b:[String]) -> Bool {
        func opposite(_ x:String,_ y:String) -> Bool {
            a.contains(x) && b.contains(y) || a.contains(y) && b.contains(x)
        }
        return !opposite("deep","disco") && !opposite("relaxed","dance")
    }
    private func signal(_ hits:[GuidePreference]) -> (score:Int,why:String)? {
        let total = hits.reduce(0) { $0 + $1.action.weight }
        guard total >= 3 || hits.count >= 2 else { return nil }
        let reason = hits.contains { $0.action == .more } ? "You asked for more"
            : hits.contains { $0.action == .save } ? "From your saves" : "From your recent choices"
        return (total,reason)
    }
    var themes: [String] {
        let interests = strongest
        return Self.interests.compactMap { interest -> (String,Int)? in
            guard let signal = signal(interests.filter { cues($0).contains(interest.0) }) else { return nil }
            return (interest.1,signal.score)
        }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.prefix(3).map(\.0)
    }

    /// The caller supplies only the visible day and area. Never change the
    /// underlying editorial order or loosen someone’s stated constraints.
    func suggestion(in entries:[GuideEvent], saved:Set<String>, brief:GuideBrief?, now:Date) -> (event:GuideEvent,reason:String)? {
        guard !notes.isEmpty else { return nil }
        let interests = strongest.map { note in
            let tags = cues(note)
            return (note:note,tags:tags,kind:activity(tags))
        }
        var best: (event:GuideEvent, reason:String, score:Int, shared:Int)?
        for event in entries {
            guard !saved.contains(event.id), choice(for:event) != .less, !event.hasBarryPortrait,
                  event.programme.basis != "reported", !event.daytimeToCheck(now) else { continue }
            let phase = event.phase(now)
            guard phase == .scheduled || phase == .inWindow else { continue }
            if phase == .inWindow, let end = event.windowEnd(now) {
                let stopDay = end <= (event.programme.start ?? "") ? IslandDay.shift(event.openingDay,1) : event.openingDay
                guard let stop = IslandDay.clock(stopDay,end), stop.timeIntervalSince(now) >= 45*60 else { continue }
            }
            if let brief {
                let m = GuideMatch.evaluate(event,brief,now:now)
                guard m.fit != .outside, brief.tastes.isSubset(of:event.programme.tags) else { continue }
            }
            let programme = event.programme.occurrenceKey ?? event.programme.id
            let tags = Self.interests.compactMap { event.programme.tags.contains($0.0) ? $0.0:nil }
            guard let kind = activity(tags) else { continue }
            // A lineup can accompany a priced meal with separate admission terms.
            // Music preferences alone say nothing about wanting that meal.
            if (event.programme.price ?? 0) > 0, tags.contains("music"), tags.contains("dance") {
                let meals = tags.filter { $0 == "lunch" || $0 == "dinner" }
                if !meals.isEmpty && !meals.contains(where: { brief?.tastes.contains($0) == true }) { continue }
            }
            let support = interests.filter {
                $0.kind == kind && $0.note.programme != programme && compatible($0.tags,tags)
            }
            guard let hit = signal(support.map(\.note)) else { continue }
            // Break ties with shared details, then keep the original editorial order.
            let shared = support.map { $0.tags.filter(tags.contains).count }.max() ?? 0
            if let best, best.score > hit.score || best.score == hit.score && best.shared >= shared { continue }
            let style = Self.interests.first { tag,_ in
                (tag == "deep" || tag == "disco") && tags.contains(tag) && support.contains { $0.tags.contains(tag) }
            }
            best = (event,(style?.1 ?? kind)+" · "+hit.why,hit.score,shared)
        }
        return best.map { ($0.event,$0.reason) }
    }

    // Keep an idea distinct from a saved plan. A bookmark made before the
    // reader opted in can reserve a date but cannot supply the inspiration.
    func planIdeas(in events:[GuideEvent], saved:Set<String>, brief:GuideBrief?, now:Date)
        -> (from:GuideEvent,ideas:[GuideEvent])? {
        guard !saved.isEmpty, !notes.isEmpty else { return nil }
        let today = IslandDay.key(now)
        let kept = events.filter { saved.contains($0.id) }
        guard let anchor = notes.last(where:{ note in
            guard note.action == .save, let event = kept.first(where: { $0.id == note.listing }),
                  event.day >= today, event.phase(now) != .ended, choice(for:event) != .less else { return false }
            if let brief { return event.day >= brief.from && event.day <= brief.through }
            return true
        }), let from = kept.first(where: { $0.id == anchor.listing }),
            let kind = activity(cues(anchor)) else { return nil }
        var active = ReaderTaste()
        active.notes = [anchor] + notes.filter { $0.action == .less }
        let dates = Set(kept.map(\.day))
        func key(_ event:GuideEvent) -> String { event.programme.occurrenceKey ?? event.programme.id }
        func titleAtVenue(_ event:GuideEvent) -> String { event.place.id + "|" + event.title }
        var excluded = Set(kept.map(key))
        // The same exhibition can have distinct listings for different hours.
        let hidden = Set(active.notes.map(\.listing))
        var repeats = Set(events.filter { saved.contains($0.id) || hidden.contains($0.id) }.map(titleAtVenue))
        var ideas = [GuideEvent]()
        for offset in 1...7 {
            let day = IslandDay.shift(from.day,offset)
            if let brief, day > brief.through { break }
            if dates.contains(day) { continue }
            // Only the saved listing supplies a positive signal. Skip unrelated
            // activities before calculating all the island-time windows.
            let options = events.filter {
                $0.day == day && $0.programme.basis != "reported" && $0.programme.start != nil &&
                activity($0.programme.tags) == kind && compatible(anchor.tags,$0.programme.tags) &&
                !excluded.contains(key($0)) && !repeats.contains(titleAtVenue($0))
            }
            guard !options.isEmpty else { continue }
            let rows = GuideTimeline(options,day:day,now:now).visible
            guard let next = active.suggestion(in:rows,saved:saved,brief:brief,now:now)?.event else { continue }
            ideas.append(next)
            excluded.insert(key(next))
            repeats.insert(titleAtVenue(next))
        }
        return ideas.isEmpty ? nil : (from,ideas)
    }
}

/// A short path for one listing. Only the previous step is counted. No cookie,
/// session key, device, account, precise clock or data from another listing.
struct GuideVisit {
    struct Count: Encodable, Equatable {
        let version = "guide-counts-1"
        let client = "ios"
        let edition: String
        let listing: String
        let action: GuideAction
        let surface: GuideSurface
        let prior: String
    }
    private struct Step {
        let at: Date
        let action: GuideAction
    }
    private var recent = [String:Step]()
    mutating func count(_ action:GuideAction, listing:String, edition:String, surface:GuideSurface, now:Date) -> Count? {
        guard !action.localOnly else { return nil }
        recent = recent.filter { now.timeIntervalSince($0.value.at) >= 0 && now.timeIntervalSince($0.value.at) < 1800 }
        let step = recent[listing]
        if action == .seen && step != nil { return nil }
        if let step, step.action == action, now.timeIntervalSince(step.at) < 1 { return nil }
        recent[listing] = Step(at:now,action:action)
        return Count(edition:edition, listing:listing, action:action, surface:surface, prior:step?.action.rawValue ?? "none")
    }
}

// A tap on an artist, a newspaper or a festival is not a venue referral.
// Keep these room/host pairs and the reviewed links in sync with listingLinks.ts.
extension GuideEvent {
    private static let venueHosts: [String:Set<String>] = [
        "hotel": ["gypsea-stbarth.com"],
        "gyp": ["gypsea-stbarth.com"],
        "nao": ["nao-restaurants.com"],
        "toiny": ["letoiny.com"],
        "nikki": ["nikkibeach.com"],
        "pearl": ["pearlbeachstbarth.com"],
        "cave": ["lacaveduportfranc.com"],
        "museum": ["museesstbarth.com"],
        "space": ["spacegallerystbarth.com"],
        "bonito": ["bonitosbh.com"],
        "ti": ["letistbarth-sbh.com"],
        "beefbar": ["hotelsbarriere.com","beefbar.com"],
        "pres": ["bardespres.com"],
        "zuma": ["zumarestaurant.com"],
        "lecafe": ["lecafe.fr"],
        "sail": ["stbarthyachtclub.com"],
        "petite": ["restaurant-lapetiteplage.com"],
        "bagatelle": ["bagatelle.com"],
        "sella": ["sellasaintbarth.com"],
        "guanahani": ["airelles.com"],
        "barry-roof": ["barrysbh.com"],
        "barry": ["barrysbh.com","festive.barrysbh.com"],
        "tropical": ["en.tropical-saintbarth.com"],
        "casa-coloniale": ["casacoloniale.com"],
        "cine-ajoe": ["cine-ajoe.fr"],
        "abyss": ["lebarthelemyhotel.com"],
        "langosteria": ["chevalblanc.com"],
        "cabane": ["chevalblanc.com"],
    ]

    var flyer: URL? {
        // Only a vetted, linked original. A post about the venue is not
        // evidence for a particular night or permission to republish it.
        guard place.id == "petite" || programme.id == "aqua-nite" else { return nil }
        return programme.more?.first { image in
            image.scheme == "https" && image.host == "sbhexpweb.s3.bhs.io.cloud.ovh.net" &&
            ["webp","jpg"].contains(image.pathExtension.lowercased())
        }
    }
    var festival: Bool { place.id == "petite" && flyer != nil }
    var musicLink: URL? {
        guard hasBarryPortrait else { return nil }
        return programme.more?.first { $0.absoluteString == "https://guygerber.bandcamp.com/track/no-distance-original-mix" }
    }

    var serviceLink: URL? {
        if place.id == "petite", place.name == "La Petite Plage", flyer != nil {
            return URL(string:"https://www.sevenrooms.com/explore/lapetiteplagesaintbarth/reservations/create/search/")
        }
        guard place.id == "guanahani", [
            "airelles-white@2026-12-23",
            "airelles-eve@2026-12-24",
            "airelles-brunch@2027-01-01",
        ].contains(id) else { return nil }
        // Only return a published link matching this exact room and date.
        let expected = "https://www.sevenrooms.com/explore/latableduguanahani/reservations/create/search?date=" + day + "&lang=en"
        return programme.more?.first { $0.absoluteString == expected }
    }

    // Some venues reuse an announcement as the reference for their address.
    // Avoid a second link and never treat reading the citation as opening a map.
    var locationReference:URL? {
        guard let url = place.mapSource else { return nil }
        if url == programme.source || programme.more?.contains(url) == true { return nil }
        return url
    }

    func linkAction(_ url:URL) -> GuideAction? {
        if url == musicLink { return .musicLink }
        if url == serviceLink { return .tables }
        if url == programme.menu?.url { return .menu }
        if url == programme.article { return .story }
        if url.host == "maps.apple.com" { return .map }
        // A venue announcement can also give the address. Count a separate
        // citation as a source without reclassifying the original announcement.
        if url == place.mapSource {
            if place.usesOpenStreetMap { return .map }
            if url == locationReference { return .source }
        }
        if url == programme.artwork || url == flyer { return .source }
        guard url == programme.source || url == programme.host?.source ||
                url == programme.host?.profile || programme.more?.contains(url) == true else { return nil }
        guard url.scheme == "https", url.port == nil, url.user == nil, url.password == nil, let host = url.host?.lowercased()
        else { return .source }
        let domain = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        if domain == "instagram.com" { return .social }
        return Self.venueHosts[place.id]?.contains(domain) == true ? .venue : .source
    }
}
