// IslandModels.swift — the shapes the island reads. Every field is optional
// where the database may not hold it, so a missing column renders as "unknown"
// rather than blanking the screen.

import SwiftUI

enum PinKind: String, Codable, CaseIterable, Identifiable {
    case villa, restaurant, event, harbour
    var id: String { rawValue }
    var glyph: String {
        switch self {
        case .villa: return "house.fill"
        case .restaurant: return "fork.knife"
        case .event: return "sparkles"
        case .harbour: return "sailboat.fill"
        }
    }
    var plural: String {
        switch self {
        case .villa: return "Villas"
        case .restaurant: return "Tables"
        case .event: return "Tonight"
        case .harbour: return "Harbour"
        }
    }
    init(loose: String) {
        switch loose.lowercased() {
        case "restaurant", "table", "table_shift", "dining", "bar", "beach_club": self = .restaurant
        case "event", "party", "happening": self = .event
        case "harbour", "harbor", "yacht", "mooring", "berth", "boat": self = .harbour
        default: self = .villa
        }
    }
}

enum PinState: String, Codable {
    case taken, free, unknown, closed, full, open, requestOnly = "request_only", live
    init(loose: String?) {
        switch (loose ?? "").lowercased() {
        case "taken", "booked", "blocked": self = .taken
        case "free", "available": self = .free
        case "closed": self = .closed
        case "full": self = .full
        case "open": self = .open
        case "request_only", "request only", "request": self = .requestOnly
        case "live", "tonight", "on": self = .live
        default: self = .unknown
        }
    }
}

struct IslandPin: Identifiable, Hashable, Codable {
    let id: String
    let kind: PinKind
    let name: String
    let area: String?
    let lat: Double
    let lon: Double
    let bedrooms: Int?
    let state: PinState
    /// Calendar pacing is not room occupancy. Do not display this as seats sold.
    let metric: Double?
    let asOf: Date?
    let orgId: String?

    var stateColor: Color {
        switch state {
        case .taken, .full: return Color.lofficielRed
        case .free, .open: return Color(red: 0.16, green: 0.62, blue: 0.42)
        case .requestOnly: return Color(red: 0.86, green: 0.55, blue: 0.12)
        case .live: return Color(red: 0.45, green: 0.32, blue: 0.86)
        case .unknown, .closed: return Color(white: 0.55)
        }
    }

    var stateWords: String {
        switch (kind, state) {
        case (.villa, .taken): return "taken tonight"
        case (.villa, .free): return "free tonight"
        case (.villa, .closed): return "closed tonight"
        case (.restaurant, .full), (.restaurant, .taken): return "no table when checked"
        case (.restaurant, .open), (.restaurant, .free): return "table available when checked"
        case (.restaurant, .requestOnly): return "by request"
        case (.restaurant, _): return "check with host"
        case (.event, .live): return "tonight"
        case (.harbour, _): return "harbour"
        default: return "tonight unknown"
        }
    }
}

struct TonightEvent: Identifiable, Hashable, Codable {
    let id: String
    let headline: String
    let note: String?
    let startsAt: Date?
    let endsAt: Date?
    let source: String?
    let venue: String?
    let area: String?
    let lat: Double?
    let lon: Double?
    let orgId: String?
    /// Source tags, e.g. utility_outage for island-wide water/power notices.
    var fits: [String]? = nil
    var isNotice: Bool { fits?.contains("utility_outage") ?? false }
    /// The source gives only the date: island midnight to midnight.
    var allDay: Bool {
        guard let startsAt, let endsAt else { return false }
        return startsAt == IslandDay.calendar.startOfDay(for: startsAt) && endsAt.timeIntervalSince(startsAt) >= 23 * 3600
    }
    /// A copy saved on the phone can hold an evening that is over, and the list runs to 06:00,
    /// past the midnight where tomorrow's all-day listings start.
    func isTonight(_ now: Date) -> Bool {
        guard let endsAt, endsAt > now else { return false }
        guard let startsAt, allDay else { return true }
        return IslandDay.key(startsAt) <= IslandDay.key(now)
    }
}

struct VenueNight: Identifiable, Hashable, Codable {
    var id: String { venue + (date ?? "") + (shift ?? "") }
    let venue: String
    let unitId: String?
    let orgId: String?
    let date: String?
    let shift: String?
    let status: String?
    let coversFill: Double?
    let baselineFill: Double?
    let requestOnly: Bool
    let platform: String?
    let observedAt: Date?
}

extension VenueNight {
    /// What the restaurant's booking page showed when it was read. It never promises a table.
    enum Table: String, CaseIterable {
        case open = "Had a table when checked", request = "By request", full = "Full when checked"
    }
    var table: Table? {
        if requestOnly { return .request }
        switch status {
        case "request","request_only": return .request
        case "free","open": return .open
        case "taken","booked","full": return .full
        default: return nil
        }
    }
    static let caution = "A table can go, or be for another time or party size. Only the restaurant can confirm one."
    var reading: String {
        table?.rawValue ?? (status == "blocked" || status == "closed" ? "Not bookable online" : "Not known")
    }

    /// The source writes DINNER, Dinner, Dîner, LUNCH or NIGHT, or nothing.
    var meal: String? {
        switch IslandPlace.plain(shift ?? "") {
        case "dinner","diner": return "Dinner"
        case "lunch","dejeuner": return "Lunch"
        case "night": return "Late night"
        default: return nil
        }
    }

    /// "Checked yesterday at 16:00", in island time.
    func readTime(_ now:Date) -> String {
        guard let seen = observedAt, seen <= now else { return "Time unknown" }
        let day = IslandDay.key(seen), today = IslandDay.key(now)
        let when = day == today ? "today" : day == IslandDay.shift(today,-1) ? "yesterday" : "on " + IslandDay.label(day,"d MMMM")
        let clock = IslandDay.calendar.dateComponents([.hour,.minute],from:seen)
        return "Checked \(when) at " + String(format:"%02d:%02d",clock.hour ?? 0,clock.minute ?? 0)
    }

    /// Whether the reading counts for tonight. One job reads tonight and the next two nights
    /// once a day at 16:00, so until then the newest reading for tonight is yesterday's.
    func isTonight(_ now:Date) -> Bool {
        guard let seen = observedAt, seen <= now else { return false }
        return date == IslandDay.key(now) && now.timeIntervalSince(seen) <= 26 * 3600
    }

    func matches(_ pin:IslandPin) -> Bool {
        guard pin.kind == .restaurant else { return false }
        if let unitId, unitId == pin.id { return true }
        return orgId != nil && orgId == pin.orgId && pin.name.localizedCaseInsensitiveCompare(venue) == .orderedSame
    }

    func matches(_ place:IslandEdition.Place) -> Bool {
        if let orgId, let org = place.orgId, org.caseInsensitiveCompare(orgId) != .orderedSame { return false }
        let alias = ["gyp":"Gyp Sea Beach Club", "bonito":"Bonito St Barth","beefbar":"Beefbar","ti":"Le Ti Saint Barth"]
        return [place.name,alias[place.id]].compactMap { $0 }.contains {
            $0.compare(venue,options:[.caseInsensitive,.diacriticInsensitive]) == .orderedSame
        }
    }
}

/// A nightly rate, in full.
enum Fmt {
    static func count(_ v: Double?) -> String {
        guard let v else { return "—" }
        return NumberFormatter.localizedString(from: NSNumber(value: Int(v.rounded())), number: .decimal)
    }
}
