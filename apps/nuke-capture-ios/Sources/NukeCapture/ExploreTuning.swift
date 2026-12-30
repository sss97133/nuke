// ExploreTuning.swift — what the person asked Browse to show.
//
// These are explicit filters, kept on the phone (UserDefaults). They narrow the two reads and nothing else
// changes them: the signal log and the more / less choices only order cards, never move a filter.
//   • place: a typed city or ZIP, found with CLGeocoder, plus a radius. It goes to classified_ask_board
//     (p_lat / p_lng / p_radius_mi, rounded to 0.01°). An auction lot has no location on record, so place
//     does not narrow lots, and the sheet says so.
//   • phase, source, era, selected makes, make or model words, and a price band are applied here to the
//     rows already read. A row missing the field being filtered cannot be confirmed and is left out.
//   • Groups combine with AND. Choices inside a group (phases, makes, sources) combine with OR.
// Body style is not offered: neither read carries it. Sold is not offered: this feed is open lots and
// classified asks from the last 72 hours, and has no sold read.

import SwiftUI
import CoreLocation

struct ExploreTuning: Equatable {
    enum Phase: String, Codable, CaseIterable, Equatable {
        case live, classified
        var label: String { self == .live ? "Live" : "For sale" }
    }

    var homeLabel: String? = nil
    var homeLat: Double? = nil
    var homeLng: Double? = nil
    var radiusMiles: Int = 100
    var eraFrom: Int? = nil
    var eraTo: Int? = nil
    /// Words that must all appear in the card's make, model or title.
    var make: String? = nil
    var priceMin: Double? = nil
    var priceMax: Double? = nil
    /// Selected listing kinds. Empty means both. OR within the group.
    var phases: [Phase] = []
    /// Selected make names. Empty means any make. OR within the group.
    var makes: [String] = []
    /// Selected source names. Empty means any source. OR within the group.
    var sources: [String] = []

    /// Kept per viewer, outside the older device-wide tuning blob. While on, the
    /// classified read replaces phase/source, preserving both for a one-tap return.
    var ebayPrivate = false
    static let privateLabel = "eBay private sellers"
    static let defaultsKey = "explore.tuning.v1"
    private static func privateKey(_ viewer: String?) -> String {
        defaultsKey + ".ebayPrivate." + ExploreFeedImpressions.userKey(viewer)
    }
    static let radiusRange = 25...500
    static let eraRange = 1900...2026

    /// Every source with a car to show, most cars first. `forSale` is the ask board's own count per platform; without
    /// it the loaded asks are counted. Open lots are all loaded, so they are counted here. A picked source with no
    /// cars stays, so it can be turned off.
    static func sourceChoices(in feed: [ExploreFeedItem], forSale: [String: Int] = [:], picked: [String]) -> [String] {
        var counts: [String: (name: String, cars: Int)] = [:]
        func add(_ name: String, _ cars: Int) {
            let key = sourceKey(name)
            if !key.isEmpty, cars > 0 { counts[key, default: (name, 0)].cars += cars }
        }
        for item in feed where item.kind == .live || forSale.isEmpty { add(item.source, 1) }
        for (platform, cars) in forSale { add(CapturedListings.sourceName(platform), cars) }
        let known = counts.values.sorted { $0.cars != $1.cars ? $0.cars > $1.cars : $0.name < $1.name }.map(\.name)
        return known + picked.filter { name in !known.contains { sameSource($0, name) } }
    }

    /// The platforms the ask board is asked for; nil reads them all. A picked auction house has no asks, and its name
    /// goes through as it is so the board returns none.
    var askPlatforms: [String]? {
        guard hasSources, !ebayPrivate else { return nil }
        return sources.flatMap { name in
            let slugs = CapturedListings.platforms(named: name)
            return slugs.isEmpty ? [name] : slugs
        }
    }

    static let priceBands: [(label: String, min: Double?, max: Double?)] = [
        ("Under $10k", nil, 10_000),
        ("$10–25k", 10_000, 25_000),
        ("$25–50k", 25_000, 50_000),
        ("$50–100k", 50_000, 100_000),
        ("$100k+", 100_000, nil),
    ]

    var hasHome: Bool {
        guard let lat = homeLat, let lng = homeLng, lat.isFinite, lng.isFinite else { return false }
        return (-90.0...90.0).contains(lat) && (-180.0...180.0).contains(lng)
    }

    var makeWords: [String] {
        (make ?? "").lowercased().split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
    }

    var hasEra: Bool { eraFrom != nil || eraTo != nil }
    var hasPrice: Bool { priceMin != nil || priceMax != nil }
    var hasPhases: Bool { !phases.isEmpty }
    var hasMakes: Bool { !makes.isEmpty }
    var hasSources: Bool { !sources.isEmpty }
    /// Filters applied here, to rows already read.
    var hasLocalFilters: Bool {
        hasEra || hasPrice || !makeWords.isEmpty || hasPhases || hasMakes || hasSources || ebayPrivate
    }
    var isActive: Bool { hasHome || hasLocalFilters }

    /// What the classified read gets: nil, nil, nil without a place.
    var place: (lat: Double, lng: Double, radius: Int)? {
        guard hasHome, let lat = homeLat, let lng = homeLng else { return nil }
        func r(_ v: Double) -> Double { (v * 100).rounded() / 100 }
        return (r(lat), r(lng), min(max(radiusMiles, Self.radiusRange.lowerBound), Self.radiusRange.upperBound))
    }

    func matches(_ item: ExploreFeedItem) -> Bool {
        if ebayPrivate {
            guard item.kind == .classified, item.privateEbayAd else { return false }
        } else if hasPhases {
            let phase: Phase = item.kind == .live ? .live : .classified
            if !phases.contains(phase) { return false }
        }
        if !ebayPrivate && hasSources {
            if !sources.contains(where: { Self.sameSource($0, item.source) }) { return false }
        }
        if hasMakes {
            guard let name = item.make, makes.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame })
            else { return false }
        }
        if hasEra {
            guard let y = item.year else { return false }
            if let f = eraFrom, y < f { return false }
            if let t = eraTo, y > t { return false }
        }
        if hasPrice {
            // The bands are US dollars; a bid in another currency is not converted, so it matches none of them.
            guard let a = item.amount, a > 0, item.currency == "USD" else { return false }
            if let lo = priceMin, a < lo { return false }
            if let hi = priceMax, a > hi { return false }
        }
        let words = makeWords
        if !words.isEmpty {
            let hay = [item.make, item.model, item.title].compactMap { $0 }.joined(separator: " ").lowercased()
            if !words.allSatisfy({ hay.contains($0) }) { return false }
        }
        return true
    }

    func apply(_ items: [ExploreFeedItem]) -> [ExploreFeedItem] {
        hasLocalFilters ? items.filter(matches) : items
    }

    /// How many of the already-loaded cards match this tuning. Place is applied on the classified
    /// read, so it is already reflected in the sample after Apply, not while drafting a new place.
    func countLine(sample: [ExploreFeedItem]) -> String {
        guard !sample.isEmpty else { return "Count updates when listings load." }
        let n = apply(sample).count
        if !hasLocalFilters { return "\(sample.count) loaded" }
        return "\(n) of \(sample.count) loaded match"
    }

    /// Names of the filters that differ, for the signal log. Values are never logged.
    func changedFields(from old: ExploreTuning) -> [String] {
        var out: [String] = []
        if homeLat != old.homeLat || homeLng != old.homeLng { out.append("place") }
        if radiusMiles != old.radiusMiles { out.append("radius") }
        if eraFrom != old.eraFrom || eraTo != old.eraTo { out.append("era") }
        if (make ?? "") != (old.make ?? "") || Set(makes.map { $0.lowercased() }) != Set(old.makes.map { $0.lowercased() }) {
            out.append("make")
        }
        if priceMin != old.priceMin || priceMax != old.priceMax { out.append("price") }
        if Set(phases) != Set(old.phases) { out.append("phase") }
        if ebayPrivate != old.ebayPrivate || Set(sources.map(Self.sourceKey)) != Set(old.sources.map(Self.sourceKey)) {
            out.append("source")
        }
        return out
    }

    mutating func togglePhase(_ phase: Phase) {
        if let i = phases.firstIndex(of: phase) { phases.remove(at: i) } else { phases.append(phase) }
    }

    mutating func toggleMake(_ name: String) {
        if let i = makes.firstIndex(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            makes.remove(at: i)
        } else {
            makes.append(name)
        }
    }

    mutating func toggleSource(_ name: String) {
        if let i = sources.firstIndex(where: { Self.sameSource($0, name) }) {
            sources.remove(at: i)
        } else {
            sources.append(name)
        }
    }

    func hasMake(_ name: String) -> Bool {
        makes.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
    }

    func hasSource(_ name: String) -> Bool {
        sources.contains { Self.sameSource($0, name) }
    }

    var matchingPriceBandLabel: String? {
        Self.priceBands.first(where: { $0.min == priceMin && $0.max == priceMax })?.label
    }

    mutating func applyPriceBand(min: Double?, max: Double?) {
        if priceMin == min && priceMax == max {
            priceMin = nil
            priceMax = nil
        } else {
            priceMin = min
            priceMax = max
        }
    }

    mutating func applyDecade(_ start: Int) {
        let end = start + 9
        if eraFrom == start && eraTo == end {
            eraFrom = nil
            eraTo = nil
        } else {
            eraFrom = start
            eraTo = end
        }
    }

    var chips: [ExploreFilterChip] {
        var out: [ExploreFilterChip] = []
        if ebayPrivate {
            out.append(ExploreFilterChip(id: "ebay-private", group: .ebayPrivate, title: Self.privateLabel))
        }
        for phase in Phase.allCases where !ebayPrivate && phases.contains(phase) {
            out.append(ExploreFilterChip(id: "phase:\(phase.rawValue)", group: .phase, title: phase.label))
        }
        for name in makes {
            out.append(ExploreFilterChip(id: "make:\(name.lowercased())", group: .make, title: name, makeName: name))
        }
        let words = (make ?? "").trimmingCharacters(in: .whitespaces)
        if !words.isEmpty {
            out.append(ExploreFilterChip(id: "words", group: .words, title: words))
        }
        if hasEra, let label = eraLabel {
            out.append(ExploreFilterChip(id: "era", group: .era, title: label))
        }
        if hasPrice, let label = priceLabel {
            out.append(ExploreFilterChip(id: "price", group: .price, title: label))
        }
        if hasHome {
            let title = [homeLabel, "\(radiusMiles) mi"].compactMap { $0 }.joined(separator: " · ")
            out.append(ExploreFilterChip(id: "place", group: .place, title: title.isEmpty ? "Nearby" : title))
        }
        for name in sources where !ebayPrivate {
            out.append(ExploreFilterChip(id: "source:\(Self.sourceKey(name))", group: .source, title: name, sourceName: name))
        }
        return out
    }

    mutating func removing(_ chip: ExploreFilterChip) {
        switch chip.group {
        case .ebayPrivate: ebayPrivate = false
        case .phase:
            let raw = chip.id.split(separator: ":").last.map(String.init)
            phases.removeAll { $0.rawValue == raw }
        case .make:
            makes.removeAll { $0.caseInsensitiveCompare(chip.makeName ?? chip.title) == .orderedSame }
        case .words:
            make = nil
        case .era:
            eraFrom = nil
            eraTo = nil
        case .price:
            priceMin = nil
            priceMax = nil
        case .place:
            homeLabel = nil
            homeLat = nil
            homeLng = nil
        case .source:
            sources.removeAll { Self.sameSource($0, chip.sourceName ?? chip.title) }
        }
    }

    var eraLabel: String? {
        switch (eraFrom, eraTo) {
        case let (f?, t?): return "\(f)–\(t)"
        case let (f?, nil): return "From \(f)"
        case let (nil, t?): return "Through \(t)"
        default: return nil
        }
    }

    var priceLabel: String? {
        if let band = matchingPriceBandLabel { return band }
        switch (priceMin, priceMax) {
        case let (lo?, hi?): return "\(Self.money(lo))–\(Self.money(hi))"
        case let (lo?, nil): return "From \(Self.money(lo))"
        case let (nil, hi?): return "Up to \(Self.money(hi))"
        default: return nil
        }
    }

    static func money(_ value: Double) -> String {
        if value >= 1_000 {
            let k = value / 1_000
            if k == k.rounded() { return "$\(Int(k))k" }
            return String(format: "$%.1fk", k)
        }
        return "$\(Int(value.rounded()))"
    }

    static func sourceKey(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static func sameSource(_ a: String, _ b: String) -> Bool {
        sourceKey(a) == sourceKey(b)
    }

    static func load(defaults: UserDefaults = .standard, viewer: String? = nil) -> ExploreTuning {
        #if DEBUG
        // A fixture launch is a fresh room: tuning saved by an earlier launch in the same install
        // (a person's, or an earlier UI test's — the tuning sheet's Live phase, say) must not
        // narrow the fixture's feed. It once hid every classified card from a later test, whose
        // only fixture car was an ask. Tuning changed inside the launch still saves and applies;
        // the next fixture launch simply starts unfiltered again, like the signal log's
        // in-memory queue (ExploreSignals).
        if FixtureBackend.isActive && defaults === UserDefaults.standard { return ExploreTuning() }
        #endif
        var t = defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
        t.ebayPrivate = defaults.bool(forKey: privateKey(viewer))
        return t
    }

    func save(defaults: UserDefaults = .standard, viewer: String? = nil) {
        defaults.set(ebayPrivate, forKey: Self.privateKey(viewer))
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }
}

/// One removable chip in the filter bar. Logos are looked up from the existing make and source tables.
struct ExploreFilterChip: Identifiable, Equatable {
    enum Group: Equatable { case phase, make, words, era, price, place, source, ebayPrivate }
    let id: String
    let group: Group
    let title: String
    var makeName: String? = nil
    var sourceName: String? = nil
}

extension ExploreTuning: Codable {
    enum CodingKeys: String, CodingKey {
        case homeLabel, homeLat, homeLng, radiusMiles, eraFrom, eraTo, make, priceMin, priceMax
        case phases, makes, sources
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        homeLabel = try c.decodeIfPresent(String.self, forKey: .homeLabel)
        homeLat = try c.decodeIfPresent(Double.self, forKey: .homeLat)
        homeLng = try c.decodeIfPresent(Double.self, forKey: .homeLng)
        radiusMiles = try c.decodeIfPresent(Int.self, forKey: .radiusMiles) ?? 100
        eraFrom = try c.decodeIfPresent(Int.self, forKey: .eraFrom)
        eraTo = try c.decodeIfPresent(Int.self, forKey: .eraTo)
        make = try c.decodeIfPresent(String.self, forKey: .make)
        priceMin = try c.decodeIfPresent(Double.self, forKey: .priceMin)
        priceMax = try c.decodeIfPresent(Double.self, forKey: .priceMax)
        phases = try c.decodeIfPresent([Phase].self, forKey: .phases) ?? []
        makes = try c.decodeIfPresent([String].self, forKey: .makes) ?? []
        sources = try c.decodeIfPresent([String].self, forKey: .sources) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(homeLabel, forKey: .homeLabel)
        try c.encodeIfPresent(homeLat, forKey: .homeLat)
        try c.encodeIfPresent(homeLng, forKey: .homeLng)
        try c.encode(radiusMiles, forKey: .radiusMiles)
        try c.encodeIfPresent(eraFrom, forKey: .eraFrom)
        try c.encodeIfPresent(eraTo, forKey: .eraTo)
        try c.encodeIfPresent(make, forKey: .make)
        try c.encodeIfPresent(priceMin, forKey: .priceMin)
        try c.encodeIfPresent(priceMax, forKey: .priceMax)
        try c.encode(phases, forKey: .phases)
        try c.encode(makes, forKey: .makes)
        try c.encode(sources, forKey: .sources)
    }
}
