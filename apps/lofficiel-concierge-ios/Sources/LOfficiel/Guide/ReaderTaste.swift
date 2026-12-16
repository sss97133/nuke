import Foundation

/// A fact about an action, never an assertion of attendance or a reservation.
enum GuideAction: String, Codable, CaseIterable {
    case seen, open, save, remove, map, menu, source, venue, social, tables, ask, compare, story, shop
    // Deliberate local feedback never leaves this device.
    case more, less, undo
    var localOnly: Bool { self == .more || self == .less || self == .undo }
    var weight: Int {
        switch self {
        case .more: 6
        case .save: 5
        case .menu, .tables, .map, .venue, .ask: 2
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
    private func signal(_ tag:String, from notes:[GuidePreference], excluding:String = "") -> (score:Int,why:String)? {
        let hits = notes.filter { $0.programme != excluding && $0.tags.contains(tag) }
        let total = hits.reduce(0) { $0 + $1.action.weight }
        guard total >= 3 || hits.count >= 2 else { return nil }
        let reason = hits.contains { $0.action == .more } ? "You asked for more"
            : hits.contains { $0.action == .save } ? "From your saves" : "From your recent choices"
        return (total,reason)
    }
    var themes: [String] {
        let interests = strongest
        return Self.interests.compactMap { interest -> (String,Int)? in
            guard let signal = signal(interest.0,from:interests) else { return nil }
            return (interest.1,signal.score)
        }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.prefix(3).map(\.0)
    }

    /// The caller supplies only the visible day and area. Never change the
    /// underlying editorial order or loosen someone’s stated constraints.
    func suggestion(in entries:[GuideEvent], saved:Set<String>, brief:GuideBrief?, now:Date) -> (event:GuideEvent,reason:String)? {
        guard !notes.isEmpty else { return nil }
        let interests = strongest
        var best: (event:GuideEvent, reason:String, score:Int)?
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
            for (tag,name) in Self.interests where event.programme.tags.contains(tag) {
                guard let hit = signal(tag,from:interests,excluding:programme) else { continue }
                if best == nil || hit.score > (best?.score ?? 0) {
                    best = (event,name+" · "+hit.why,hit.score)
                }
            }
        }
        return best.map { ($0.event,$0.reason) }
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
