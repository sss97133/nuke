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

    var stateWords: String { stateWords("tonight") }
    func stateWords(_ night: String) -> String {
        switch (kind, state) {
        case (.villa, .taken): return "marked unavailable " + night
        case (.villa, .free): return "marked free " + night
        case (.villa, .closed): return "closed " + night
        case (.villa, _): return night + " unknown"
        case (.restaurant, .full), (.restaurant, .taken): return "no slot seen"
        case (.restaurant, .open), (.restaurant, .free): return "slot seen"
        case (.restaurant, .requestOnly): return "by request"
        case (.restaurant, _): return "check with host"
        case (.event, .live): return "tonight"
        case (.harbour, _): return "harbour"
        default: return "tonight unknown"
        }
    }
}

struct BookingCard: Identifiable, Hashable, Codable {
    let id: String
    let unitId: String
    let area: String?
    let bedrooms: Int?
    let nightStart: Date?
    let nightEnd: Date?
    let nights: Int?
    let valueUSD: Double?
    let isEstimate: Bool
    let observedAt: Date?
    let change: String?        // booked | released
    let rateSource: String?
}

struct IslandFact: Identifiable, Hashable, Codable {
    var id: String { key }
    let key: String
    let label: String?
    let value: Double?
    let low: Double?
    let high: Double?
    let unit: String?
    let asOf: Date?
    let isEstimate: Bool
    let method: String?
    let source: String?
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

/// Formatting helpers used across the island.
enum Fmt {
    static func usd(_ v: Double?) -> String {
        guard let v else { return "—" }
        switch abs(v) {
        case 1_000_000...: return String(format: "$%.1fM", v / 1_000_000)
        case 10_000...: return String(format: "$%.0fk", v / 1_000)
        case 1_000...: return String(format: "$%.1fk", v / 1_000)
        default: return String(format: "$%.0f", v)
        }
    }
    static func pct(_ v: Double?) -> String {
        guard let v else { return "—" }
        return "\(Int((v * 100).rounded()))%"
    }
    static func count(_ v: Double?) -> String {
        guard let v else { return "—" }
        if v >= 10_000 { return String(format: "%.1fk", v / 1000) }
        return NumberFormatter.localizedString(from: NSNumber(value: Int(v.rounded())), number: .decimal)
    }
    private static let day: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "d MMM"; f.timeZone = TimeZone(identifier: "UTC"); return f
    }()
    static func span(_ a: Date?, _ b: Date?) -> String {
        guard let a else { return "dates unknown" }
        guard let b else { return day.string(from: a) }
        return "\(day.string(from: a)) → \(day.string(from: b))"
    }
    static func day(_ d: Date?) -> String { d.map { day.string(from: $0) } ?? "—" }
}
