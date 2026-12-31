// TradingCard.swift — the feed card printed as a 63 x 88 trading card, everything inside the frame.
//
// Which frame a car wears is a Postgres rule (card_frames, read with vehicle_card_face): each frame is a card-design
// school drawn as an original frame (no publisher's name, logo, symbol or border colour). The facts and the taps are
// the same in every frame; only the dress changes:
//   name      the model line (NukeDisplay.modelTitle), the year and the make's wordmark; tapping opens the profile
//   headline  vehicle_card_face's number and its basis: horsepower, else engine litres, else the model year
//   price     the feed's label and amount, small, beside its label, with the rail's phrase; tapping opens its evidence
//   clock     the lot's clock (its door opens the clock sheet), or what the listing says
//   stats     up to eight specs, each with its field and basis: the vehicle row's, or the listing's own claim
//             (cylinders, condition: vehicle_card_claims), printed as many as the frame has room for
//   zones     every printed zone is a tap target (CardKit.zone) that opens CardZonePanel in place: the value, its rule
//             row (card_frame_zones), its source (get_field_provenance, or the claim's listing) and its grade
//   set line  the foil's set and parallel, the cited production and its tier mark (opens the production source)
// Layout is in millimetres on the 63 x 88 cut: `u` is points per millimetre at the card's width. Text never sits on
// foil: the foil is printed on the photos (CardFoil) and, in the metal frames, on the frame band behind the text.

import SwiftUI

// MARK: Face read

/// vehicle_card_face: the frame the rule picked and the facts the face prints.
struct CardFace: Decodable, Equatable, Sendable {
    struct Stat: Decodable, Equatable, Hashable, Sendable {
        let label: String
        let value: String
        /// The field the value reads (a vehicles column, or cylinders / condition from the listing), and its basis:
        /// "record" (the vehicle row) or "listing" (the seller's claim, vehicle_card_claims).
        var field: String? = nil
        var basis: String? = nil
        /// Listing reports are vehicle-scoped; the card does not imply the current lot made this claim.
        var presentationLabel: String { basis == "listing" ? "\(label) report" : label }
        var cornerReport: String {
            // The button still cites the unabridged value on this observation.
            let printed = field == "seller_type" && value.lowercased() == "private seller" ? "Private" : value
            return "\(presentationLabel) · \(printed)"
        }
    }

    let vehicleId: UUID
    let frameKey: String?
    let frameName: String?
    let frameRule: String?
    let headlineValue: String?
    let headlineLabel: String?
    let headlineBasis: String?
    let horsepower: Int?
    let torque: Int?
    let stats: [Stat]
    /// Zone facts (card_frame_zones): trim and body for the state line, the three counts, VIN identity.
    let trim: String?
    let body: String?
    let photos: Int
    let seen: Int
    let vinPresent: Bool
    let vinConfidence: Int?
    /// Z10: the car's place among every vehicle of its make and model Nuke has recorded (vehicle_card_numbers).
    let cardNo: Int?
    let cardTotal: Int?
    /// The listing's own claims (vehicle_card_claims): what the seller states, with the observation that states it.
    let cylinders: Int?
    let condition: String?
    /// The engine phrase the listing's text names, as written ("4.3 L V6"); the seller's words, never the row's.
    let engineText: String?
    let titleStatus: String?
    let fuel: String?
    let interior: String?
    let claimObservationId: UUID?
    let claimURL: String?
    let claimAt: String?
    let claimTrust: Double?
    /// Who the listing says sells the car (eBay "For Sale By": dealer, private seller), the seller's words; a listing claim.
    let sellerType: String?

    enum CodingKeys: String, CodingKey {
        case vehicleId = "vehicle_id", frameKey = "frame_key", frameName = "frame_name", frameRule = "frame_rule"
        case headlineValue = "headline_value", headlineLabel = "headline_label", headlineBasis = "headline_basis"
        case horsepower, torque, stats, trim, body, photos, seen
        case vinPresent = "vin_present", vinConfidence = "vin_confidence"
        case cardNo = "card_no", cardTotal = "card_total"
        case cylinders, condition, fuel, interior
        case engineText = "engine_text"
        case titleStatus = "title_status", claimObservationId = "claim_observation_id", claimURL = "claim_url"
        case claimAt = "claim_at", claimTrust = "claim_trust", sellerType = "seller_type"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        vehicleId = try c.decode(UUID.self, forKey: .vehicleId)
        frameKey = try c.decodeIfPresent(String.self, forKey: .frameKey)
        frameName = try c.decodeIfPresent(String.self, forKey: .frameName)
        frameRule = try c.decodeIfPresent(String.self, forKey: .frameRule)
        headlineValue = try c.decodeIfPresent(String.self, forKey: .headlineValue)
        headlineLabel = try c.decodeIfPresent(String.self, forKey: .headlineLabel)
        headlineBasis = try c.decodeIfPresent(String.self, forKey: .headlineBasis)
        horsepower = try c.decodeIfPresent(Int.self, forKey: .horsepower)
        torque = try c.decodeIfPresent(Int.self, forKey: .torque)
        stats = (try? c.decodeIfPresent([Stat].self, forKey: .stats)) ?? []
        trim = try c.decodeIfPresent(String.self, forKey: .trim)
        body = try c.decodeIfPresent(String.self, forKey: .body)
        photos = (try? c.decodeIfPresent(Int.self, forKey: .photos)) ?? 0
        seen = (try? c.decodeIfPresent(Int.self, forKey: .seen)) ?? 0
        vinPresent = (try? c.decodeIfPresent(Bool.self, forKey: .vinPresent)) ?? false
        vinConfidence = try? c.decodeIfPresent(Int.self, forKey: .vinConfidence)
        cardNo = try? c.decodeIfPresent(Int.self, forKey: .cardNo)
        cardTotal = try? c.decodeIfPresent(Int.self, forKey: .cardTotal)
        cylinders = try? c.decodeIfPresent(Int.self, forKey: .cylinders)
        condition = try? c.decodeIfPresent(String.self, forKey: .condition)
        engineText = try? c.decodeIfPresent(String.self, forKey: .engineText)
        titleStatus = try? c.decodeIfPresent(String.self, forKey: .titleStatus)
        fuel = try? c.decodeIfPresent(String.self, forKey: .fuel)
        interior = try? c.decodeIfPresent(String.self, forKey: .interior)
        claimObservationId = try? c.decodeIfPresent(UUID.self, forKey: .claimObservationId)
        claimURL = try? c.decodeIfPresent(String.self, forKey: .claimURL)
        claimAt = try? c.decodeIfPresent(String.self, forKey: .claimAt)
        claimTrust = try? c.decodeIfPresent(Double.self, forKey: .claimTrust)
        sellerType = try? c.decodeIfPresent(String.self, forKey: .sellerType)
    }

    /// "58/102", the school's set number, when the reader numbered the car.
    var cardNumber: String? {
        guard let n = cardNo, let t = cardTotal, n > 0, t >= n else { return nil }
        return "\(n.formatted())/\(t.formatted())"
    }

    /// Z1: the kind of car before its name ("Premium · SUV"), from the row's own trim and body; nil when it has neither.
    var kindLine: String? {
        let parts = [trim, body.map { $0.capitalized }].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The listing's facts the card claims by name (card_frame_zones seller, title, cylinders), each with its field and
    /// basis so a tap cites it: the seller, the title (the reader's Title spec: the row's, else the listing's) and the
    /// cylinder count. A blank is left out. `engineShown` drops the count when a printed engine already names it.
    func listingFacts(engineShown: String? = nil) -> [Stat] {
        var out: [Stat] = []
        if let s = sellerType?.trimmingCharacters(in: .whitespaces), !s.isEmpty {
            out.append(Stat(label: "Seller", value: s.prefix(1).uppercased() + s.dropFirst(), field: "seller_type", basis: "listing"))
        }
        if let t = stats.first(where: { $0.field == "title_status" || $0.label == "Title" }), !Self.isPlaceholder(t.value) {
            out.append(Stat(label: "Title", value: t.value.prefix(1).uppercased() + t.value.dropFirst(),
                            field: "title_status", basis: t.basis ?? "record"))
        }
        if let n = cylinders, n > 0, !Self.engineNamesCylinders(engineShown, n) {
            out.append(Stat(label: "Cyl", value: "\(n)", field: "cylinders", basis: "listing"))
        }
        return out
    }

    /// A listing form's "no answer" ("UNSPECIFIED", "-", "N/A") is a blank, not a title.
    static func isPlaceholder(_ v: String) -> Bool {
        ["", "-", "unspecified", "not specified", "unknown", "n/a", "na", "none"]
            .contains(v.trimmingCharacters(in: .whitespaces).lowercased())
    }

    /// True when an engine text already says how many cylinders ("5.7L V8", "I6", "8 cyl", "V-8", "INLINE 4").
    static func engineNamesCylinders(_ engine: String?, _ n: Int) -> Bool {
        guard let e = engine?.lowercased() else { return false }
        return e.range(of: "(^|[^0-9a-z])([vil]-?\(n)|(inline|straight|flat) ?-?\(n)|\(n) ?-?cyl)([^0-9]|$)",
                       options: .regularExpression) != nil
    }

    /// The zone a spec cell belongs to: the three listing facts have their own rule rows; every other spec is the bar's.
    static func zone(of s: Stat) -> String {
        switch s.field {
        case "seller_type"?: return "seller"
        case "title_status"?: return "title"
        case "cylinders"?: return "cylinders"
        case nil: return "counts"
        default: return "bar"
        }
    }

    /// Z8: the three counts, each only when the reader returned it.
    var counts: [Stat] {
        var out: [Stat] = []
        if photos > 0 { out.append(Stat(label: "Photos", value: photos.formatted())) }
        if seen > 0 { out.append(Stat(label: "Seen", value: seen.formatted())) }
        if vinPresent { out.append(Stat(label: "VIN", value: vinConfidence.map { "\($0)" } ?? "on file")) }
        return out
    }
}

/// Coalesces the cards that ask within 40 ms into one RPC of at most 200 ids; caches an answer for an hour and never
/// caches a failed read.
@MainActor
final class VehicleBatchRead<Row: Decodable & Sendable> {
    private let rpc: String
    private let key: (Row) -> UUID
    private let batchSize: Int
    private let cacheLifetime: TimeInterval
    private let cacheCapacity: Int
    private let scopeIsCurrent: () -> Bool
    private var cache: [String: (row: Row?, at: Date)] = [:]
    private var waiting: [String: [CheckedContinuation<Row?, Never>]] = [:]
    private var inFlight: [String: [CheckedContinuation<Row?, Never>]] = [:]
    /// Cars whose last read brought no row, or failed.
    private var empty: Set<String> = []
    private var flushing = false

    init(rpc: String, batchSize: Int = 200, cacheLifetime: TimeInterval = 3600, cacheCapacity: Int = 2000,
         scopeIsCurrent: @escaping () -> Bool = { true }, key: @escaping (Row) -> UUID) {
        self.rpc = rpc
        self.batchSize = batchSize
        self.cacheLifetime = cacheLifetime
        self.cacheCapacity = cacheCapacity
        self.scopeIsCurrent = scopeIsCurrent
        self.key = key
    }

    func row(_ vehicleId: String?, maxAge: TimeInterval? = nil) async -> Row? {
        guard scopeIsCurrent(), let vehicleId, let uuid = UUID(uuidString: vehicleId) else { return nil }
        let id = uuid.uuidString.lowercased()
        let permittedAge = min(maxAge ?? cacheLifetime, cacheLifetime)
        if permittedAge > 0, let hit = cache[id], hit.at.timeIntervalSinceNow > -permittedAge {
            return hit.row
        }
        return await withCheckedContinuation { k in
            if inFlight[id] != nil {
                inFlight[id, default: []].append(k)
            } else {
                waiting[id, default: []].append(k)
                schedule()
            }
        }
    }

    /// The row already read for this car, with no wait: a card that scrolls in after its page was prefetched draws
    /// its final face on its first frame instead of drawing bare and redrawing when the task answers.
    func cached(_ vehicleId: String?) -> Row? {
        guard scopeIsCurrent(), let vehicleId, let uuid = UUID(uuidString: vehicleId),
              let hit = cache[uuid.uuidString.lowercased()], hit.at.timeIntervalSinceNow > -cacheLifetime else { return nil }
        return hit.row
    }

    /// The last read of this car brought no row, or failed: a card that has another face to show need not wait for this one.
    func cameBackEmpty(_ vehicleId: String?) -> Bool {
        guard scopeIsCurrent(), let vehicleId, let uuid = UUID(uuidString: vehicleId) else { return false }
        return empty.contains(uuid.uuidString.lowercased())
    }

    /// Reads ids before their cards ask (the feed's next page), in the same batched RPC; never waits and never
    /// re-reads an id that is cached or already in flight.
    func prefetch(_ vehicleIds: [String]) {
        guard scopeIsCurrent() else { return }
        for raw in vehicleIds {
            guard let uuid = UUID(uuidString: raw) else { continue }
            let id = uuid.uuidString.lowercased()
            if let hit = cache[id], hit.at.timeIntervalSinceNow > -cacheLifetime { continue }
            if waiting[id] != nil || inFlight[id] != nil { continue }
            waiting[id] = []
        }
        schedule()
    }

    private func schedule() {
        guard !waiting.isEmpty, !flushing else { return }
        flushing = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(40))
            await self.flush()
        }
    }

    private func flush() async {
        inFlight = waiting
        waiting = [:]
        let ids = Array(inFlight.keys)
        var found: [String: Row] = [:]
        var read = Set<String>()
        var invalidated = false
        for start in stride(from: 0, to: ids.count, by: batchSize) {
            guard scopeIsCurrent() else {
                invalidated = true
                break
            }
            let chunk = Array(ids[start..<min(start + batchSize, ids.count)])
            do {
                let rows: [Row] = try await SupabaseService.client
                    .rpc(rpc, params: ["p_vehicle_ids": chunk])
                    .execute().value
                guard scopeIsCurrent() else {
                    invalidated = true
                    break
                }
                for r in rows { found[key(r).uuidString.lowercased()] = r }
                read.formUnion(chunk)
            } catch { continue }
        }
        let acceptResults = !invalidated && scopeIsCurrent()
        let now = Date()
        cache = cache.filter { now.timeIntervalSince($0.value.at) < cacheLifetime }
        for (id, continuations) in inFlight {
            let row = acceptResults ? found[id] : nil
            if acceptResults, read.contains(id) { cache[id] = (row, now) }
            if row == nil { empty.insert(id) } else { empty.remove(id) }
            for continuation in continuations { continuation.resume(returning: row) }
        }
        if cache.count > cacheCapacity {
            let overflow = cache.count - cacheCapacity
            for (id, _) in cache.sorted(by: { $0.value.at < $1.value.at }).prefix(overflow) {
                cache.removeValue(forKey: id)
            }
        }
        inFlight = [:]
        flushing = false
        schedule()
    }
}

@MainActor
enum CardFaceReads {
    private static let reader = VehicleBatchRead<CardFace>(rpc: "vehicle_card_face") { $0.vehicleId }
    static func face(_ vehicleId: String?) async -> CardFace? { await reader.row(vehicleId) }
    static func face(_ vehicleId: UUID?) async -> CardFace? { await reader.row(vehicleId?.uuidString) }
    static func cached(_ vehicleId: UUID?) -> CardFace? { reader.cached(vehicleId?.uuidString) }
    /// The feed calls this with its next page's ids so those faces and foils are cached before the cards scroll in:
    /// one vehicle_card_face read and one vehicle_card_foil read for the page.
    static func prefetch(_ vehicleIds: [UUID]) {
        reader.prefetch(vehicleIds.map(\.uuidString))
        CardFoilReads.prefetch(vehicleIds)
    }
}

// MARK: Frames

enum TradingCardFrame: String, CaseIterable, Identifiable {
    case creature, battle, stages, tech, house, arcane, graded

    var id: String { rawValue }

    /// The frame's stock, which a fitted photo sits on (card_zone_palettes 'cell' / 'stock'): the light frames print
    /// on paper, the others on night stock, and the Tech frame's night takes the venue's ink (card_venue_inks).
    func stock(venue: Color?) -> Color {
        switch self {
        case .creature, .house: return CardInk.paper
        case .tech: return venue.map { CardInk.night.mix(with: $0, by: 0.3) } ?? CardInk.night
        case .battle, .stages, .arcane, .graded: return CardInk.night
        }
    }

    var name: String {
        switch self {
        case .creature: return "Creature"
        case .battle: return "Battle"
        case .stages: return "Stages"
        case .tech: return "Tech"
        case .house: return "Nuke"
        case .arcane: return "Arcane"
        case .graded: return "Slab preview"
        }
    }
}

/// A stored pin is an explicit choice. With no pin, both Browse and the
/// test backend use the same rule and the same ordinary fallback.
enum TradingCardChoice {
    static let key = "nuke.card.frame.v2"
    static let rule = "rule"
    static let classic = "classic"
    static let standard = rule

    /// Whether the rule dresses the cards: no frame is picked by hand.
    static func byRule(_ pinned: String = UserDefaults.standard.string(forKey: key) ?? standard) -> Bool {
        (ProcessInfo.processInfo.environment["NUKE_DEBUG_CARD_FRAME"] ?? pinned) == rule
    }

    /// nil draws the classic card. Until the face is read the house frame holds the card's shape.
    static func frame(pinned: String, face: CardFace?, showcase: Bool = false) -> TradingCardFrame? {
        let pin = ProcessInfo.processInfo.environment["NUKE_DEBUG_CARD_FRAME"] ?? pinned
        if pin == classic { return nil }
        if let f = TradingCardFrame(rawValue: pin) { return f }
        if pin == rule, showcase { return .graded }
        guard let frame = face?.frameKey.flatMap(TradingCardFrame.init(rawValue:)), frame != .graded else { return .house }
        return frame
    }
}

// MARK: What every frame prints

/// The facts of one card, the same in every frame.
struct TradingCardPrint {
    let item: ExploreFeedItem
    let face: CardFace?
    let foil: CardFoilRecipe?
    let rail: ExplorePriceRail?
    /// The issuer receipt presented by this surface. Browse prints a digital design.
    var copyID: UUID? = nil
    /// The lot's finish estimate (live_finish_estimates, model 32), passed only while the feed's board is fresh.
    var estimate: FinishEstimate? = nil
    /// The Nuke grade, 1–10, the graded label's dominant number. No reader produces one yet (the formula is the
    /// owner's to set), so it is nil everywhere and the label prints its UNGRADED state; never a placeholder number.
    var grade: Double? = nil
    var showcase: CardShowcase? = nil

    /// The model line. A listing title that leads with its own words ("34K-Mile 2008 Ford Mustang GT500") is cut after
    /// its year and make; otherwise the year and make are dropped from its front; otherwise the model.
    var name: String {
        let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let y = item.year, let m = NukeDisplay.text(item.make),
           let r = title.range(of: "\(y) \(m) ", options: [.caseInsensitive, .diacriticInsensitive]) {
            let rest = title[r.upperBound...].trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { return rest }
        }
        let showsIdentity = item.year != nil || NukeDisplay.text(item.make) != nil
        let cut = showsIdentity ? NukeDisplay.modelTitle(title, year: item.year, make: item.make) : title
        if cut == title, let model = NukeDisplay.text(item.model) { return model }
        return cut
    }

    /// The make as a name, not shouted: "VOLKSWAGEN" reads "Volkswagen"; "BMW" stays.
    var makeName: String? {
        guard let m = make else { return nil }
        return m == m.uppercased() && m.count > 3 ? m.capitalized : m
    }

    /// The headline is the model year (no horsepower or litres on the row): the year is not printed twice.
    var headlineIsYear: Bool { headline?.label == "YR" }
    var make: String? { NukeDisplay.text(item.make) }
    var year: String? { item.year.map(String.init) }
    var shortYear: String? { item.year.map { "'" + String(format: "%02d", $0 % 100) } }

    /// The level (doctrine zone `figure`): horsepower only. The year is the name's, displacement and cylinders the
    /// engine spec's (card_zone_datums: one owner per datum), so they never print here as a second copy.
    var headline: (value: String, label: String)? {
        guard !item.drivetrainAbsent, let v = face?.headlineValue, let l = face?.headlineLabel, l == "HP" else { return nil }
        return (v, l)
    }

    private func visibleSpec(_ stat: CardFace.Stat) -> Bool {
        guard item.kind == .classified else { return true }
        if let status = item.offerTitleStatus, !CardFace.isPlaceholder(status),
           stat.field == "title_status" || stat.label == "Title" {
            return stat.value.lowercased() == status
        }
        guard item.drivetrainAbsent else { return true }
        return !["Engine", "Trans", "Cyl", "Drive", "Fuel", "Cond"].contains(stat.label)
            && !["engine", "transmission", "cylinders", "drivetrain", "fuel", "condition"].contains(stat.field ?? "")
    }

    var stats: [CardFace.Stat] {
        let facts = (face?.stats ?? []).filter(visibleSpec)
        guard item.odometerNote != nil else { return facts }
        // Never reintroduce a rolled clock as vehicle mileage through the record spec.
        return facts.filter { $0.field != "mileage" && $0.label != "Miles" }
    }

    /// `n` spec cells for a frame whose cells are its only room: the reader's first specs, with up to `claims` of the
    /// listing's claims (seller, title, cylinders) taking the place of the least telling specs (drive, then
    /// transmission, colour, interior, fuel, body), so engine and miles stay. The claims print after the specs.
    func cells(_ n: Int, claims: Int) -> [CardFace.Stat] {
        var specs = Array(stats.prefix(n))
        let f = Array(facts(besides: specs).prefix(claims))
        for label in ["Drive", "Trans", "Color", "Inside", "Fuel", "Body"] where specs.count + f.count > n {
            specs.removeAll { $0.label == label }
        }
        return Array((Array(specs.prefix(max(0, n - f.count))) + f).prefix(n))
    }

    /// The listing facts (seller, title, cylinders) a frame has not already printed among `printed`: the claims line.
    func facts(besides printed: [CardFace.Stat]) -> [CardFace.Stat] {
        guard let face else { return [] }
        // Only what this frame printed: an engine the frame left off does not stand in for the cylinder count.
        let engine = printed.first { $0.label == "Engine" }?.value
        let engineText = face.headlineLabel == "CYL" ? "\(face.cylinders ?? 0) cyl" : engine
        return face.listingFacts(engineShown: engineText).filter { f in
            visibleSpec(f)
                && !printed.contains { $0.field == f.field } && !Self.placeholder(f.value)
        }
    }

    /// A listing's empty field written as a word ("unspecified", "unknown", "N/A") is not a claim: it prints nothing.
    nonisolated static func placeholder(_ value: String) -> Bool {
        ["unspecified", "unknown", "n/a", "na", "none", "not specified", "-", "–", ""]
            .contains(value.trimmingCharacters(in: .whitespaces).lowercased())
    }

    var amount: String? {
        if isLive, item.noBidsYet { return item.openingPrice == nil ? item.displayedAmount : "Opens at " + item.displayedAmount }
        guard let a = item.amount else { return nil }
        return a > 0 || isLive ? item.displayedAmount : nil
    }
    /// Draw only positive amounts large.
    var hasAmountNumber: Bool { (item.amount ?? 0) > 0 }
    /// The rail's phrase, unless the analysis line prints the range (one statement of it on the face).
    var phrase: String? {
        guard !item.liveStatusUnavailable, analysis == nil else { return nil }
        if let asks = item.comparableAsks(at: ServerClock.now()) {
            return "\(AskPlacement.dollars(asks.median)) median · \(asks.count) asks"
        }
        return rail?.phrase
    }
    /// What the listing says. "No reserve" is the state mark's word on an open lot, so it is not printed again here.
    /// The listing's own claims line, less every part a spec already prints ("20,474 mi" beside MILES 20,474). The
    /// date the row was seen is not printed: it is the crawler's clock, not the car's (Skylar, 2026-12-04).
    var note: String? {
        guard !(isLive && item.noReserve), let facts = item.facts else { return nil }
        let digits = { (t: String) in t.filter(\.isNumber) }
        let printed = stats.map { digits($0.value) }.filter { $0.count >= 2 }
        let parts = facts.components(separatedBy: " · ").filter { part in
            let d = digits(part)
            return (d.count < 2 || !printed.contains(d)) && !Self.placeholder(part)
        }
        return NukeDisplay.joined(parts)
    }
    /// The analysis line (CardAnalysis), or nil when no reader gives one.
    var analysis: CardAnalysis? { CardAnalysis.make(item: item, estimate: estimate) }
    var isLive: Bool { item.kind == .live }
    var phase: String { isLive ? "Live" : "For sale" }

    var ink: Color { Color(hex: foil?.ink) ?? Color(red: 0.75, green: 0.78, blue: 0.8) }  // native-first-allow: printed 63x88 card (fixed ink and mm type)
    var inkName: String? { foil?.inkName }

    /// vehicle_card_foil carries the scoped production read independently from
    /// the cohort's cosmetic parallel. A mismatched or uncited read earns no mark.
    var productionTier: CardProductionTier? {
        guard let foil, foil.vehicleId == item.vehicleId, let count = foil.produced, count > 0,
              CardProductionEvidence.sourceURL(foil.productionUrl) != nil else { return nil }
        return CardProductionTier(rawValue: foil.tier)
    }

    var builtLine: String? {
        guard let tier = productionTier, let built = foil?.builtText else { return nil }
        return tier.title + " · " + built
    }

    var productionSummary: String {
        guard let foil, foil.vehicleId == item.vehicleId else { return "Production sources" }
        return builtLine ?? "Production rarity unrated"
    }

    func stat(_ label: String) -> String? { stats.first { $0.label == label }?.value }
}

extension Color {
    /// "#RRGGBB", or nil.
    init?(hex: String?) {
        guard let hex else { return nil }
        let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

/// The price label at this moment ("Current bid", "Bid on record · 4m ago"); its own timeline, so a tick redraws only
/// this text, never the photos or their foil.
struct CardPriceLabel: View {
    let item: ExploreFeedItem
    var body: some View {
        TimelineView(ExploreClockSchedule(ends: item.endsAt)) { ctx in
            Text(ExploreCardOverlay.priceLabel(item: item, now: ServerClock.now(ctx.date)))
        }
    }
}

/// The lot's clock text ("2h 14m left"), on its own timeline.
struct CardClockText: View {
    let item: ExploreFeedItem
    var body: some View {
        TimelineView(ExploreClockSchedule(ends: item.endsAt)) { ctx in
            if let ends = item.endsAt {
                Text(item.liveStatusUnavailable ? "Status unavailable"
                     : ExploreClock.text(ends: ends, now: ServerClock.now(ctx.date)))
            }
        }
    }
}

// MARK: The card

/// One trading card. `art` is the photo pager, laid into the frame's window.
struct TradingCard<Art: View>: View {
    let frame: TradingCardFrame
    let print: TradingCardPrint
    var onOpen: () -> Void = {}
    var onPrice: (() -> Void)? = nil
    var onDrill: ((ExploreCardDrill) -> Void)? = nil
    /// Opens the why sheet (the analysis line's door); nil leaves the analysis zone on its panel.
    var onWhy: (() -> Void)? = nil
    var onPanelOpen: ((CardZoneTap) -> Void)? = nil
    @ViewBuilder let art: () -> Art

    @Environment(\.openURL) private var openURL
    /// The zone tapped on this card: its panel opens in place, over the card's lower half.
    @State private var openZone: CardZoneTap?
    /// card_state_marks: the built-in rows until the table's arrive.
    @State private var marks: [CardStateMark] = CardStateMarks.builtIn
    /// card_lot_engagement for a live lot (card_zone_doctrine 'engagement').
    @State private var engagement: CardLotEngagement?
    /// card_zone_palettes: the built-in rows until the table's arrive.
    @State private var palettes: [CardZonePalette] = CardZonePalettes.builtIn
    @State private var venueInks: [CardVenueInk] = CardVenueInks.builtIn
    @State private var density: CardDensity.Rules = CardDensity.builtIn
    @State private var cohort: CardCohort?
    /// card_zone_doctrine 'art' photo_fit: the built-in row until the table's arrives.
    @State private var artFit: CardArtFit = CardArtFit.builtIn

    @State private var readImprint: (request: CardImprintRequest, credit: CardPrintCredit)?

    private var imprintRequest: CardImprintRequest? {
        guard let vehicle = print.item.vehicleId, print.copyID != nil || openZone?.zone == "imprint" else { return nil }
        return CardImprintRequest(frame: frame, vehicle: vehicle, copy: print.copyID)
    }

    var body: some View {
        let item = print.item
        let subject = item.cardSubject
        if subject.vehicleID != nil, subject.year != nil,
           NukeDisplay.text(subject.make) != nil, NukeDisplay.text(subject.model) != nil {
            VehicleIdentityArtworkReader(subject: subject, batch: true) { artwork in
                // Keep the listing's full trim in text if the artwork identifies only its family.
                face(artwork: subject.model == item.model ? artwork : VehicleIdentityArtwork(
                    make: artwork.make, model: nil, allowsBundledMake: artwork.allowsBundledMake))
            }
        } else {
            face(artwork: subject.unlinkedArtwork)
        }
    }

    private func face(artwork: VehicleIdentityArtwork?) -> some View {
        Color.clear
            .aspectRatio(63.0 / 88.0, contentMode: .fit)
            .overlay {
                GeometryReader { g in
                    let layout = CardImprintLayout(size: g.size)
                    let faceWidth = layout.faceWidth
                    // The graded slab draws its own label and well in the whole 63 x 88 box; the other frames share a separate imprint footer.
                    let u = frame == .graded ? min(g.size.width / 63, g.size.height / 88) : faceWidth / 63
                    let credit = readImprint.flatMap { $0.request == imprintRequest ? $0.credit : nil }
                    let issue = imprintRequest.flatMap { credit?.issue(for: $0) }
                    let kit = CardKit(u: u, print: print, onOpen: onOpen, onPrice: onPrice, onDrill: onDrill,
                                      openURL: { openURL($0) },
                                      onZone: { tap in
                                          withAnimation(ExploreGlassMotion.curve) { openZone = tap }
                                          onPanelOpen?(tap)
                                      },
                                      frame: frame, onWhy: onWhy, marks: marks, engagement: engagement,
                                      palettes: palettes, venueInks: venueInks, density: density, cohort: cohort, identityArtwork: artwork)
                    // The art slot: every photo in it follows the art zone's doctrine (fit: whole, on the stock).
                    let slot = AnyView(art().cardArt(artFit, stock: frame.stock(venue: CardVenueInks.ink(for: print.item, in: venueInks))))
                    let stock = frame.stock(venue: CardVenueInks.ink(for: print.item, in: venueInks))
                    Group {
                    if frame == .graded {
                        // A grader's slab: the acrylic block, the label insert and the card in its well, then the glare.
                        ZStack {
                            CardSlab(radius: u * GradedSlabLayout.radius)
                            GradedFrame(k: kit, art: slot)
                            CardSlabGlare(radius: u * GradedSlabLayout.radius)
                        }
                        .frame(width: u * 63, height: u * 88)
                    } else {
                        // Ordinary printed stock. Keep the publisher credit on the foot,
                        // outside the design and the artwork, without a second holder.
                        VStack(spacing: 0) {
                            ZStack(alignment: .topLeading) {
                                // Under the full step the millimetre-box frames print the compact body (CardCompact.swift).
                                if !kit.printsEveryZone, !frame.flowsItself {
                                    CardCompactBody(k: kit, frame: frame, art: slot)
                                } else {
                                    switch frame {
                                    case .creature: CreatureFrame(k: kit, art: slot)
                                    case .battle: BattleFrame(k: kit, art: slot)
                                    case .stages: StagesFrame(k: kit, art: slot)
                                    case .tech: TechFrame(k: kit, art: slot)
                                    case .house: HouseFrame(k: kit, art: slot)
                                    case .arcane: ArcaneFrame(k: kit, art: slot)
                                    case .graded: EmptyView()  // drawn whole above
                                    }
                                }
                            }
                            .frame(width: faceWidth, height: u * 88)
                            .background(stock)
                            .overlay { CardVarnish(u: u, dark: !(frame == .creature || frame == .house)) }
                            .clipShape(RoundedRectangle(cornerRadius: 3.2 * u, style: .continuous))
                            HStack(spacing: 0) {
                                kit.zone("imprint", CardImprintStrip(width: layout.labelWidth, height: layout.stripHeight,
                                                                     notice: credit?.notice ?? CardPrintCredit.installedNotice,
                                                                     hasPrintRecord: issue != nil))
                                if layout.faceWidth - layout.labelWidth >= 74,
                                   print.item.showsLowAsk(at: ServerClock.now()) {
                                    kit.zone("analysis", Text("Low ask")
                                        .font(.caption2.weight(.bold)).lineLimit(1).minimumScaleFactor(0.75)
                                        .frame(maxWidth: .infinity, minHeight: layout.stripHeight)
                                        .accessibilityLabel("Low ask. Compare asking prices and sales."))
                                } else { Spacer(minLength: 0) }
                            }
                            .frame(width: faceWidth, height: layout.stripHeight)
                            .foregroundStyle(.primary)
                            .background(stock)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: layout.corner, style: .continuous))
                    }
                    }
                    .frame(width: g.size.width, height: g.size.height)
                    .overlay(alignment: .bottom) {
                        if let tap = openZone {
                            ZStack(alignment: .bottom) {
                                // Tapping the card outside the panel closes it.
                                Color.black.opacity(0.28)
                                    .contentShape(Rectangle())
                                    .onTapGesture { withAnimation(ExploreGlassMotion.curve) { openZone = nil } }
                                    .accessibilityHidden(true)
                                let mark = tap.zone == "state" ? kit.stateMarkRow(now: ServerClock.now()) : nil
                                CardZonePanel(tap: tap, frame: frame, face: print.face, vehicleId: print.item.vehicleId,
                                              printed: { z in
                                                  if z == "imprint" { return issue == nil ? "Digital design" : "Linked print" }
                                                  if z == "engagement" { return engagement?.evidence(for: print.item.vehicleId) }
                                                  return z == "state" ? NukeDisplay.joined([print.face?.kindLine, mark?.label]) : print.zoneValue(z)
                                              }, mark: mark,
                                              sourceLink: tap.zone == "set" && print.productionTier != nil
                                                  ? CardProductionEvidence.sourceURL(print.foil?.productionUrl) : nil,
                                              listingURL: print.item.link,
                                              identitySubject: print.item.cardSubject,
                                              imprintCredit: credit, printIssue: issue, showcase: print.showcase) {
                                    withAnimation(ExploreGlassMotion.curve) { openZone = nil }
                                }
                                .frame(maxHeight: g.size.height * 0.62)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                            }
                            // Keep the panel within the printed boundary.
                            .clipShape(RoundedRectangle(cornerRadius: frame == .graded ? u * GradedSlabLayout.radius : layout.corner,
                                                        style: .continuous))
                            .transition(.opacity)
                        }
                    }
                }
            }
            .environment(\.colorScheme, frame == .creature || frame == .house ? .light : .dark)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("trading-card-\(frame.rawValue)")
            .task { marks = await CardStateMarks.load() }
            .task { palettes = await CardZonePalettes.load() }
            .task { venueInks = await CardVenueInks.load() }
            .task { density = await CardDensity.load() }
            .task { artFit = await CardArtFit.load() }
            .task(id: imprintRequest) {
                readImprint = nil
                guard let request = imprintRequest, let row = await request.fetch(), !Task.isCancelled else { return }
                readImprint = (request, row)
            }
            .task(id: print.item.vehicleId) {
                guard print.item.kind == .live, let id = print.item.vehicleId else { engagement = nil; return }
                engagement = await CardEngagementReads.row(id)
            }
            .task(id: print.item.vehicleId) { cohort = await CardCohortReads.row(print.item.vehicleId) }
            #if DEBUG
            // Screenshot loop: NUKE_DEBUG_CARD_ZONE=<zone> opens that zone's panel on every card (bar opens its first spec).
            .task(id: print.face?.vehicleId) {
                guard openZone == nil, print.face != nil,
                      let z = ProcessInfo.processInfo.environment["NUKE_DEBUG_CARD_ZONE"] else { return }
                openZone = CardZoneTap(zone: z, stat: z == "bar" ? print.stats.first : nil)
            }
            #endif
    }
}

/// The measurements and the shared controls every frame draws with.
struct CardKit {
    let u: CGFloat
    let print: TradingCardPrint
    let onOpen: () -> Void
    let onPrice: (() -> Void)?
    let onDrill: ((ExploreCardDrill) -> Void)?
    let openURL: (URL) -> Void
    var onZone: ((CardZoneTap) -> Void)? = nil
    /// The frame printing with this kit: a zone it prints must be one it declares (TradingCardFrame.printedZones).
    var frame: TradingCardFrame? = nil
    /// The why sheet, for the analysis line.
    var onWhy: (() -> Void)? = nil
    /// card_state_marks rows (the built-in copy until the table's arrive).
    var marks: [CardStateMark] = CardStateMarks.builtIn
    /// card_lot_engagement for a live lot; nil until read, and for an ask.
    var engagement: CardLotEngagement? = nil
    /// card_zone_palettes rows (the built-in copy until the table's arrive).
    var palettes: [CardZonePalette] = CardZonePalettes.builtIn
    /// card_venue_inks rows (the built-in copy until the table's arrive).
    var venueInks: [CardVenueInk] = CardVenueInks.builtIn
    /// card_density_steps and the doctrine's density ranks (the built-in copy until the tables' arrive).
    var density: CardDensity.Rules = CardDensity.builtIn
    /// card_cohort: the car's cohort label, cabinet and earned dress; nil until read, or when not yet folded.
    var cohort: CardCohort? = nil
    var identityArtwork: VehicleIdentityArtwork? = nil

    func mm(_ v: CGFloat) -> CGFloat { v * u }

    /// What a tap on `key` does on this card, by the key's route (CardZoneKey.route), falling back to the zone's panel
    /// when the route's door is not wired here (no price, no running clock, no sheet host). Nil only for a key the
    /// card has no zone for, or a card drawn with no doors at all.
    func action(_ key: String, stat: CardFace.Stat? = nil) -> (() -> Void)? {
        let panel: (() -> Void)? = onZone.map { open in { open(CardZoneTap(zone: key, stat: stat)) } }
        guard let k = CardZoneKey(rawValue: key) else { return panel }
        let item = print.item
        switch k.route {
        case .profile: return onOpen
        // A bid whose lot the board no longer returns is not offered as a door (BrowsePagingUITests): the state mark
        // beside it ("Status unknown") is the zone that explains it.
        case .price: return onPrice ?? (item.liveStatusUnavailable ? nil : panel)
        case .why: return onWhy ?? onPrice ?? panel
        case .clock:
            guard let onDrill, item.endsAt != nil, !item.liveStatusUnavailable else { return panel }
            return { onDrill(ExploreCardDrill(kind: .clock, item: item)) }
        case .source:
            guard let onDrill else { return panel }
            return { onDrill(ExploreCardDrill(kind: .source, item: item)) }
        case .county:
            guard let onDrill, item.vehicleId != nil else { return panel }
            return { onDrill(ExploreCardDrill(kind: .county, item: item)) }
        case .panel: return panel
        }
    }

    /// A zone of the card: a tap goes where the key's route says (CardKit.action); for most zones that is its panel in
    /// place (the value, its rule row, its source and grade). `stat` names the one spec a bar cell prints, so the panel
    /// cites that field.
    /// `panel` opens the zone's panel whatever the key's route (the creature's evidence letters explain the move; they
    /// do not open the price).
    @ViewBuilder func zone<L: View>(_ key: String, stat: CardFace.Stat? = nil, panel: Bool = false, _ label: L) -> some View {
        #if DEBUG
        let _ = Self.checkDeclared(key, frame: frame)
        #endif
        if let act = panel ? onZone.map({ open in { open(CardZoneTap(zone: key, stat: stat)) } }) : action(key, stat: stat) {
            Button {
                Haptics.drill(depth: 1)
                act()
            } label: { label.contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .accessibilityHint(Text(CardZoneKey(rawValue: key)?.route == .panel ? "Shows where this comes from." : "Opens this."))
            .accessibilityIdentifier("card-zone-\(key)")
        } else {
            label
        }
    }

    #if DEBUG
    /// A frame printing a zone it does not declare fails here, in every debug run and UI test.
    static func checkDeclared(_ key: String, frame: TradingCardFrame?) {
        guard let frame else { return }
        assert(CardZoneKey(rawValue: key).map { frame.printedZones.contains($0) } == true,
               "\(frame.rawValue) prints zone '\(key)' without declaring it in TradingCardFrame.printedZones")
    }
    #endif

    /// The claims line: the listing facts (seller, title, cylinders) a frame did not print in its specs, one row,
    /// each label beside its value at the frame's own spec sizes, each its own zone. Nothing when there are none.
    @ViewBuilder func facts(_ facts: [CardFace.Stat], label: Color, value: Color,
                            labelSize: CGFloat = 1.3, valueSize: CGFloat = 1.55, stacked: Bool = false,
                            serif: Bool = false) -> some View {
        if !facts.isEmpty {
            let layout = stacked ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 0))
                                 : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: mm(1.6)))
            layout {
                ForEach(facts, id: \.label) { s in
                    if stacked {
                        // This corner has a state mark and two independent claim buttons.
                        // Let a title use the width of both its label and its value.
                        zone(CardFace.zone(of: s), stat: s,
                             Text(verbatim: s.cornerReport)
                                .font(font(valueSize, .semibold, width: .condensed))
                                .foregroundStyle(value)
                                .multilineTextAlignment(.trailing)
                                .lineLimit(s.field == "title_status" ? 2 : 1)
                                .minimumScaleFactor(0.75)
                                .accessibilityLabel(Text("\(s.presentationLabel), \(s.value)")))
                    } else {
                        zone(CardFace.zone(of: s), stat: s, HStack(alignment: .firstTextBaseline, spacing: mm(0.6)) {
                            // The frame's own spec type: caps and expanded, or (arcane) its serif rules text.
                            Text(serif ? s.presentationLabel : s.presentationLabel.uppercased())
                                .font(serif ? font(labelSize, .semibold, .serif) : font(labelSize, .black, width: .expanded))
                                .foregroundStyle(label)
                            Text(s.value)
                                .font(serif ? font(valueSize, .regular, .serif) : font(valueSize, .semibold, width: .condensed))
                                .foregroundStyle(value)
                        }
                        .lineLimit(1).minimumScaleFactor(0.9))
                    }
                }
                if !stacked { Spacer(minLength: 0) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("card-facts")
        }
    }

    /// A font sized in millimetres, never under 11 pt at any width.
    func font(_ size: CGFloat, _ weight: Font.Weight = .regular, _ design: Font.Design = .default,
              width: Font.Width = .standard, italic: Bool = false) -> Font {
        var f = Font.system(size: max(size * u, 10.5), weight: weight, design: design).width(width)  // native-first-allow: printed 63x88 card (fixed ink and mm type)
        if italic { f = f.italic() }
        return f
    }

    /// The name: opens the profile.
    /// VoiceOver and UI tests read the full title here (the printed name may be only the model line); a tap or the
    /// "Open vehicle" action opens the profile.
    func name<L: View>(_ label: L) -> some View {
        label.contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
            .accessibilityRepresentation {
                Text(print.item.title)
                    .accessibilityAction(named: Text("Open vehicle")) { onOpen() }
            }
    }

    /// The price: opens its evidence when there is one.
    @ViewBuilder func price<L: View>(_ label: L) -> some View {
        if let onPrice {
            Button {
                Haptics.drill(depth: 1)
                onPrice()
            } label: { label.contentShape(Rectangle()) }
            .buttonStyle(ExplorePriceButtonStyle())
            .accessibilityHint(Text("Shows the evidence behind this price."))
        } else if print.item.liveStatusUnavailable {
            label
        } else {
            zone("move", label)
        }
    }

    /// The clock: opens the clock sheet on a live lot.
    @ViewBuilder func clock<L: View>(_ label: L) -> some View {
        if let onDrill, print.item.endsAt != nil, !print.item.liveStatusUnavailable {
            let item = print.item
            TimelineView(ExploreClockSchedule(ends: item.endsAt)) { ctx in
                let now = ServerClock.now(ctx.date)
                Button {
                    Haptics.drill(depth: 1)
                    onDrill(ExploreCardDrill(kind: .clock, item: item))
                } label: { label.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(ExploreCardDrill.accessibilityLabel(.clock, item: item, now: now)))
                .accessibilityValue(Text(item.endsAt.map { ExploreClock.text(ends: $0, now: now) } ?? ""))
                .accessibilityHint(Text(ExploreCardDrill.accessibilityHint(.clock)))
            }
        } else {
            zone("move2", label)
        }
    }

    /// The source's name: opens the source sheet.
    @ViewBuilder func source<L: View>(_ label: L) -> some View {
        if let onDrill {
            Button {
                Haptics.drill(depth: 1)
                onDrill(ExploreCardDrill(kind: .source, item: print.item))
            } label: { label.contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .accessibilityHint(Text(ExploreCardDrill.accessibilityHint(.source)))
        } else {
            zone("source", label)
        }
    }

    /// The set line (set, number, production): opens the set zone's panel in place, never an outside page (owner,
    /// 2026-11-11: no off-page jumps); the panel names the production source.
    func built<L: View>(_ label: L) -> some View {
        zone("set", label)
    }

    /// The amount, or the honest absence.
    var amountText: String { print.amount ?? "No price listed" }

    /// The second move: the clock on a live lot, else what the listing says.
    var hasClock: Bool { print.item.endsAt != nil }
}

extension View {
    /// Lays a view into a box on the 63 x 88 grid, in millimetres from the card's top left.
    func box(_ k: CardKit, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
             _ alignment: Alignment = .topLeading) -> some View {
        frame(width: k.mm(w), height: k.mm(h), alignment: alignment)
            .offset(x: k.mm(x), y: k.mm(y))
    }
}

extension View {
    /// The art window: sized, clipped, then placed, so the photos never spill onto the frame.
    func artBox(_ k: CardKit, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> some View {
        frame(width: k.mm(w), height: k.mm(h)).clipped().offset(x: k.mm(x), y: k.mm(y))
    }
}

/// A rectangle with its corners cut at 45 degrees.
struct ChamferShape: InsettableShape {
    var cut: CGFloat
    var inset: CGFloat = 0
    func inset(by amount: CGFloat) -> ChamferShape { var c = self; c.inset += amount; return c }
    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        var p = Path()
        p.move(to: CGPoint(x: r.minX + cut, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - cut, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + cut))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - cut))
        p.addLine(to: CGPoint(x: r.maxX - cut, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + cut, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - cut))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + cut))
        p.closeSubpath()
        return p
    }
}

/// A parallelogram: the top edge shifted right by `lean`.
struct SlantShape: Shape {
    var lean: CGFloat
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + lean, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - lean, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// A flat-topped hexagon.
struct HexShape: Shape {
    func path(in r: CGRect) -> Path {
        let c = r.height / 2 * 0.58
        var p = Path()
        p.move(to: CGPoint(x: r.minX + c, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - c, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
        p.addLine(to: CGPoint(x: r.maxX - c, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + c, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.midY))
        p.closeSubpath()
        return p
    }
}

/// Speed lines radiating from a point below the frame: the battle frame's burst, drawn on the frame, never the photo.
struct BurstShape: Shape {
    var rays = 36
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: r.midX, y: r.maxY * 0.62)
        let reach = hypot(r.width, r.height)
        for i in 0..<rays {
            let a0 = Double(i) / Double(rays) * 2 * .pi
            let a1 = a0 + .pi / Double(rays) * 0.55
            p.move(to: c)
            p.addLine(to: CGPoint(x: c.x + cos(a0) * reach, y: c.y + sin(a0) * reach))
            p.addLine(to: CGPoint(x: c.x + cos(a1) * reach, y: c.y + sin(a1) * reach))
            p.closeSubpath()
        }
        return p
    }
}

/// Text with a hard outline, the way battle cards print a name.
struct OutlinedText: View {
    let text: String
    let font: Font
    var fill: Color = .white
    var stroke: Color = .black
    var width: CGFloat = 1.2

    var body: some View {
        ZStack {
            ForEach(0..<8, id: \.self) { i in
                let a = Double(i) / 8 * 2 * .pi
                Text(text).font(font).foregroundStyle(stroke)
                    .offset(x: cos(a) * width, y: sin(a) * width)
            }
            Text(text).font(font).foregroundStyle(fill)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(text))
    }
}

// MARK: Creature (monster TCG grammar)

/// A metal border, a field in the venue's ink (else the make's) screened with the era's pattern, the stage tab (the state
/// and its clock), the name with its year and the HP across the top, the art window in a metal frame, the spec strip,
/// the price move with its evidence, where the car is, the stat band (the lot's engagement, else three specs), the
/// flavour box and the set line. The zones stack in the doctrine's order; a zone the card's size does not print
/// (card_density_steps) or one with nothing to say is not drawn, and the art window takes its height back.
private struct CreatureFrame: View {
    let k: CardKit
    let art: AnyView

    var body: some View {
        let p = k.print
        let metal = CardMetal.forTier(p.foil)
        let ink = k.fieldInk
        let field = RoundedRectangle(cornerRadius: k.mm(1.6), style: .continuous)
        let e = k.printedEngagement
        // The stat band prints the engagement on a live lot; the specs then ride the flavour box as one line.
        let bar = e == nil && k.prints("specs") ? barStats(p) : []
        let specLine = e != nil && k.prints("specs") ? p.cells(6, claims: 2) : []
        let facts = k.prints("flavor") && specLine.isEmpty ? p.facts(besides: bar) : []
        let note = k.prints("flavor") ? p.note : nil
        let location = k.prints("location") ? p.item.location : nil
        ZStack(alignment: .topLeading) {
            // Board and border: brushed metal ink to the die-cut.
            Rectangle().fill(metal.sheen)
                .printMetal(k, angle: 90, w: 63, h: 88)
            // The field: the venue's ink (else the make's), light to deep, screened with the era's pattern.
            field
                .fill(LinearGradient(colors: [ink.mix(with: .white, by: 0.74), ink.mix(with: .white, by: 0.5),
                                              ink.mix(with: .white, by: 0.38)],
                                     startPoint: .top, endPoint: .bottom))
                .printField(k, contrast: 0.075, center: CGPoint(x: 31.5, y: 26))
                .printInk(k)
                .overlay(CardBevel(shape: field, u: k.u, raised: false,
                                   keyline: ink.mix(with: .black, by: 0.55).opacity(0.7), depth: 0.35))
                .box(k, 2.6, 2.6, 57.8, 82.8)

            VStack(alignment: .leading, spacing: k.mm(0.7)) {
                // Stage tab (Z1): the state mark and its running clock on the state palette's plate (doctrine: state).
                CardStatePlate(k: k, shape: TabShape(cut: k.mm(1.6)), size: 1.5, width: .standard, uppercased: false,
                               italic: true, trailingPad: 2.2)
                // The name: the year, then the model line (House's header); the HP and the make's badge at right.
                HStack(alignment: .center, spacing: k.mm(1)) {
                    // The model line whole (doctrine: name): one line, else two at a smaller size, never cut.
                    k.name(
                        PressedType(u: k.u) {
                            ViewThatFits(in: .horizontal) {
                                nameLine(p, size: 3.4, lines: 1)
                                nameLine(p, size: 2.6, lines: 2)
                            }
                        }
                        .foregroundStyle(CardInk.black)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    )
                    if k.prints("figure"), let h = p.headline {
                        k.zone("figure", HStack(alignment: .firstTextBaseline, spacing: k.mm(0.5)) {
                            Text(h.label).font(k.font(1.7, .heavy))
                            Text(h.value).font(k.font(3.8, .heavy, .rounded)).monospacedDigit()
                        }
                        .foregroundStyle(CardInk.clockRed)
                        .lineLimit(1).fixedSize())
                        .accessibilityLabel(Text("\(h.label) \(h.value)"))
                    }
                    if k.prints("make"), let make = p.make {
                        k.makeMark(make, height: 3.2, maxWidth: 12)
                            .font(k.font(1.7, .bold, .rounded))
                            .foregroundStyle(CardInk.black)
                    }
                }
                .frame(minHeight: k.mm(5))

                // The art window in its metal frame: the whole car, in the height the zones leave.
                k.flexWindow(art, edge: false)
                    .padding(k.mm(0.85))
                    .background(k.metalBand(Rectangle(), metal, width: 0.85, w: 52.3, h: 32))
                    .padding(.horizontal, k.mm(1.8))
                    .layoutPriority(-1)

                // Make belongs to the identity bar. Only body and weight go here.
                if let strip = k.prints("info") ? specStrip(p) : nil {
                    k.zone("info", Text(strip)
                        .font(k.font(1.55, .semibold, italic: true))
                        .foregroundStyle(CardInk.black.opacity(0.82))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .padding(.horizontal, k.mm(2.4)).padding(.vertical, k.mm(0.3))
                        .frame(maxWidth: .infinity)
                        .background(
                            SlantShape(lean: k.mm(1.2)).fill(metal.sheen).printMetal(k, w: 43, h: 3)
                                .overlay(SlantShape(lean: k.mm(1.2)).stroke(metal.lo.mix(with: .black, by: 0.4), lineWidth: max(0.5, k.mm(0.12))))
                        ))
                        .padding(.horizontal, k.mm(5.6))
                }

                // Move one: the price with its evidence as the cost, the band's verdict and bar under it.
                moveOne(p)
                // Move two: where the car is.
                if let location {
                    k.rule(CardInk.black.opacity(0.28)).padding(.horizontal, k.mm(0.8))
                    k.zone("location", Label { Text(location) } icon: { Image(systemName: "mappin.and.ellipse") }
                        .labelStyle(.titleAndIcon)
                        .font(k.font(1.8, .semibold)).foregroundStyle(CardInk.black.opacity(0.78))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, alignment: .leading))
                }

                // The stat band: the lot's engagement on a sunk night plate, else three specs on a metal strip.
                if let e {
                    CardEngagementRow(k: k, e: e, labelInk: ink.mix(with: .white, by: 0.55), stroke: metal.mid.opacity(0.55))
                        .padding(k.mm(0.6))
                        .frame(height: k.mm(8.8))
                        .background(k.plate(Rectangle(), CardInk.night.mix(with: ink, by: 0.22), raised: false,
                                            keyline: metal.lo.mix(with: .black, by: 0.3)))
                } else if !bar.isEmpty {
                    statBand(bar, metal: metal, ink: ink)
                }

                // Flavour: the specs line (with engagement), the claims the band did not print, and what the listing says.
                if !specLine.isEmpty || !facts.isEmpty || note != nil {
                    VStack(alignment: .leading, spacing: k.mm(0.3)) {
                        if !specLine.isEmpty {
                            k.specLine(specLine, label: ink.mix(with: .black, by: 0.4), value: CardInk.black)
                        }
                        k.facts(facts, label: CardInk.black.opacity(0.55), value: CardInk.black, labelSize: 1.25)
                        if let note {
                            k.zone("flavor", Text(note)
                                .font(k.font(1.6, .regular, .serif, italic: true))
                                .foregroundStyle(CardInk.black.opacity(0.8))
                                .lineLimit(facts.isEmpty && specLine.isEmpty ? 2 : 1).minimumScaleFactor(0.85))
                        }
                    }
                    .padding(.horizontal, k.mm(1.6)).padding(.vertical, k.mm(0.9))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(k.plate(Rectangle(), CardInk.parchment.mix(with: ink, by: 0.06), raised: false,
                                        keyline: ink.mix(with: .black, by: 0.45).opacity(0.75)))
                }

                // Footer: the venue's mark (the source), the set words (cohort, number, rarity) and the set mark.
                HStack(spacing: k.mm(0.8)) {
                    k.sourceMark(height: 2.6, on: .light)
                    Spacer(minLength: k.mm(1))
                    k.built(HStack(spacing: k.mm(0.7)) {
                        if k.prints("set") {
                            k.setText(.trailing)
                        }
                        CardSetMark(k: k, size: 2.7)
                    })
                }
                .font(k.font(1.4, .bold))
                .foregroundStyle(CardInk.black.opacity(0.7))
                .frame(minHeight: k.mm(3.2))
            }
            .padding(.horizontal, k.mm(4.4)).padding(.top, k.mm(3.3)).padding(.bottom, k.mm(3.4))
            .frame(width: k.mm(63), height: k.mm(88), alignment: .top)
        }
    }

    private func nameLine(_ p: TradingCardPrint, size: CGFloat, lines: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: k.mm(1)) {
            if let y = p.year { Text(y).font(k.font(size * 0.7, .heavy, .rounded)).monospacedDigit().fixedSize() }
            k.modelName(p.name, height: size).font(k.font(size, .heavy, .rounded)).lineLimit(lines)
                .fixedSize(horizontal: lines == 1, vertical: true)
        }
    }

    /// The price, its evidence letters and the band: label and amount on one line, the band's verdict in its case's ink,
    /// then the analysis line. A compact step prints the label, the amount and the bar alone.
    private func moveOne(_ p: TradingCardPrint) -> some View {
        let compact = k.densityStep.compact_analysis
        let evidence = compact ? [] : moveOneEvidence(p)
        return HStack(alignment: .center, spacing: k.mm(1.2)) {
            if !evidence.isEmpty { k.zone("move", panel: true, costDots(evidence)) }
            VStack(alignment: .leading, spacing: k.mm(0.4)) {
                k.price(
                    HStack(alignment: .firstTextBaseline, spacing: k.mm(1.2)) {
                        CardPriceLabel(item: p.item).font(k.font(compact ? 1.6 : 2.4, .heavy)).lineLimit(1).minimumScaleFactor(0.7)
                        Spacer(minLength: k.mm(1))
                        Text(k.amountText).font(k.font(!p.hasAmountNumber ? 2.1 : 3.3, .heavy, .rounded)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                )
                if compact {
                    k.compactBar(ink: CardInk.black, onLight: true)
                } else {
                    k.bandBlock(ink: CardInk.black, soft: CardInk.black.opacity(0.62), onLight: true, size: 1.5)
                }
            }
        }
        .foregroundStyle(CardInk.black)
        .padding(.horizontal, k.mm(1.2))
    }

    /// The stat band: three cells on a metal strip, each its own zone.
    private func statBand(_ bar: [CardFace.Stat], metal: CardMetal, ink: Color) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(bar.enumerated()), id: \.offset) { i, s in
                if i > 0 { Rectangle().fill(CardInk.black.opacity(0.22)).frame(width: max(0.5, k.mm(0.12))).padding(.vertical, k.mm(0.8)) }
                k.zone(CardFace.zone(of: s), stat: s, VStack(spacing: 0) {
                    Text(s.presentationLabel.lowercased()).font(k.font(1.1, .heavy))
                        .foregroundStyle(CardInk.black.opacity(0.55)).lineLimit(1).minimumScaleFactor(0.8)
                    Text(s.value).font(k.font(1.35, .bold)).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(CardInk.black)
                }
                .padding(.horizontal, k.mm(0.6)).padding(.vertical, k.mm(0.5))
                .frame(maxWidth: .infinity, maxHeight: .infinity))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: k.mm(6.4))
        .background(k.plate(Rectangle(), metal.hi.mix(with: ink, by: 0.1), keyline: metal.lo.mix(with: .black, by: 0.3)))
    }

    /// The cost circles: one lettered circle per piece of evidence the move rests on. No evidence, no circle and no
    /// gap (the school's free move), never a filler dot.
    @ViewBuilder private func costDots(_ letters: [String]) -> some View {
        if !letters.isEmpty {
            HStack(spacing: k.mm(0.4)) {
                ForEach(Array(letters.enumerated()), id: \.offset) { _, letter in
                    ZStack {
                        Circle().fill(RadialGradient(colors: [k.print.ink.mix(with: .white, by: 0.2), k.print.ink.mix(with: .black, by: 0.35)],
                                                     center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: k.mm(2)))
                        Text(letter).font(k.font(1.6, .black, .rounded)).foregroundStyle(.white)
                    }
                    .overlay(CardBevel(shape: Circle(), u: k.u, raised: true, keyline: CardInk.black.opacity(0.7), depth: 0.22))
                    .frame(width: k.mm(3.2), height: k.mm(3.2))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Evidence " + letters.joined(separator: ", ")))
        }
    }

    /// Move one's evidence: C when the rail is read against similar sales, E when it is the vehicle's estimate.
    private func moveOneEvidence(_ p: TradingCardPrint) -> [String] {
        switch p.rail?.basis {
        case .cohort?: return p.rail?.hasBand == true ? ["C"] : []
        case .projected?: return ["E"]
        default: return []
        }
    }

    /// The strip: the make written out and the kind of car ("Toyota · SUV"); the year is the name's, the engine the
    /// band's (card_zone_datums: one owner per datum). Nothing to say, no strip.
    private func specStrip(_ p: TradingCardPrint) -> String? {
        NukeDisplay.joined([p.face?.kindWords, p.stat("Weight")])
    }

    /// Three specs for the band. No specs on the row: no band (the photo and seen counts are not the car's data).
    private func barStats(_ p: TradingCardPrint) -> [CardFace.Stat] {
        Array(p.stats.filter { ["Engine", "Trans", "Drive", "Miles", "Title", "Color", "Cond"].contains($0.label) }.prefix(3))
    }
}

/// The stage tab: a box whose right end is cut on a slant.
struct TabShape: Shape {
    var cut: CGFloat
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - cut, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

// MARK: Battle (anime battle-card grammar)

/// A night-ink frame screened with the era's pattern and a speed burst, a foiled metal band with cut corners, the gem
/// in the make's ink, the horsepower, a slanted art window with the phase tab (the state and its clock) on its left edge,
/// the name on a heavy slanted banner, and a sunk skill panel: the price, the band's verdict, then the lot's engagement
/// or the specs. The zones stack in the doctrine's order; one the card's size does not print (card_density_steps) is not
/// drawn and the art takes its height back.
private struct BattleFrame: View {
    let k: CardKit
    let art: AnyView

    var body: some View {
        let p = k.print
        let ink = k.fieldInk
        let metal = CardMetal.tinted(ink)
        // Below the figure's rank the gem and the power go, and the art rises to the band.
        let crowned = k.prints("figure")
        // The gem reaches 1.4 mm into the window. Without a gem the state plate
        // moves here and needs room for its single line even at the type floor.
        let topClearance = crowned ? k.mm(1.9) : max(k.mm(4.5), k.mm(2) + 14)
        let opening = EdgeInsets(top: topClearance, leading: k.mm(crowned ? 1.1 : 0.2),
                                 bottom: k.mm(5), trailing: k.mm(0.2))
        ZStack(alignment: .topLeading) {
            // Board: night ink with the era's pattern reversed out, and the burst printed in the field's ink.
            CardInk.night
                .printField(k, contrast: -0.07, center: CGPoint(x: 31.5, y: 34))
                .printInk(k, mottle: 0.05, tooth: 0.06)
            BurstShape().fill(ink.opacity(0.2)).printInk(k, mottle: 0.08, tooth: 0.04, seed: 2).box(k, 0, 0, 63, 88)
            // The metal band, foiled, bevelled on both edges.
            k.metalBand(ChamferShape(cut: k.mm(5)), metal, width: 1.8, w: 61.4, h: 86.4, angle: 45)
                .cardFoil(p.foil, sheet: 97, moves: true)
                .box(k, 0.8, 0.8, 61.4, 86.4)

            VStack(alignment: .leading, spacing: k.mm(0.8)) {
                // The art, its foot cut on a slant, sunk under the band; the phase tab rides its left edge. The photo
                // is laid into the square part of the window, above the slant's rise, so a fitted photo keeps its
                // lower corner.
                art
                    .environment(\.nukePhotoInset, opening)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(CardWindowShade(u: k.u))
                    .clipShape(FootSlant(rise: k.mm(4.5)))
                    .overlay(FootSlant(rise: k.mm(4.5), edgeOnly: true)
                        .stroke(metal.hi, lineWidth: k.mm(0.7)).allowsHitTesting(false))
                    .overlay(FootSlant(rise: k.mm(4.5)).stroke(CardInk.black, lineWidth: max(0.6, k.mm(0.15))).allowsHitTesting(false))
                    .overlay(alignment: crowned ? .leading : .topLeading) {
                        if crowned { phaseTab.offset(x: -k.mm(2.8)) } else {
                            // A small card: the state and its clock on a plate in the art's corner.
                            CardStatePlate(k: k, shape: SlantShape(lean: k.mm(0.8)), size: 1.5, width: .expanded)
                                .padding(k.mm(1))
                        }
                    }
                    .layoutPriority(-1)
                nameBanner(p, metal: metal, ink: ink)
                skillPanel(p, metal: metal, ink: ink)
                // Footer: the set mark and words (cohort, number, rarity), and the venue's mark.
                HStack(spacing: k.mm(0.8)) {
                    k.built(HStack(spacing: k.mm(0.8)) {
                        CardSetMark(k: k, size: 2.6)
                        if k.prints("set") {
                            k.setText(.leading)
                        }
                    })
                    Spacer(minLength: k.mm(1))
                    k.sourceMark(height: 2.6, on: .dark, uppercased: true)
                }
                .font(k.font(1.45, .bold, width: .expanded))
                .foregroundStyle(metal.hi.opacity(0.85))
                .frame(minHeight: k.mm(3.2))
                .padding(.horizontal, k.mm(1.6))
            }
            .padding(.top, k.mm(crowned ? 11 : 3.4)).padding(.bottom, k.mm(2.4)).padding(.horizontal, k.mm(3.4))
            .frame(width: k.mm(63), height: k.mm(88), alignment: .top)

            if crowned {
                // The gem: the field's ink, faceted. It carries no figure: the year prints in the name's line and the make
                // beside it (no repeats).
                ZStack {
                    Circle()
                        .fill(RadialGradient(colors: [ink.mix(with: .white, by: 0.45), ink, ink.mix(with: .black, by: 0.45)],
                                             center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: k.mm(6)))
                        .printInk(k, mottle: 0.03, tooth: 0.03, seed: 5)
                    Ellipse().fill(.white.opacity(0.45)).frame(width: k.mm(3.4), height: k.mm(1.6))
                        .rotationEffect(.degrees(-30)).offset(x: -k.mm(1.8), y: -k.mm(2.4))
                }
                .overlay(Circle().strokeBorder(metal.sheen, lineWidth: k.mm(0.7)))
                .overlay(CardBevel(shape: Circle(), u: k.u, raised: true, keyline: CardInk.black, depth: 0.3))
                .box(k, 2.6, 2.4, 10, 10)
                .overlay { k.zone("cost", Color.clear).box(k, 2.6, 2.4, 10, 10) }
                .accessibilityHidden(true)

                // Power: the horsepower, outlined the way the school prints a power number; torque beside it when known.
                if let h = p.headline {
                    HStack(alignment: .lastTextBaseline, spacing: k.mm(1.2)) {
                        if let tq = p.face?.torque {
                            k.zone("combo", Text("TQ \(tq)")
                                .font(k.font(1.5, .black, width: .condensed, italic: true))
                                .foregroundStyle(CardInk.black)
                                .padding(.horizontal, k.mm(1.2)).padding(.vertical, k.mm(0.15))
                                .background(SlantShape(lean: k.mm(0.8)).fill(metal.sheen).printMetal(k, w: 12, h: 3)))
                                .accessibilityLabel(Text("Torque \(tq)"))
                        }
                        k.zone("figure", VStack(alignment: .trailing, spacing: -k.mm(0.6)) {
                            Text("HP").font(k.font(1.5, .heavy, width: .expanded)).foregroundStyle(metal.hi)
                            OutlinedText(text: h.value, font: k.font(5.2, .black, width: .condensed, italic: true),
                                         fill: .white, stroke: ink.mix(with: .black, by: 0.6), width: 1.4)
                        })
                        .accessibilityLabel(Text("\(h.label) \(h.value)"))
                    }
                    .box(k, 24, 2.9, 34.4, 9, .trailing)
                }
            }
        }
    }

    /// The phase tab on the art's left edge: the state mark and its clock, read along the tab, on the state palette's
    /// plate (doctrine: state).
    private var phaseTab: some View {
        CardStatePlate(k: k, shape: Rectangle(), size: 1.45, width: .expanded, scaleToFit: true)
            .frame(width: k.mm(22), height: k.mm(3.6))
            .rotationEffect(.degrees(-90))
            .frame(width: k.mm(3.6), height: k.mm(22))
    }

    /// The name banner: a slanted ink plate with a metal edge. The name opens the profile, the make its zone.
    private func nameBanner(_ p: TradingCardPrint, metal: CardMetal, ink: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            k.name(
                Group {
                    if k.identityArtwork?.model != nil {
                        k.modelName(p.name.uppercased(), height: 3.4)
                            .font(k.font(3.4, .black, width: .condensed, italic: true))
                    } else {
                        OutlinedText(text: p.name.uppercased(), font: k.font(3.4, .black, width: .condensed, italic: true),
                                     stroke: CardInk.black, width: 1.2)
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity, alignment: .leading)
            )
            HStack(spacing: k.mm(1)) {
                if let y = p.year { k.name(Text(y)).accessibilityHidden(true) }
                if k.prints("make"), let m = p.make { k.zone("make", Text(m.uppercased()).lineLimit(1).minimumScaleFactor(0.7)) }
            }
            .font(k.font(1.6, .heavy, width: .expanded))
            .foregroundStyle(metal.hi)
        }
        .padding(.horizontal, k.mm(3)).padding(.vertical, k.mm(0.6))
        .frame(maxWidth: .infinity, minHeight: k.mm(8.4), alignment: .leading)
        .background(
            SlantShape(lean: k.mm(2.4)).fill(
                LinearGradient(colors: [ink.mix(with: .black, by: 0.1), ink.mix(with: .black, by: 0.6)],
                               startPoint: .leading, endPoint: .trailing))
                .printInk(k, mottle: 0.05, tooth: 0.05, seed: 3)
                .overlay(SlantShape(lean: k.mm(2.4)).stroke(metal.sheen, lineWidth: k.mm(0.45)))
        )
        .padding(.horizontal, -k.mm(0.4))
    }

    /// The skill panel, sunk: the price on the metal chip, the band's verdict and bar, then the lot's engagement or the
    /// specs (a 2 x 2 grid) and what the listing says.
    private func skillPanel(_ p: TradingCardPrint, metal: CardMetal, ink: Color) -> some View {
        let compact = k.densityStep.compact_analysis
        let e = k.printedEngagement
        let specs = e == nil && k.prints("specs") ? p.cells(p.analysis == nil ? 4 : 2, claims: 2) : []
        let note = k.prints("flavor") ? p.note : nil
        return VStack(alignment: .leading, spacing: k.mm(0.7)) {
            k.price(
                HStack(alignment: .center, spacing: k.mm(1.2)) {
                    // The chip prints the price's own label ("Current bid", "Asking"), never a second copy of it.
                    CardPriceLabel(item: p.item).textCase(.uppercase)
                        .font(k.font(1.4, .black, width: .expanded))
                        .foregroundStyle(CardInk.black)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .padding(.horizontal, k.mm(1.4)).padding(.vertical, k.mm(0.2))
                        .background(SlantShape(lean: k.mm(0.8)).fill(metal.sheen).printMetal(k, w: 14, h: 3))
                    Text(k.amountText).font(k.font(!p.hasAmountNumber ? 2.2 : 3.4, .black, width: .condensed, italic: true))
                        .monospacedDigit().foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                }
            )
            if compact {
                k.compactBar(ink: .white, onLight: false)
            } else {
                k.bandBlock(ink: .white.opacity(0.92), soft: .white.opacity(0.65), onLight: false, size: 1.55)
            }
            if let e {
                k.rule(metal.mid.opacity(0.45), weight: 0.1)
                CardEngagementRow(k: k, e: e, labelInk: metal.hi.opacity(0.85), stroke: metal.mid.opacity(0.55))
                    .frame(height: k.mm(8.8))
            } else if !specs.isEmpty {
                k.rule(metal.mid.opacity(0.45), weight: 0.1)
                // The specs: a 2 x 2 grid, one type size, each its own zone; on an ask the seller and title take the place
                // of drive and transmission (TradingCardPrint.cells).
                Grid(alignment: .leading, horizontalSpacing: k.mm(1.6), verticalSpacing: k.mm(0.3)) {
                    ForEach(0..<((specs.count + 1) / 2), id: \.self) { r in
                        GridRow {
                            ForEach(0..<2, id: \.self) { c in
                                if r * 2 + c < specs.count {
                                    let s = specs[r * 2 + c]
                                    k.zone(CardFace.zone(of: s), stat: s, HStack(alignment: .firstTextBaseline, spacing: k.mm(0.6)) {
                                        Text(s.presentationLabel.uppercased()).font(k.font(1.3, .black, width: .expanded))
                                            .foregroundStyle(metal.hi.opacity(0.85)).lineLimit(1).fixedSize()
                                        Text(s.value).font(k.font(1.55, .semibold, width: .condensed))
                                            .foregroundStyle(.white.opacity(0.9))
                                            .lineLimit(2).minimumScaleFactor(0.85)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading))
                                }
                            }
                        }
                    }
                }
            }
            if let note {
                k.zone("flavor", Text(note).font(k.font(1.5, .regular, italic: true)).foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1).minimumScaleFactor(0.85))
            }
            if k.prints("location"), let loc = p.item.location {
                k.zone("location", Label { Text(loc) } icon: { Image(systemName: "mappin.and.ellipse") }
                    .labelStyle(.titleAndIcon)
                    .font(k.font(1.45, .semibold, width: .condensed)).foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1).minimumScaleFactor(0.85))
            }
        }
        .padding(.horizontal, k.mm(2.2)).padding(.vertical, k.mm(1.3))
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(k.plate(ChamferShape(cut: k.mm(2)), CardInk.night.mix(with: ink, by: 0.12), raised: false,
                            keyline: metal.mid.opacity(0.7)))
        .padding(.horizontal, k.mm(0.6))
    }
}

/// A box whose foot rises to the right by `rise`; `edgeOnly` draws just the foot.
private struct FootSlant: Shape {
    var rise: CGFloat
    var edgeOnly = false
    func path(in r: CGRect) -> Path {
        var p = Path()
        if edgeOnly {
            p.move(to: CGPoint(x: r.minX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - rise))
            return p
        }
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - rise))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

// MARK: Stages (2000 anime CCG main-personality grammar)

/// A style border in the field's ink (the venue's, else the make's) with a metal keyline, the level badge (horsepower),
/// the name bar, the art, and the stage ladder down the right edge: the band of similar sales (or the estimate's range)
/// as a rising scale, its high rung at the top and its low rung at the foot, the median ticked and the price marked
/// where it sits. With no band the ladder holds the first specs. Under the art the lot's engagement, then the parchment
/// panel: the price, the state with its clock, the band's verdict, the specs the ladder did not print and what the
/// listing says. Nothing twice; a zone the card's size does not print (card_density_steps) is not drawn and the art takes
/// its room back.
private struct StagesFrame: View {
    let k: CardKit
    let art: AnyView

    var body: some View {
        let p = k.print
        let ink = k.fieldInk
        let metal = CardMetal.forTier(p.foil)
        let compact = k.densityStep.compact_analysis
        let banded = p.analysis != nil && !compact
        let ladderSpecs = !banded && !compact && k.prints("specs") ? Array(p.stats.prefix(4)) : []
        let e = k.printedEngagement
        let figured = k.prints("figure") && p.headline != nil
        ZStack(alignment: .topLeading) {
            // Border: the field's ink with the era's pattern, a metal keyline, then the night field.
            ink.mix(with: .black, by: 0.2)
                .printField(k, contrast: 0.12, center: CGPoint(x: 31.5, y: 44))
                .printInk(k, mottle: 0.05, tooth: 0.05)
            k.metalBand(Rectangle(), metal, width: 0.8, w: 58.2, h: 83.2).box(k, 2.4, 2.4, 58.2, 83.2)
            CardInk.night.printInk(k, mottle: 0.04, tooth: 0.05, seed: 2).box(k, 3.2, 3.2, 56.6, 81.6)

            VStack(alignment: .leading, spacing: k.mm(0.8)) {
                nameBar(p, ink: ink, figured: figured)
                    .padding(.horizontal, -k.mm(1))
                // The art and the ladder beside it.
                HStack(spacing: k.mm(0.6)) {
                    k.flexWindow(art).layoutPriority(-1)
                    if banded, let a = p.analysis {
                        ladder(a, metal: metal).frame(width: k.mm(10.6))
                    } else if !ladderSpecs.isEmpty {
                        specLadder(ladderSpecs, metal: metal).frame(width: k.mm(10.6))
                    }
                }
                .layoutPriority(-1)
                if let e {
                    CardEngagementRow(k: k, e: e, labelInk: metal.hi.opacity(0.85), stroke: metal.mid.opacity(0.55))
                        .frame(height: k.mm(8.8))
                }
                panel(p, ink: ink, banded: banded, shown: ladderSpecs, engaged: e != nil)
                // The bottom corners: the venue's mark, and the set words with the set mark.
                HStack(spacing: k.mm(0.8)) {
                    k.sourceMark(height: 3.1, on: .dark)
                    Spacer(minLength: k.mm(1))
                    k.built(HStack(spacing: k.mm(0.8)) {
                        if k.prints("set") {
                            k.setText(.trailing)
                        }
                        CardSetMark(k: k, size: 2.5)
                    })
                }
                .font(k.font(1.4, .bold, width: .condensed))
                .foregroundStyle(.white.opacity(0.8))
                .frame(minHeight: k.mm(3))
            }
            .padding(.top, k.mm(3.6)).padding(.bottom, k.mm(3.6)).padding(.horizontal, k.mm(4.2))
            .frame(width: k.mm(63), height: k.mm(88), alignment: .top)

            // The level badge: the horsepower, on a metal hex over the name bar's left end.
            if figured, let h = p.headline {
                k.zone("level", VStack(spacing: -k.mm(0.4)) {
                    Text(h.label).font(k.font(1.35, .black, width: .expanded))
                    Text(h.value).font(k.font(2.6, .black, width: .condensed)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
                .foregroundStyle(CardInk.black)
                .frame(width: k.mm(10), height: k.mm(10))
                .background(HexShape().fill(metal.sheen).printMetal(k, angle: 30, w: 10, h: 10))
                .overlay(HexShape().stroke(CardInk.black.opacity(0.85), lineWidth: max(0.6, k.mm(0.18))))
                .overlay(HexShape().scale(0.86).stroke(.white.opacity(0.5), lineWidth: max(0.5, k.mm(0.1)))))
                .box(k, 1.6, 1.8, 10, 10)
                .accessibilityLabel(Text("\(h.label) \(h.value)"))
            }
        }
    }

    /// The name bar: the name opens the profile, the make's wordmark its zone; the year under the name.
    private func nameBar(_ p: TradingCardPrint, ink: Color, figured: Bool) -> some View {
        HStack(spacing: k.mm(1.2)) {
            k.name(
                VStack(alignment: .leading, spacing: -k.mm(0.2)) {
                    k.modelName(p.name.uppercased(), height: 3.0)
                        .font(k.font(3.0, .heavy, width: .condensed, italic: true))
                        .lineLimit(1).minimumScaleFactor(0.55)
                    if let y = p.year {
                        Text(y).font(k.font(1.4, .bold, width: .expanded)).monospacedDigit().foregroundStyle(.white.opacity(0.72))
                    }
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
            )
            if k.prints("make"), let m = p.make { k.makeMark(m, height: 2.6, maxWidth: 14).foregroundStyle(.white) }
        }
        .padding(.leading, k.mm(figured ? 10 : 2)).padding(.trailing, k.mm(2)).padding(.vertical, k.mm(0.6))
        // With the level in print, clear its lower edge (11.8 mm from the top)
        // before the photo begins at 3.6 mm + bar height + 0.8 mm spacing.
        .frame(maxWidth: .infinity, minHeight: k.mm(figured ? 7.8 : 6.4))
        .background(
            Rectangle().fill(LinearGradient(colors: [ink.mix(with: .black, by: 0.05), ink.mix(with: .black, by: 0.6)],
                                            startPoint: .leading, endPoint: .trailing))
                .printField(k, contrast: 0.1)
                .printInk(k, mottle: 0.04, tooth: 0.05, seed: 3)
                .overlay(CardBevel(shape: Rectangle(), u: k.u, raised: true, keyline: CardInk.black, depth: 0.25))
        )
    }

    /// The stage ladder: the band's range as a rising scale (high at the top, low at the foot), the median ticked and
    /// the price marked where it sits, on the frame's metal. Only the range's own numbers print; the price is the
    /// panel's. It opens the why sheet, as the analysis line does.
    private func ladder(_ a: CardAnalysis, metal: CardMetal) -> some View {
        let label: String
        switch a.basis {
        case .estimate: label = "EST"
        case .band: label = "SALES"
        case .ask: label = "SOLD"
        }
        let accent = k.bandAccent(onLight: false)
        return k.zone("analysis", VStack(spacing: k.mm(0.5)) {
            Text(label).font(k.font(1.2, .black, width: .expanded)).foregroundStyle(metal.hi)
                .lineLimit(1).minimumScaleFactor(0.6)
            rung(ExplorePriceRail.compact(a.high), metal: metal)
            GeometryReader { g in
                let h = g.size.height, w = g.size.width
                let y = { (f: Double) in h * (1 - CGFloat(f)) }
                ZStack(alignment: .top) {
                    // The scale: a hairline up the middle, the band as a bar along it.
                    Rectangle().fill(.white.opacity(0.25)).frame(width: max(0.5, k.mm(0.15)), height: h)
                    Rectangle().fill(accent.opacity(0.75))
                        .frame(width: k.mm(2.2), height: max(2, h * CGFloat(a.bandEnd - a.bandStart)))
                        .offset(y: y(a.bandEnd))
                    if let m = a.midMark {
                        Rectangle().fill(.white.opacity(0.85)).frame(width: k.mm(4), height: max(1, k.mm(0.22)))
                            .offset(y: min(max(0, y(m) - k.mm(0.11)), h - 1))
                    }
                    if let m = a.marker {
                        // The price: a ringed dot and its pointer, where the bid or ask sits on the scale.
                        HStack(spacing: k.mm(0.3)) {
                            Image(systemName: "arrowtriangle.right.fill").font(.system(size: k.mm(1.4)))  // native-first-allow: printed 63x88 card (fixed ink and mm type)
                            Circle().fill(.white).overlay(Circle().strokeBorder(accent, lineWidth: max(0.5, k.mm(0.18))))
                                .frame(width: k.mm(2.2), height: k.mm(2.2))
                        }
                        .foregroundStyle(.white)
                        .offset(x: -k.mm(0.85), y: min(max(0, y(m) - k.mm(1.1)), h - k.mm(2.2)))
                    }
                }
                .frame(width: w, height: h, alignment: .top)
            }
            rung(ExplorePriceRail.compact(a.low), metal: metal)
        }
        .padding(.vertical, k.mm(0.6))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(a.accessibility)))
    }

    private func rung(_ text: String, metal: CardMetal) -> some View {
        Text(text)
            .font(k.font(1.5, .bold, width: .condensed)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.6)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, k.mm(0.6))
            .background(k.plate(Rectangle(), Color.white.opacity(0.08), raised: false, keyline: .white.opacity(0.18)))
    }

    /// No band: the ladder holds the first specs, top to bottom, each its own zone.
    private func specLadder(_ specs: [CardFace.Stat], metal: CardMetal) -> some View {
        VStack(spacing: k.mm(0.5)) {
            ForEach(Array(specs.enumerated()), id: \.offset) { _, s in
                k.zone(CardFace.zone(of: s), stat: s, VStack(spacing: 0) {
                    Text(s.presentationLabel.uppercased()).font(k.font(1.1, .black, width: .expanded))
                        .foregroundStyle(metal.hi.opacity(0.85)).lineLimit(1).minimumScaleFactor(0.6)
                    Text(s.value).font(k.font(1.45, .bold, width: .condensed)).foregroundStyle(.white)
                        .lineLimit(3).minimumScaleFactor(0.6).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, k.mm(0.6)).padding(.horizontal, k.mm(0.3))
                .background(k.plate(Rectangle(), Color.white.opacity(0.06), raised: false, keyline: .white.opacity(0.16))))
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, k.mm(0.6))
        .accessibilityElement(children: .contain)
    }

    /// The text panel, parchment stock, sunk: the price beside the state and its clock, the band's verdict (or, with
    /// no ladder, the analysis line), the specs the ladder did not print, the claims and what the listing says.
    private func panel(_ p: TradingCardPrint, ink: Color, banded: Bool, shown: [CardFace.Stat], engaged: Bool) -> some View {
        let compact = k.densityStep.compact_analysis
        // With the engagement row printing, the panel keeps one row of specs.
        let rest = k.prints("specs") ? Array(p.stats.dropFirst(shown.count).prefix(engaged ? 2 : 4)) : []
        let facts = k.prints("flavor") ? p.facts(besides: shown + rest) : []
        let note = k.prints("flavor") ? p.note : nil
        let location = k.prints("location") ? p.item.location : nil
        return VStack(alignment: .leading, spacing: k.mm(0.7)) {
            // The price and the state plate are two doors, side by side, never one inside the other.
            HStack(alignment: .center, spacing: k.mm(1)) {
                k.price(
                    VStack(alignment: .leading, spacing: 0) {
                        CardPriceLabel(item: p.item).font(k.font(1.6, .bold, width: .condensed)).foregroundStyle(CardInk.black.opacity(0.6))
                            .lineLimit(1)
                        Text(k.amountText).font(k.font(!p.hasAmountNumber ? 2.2 : 3.2, .heavy, width: .condensed))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    }
                )
                Spacer(minLength: 0)
                CardStatePlate(k: k, shape: Rectangle(), size: 1.4, width: .expanded)
            }
            if compact {
                k.compactBar(ink: CardInk.black, onLight: true)
            } else if banded, let v = p.analysis?.verdict {
                k.zone("analysis", Text(v).font(k.font(1.55, .semibold)).foregroundStyle(k.bandAccent(onLight: true))
                    .lineLimit(2).minimumScaleFactor(0.85).fixedSize(horizontal: false, vertical: true))
            } else if !banded {
                if let phrase = p.phrase {
                    Text(phrase).font(k.font(1.55, .medium)).foregroundStyle(CardInk.black.opacity(0.65)).lineLimit(1)
                }
                k.analysis(ink: CardInk.black, soft: CardInk.black.opacity(0.6), band: ink.mix(with: .black, by: 0.2).opacity(0.6))
            }
            if !rest.isEmpty || !facts.isEmpty || note != nil || location != nil {
                k.doubleRule(ink.mix(with: .black, by: 0.4).opacity(0.7))
            }
            if !rest.isEmpty {
                Grid(alignment: .leading, horizontalSpacing: k.mm(2), verticalSpacing: k.mm(0.2)) {
                    ForEach(0..<((rest.count + 1) / 2), id: \.self) { r in
                        GridRow {
                            ForEach(0..<2, id: \.self) { c in
                                if r * 2 + c < rest.count {
                                    let s = rest[r * 2 + c]
                                    k.zone(CardFace.zone(of: s), stat: s, HStack(alignment: .firstTextBaseline, spacing: k.mm(0.6)) {
                                        Text(s.presentationLabel.uppercased()).font(k.font(1.25, .black, width: .expanded))
                                            .foregroundStyle(ink.mix(with: .black, by: 0.35)).lineLimit(1).fixedSize()
                                        Text(s.value).font(k.font(1.55, .semibold, width: .condensed))
                                            .lineLimit(2).minimumScaleFactor(0.85)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading))
                                }
                            }
                        }
                    }
                }
            }
            k.facts(facts, label: ink.mix(with: .black, by: 0.35), value: CardInk.black, labelSize: 1.25)
            if let note {
                k.zone("flavor", Text(note).font(k.font(1.55, .regular, italic: true))
                    .foregroundStyle(CardInk.black.opacity(0.72)).lineLimit(1).minimumScaleFactor(0.85))
            }
            if let location {
                k.zone("location", Label { Text(location) } icon: { Image(systemName: "mappin.and.ellipse") }
                    .labelStyle(.titleAndIcon)
                    .font(k.font(1.45, .semibold, width: .condensed)).foregroundStyle(CardInk.black.opacity(0.68))
                    .lineLimit(1).minimumScaleFactor(0.85))
            }
        }
        .foregroundStyle(CardInk.black)
        .padding(.horizontal, k.mm(1.8)).padding(.vertical, k.mm(1.2))
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(k.plate(Rectangle(), CardInk.parchment, raised: false, keyline: CardInk.black.opacity(0.8)))
    }
}

// MARK: Tech (2014 anime CCG revival grammar)

/// A bevelled metal frame with cut corners around the art, a hex level, the name on a chamfered plate, a two-cell
/// panel for the price and the clock, and the stats as a row of hex cells, all on a night stock screened with the
/// era's pattern.
private struct TechFrame: View {
    let k: CardKit
    let art: AnyView
    /// Where the bevel's inner keyline ends, in mm from the card's edge (the band at 1 to 2.5, the keyline to 2.9).
    static let bevel: CGFloat = 2.9
    /// The name plate's least height in mm; it follows the art.
    static let namePlate: CGFloat = 10.4

    // The zones stack from the foot up in the doctrine's order (card_frame_layers 'tech', run card-zone-doctrine-20261204,
    // gives each zone's height in mm); a zone with nothing to print is not drawn and its height goes back to the art
    // (doctrine: art gives up height to data zones, and takes back what an absent zone leaves).
    var body: some View {
        let p = k.print
        let metal = CardMetal.silver
        let e = k.engagement.flatMap { $0.isEmpty ? nil : $0 }
        let venue = CardVenueInks.ink(for: p.item, in: k.venueInks)
        // The stock takes the venue's ink (card_venue_inks); a monochrome mark keeps the night stock.
        let stock = TradingCardFrame.tech.stock(venue: venue)
        let cells = p.cells(4, claims: 2)
        let hasPower = k.prints("figure") && p.headline?.label == "HP"
        // The hex ends at 11.2 mm. The clock is centred at 6.2 mm and can
        // extend past its nominal box on small cards at the type floor.
        let clockBottom = max(k.mm(9), k.mm(7) + 7)
        let opening = EdgeInsets(top: hasPower ? max(k.mm(11.8), clockBottom) : clockBottom,
                                 leading: k.mm(Self.bevel), bottom: 0, trailing: k.mm(Self.bevel))
        ZStack(alignment: .topLeading) {
            stock
                .printField(k, contrast: -0.06, center: CGPoint(x: 31.5, y: 70))
                .printInk(k, mottle: 0.05, tooth: 0.06)
            VStack(spacing: k.mm(0.8)) {
                // The name can wrap. Give it its actual height before fitting the
                // picture so an extra line never covers part of the vehicle.
                VStack(spacing: 0) {
                    art.environment(\.nukePhotoInset, opening)
                        .frame(width: k.mm(63)).frame(maxHeight: .infinity).clipped()
                    namePlate(p).frame(minHeight: k.mm(Self.namePlate)).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, k.mm(3.4))
                }
                Group {
                    // spec_row (3.6 mm): whole specs while the lower row prints engagement; otherwise where the car is.
                    if k.prints("specs"), e != nil, !cells.isEmpty {
                        specRow(p).frame(height: k.mm(3.6), alignment: .leading).padding(.horizontal, k.mm(1))
                    } else if k.prints("location"), let loc = p.item.location {
                        k.zone("location", Label { Text(loc) } icon: { Image(systemName: "mappin.and.ellipse") }
                            .labelStyle(.titleAndIcon).lineLimit(1).minimumScaleFactor(0.85))
                            .font(k.font(1.4, .semibold, width: .condensed)).foregroundStyle(.white.opacity(0.78))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(height: k.mm(3.6)).padding(.horizontal, k.mm(1))
                    }
                    // market_panel (12 mm with a band, 7.2 mm without); a compact step sizes it to its one line and bar.
                    if k.densityStep.compact_analysis {
                        marketPanel(p).fixedSize(horizontal: false, vertical: true)
                    } else {
                        marketPanel(p).frame(height: k.mm(p.analysis != nil ? 12 : 7.2))
                    }
                    // engagement_row (8.8 mm): the lot's engagement; with none, the specs as cells; with neither, nothing.
                    if k.prints("engagement"), let e {
                        CardEngagementRow(k: k, e: e, labelInk: p.ink.mix(with: .white, by: 0.5), stroke: metal.mid.opacity(0.55))
                            .frame(height: k.mm(8.8))
                    } else if k.prints("specs"), !p.item.qualifiers.isEmpty, cells.isEmpty || p.item.odometerNote != nil {
                        k.qualifierStrip(ink: .white).frame(height: k.mm(6))
                    } else if k.prints("specs"), !cells.isEmpty {
                        specCells(p).frame(height: k.mm(8.8))
                    }
                }
                .padding(.horizontal, k.mm(3.4))
                // Footer: rarity (tier and cited production, always printed, opens the set panel) and the venue's mark.
                HStack(spacing: k.mm(0.8)) {
                    // Below the set's rank the words drop and the rarity mark (it opens the set panel) stays.
                    k.zone("set", HStack(spacing: k.mm(0.8)) {
                        CardSetMark(k: k, size: 2.5)
                        if k.prints("set") {
                            Text(k.setWords)
                                .lineLimit(2).minimumScaleFactor(0.85).monospacedDigit()
                        }
                    })
                    Spacer(minLength: k.mm(1))
                    k.sourceMark(height: 3.1, on: .dark)
                }
                .font(k.font(1.4, .bold, width: .condensed))
                .foregroundStyle(.white.opacity(0.78))
                .frame(minHeight: k.mm(3.2))
                .padding(.horizontal, k.mm(5))
            }
            .padding(.bottom, k.mm(3.6))
            .frame(width: k.mm(63), height: k.mm(88))

            k.metalBand(ChamferShape(cut: k.mm(4)), metal, width: 1.5, w: 61, h: 86, angle: 30)
                .cardFoil(p.foil, sheet: 98, moves: true)
                .allowsHitTesting(false)
                .box(k, 1, 1, 61, 86)
            ChamferShape(cut: k.mm(3.2)).strokeBorder((venue ?? p.ink).mix(with: .white, by: 0.15), lineWidth: k.mm(0.35))
                .allowsHitTesting(false)
                .box(k, 2.55, 2.55, 57.9, 82.9)

            // level (2.6, 2.6): horsepower only; displacement is the engine spec's, the year the name's (doctrine: figure).
            if hasPower, let h = p.headline {
                k.zone("figure", VStack(spacing: -k.mm(0.4)) {
                    Text(h.value).font(k.font(2.6, .black, width: .condensed)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Text(h.label).font(k.font(1.3, .black, width: .expanded))
                }
                .foregroundStyle(.white)
                .frame(width: k.mm(10), height: k.mm(8.6))
                .background(HexShape().fill(RadialGradient(colors: [p.ink.mix(with: .white, by: 0.1), p.ink.mix(with: .black, by: 0.5)],
                                                           center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: k.mm(7)))
                    .printInk(k, mottle: 0.03, tooth: 0.04, seed: 6))
                .overlay(HexShape().stroke(metal.sheen, lineWidth: k.mm(0.55)))
                .overlay(HexShape().stroke(CardInk.black, lineWidth: max(0.5, k.mm(0.12)))))
                .box(k, 2.6, 2.6, 10, 8.6)
                .accessibilityLabel(Text("\(h.label) \(h.value)"))
            }
            // state_plate: the mark and the clock on one plate (doctrine: state); an ask's plate takes the venue's ink.
            statePlate(p, venue: venue)
                .box(k, hasPower ? 13.5 : 3.6, 3.9, 40, 4.6, .leading)
        }
    }

    /// name_plate (10.4 mm): the model line whole, up to three lines, the year under it (doctrine: name).
    private func namePlate(_ p: TradingCardPrint) -> some View {
        HStack(spacing: k.mm(1.2)) {
            k.name(
                VStack(alignment: .leading, spacing: 0) {
                    ViewThatFits(in: .vertical) {
                        nameText(p, size: 2.7, lines: 2)
                        nameText(p, size: 2.3, lines: 2)
                        nameText(p, size: 2.0, lines: 3)
                    }
                    if let y = p.year {
                        Text(y).font(k.font(1.5, .bold, width: .expanded)).monospacedDigit().foregroundStyle(.white.opacity(0.72))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            )
            if k.prints("make"), let m = p.make { k.makeMark(m, height: 3, maxWidth: 15) }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, k.mm(2.2)).padding(.vertical, k.mm(0.8))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            ChamferShape(cut: k.mm(2)).fill(CardInk.night.mix(with: p.ink, by: 0.18).opacity(0.94))
                .printInk(k, mottle: 0.04, tooth: 0.05, seed: 7)
                .overlay(ChamferShape(cut: k.mm(2)).strokeBorder(p.ink.mix(with: .white, by: 0.3), lineWidth: k.mm(0.35)))
                .overlay(CardBevel(shape: ChamferShape(cut: k.mm(2)), u: k.u, raised: true, keyline: CardInk.black, depth: 0.2))
        )
    }

    private func nameText(_ p: TradingCardPrint, size: CGFloat, lines: Int) -> some View {
        k.modelName(p.name.uppercased(), height: size)
            .font(k.font(size, .heavy, width: .condensed))
            .lineLimit(lines)
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
    }

    /// The doctrine's state plate: the mark, then the running clock, on the state palette's plate.
    private func statePlate(_ p: TradingCardPrint, venue: Color?) -> some View {
        TimelineView(ExploreClockSchedule(ends: p.item.endsAt)) { ctx in
            let now = ServerClock.now(ctx.date)
            let row = CardZonePalettes.row("state", CardZonePalettes.stateCase(p.item, now: now), in: k.palettes)
            let fill = CardZonePalettes.color(row?.fill_hex, makeInk: (venue ?? p.ink).mix(with: .black, by: 0.3)) ?? p.ink
            let accent = CardZonePalettes.color(row?.accent_hex, makeInk: .white) ?? .white
            HStack(spacing: k.mm(1)) {
                k.stateMark(uppercased: true)
                    .foregroundStyle(CardZonePalettes.color(row?.ink_hex, makeInk: .white) ?? .white)
                if k.hasClock, p.item.endsAt.map({ $0 > now }) == true, !p.item.liveStatusUnavailable {
                    Rectangle().fill(.white.opacity(0.4)).frame(width: max(0.5, k.mm(0.15)), height: k.mm(2.4))
                    k.clock(CardClockText(item: p.item).foregroundStyle(accent).monospacedDigit())
                }
            }
            .font(k.font(1.5, .black, width: .expanded))
            .lineLimit(1)
            .padding(.horizontal, k.mm(1.6)).padding(.vertical, k.mm(0.5))
            .background(k.plate(ChamferShape(cut: k.mm(0.8)), fill, keyline: CardInk.black))
            .fixedSize()
        }
    }

    /// The doctrine's market panel: label and amount at left, the sentence placing it at right, the bar across the
    /// bottom with the range's three marks under it. No band: the panel says so in the no_band case.
    private func marketPanel(_ p: TradingCardPrint) -> some View {
        let a = p.analysis
        let caseKey = a?.position?.rawValue ?? (a == nil ? "no_band" : "low_half")
        let accent = CardZonePalettes.color(CardZonePalettes.row("band", caseKey, in: k.palettes)?.accent_hex, makeInk: p.ink)
            ?? p.ink.mix(with: .white, by: 0.45)
        if k.densityStep.compact_analysis {
            // Compact step: the label and the amount on one line, the bar under it in the band's accent.
            return AnyView(VStack(alignment: .leading, spacing: k.mm(0.6)) {
                k.price(
                    // The label over the amount when one line cannot hold both whole ("Bid on record · 3 min ago").
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: k.mm(1)) {
                            CardPriceLabel(item: p.item).font(k.font(1.3, .semibold)).foregroundStyle(.white.opacity(0.65))
                            Text(k.amountText).font(k.font(2.4, .heavy, width: .condensed)).monospacedDigit().foregroundStyle(.white)
                        }
                        .fixedSize()
                        VStack(alignment: .leading, spacing: 0) {
                            CardPriceLabel(item: p.item).font(k.font(1.3, .semibold)).foregroundStyle(.white.opacity(0.65))
                            Text(k.amountText).font(k.font(2.4, .heavy, width: .condensed)).monospacedDigit().foregroundStyle(.white)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                )
                if let a {
                    CardAnalysisBar(a: a, u: k.u, ink: .white, band: accent.opacity(0.8))
                        .frame(height: max(k.mm(1.9), 6))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(a.accessibility))
                }
            }
            .padding(.horizontal, k.mm(1.8)).padding(.vertical, k.mm(1))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cell))
        }
        return AnyView(VStack(alignment: .leading, spacing: k.mm(0.6)) {
            HStack(alignment: .top, spacing: k.mm(1.6)) {
                k.price(
                    VStack(alignment: .leading, spacing: 0) {
                        CardPriceLabel(item: p.item).font(k.font(1.3, .semibold)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                        Text(k.amountText).font(k.font(!p.hasAmountNumber ? 2 : 2.9, .heavy, width: .condensed)).monospacedDigit()
                            .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .fixedSize()
                )
                Group {
                    if let a {
                        k.zone("analysis", VStack(alignment: .leading, spacing: 0) {
                            Text(a.verdict ?? a.lead).font(k.font(1.4, .semibold)).foregroundStyle(accent)
                                .lineLimit(2).minimumScaleFactor(0.85).fixedSize(horizontal: false, vertical: true)
                        })
                    } else {
                        k.zone("analysis", Text(p.rail?.phrase ?? "No similar-sales band yet")
                            .font(k.font(1.4, .semibold)).foregroundStyle(.white.opacity(0.6))
                            .lineLimit(2).minimumScaleFactor(0.85))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let a {
                VStack(spacing: k.mm(0.2)) {
                    CardAnalysisBar(a: a, u: k.u, ink: .white, band: accent.opacity(0.8))
                        .frame(height: k.mm(1.9))
                    HStack {
                        Text(ExplorePriceRail.compact(a.low))
                        Spacer(minLength: 0)
                        if let m = a.mid { Text(ExplorePriceRail.compact(m)) }
                        Spacer(minLength: 0)
                        Text(ExplorePriceRail.compact(a.high))
                    }
                    .font(k.font(1.15, .semibold, width: .condensed)).monospacedDigit()
                    .foregroundStyle(.white.opacity(0.6))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(a.accessibility))
            }
        }
        .padding(.horizontal, k.mm(1.8)).padding(.vertical, k.mm(1))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: a == nil ? .leading : .topLeading)
        .background(cell))
    }

    /// Whole specs, as many as fit, then "+n" for the ones in the panel (doctrine: specs, overflow to_panel).
    private func specRow(_ p: TradingCardPrint) -> some View {
        let all = p.cells(8, claims: 2)
        return ViewThatFits(in: .horizontal) {
            ForEach(Array(stride(from: all.count, through: 1, by: -1)), id: \.self) { n in
                HStack(spacing: k.mm(1.4)) {
                    ForEach(Array(all.prefix(n).enumerated()), id: \.offset) { _, s in
                        k.zone("specs", stat: s, HStack(alignment: .firstTextBaseline, spacing: k.mm(0.5)) {
                            Text(s.presentationLabel.uppercased()).font(k.font(1.15, .black, width: .expanded))
                                .foregroundStyle(p.ink.mix(with: .white, by: 0.5))
                            Text(s.value).font(k.font(1.4, .bold, width: .condensed)).foregroundStyle(.white)
                        }
                        .fixedSize())
                    }
                    if n < all.count {
                        k.zone("specs", Text("+\(all.count - n)").font(k.font(1.3, .heavy, width: .condensed))
                            .foregroundStyle(.white.opacity(0.7)).fixedSize())
                    }
                }
                .lineLimit(1)
            }
        }
    }

    /// The specs as four cells, when the lot has no engagement to print.
    private func specCells(_ p: TradingCardPrint) -> some View {
        HStack(spacing: k.mm(0.6)) {
            ForEach(Array(p.cells(4, claims: 2).enumerated()), id: \.offset) { _, s in
                k.zone(CardFace.zone(of: s), stat: s, VStack(spacing: -k.mm(0.2)) {
                    Text(s.presentationLabel.uppercased()).font(k.font(1.15, .black, width: .expanded)).foregroundStyle(p.ink.mix(with: .white, by: 0.5))
                    Text(s.value).font(k.font(1.45, .bold, width: .condensed)).foregroundStyle(.white)
                        .lineLimit(2).minimumScaleFactor(0.85).multilineTextAlignment(.center)
                }
                .padding(.horizontal, k.mm(2))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(HexShape().fill(.white.opacity(0.07)).printInk(k, mottle: 0.0, tooth: 0.08, seed: 8))
                .overlay(HexShape().stroke(CardMetal.silver.mid.opacity(0.55), lineWidth: max(0.6, k.mm(0.15)))))
            }
        }
    }

    /// Rarity's honest absence: the tier the reader gave, without a cited production count.


    private var cell: some View {
        k.plate(ChamferShape(cut: k.mm(1.4)), Color.white.opacity(0.07), raised: false, keyline: .white.opacity(0.28))
    }
}

// MARK: House (the working group's skeleton B)

/// A 2 mm border in the make's ink screened with the era's pattern, coated paper inside an inked keyline, the header
/// strip (year, name, wordmark) over a double rule, a 6:5 photo window, one move (the price and the clock), three
/// counts in sunk cells and the set line with its mark.
private struct HouseFrame: View {
    let k: CardKit
    let art: AnyView

    var body: some View {
        let p = k.print
        ZStack(alignment: .topLeading) {
            // Border ink and the paper inside it.
            p.ink.mix(with: .black, by: 0.1)
                .printField(k, contrast: 0.1, center: CGPoint(x: 31.5, y: 88))
                .printInk(k, mottle: 0.05, tooth: 0.05)
            CardInk.paper.printInk(k, mottle: 0.012, tooth: 0.035, seed: 2)
                .overlay(CardBevel(shape: Rectangle(), u: k.u, raised: false, keyline: CardInk.black.opacity(0.45), depth: 0.25))
                .box(k, 2, 2, 59, 84)
            // The inked keyline a hair inside the paper.
            Rectangle().strokeBorder(p.ink.mix(with: .black, by: 0.2).opacity(0.85), lineWidth: max(0.5, k.mm(0.14)))
                .allowsHitTesting(false)
                .box(k, 2.8, 2.8, 57.4, 82.4)

            k.name(
                PressedType(u: k.u) {
                    HStack(alignment: .firstTextBaseline, spacing: k.mm(1.4)) {
                        if let y = p.year { Text(y).font(k.font(4.2, .heavy)).monospacedDigit() }
                        k.modelName(p.name, height: 3.3).font(k.font(3.3, .semibold)).lineLimit(1).minimumScaleFactor(0.55)
                        Spacer(minLength: 0)
                    }
                }
                .foregroundStyle(CardInk.black)
            )
            .box(k, 3.6, 3.2, k.prints("make") ? 43.8 : 55.8, 6.4, .leading)
            if k.prints("make"), let m = p.make {
                k.makeMark(m, height: 3.2, maxWidth: 12).foregroundStyle(CardInk.black.opacity(0.88))
                    .box(k, 47.4, 4.6, 12, 3.4, .trailing)
            }
            k.doubleRule(p.ink.mix(with: .black, by: 0.25).opacity(0.85)).box(k, 3.6, 9.5, 55.8, 0.6)

            // The lower row prints the specs (doctrine rank 6) or, with none, where the car is (rank 5); a card drawn
            // too small for either (card_density_steps) has no row, and the art window takes its 10.4 mm.
            let cells = k.prints("specs") ? specs(p) : []
            let flavor = cells.isEmpty && k.prints("location") ? p.item.location : nil
            let decals = k.prints("specs") && !p.item.qualifiers.isEmpty && (cells.isEmpty || p.item.odometerNote != nil)
            let dy: CGFloat = cells.isEmpty && flavor == nil && !decals ? 10.4 : 0
            // The analysis line takes the art window's foot when there is one.
            let analysed = p.analysis != nil
            k.window(art, 3.6, 10.6, 55.8, (analysed ? 43.6 : 47.4) + dy)
            if analysed {
                k.analysis(ink: CardInk.black, soft: CardInk.black.opacity(0.6), band: p.ink.mix(with: .black, by: 0.2).opacity(0.6), size: 1.6)
                    .box(k, 3.6, 54.7 + dy, 55.8, 3.9, .leading)
            }

            k.price(
                HStack(alignment: .center, spacing: k.mm(1)) {
                    VStack(alignment: .leading, spacing: 0) {
                        CardPriceLabel(item: p.item).font(k.font(1.9, .semibold)).foregroundStyle(CardInk.black.opacity(0.58)).lineLimit(1)
                        HStack(alignment: .firstTextBaseline, spacing: k.mm(1)) {
                            Text(k.amountText).font(k.font(!p.hasAmountNumber ? 2.4 : 4.0, .bold)).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.6)
                            if !k.densityStep.compact_analysis, let group = p.item.comparableAsks(at: ServerClock.now()) {
                                Text("\(AskPlacement.dollars(group.median)) median\n\(group.count) asks")
                                    .font(k.font(1.85, .semibold)).foregroundStyle(CardInk.black.opacity(0.78))
                                    .lineLimit(2).minimumScaleFactor(0.85)
                                    .alignmentGuide(.firstTextBaseline) { $0[.lastTextBaseline] }
                            } else if !k.densityStep.compact_analysis, let phrase = p.phrase {
                                Text(phrase).font(k.font(1.7)).foregroundStyle(CardInk.black.opacity(0.62))
                                    .lineLimit(1).minimumScaleFactor(0.7)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(CardInk.black)
            )
            .box(k, 3.6, 59 + dy, 36, 9.4, .leading)
            // The corner: the state mark (card_state_marks) over the clock; on an ask, over the claims (seller, title,
            // cylinders), one a line.
            VStack(alignment: .trailing, spacing: k.mm(0.2)) {
                k.stateMark()
                    .font(k.font(1.5, .semibold)).foregroundStyle(CardInk.black.opacity(0.62))
                if k.hasClock {
                    k.clock(
                        HStack(spacing: k.mm(0.8)) {
                            Image(systemName: "clock")
                            CardClockText(item: p.item).monospacedDigit()
                        }
                        .font(k.font(2.0, .semibold))
                        .foregroundStyle(CardInk.clockRed)
                    )
                } else {
                    k.facts(Array(p.facts(besides: cells).prefix(2)), label: CardInk.black.opacity(0.55),
                            value: CardInk.black, labelSize: 1.25, valueSize: 1.6, stacked: true)
                }
            }
            .box(k, 40, 59 + dy, 19.4, 9.4, .trailing)

            k.doubleRule(CardInk.black.opacity(0.3)).box(k, 3.6, 68.8 + dy, 55.8, 0.6)
            if decals {
                VStack(alignment: .leading, spacing: k.mm(0.6)) {
                    k.qualifierStrip(ink: CardInk.black)
                    if k.prints("location"), let location = p.item.location {
                        k.zone("location", Text(location).font(k.font(1.9, .medium)).foregroundStyle(CardInk.black).lineLimit(1))
                    }
                }.box(k, 3.6, 70, 55.8, 9, .leading)
            } else if let flavor {
                k.zone("location", Label { Text(flavor) } icon: { Image(systemName: "mappin.and.ellipse") }
                    .font(k.font(1.8)).foregroundStyle(CardInk.black.opacity(0.68)).lineLimit(2))
                    .box(k, 3.6, 70, 55.8, 9, .leading)
            }
            if !decals && !cells.isEmpty {
                k.specLine(p.stats.isEmpty ? cells : p.stats, label: CardInk.black.opacity(0.65), value: CardInk.black)
                    .box(k, 3.6, 70, 55.8, 9, .leading)
            }

            // The venue's mark (no "Photo" before it: the mark is the source) and the rarity: tier and cited
            // production, never the era's name; below the set's rank only its mark.
            HStack(spacing: k.mm(0.8)) {
                k.sourceMark(height: 4.2, on: .light)
                if p.item.kind == .classified {
                    let now = ServerClock.now()
                    if p.item.postedWord == "posted", let date = p.item.postedAt, date <= now {
                        k.source(Text("Posted " + ExploreAnalytics.ago(date, now: now)).lineLimit(1))
                    } else if let date = p.item.ingestedAt, date <= now {
                        k.source(Text("First seen " + ExploreAnalytics.ago(date, now: now)).lineLimit(1))
                    }
                }
                Spacer(minLength: k.mm(1))
                k.built(HStack(spacing: k.mm(0.6)) {
                    if k.prints("set") {
                        Text(k.setWords)
                            .lineLimit(2).minimumScaleFactor(0.85).multilineTextAlignment(.trailing).monospacedDigit()
                    }
                    CardSetMark(k: k, size: 2.6)
                })
            }
            .font(k.font(1.4, .medium))
            .foregroundStyle(CardInk.black.opacity(0.6))
            .box(k, 3.6, 80.4, 55.8, 4.2, .leading)
        }
    }

    /// Three specs. The photo and seen counts are not printed (Skylar, 2026-12-04: "photos 1 seen 1 is not good data");
    /// the photos are the art, and the seen date is not the car's.
    private func specs(_ p: TradingCardPrint) -> [CardFace.Stat] {
        var out = Array(p.stats.prefix(3))
        if out.isEmpty, let h = p.headline, h.label != "YR" { out.append(.init(label: h.label, value: h.value)) }
        return out
    }
}

// MARK: Arcane (fantasy TCG creature-frame grammar)

/// The border is the field's ink, edge to edge, heavily textured and light at the top; there is no black ring and no
/// second frame inside it. Inside the border, tonal zones (a step of the ink, never a stroked box): the title bar with
/// the year printed as type, the art window with its one hairline edge, the type line (the make, the state as type in
/// its case's colour, the set mark), the parchment rules box (the price, the band's verdict, the lot's engagement as
/// rules text, the specs as rules text, flavour under a rule) and the horsepower/torque tone when both are known. The
/// set line prints on the border. A zone the card's size does not print (card_density_steps) is not drawn, and the art
/// takes its height back.
private struct ArcaneFrame: View {
    let k: CardKit
    let art: AnyView

    var body: some View {
        let p = k.print
        let ink = k.fieldInk
        let bar = ink.mix(with: .white, by: 0.62)
        let band = RoundedRectangle(cornerRadius: k.mm(0.9), style: .continuous)
        ZStack(alignment: .topLeading) {
            // The border: the field's ink, light at the top.
            LinearGradient(colors: [ink.mix(with: .white, by: 0.2), ink, ink.mix(with: .black, by: 0.4)],
                           startPoint: .top, endPoint: .bottom)
                .printField(k, contrast: 0.16, center: CGPoint(x: 31.5, y: 30))
                .printInk(k, mottle: 0.09, tooth: 0.08, seed: 2)
                .box(k, 0, 0, 63, 88)

            VStack(alignment: .leading, spacing: k.mm(0.9)) {
                // The title bar: the name opens the profile; the model year is type at its end.
                HStack(spacing: k.mm(1)) {
                    k.name(
                        k.modelName(p.name, height: 2.9).font(k.font(2.9, .bold, .serif)).lineLimit(1).minimumScaleFactor(0.55)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    )
                    if let y = p.shortYear {
                        k.zone("mana", Text(y).font(k.font(2.4, .bold, .serif)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .accessibilityLabel(Text(p.year ?? y)))
                    }
                }
                .foregroundStyle(CardInk.black)
                .padding(.horizontal, k.mm(1.8)).padding(.vertical, k.mm(0.4))
                .frame(maxWidth: .infinity, minHeight: k.mm(5.6))
                .background(k.tone(band, bar))
                .padding(.horizontal, -k.mm(1.2))

                // The art window: the whole car, in the height the zones leave, with the window's one hairline edge.
                k.flexWindow(art)
                    .layoutPriority(-1)

                // The type line: the make, the state and its clock, the set mark (rarity: it opens the set).
                HStack(spacing: k.mm(1)) {
                    if k.prints("make") {
                        k.zone("type", Text("Vehicle — " + (p.makeName ?? "make not recorded"))
                            .font(k.font(2.0, .bold, .serif)).lineLimit(1).minimumScaleFactor(0.6))
                    }
                    Spacer(minLength: k.mm(0.6))
                    CardStatePlate(k: k, shape: Capsule(), size: 1.55, design: .serif, width: .standard, uppercased: false,
                                   plated: false)
                    k.built(CardSetMark(k: k, size: 3.2))
                }
                .foregroundStyle(CardInk.black)
                .padding(.leading, k.mm(1.8)).padding(.trailing, k.mm(1)).padding(.vertical, k.mm(0.3))
                .frame(maxWidth: .infinity, minHeight: k.mm(5))
                .background(k.tone(band, bar))
                .padding(.horizontal, -k.mm(1.2))

                rulesBox(p, ink: ink)
                    .overlay(alignment: .bottomTrailing) {
                        if k.prints("figure"), !p.item.drivetrainAbsent, let hp = p.face?.horsepower, let tq = p.face?.torque {
                            k.zone("pt", Text("\(hp)/\(tq)")
                                .font(k.font(2.4, .bold, .serif)).monospacedDigit()
                                .foregroundStyle(CardInk.black)
                                .padding(.horizontal, k.mm(1.4)).padding(.vertical, k.mm(0.5))
                                .background(k.tone(RoundedRectangle(cornerRadius: k.mm(0.8), style: .continuous), bar))
                                .offset(x: k.mm(1.2), y: k.mm(2.2))
                                .accessibilityLabel(Text("\(hp) horsepower, \(tq) pound-feet")))
                        }
                    }

                // The set line, on the border: the set words (cohort, number, rarity) and the venue's mark.
                // The words take the room the P/T box leaves (it prints only with horsepower and torque).
                HStack(spacing: k.mm(0.8)) {
                    k.sourceMark(height: 2.6, on: .dark)
                    if k.prints("set") {
                        k.built(k.setText(.leading)).layoutPriority(1)
                    }
                    Spacer(minLength: 0)
                }
                .font(k.font(1.3, .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(minHeight: k.mm(3.2))
                .padding(.trailing, k.prints("figure") && !p.item.drivetrainAbsent && p.face?.horsepower != nil && p.face?.torque != nil ? k.mm(13) : 0)
            }
            .padding(.top, k.mm(3.8)).padding(.bottom, k.mm(3.2)).padding(.horizontal, k.mm(4.2))
            .frame(width: k.mm(63), height: k.mm(88), alignment: .top)
        }
    }

    /// The rules box, parchment: the price, the band's verdict and bar, the lot's engagement and the specs as rules
    /// text, the claims, and the flavour under a rule. A compact step prints the price and the bar alone.
    private func rulesBox(_ p: TradingCardPrint, ink: Color) -> some View {
        let compact = k.densityStep.compact_analysis
        let e = k.printedEngagement
        let specs = k.prints("specs") ? Array(p.stats.prefix(e != nil ? 2 : (p.analysis == nil ? 6 : 4))) : []
        let facts = k.prints("flavor") ? p.facts(besides: specs) : []
        let note = k.prints("flavor") ? p.note : nil
        let location = k.prints("location") ? p.item.location : nil
        let cols = specs.count > 3 ? 2 : 1
        return VStack(alignment: .leading, spacing: k.mm(0.6)) {
            k.price(
                HStack(alignment: .firstTextBaseline, spacing: k.mm(1)) {
                    CardPriceLabel(item: p.item).font(k.font(1.9, .bold, .serif))
                    Text("—")
                    Text(k.amountText).font(k.font(2.1, .bold, .serif)).monospacedDigit()
                    if !compact, p.analysis == nil, let phrase = p.phrase { Text(phrase + ".").font(k.font(1.7, .regular, .serif)) }
                    Spacer(minLength: 0)
                }
                .lineLimit(1).minimumScaleFactor(0.7)
            )
            if compact {
                k.compactBar(ink: CardInk.black, onLight: true)
            } else if p.analysis != nil {
                k.bandBlock(ink: CardInk.black.opacity(0.85), soft: CardInk.black.opacity(0.6), onLight: true, size: 1.65,
                            design: .serif, italic: true, phrase: false)
            }
            // The lot's engagement as rules text: what the room is doing, one line (doctrine: engagement).
            if let e, let words = k.engagementWords(e) {
                k.zone("engagement", Text(words).font(k.font(1.65, .semibold, .serif)).monospacedDigit()
                    .foregroundStyle(CardInk.black.opacity(0.85)).lineLimit(2).minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true))
            }
            if !specs.isEmpty {
                // One spec a line, each its own zone, under its own name; two columns when there are more than three.
                Grid(alignment: .leading, horizontalSpacing: k.mm(2), verticalSpacing: k.mm(0.15)) {
                    ForEach(0..<((specs.count + cols - 1) / cols), id: \.self) { r in
                        GridRow {
                            ForEach(0..<cols, id: \.self) { c in
                                if r * cols + c < specs.count {
                                    let s = specs[r * cols + c]
                                    k.zone(CardFace.zone(of: s), stat: s, HStack(alignment: .firstTextBaseline, spacing: k.mm(0.8)) {
                                        Text(s.presentationLabel).font(k.font(1.65, .semibold, .serif)).lineLimit(1).fixedSize()
                                        Text(s.value).font(k.font(1.65, .regular, .serif)).lineLimit(2).minimumScaleFactor(0.85)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .foregroundStyle(CardInk.black.opacity(0.82))
                                    .frame(maxWidth: .infinity, alignment: .leading))
                                }
                            }
                        }
                    }
                }
            }
            k.facts(facts, label: CardInk.black.opacity(0.82), value: CardInk.black.opacity(0.82),
                    labelSize: 1.65, valueSize: 1.65, serif: true)
            if let location {
                k.zone("location", Label { Text(location) } icon: { Image(systemName: "mappin.and.ellipse") }
                    .labelStyle(.titleAndIcon)
                    .font(k.font(1.6, .regular, .serif)).foregroundStyle(CardInk.black.opacity(0.75))
                    .lineLimit(1).minimumScaleFactor(0.85))
            }
            if let note {
                k.rule(CardInk.black.opacity(0.3), weight: 0.1).padding(.horizontal, k.mm(6))
                k.zone("flavor", Text(note).font(k.font(1.65, .regular, .serif, italic: true)).foregroundStyle(CardInk.black.opacity(0.72))
                    .lineLimit(2).minimumScaleFactor(0.85))
            }
        }
        .foregroundStyle(CardInk.black)
        .padding(.horizontal, k.mm(1.8)).padding(.vertical, k.mm(1.3))
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(k.tone(Rectangle(), CardInk.parchment, seed: 3))
    }
}

// MARK: Graded (a printed trading card held in a grader's slab)

/// The acrylic holder carries the auction strip and record ID. The
/// printed card owns the name, square window and one evidence row.
private struct GradedFrame: View {
    let k: CardKit
    let art: AnyView

    var body: some View {
        VStack(spacing: 0) {
            label.frame(height: k.mm(GradedSlabLayout.labelHeight))
            Color.clear.frame(height: k.mm(GradedSlabLayout.gap))
            well
        }
        .padding(k.mm(GradedSlabLayout.rim))
        .frame(width: k.mm(63), height: k.mm(88))
    }

    // MARK: Layer 2 — the label insert, designed around the grade
    /// The lot, record identifier and a separate explanation of the frame.
    @ViewBuilder private var label: some View {
        if k.printsEveryZone { fullLabel } else { compactLabel }
    }

    /// Under the full step (a browse grid cell) the label keeps its paper, strip and grade box and prints only what
    /// the step ranks in (card_density_steps x card_zone_doctrine): the state and the venue's mark on one line, the
    /// price whole under them, the grade box when analysis prints. The words, the certificate and its barcode are the
    /// full card's. Nothing here can end in an ellipsis: a cut price reads as another number.
    private var compactLabel: some View {
        HStack(spacing: 0) {
            Rectangle().fill(GradedSlab.holo).frame(width: k.mm(1.6))
            VStack(alignment: .leading, spacing: 0) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: k.mm(1)) {
                        k.stateMark(uppercased: true).foregroundStyle(GradedSlab.liveRed).fixedSize()
                        if k.prints("source") { k.sourceMark(height: 3.2, on: .light, uppercased: true).fixedSize() }
                    }
                    k.stateMark(uppercased: true).foregroundStyle(GradedSlab.liveRed).fixedSize()
                }
                k.price(Text(k.amountText).monospacedDigit().fixedSize())
            }
            .font(k.font(1.4, .bold))
            .foregroundStyle(GradedSlab.labelInk)
            .padding(.horizontal, k.mm(1.2))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            if k.prints("analysis") {
                Rectangle().fill(GradedSlab.labelRule).frame(width: 0.5)
                compactGradeBox.frame(width: k.mm(17))
            }
        }
        .background(GradedSlab.labelPaper)
        .clipShape(RoundedRectangle(cornerRadius: k.mm(0.4), style: .continuous))
        .padding(k.mm(0.5))
        .background(GradedSlabWell(radius: k.mm(0.9)))
    }

    /// The grade box with one caption: the grader's name over the grade, or over UNGRADED until a reader gives one.
    private var compactGradeBox: some View {
        k.zone("set", VStack(spacing: 0) {
            Text(verbatim: "NUKE").font(k.font(1.1, .heavy, width: .expanded)).foregroundStyle(GradedSlab.labelMuted)
                .fixedSize()
            if let grade = GradedSlab.gradeText(k.print.grade) {
                Text(grade).font(k.font(4.4, .heavy, width: .condensed)).monospacedDigit().fixedSize()
                    .accessibilityLabel(Text("Nuke grade \(grade)"))
            } else {
                Text(verbatim: "UNGRADED").font(k.font(2.6, .heavy, width: .condensed)).fixedSize()
            }
        }
        .foregroundStyle(GradedSlab.labelInk)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { if k.print.grade == nil { GradedSlab.ungradedHatch } })
    }

    private var fullLabel: some View {
        let cert = GradedSlab.cert(k.print.item.vehicleId)
        return HStack(spacing: 0) {
            Rectangle().fill(GradedSlab.holo).frame(width: k.mm(1.6))
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: k.mm(1.1)) {
                    Text(verbatim: "NUKE").font(k.font(3.3, .black, width: .expanded))
                    Text(verbatim: k.print.showcase?.cabinet.uppercased() ?? "FRAME PREVIEW")
                        .font(k.font(1.4, .heavy, width: .condensed)).tracking(k.mm(0.12))
                        .foregroundStyle(GradedSlab.labelMuted).lineLimit(1).minimumScaleFactor(0.65)
                    Spacer(minLength: 0)
                    k.sourceMark(height: 2.4, on: .light, uppercased: true).font(k.font(1.4, .bold))
                        .lineLimit(1).minimumScaleFactor(0.5)
                }
                Spacer(minLength: 0)
                lotLine
                Spacer(minLength: 0)
                if let cert {
                    k.zone("imprint", HStack(spacing: k.mm(1.2)) {
                        Text("ID \(cert)").font(k.font(1.4, .medium, .monospaced)).tracking(k.mm(0.1)).lineLimit(1)
                        if let bars = GradedSlab.barcode(cert) {
                            Image(uiImage: bars).renderingMode(.template).interpolation(.none).resizable()
                                .frame(maxWidth: k.mm(17)).frame(height: k.mm(2))
                                .accessibilityHidden(true)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("Vehicle record \(cert)")))
                }
            }
            .foregroundStyle(GradedSlab.labelInk)
            .padding(.horizontal, k.mm(1.25)).padding(.vertical, k.mm(0.9))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            Rectangle().fill(GradedSlab.labelRule).frame(width: 0.5)
            gradeBox.frame(width: k.mm(17))
        }
        .background(GradedSlab.labelPaper)
        .clipShape(RoundedRectangle(cornerRadius: k.mm(0.4), style: .continuous))
        .padding(k.mm(0.5))
        .background(GradedSlabWell(radius: k.mm(0.9)))
    }

    /// Keep state beside its clock. A long price has its own area and
    /// keeps the full number when the label has to shrink.
    private var lotLine: some View {
        HStack(spacing: k.mm(0.7)) {
            k.stateMark(uppercased: true).foregroundStyle(GradedSlab.liveRed)
            if k.hasClock {
                k.clock(CardClockText(item: k.print.item).monospacedDigit().foregroundStyle(GradedSlab.liveRed))
            }
            Spacer(minLength: 0)
            k.price(HStack(spacing: k.mm(0.5)) {
                CardPriceLabel(item: k.print.item).foregroundStyle(GradedSlab.labelMuted)
                Text(k.amountText).font(k.font(2.0, .heavy, width: .condensed)).monospacedDigit()
                    .foregroundStyle(GradedSlab.labelInk).layoutPriority(1)
            }.frame(width: k.mm(20.8), alignment: .trailing))
        }
        .font(k.font(1.55, .bold, width: .condensed))
        .lineLimit(1).minimumScaleFactor(0.55)
    }

    /// The grade: the slab's dominant number when Nuke has one; until then a designed UNGRADED state, never a number
    /// made up for the label. The set panel explains the holder separately from price.
    private var gradeBox: some View {
        k.zone("set", VStack(spacing: k.mm(0.3)) {
            Text(verbatim: "NUKE GRADE").font(k.font(1.35, .semibold, width: .condensed)).tracking(k.mm(0.15))
                .foregroundStyle(GradedSlab.labelMuted)
            if let grade = GradedSlab.gradeText(k.print.grade) {
                Text(grade).font(k.font(8.2, .heavy, width: .condensed)).monospacedDigit()
                    .foregroundStyle(GradedSlab.labelInk).lineLimit(1).minimumScaleFactor(0.5)
                    .accessibilityLabel(Text("Nuke grade \(grade)"))
            } else {
                Text(verbatim: "UNGRADED").font(k.font(2.6, .heavy, width: .condensed)).tracking(k.mm(0.12))
                    .foregroundStyle(GradedSlab.labelInk).lineLimit(1).minimumScaleFactor(0.6)
                Text("Why this frame").font(k.font(1.3, .semibold))
                    .foregroundStyle(GradedSlab.labelMuted)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .lineLimit(1).minimumScaleFactor(0.65)
        .background { if k.print.grade == nil { GradedSlab.ungradedHatch } })
    }

    // MARK: Layer 3 — the printed card in the well
    private var well: some View {
        printedCard
            .padding(k.mm(GradedSlabLayout.wellPad))
            .background(GradedSlabWell(radius: k.mm(GradedSlabLayout.wellRadius)))
    }

    /// Three zones on a black face inside a foil border: the name line, the square art window, the stat row.
    private var printedCard: some View {
        let card = RoundedRectangle(cornerRadius: k.mm(GradedSlabLayout.cardRadius), style: .continuous)
        return VStack(spacing: 0) {
            nameLine
            Rectangle().fill(GradedSlab.goldLine).frame(height: 0.5)
            artWindow
            Rectangle().fill(GradedSlab.goldLine).frame(height: 0.5)
            if let activity = k.engagement, k.print.isLive, !k.print.item.liveStatusUnavailable,
               activity.vehicleId == k.print.item.vehicleId, !activity.isEmpty {
                // In the case, participation earns the frame. Print the same
                // four cells as Tech and keep the whole row on one evidence tap.
                k.zone("engagement", HStack(spacing: 0) {
                    ForEach(activity.cells) { cell in
                        VStack(spacing: k.mm(0.2)) {
                            Text(cell.label.uppercased()).font(k.font(1.25, .bold, width: .condensed))
                                .foregroundStyle(GradedSlab.goldInk)
                            Text(cell.value).font(k.font(2.4, .bold)).monospacedDigit().foregroundStyle(.white)
                        }
                        .lineLimit(1).minimumScaleFactor(0.65)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }.frame(height: k.mm(GradedSlabLayout.statsHeight)))
            } else {
                statRow
            }
        }
        .background(GradedSlab.face)
        .clipShape(RoundedRectangle(cornerRadius: k.mm(0.6), style: .continuous))
        .padding(k.mm(GradedSlabLayout.cardBorder))
        .background(GradedSlab.foil)
        .clipShape(card)
        .overlay(card.strokeBorder(Color.black.opacity(0.5), lineWidth: 0.5))
    }

    /// The name, once: the year in gold, then the make and model, on one line.
    private var nameLine: some View {
        let p = k.print
        return HStack(spacing: k.mm(1.1)) {
            if let make = p.make { k.makeMark(make, height: 2.8, maxWidth: 10).foregroundStyle(.white) }
            k.name(HStack(alignment: .firstTextBaseline, spacing: k.mm(1.1)) {
                if let year = p.year {
                    Text(year).font(k.font(3.4, .heavy, width: .condensed)).foregroundStyle(GradedSlab.goldHi)
                }
                k.modelName(p.name, height: 2.7)
                    .font(k.font(2.7, .heavy, width: .condensed)).foregroundStyle(Color.white)
                    .lineLimit(1).minimumScaleFactor(0.65)
                Spacer(minLength: 0)
            })
        }
        .padding(.horizontal, k.mm(1.7))
        .frame(height: k.mm(GradedSlabLayout.nameHeight))
    }

    /// The square window owns its zone. Browse fits the delivered photo inside it.
    private var artWindow: some View {
        k.zone("art", art.environment(\.nukePhotoWholeSubject, true)
            .aspectRatio(GradedSlabLayout.artAspect, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .clipped())
    }

    /// Up to three of the record's specs, each its own cell and zone, never one the name line prints.
    @ViewBuilder private var statRow: some View {
        // Specs print when the step ranks them in; under it the row keeps its height, empty, as a car with no spec does.
        let specs = k.prints("specs") ? GradedSlab.specs(k.print.stats, name: k.print.name, limit: 3) : []
        HStack(spacing: 0) {
            ForEach(Array(specs.enumerated()), id: \.offset) { i, s in
                if i > 0 { Rectangle().fill(GradedSlab.goldLine.opacity(0.45)).frame(width: 0.5) }
                k.zone(CardFace.zone(of: s), stat: s, VStack(alignment: .leading, spacing: k.mm(0.2)) {
                    Text(s.presentationLabel.uppercased()).font(k.font(1.15, .heavy, width: .expanded)).tracking(k.mm(0.18))
                        .foregroundStyle(GradedSlab.goldInk)
                    Text(s.value).font(k.font(1.9, .bold, width: .condensed))
                        .foregroundStyle(Color.white).lineLimit(1).minimumScaleFactor(0.6)
                }
                .padding(.horizontal, k.mm(1.5))
                .frame(maxWidth: .infinity, alignment: .leading))
            }
        }
        .frame(height: k.mm(GradedSlabLayout.statsHeight))
    }
}

// MARK: What the four drawn frames share (the doctrine as Tech and House print it)

/// LIVE and its clock together (doctrine: state): the state mark, then the running clock, on the state palette's plate
/// (card_zone_palettes 'state': live, final day, no reserve, ended, for sale in the venue's ink, status unknown).
private struct CardStatePlate<S: Shape>: View {
    let k: CardKit
    let shape: S
    var size: CGFloat = 1.5
    var design: Font.Design = .default
    var width: Font.Width = .expanded
    var uppercased = true
    var italic = false
    /// Extra room after the clock, for a plate whose right end is cut (the creature's tab).
    var trailingPad: CGFloat = 1.4
    /// Lay out across a fixed plate (the battle's tab) and shrink to fit it, rather than size the plate to the words.
    var scaleToFit = false
    /// False prints the state as type in the case's colour straight on the zone behind it, with no plate.
    var plated = true

    var body: some View {
        let p = k.print
        TimelineView(ExploreClockSchedule(ends: p.item.endsAt)) { ctx in
            let now = ServerClock.now(ctx.date)
            let c = k.stateColors(now: now)
            let ink = plated ? c.ink : c.fill
            let accent = plated ? c.accent : c.fill
            let words = HStack(spacing: k.mm(0.8)) {
                k.stateMark(uppercased: uppercased).foregroundStyle(ink)
                if k.clockRuns(now) {
                    Rectangle().fill(ink.opacity(0.45)).frame(width: max(0.5, k.mm(0.15)), height: k.mm(size * 1.3))
                    k.clock(CardClockText(item: p.item).foregroundStyle(accent).monospacedDigit())
                }
            }
            .font(k.font(size, .black, design, width: width, italic: italic))
            .lineLimit(1)
            .padding(.leading, k.mm(1.4)).padding(.trailing, k.mm(trailingPad)).padding(.vertical, k.mm(0.35))
            if scaleToFit {
                words.minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background { if plated { plate(c.fill) } }
            } else {
                words.fixedSize().background { if plated { plate(c.fill) } }
            }
        }
    }

    private func plate(_ fill: Color) -> some View {
        shape.fill(fill).printInk(k, mottle: 0.02, tooth: 0.05, seed: 6)
    }
}

private extension CardKit {
    /// The venue's ink (card_venue_inks); nil for a monochrome mark.
    var venueInk: Color? { CardVenueInks.ink(for: print.item, in: venueInks) }

    /// The ink a frame's field prints in: the venue's when its mark has one (Craigslist purple), else the make's.
    var fieldInk: Color { venueInk ?? print.ink }

    /// The state palette's case at `now`: the plate's fill (the venue's ink, else the make's, where the row leaves it
    /// to them), the mark's ink and the clock's accent.
    func stateColors(now: Date) -> (fill: Color, ink: Color, accent: Color) {
        let row = CardZonePalettes.row("state", CardZonePalettes.stateCase(print.item, now: now), in: palettes)
        let base = fieldInk.mix(with: .black, by: 0.3)
        return (CardZonePalettes.color(row?.fill_hex, makeInk: base) ?? print.ink,
                CardZonePalettes.color(row?.ink_hex, makeInk: .white) ?? .white,
                CardZonePalettes.color(row?.accent_hex, makeInk: .white) ?? .white)
    }

    /// Whether the lot's clock is running at `now` (an ask has none; a passed end reads Ended on the plate).
    func clockRuns(_ now: Date) -> Bool {
        hasClock && print.item.endsAt.map { $0 > now } == true && !print.item.liveStatusUnavailable
    }

    /// The lot's engagement when it prints at this size and the reader returned something.
    var printedEngagement: CardLotEngagement? {
        guard prints("engagement"), let e = engagement, !e.isEmpty else { return nil }
        return e
    }

    /// The band case's accent (card_zone_palettes 'band'); on a light stock it is darkened to read as ink.
    func bandAccent(onLight: Bool) -> Color {
        let a = print.analysis
        let key = a?.position?.rawValue ?? (a == nil ? "no_band" : "low_half")
        let c = CardZonePalettes.color(CardZonePalettes.row("band", key, in: palettes)?.accent_hex, makeInk: print.ink)
            ?? print.ink.mix(with: .white, by: 0.45)
        return onLight ? c.mix(with: .black, by: 0.5) : c
    }

    /// The band's say on the price (doctrine: price, band palette): the verdict in its case's accent, then the bar with
    /// the range's numbers; the count of sales is the verdict's, so the bar line does not print it again. No verdict (no
    /// bid yet): the analysis line (the count, the bar, the range). No band: the rail's phrase, when `phrase`.
    @ViewBuilder func bandBlock(ink: Color, soft: Color, onLight: Bool, size: CGFloat, design: Font.Design = .default,
                                italic: Bool = false, phrase: Bool = true) -> some View {
        if let a = print.analysis {
            if let v = a.verdict {
                zone("analysis", VStack(alignment: .leading, spacing: mm(0.4)) {
                    Text(design == .serif ? v + "." : v).font(font(size, .semibold, design, italic: italic))
                        .foregroundStyle(bandAccent(onLight: onLight))
                        .lineLimit(2).minimumScaleFactor(0.85).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: mm(1)) {
                        // The estimate's figure is not in its verdict; a band's count of sales is.
                        if a.basis == .estimate {
                            Text(a.lead).font(font(size, .semibold)).foregroundStyle(ink).monospacedDigit().fixedSize()
                        }
                        CardAnalysisBar(a: a, u: u, ink: ink, band: bandAccent(onLight: onLight).opacity(onLight ? 0.55 : 0.8))
                            .frame(minWidth: mm(8), maxWidth: .infinity)
                            .frame(height: mm(size * 1.25))
                        Text(a.range).font(font(size * 0.95)).foregroundStyle(soft).monospacedDigit().fixedSize()
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(a.accessibility)))
            } else {
                analysis(ink: ink, soft: soft, band: bandAccent(onLight: onLight).opacity(onLight ? 0.55 : 0.8), size: size)
            }
        } else if phrase, let words = print.phrase {
            Text(words).font(font(size, .medium)).foregroundStyle(soft).lineLimit(1)
        }
    }

    /// The compact step's analysis: the bar alone, in the band case's accent; nothing without a band.
    @ViewBuilder func compactBar(ink: Color, onLight: Bool) -> some View {
        if let a = print.analysis {
            zone("analysis", CardAnalysisBar(a: a, u: u, ink: ink, band: bandAccent(onLight: onLight).opacity(onLight ? 0.6 : 0.8))
                .frame(height: max(mm(1.9), 6))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(a.accessibility)))
        }
    }

    /// Never present the growing catalogue as a production run.
    var setWords: String {
        let number = print.face.flatMap { $0.vehicleId == print.item.vehicleId ? $0.cardNo : nil }
        return NukeDisplay.joined([number.flatMap { $0 > 0 ? "Catalogue #\($0)" : nil }, print.builtLine]) ?? "Catalogue"
    }

    func setText(_ alignment: TextAlignment) -> some View {
        let short = print.builtLine ?? setWords
        return ViewThatFits(in: .horizontal) {
            Text(setWords).lineLimit(1).fixedSize()
            Text(short).lineLimit(1).fixedSize()
            Text(short).lineLimit(1)
        }
        .multilineTextAlignment(alignment)
        .monospacedDigit()
    }

    /// The engagement as words ("14 bids · 9 bidders · 38 comments · 322 watching"); a count the reader did not see
    /// is left out, never printed as a zero.
    func engagementWords(_ e: CardLotEngagement) -> String? {
        NukeDisplay.joined(e.cells.filter { $0.value != "–" }.map { "\($0.value) \($0.label.lowercased())" })
    }

    /// The art window, flexible: the whole car in the height the zones leave, sunk with shaded edges and a keyline.
    /// The window has one edge, a hairline; a frame that already rings it in metal passes `edge: false`.
    func flexWindow(_ art: AnyView, edge: Bool = true) -> some View {
        art.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
            .overlay { if edge { windowEdge() } }
    }

    func qualifierStrip(ink: Color) -> some View {
        zone("source", HStack(spacing: mm(0.7)) {
            ForEach(print.item.qualifiers) { fact in
                Text(fact.decal)
                    .font(font(2.1, .heavy, width: .condensed, italic: fact.label == "Drive"))
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .padding(.horizontal, mm(0.9)).padding(.vertical, mm(0.5))
                    .foregroundStyle(ink)
                    .overlay(ChamferShape(cut: mm(0.7)).stroke(ink, lineWidth: max(1, mm(0.18))))
                    .accessibilityLabel(Text("\(fact.label), \(fact.value)"))
            }
        }.accessibilityElement(children: .combine))
    }

    /// Whole specs on one line, as many as fit, then "+n" for the rest (doctrine: specs, overflow to the panel).
    func specLine(_ all: [CardFace.Stat], label: Color, value: Color, size: CGFloat = 1.4) -> some View {
        ViewThatFits(in: .horizontal) {
            ForEach(Array(stride(from: all.count, through: 1, by: -1)), id: \.self) { n in
                HStack(spacing: mm(1.4)) {
                    ForEach(Array(all.prefix(n).enumerated()), id: \.offset) { _, s in
                        zone(CardFace.zone(of: s), stat: s, HStack(alignment: .firstTextBaseline, spacing: mm(0.5)) {
                            Text(s.presentationLabel.uppercased()).font(font(size * 0.82, .black, width: .expanded)).foregroundStyle(label)
                            Text(s.value).font(font(size, .bold, width: .condensed)).foregroundStyle(value)
                        }
                        .fixedSize())
                    }
                    if n < all.count {
                        zone("bar", Text("+\(all.count - n)").font(font(size * 0.93, .heavy, width: .condensed))
                            .foregroundStyle(value.opacity(0.7)).fixedSize())
                    }
                }
                .lineLimit(1)
            }
            zone("bar", Text("\(all.count) specs").font(font(size, .bold)).foregroundStyle(value))
        }
    }
}

private extension CardFace {
    /// The kind of car in words: the trim and the body, a short body in capitals ("SUV"), a long one as a name.
    var kindWords: String? {
        let b = body.map { $0.count <= 3 ? $0.uppercased() : $0.capitalized }
        return NukeDisplay.joined([trim, b])
    }
}

// MARK: Gallery

/// Every frame on the same car, side by side: the trimming view.
struct TradingCardGallery: View {
    let print: TradingCardPrint
    let photoURL: URL?
    /// The zone map (card_frame_layers) laid over every card.
    @State private var zoneMap = false
    @State private var shown: TradingCardFrame? = .creature

    var body: some View {
        VStack(spacing: 0) {
        ScrollView(.horizontal) {
            LazyHStack(spacing: NukeSpace.lg) {
                ForEach(TradingCardFrame.allCases) { frame in
                    VStack(spacing: NukeSpace.sm) {
                        TradingCard(frame: frame, print: print) {
                            BrowseCardPhoto(url: photoURL).cardFoil(print.foil, sheet: 0)
                        }
                        .overlay { if zoneMap { CardZoneMapOverlay(frame: frame) } }
                        .frame(width: 300)
                        Text(frame.name).font(.nukeDetail).foregroundStyle(.secondary)
                    }
                    .id(frame)
                }
            }
            .padding(NukeSpace.lg)
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $shown)
        .fixedSize(horizontal: false, vertical: true)
        Toggle("Zone map", isOn: $zoneMap)
            .font(.nukeDetail)
            .padding(.horizontal, NukeSpace.lg)
            .accessibilityIdentifier("card-gallery-zone-map")
        CardZoneList(print: print, layersOf: shown)
        }
        .navigationTitle("Card frames")
    }
}

/// One zone rule (card_frame_zones): the school element, the vehicle fact it prints, its reader and why.
struct CardZoneRule: Decodable, Equatable, Sendable, Identifiable {
    let frame_key: String
    let zone_key: String
    let ord: Int
    let school_element: String
    let conversion: String
    let reader: String
    let reasoning: String
    var id: String { frame_key + "." + zone_key }
}

/// "How this card reads": every zone, what it stands for on the school's card, this car's value in it, the rule and
/// the reader. The rules are rows in card_frame_zones; the values are the ones the card printed.
struct CardZoneList: View {
    let print: TradingCardPrint
    /// The frame whose print layers (card_frame_layers) are listed under the zones.
    var layersOf: TradingCardFrame? = nil
    @State private var rules: [CardZoneRule] = []

    var body: some View {
        List {
            Section {
                ForEach(rules.filter { $0.frame_key == "*" }) { r in
                    VStack(alignment: .leading, spacing: NukeSpace.xs) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(CardZonePresentation.title(r.zone_key)).font(.nukeDetail.weight(.semibold))
                            Spacer()
                            Text(value(r.zone_key) ?? "Not on record").font(.nukeDetail)
                                .foregroundStyle(value(r.zone_key) == nil ? .secondary : .primary)
                                .multilineTextAlignment(.trailing)
                        }
                        Text(r.conversion).font(.nukeDetail).foregroundStyle(.secondary)
                        Text(r.reasoning).font(.nukeDetail).foregroundStyle(.secondary)
                        DisclosureGroup("Technical provenance") {
                            Text(r.reader).font(.caption.monospaced()).textSelection(.enabled)
                        }
                        .font(.footnote)
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("How this card reads")
            }
            if let layersOf {
                Section {
                    CardLayerList(frame: layersOf)
                } header: {
                    Text("\(layersOf.name) frame, layer by layer")
                }
            }
            ForEach(TradingCardFrame.allCases) { frame in
                let rows = rules.filter { $0.frame_key == "\(frame)" }
                if !rows.isEmpty {
                    Section {
                        ForEach(rows) { r in
                            VStack(alignment: .leading, spacing: NukeSpace.xs) {
                                Text(r.school_element).font(.nukeDetail.weight(.semibold))
                                Text(r.conversion).font(.nukeDetail)
                                Text(r.reasoning).font(.nukeDetail).foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    } header: {
                        Text("\(frame.name) frame")
                    }
                }
            }
        }
        .listStyle(.plain)
        .frame(minHeight: 480)
        .task { rules = await CardZoneRules.all() }
    }

    /// The value this car's card printed in a zone, or nil when it printed none.
    private func value(_ zone: String) -> String? { print.zoneValue(zone) }
}

// MARK: Zone panel

/// A tapped zone: which one, and the spec a bar cell printed (nil for a zone that prints one value).
struct CardZoneTap: Equatable, Identifiable {
    let zone: String
    var stat: CardFace.Stat? = nil
    var id: String { zone + "|" + (stat?.label ?? "") }
}

/// A card's visual encoding is explained on demand; its first label names the vehicle information.
enum CardZonePresentation {
    /// This clock belongs to the confirmed sale fold, never to the tap.
    static func salesClock(_ receipt: LedgerRefreshReceipt?, now: Date) -> String {
        guard let receipt, receipt.isConfirmedSaleMeasure, let raw = receipt.refreshed_at,
              let date = ProfileClock.date(raw), date <= now else { return "Sales refresh date unknown" }
        return "Sales refreshed " + date.formatted(date: .abbreviated, time: .shortened)
    }

    static func title(_ zone: String) -> String {
        switch CardZoneKey(rawValue: zone) {
        case .state: return "Listing status"
        case .name, .type: return "Vehicle identity"
        case .figure, .level, .pt: return "Performance"
        case .art: return "Vehicle photos"
        case .source, .credit: return "Listing source"
        case .move: return "Recorded price"
        case .move2: return "Auction timing"
        case .bar, .info, .specs: return "Configuration"
        case .counts: return "Record coverage"
        case .flavor: return "Vehicle context"
        case .location: return "Location"
        case .set: return "Model and production"
        case .seller: return "Seller"
        case .title: return "Title status"
        case .cylinders: return "Engine"
        case .analysis: return "Market comparison"
        case .make: return "Make"
        case .cost, .mana: return "Model year"
        case .combo: return "Torque"
        case .engagement: return "Activity"
        case .imprint: return "Card design"
        case nil: return "Vehicle detail"
        }
    }

    static func source(_ zone: String) -> String {
        switch CardZoneKey(rawValue: zone) {
        case .make: return "Recorded make and market activity"
        case .set: return "Model and production references"
        case .state: return "Recorded listing status"
        case .analysis: return "Comparable market records"
        case .counts, .engagement: return "Activity in this vehicle’s record"
        case .location: return "Recorded listing location"
        default: return "This vehicle’s record"
        }
    }
}

/// card_frame_zones, read once per launch and shared by every card and the gallery's list.
@MainActor
enum CardZoneRules {
    private static var cached: [CardZoneRule]?
    private static var loading: Task<[CardZoneRule], Never>?

    static func all() async -> [CardZoneRule] {
        if let cached { return cached }
        if let loading { return await loading.value }
        let t = Task { () -> [CardZoneRule] in
            (try? await SupabaseService.client.from("card_frame_zones")
                .select("frame_key,zone_key,ord,school_element,conversion,reader,reasoning")
                .is("retired_at", value: nil)
                .order("ord")
                .execute().value) ?? []
        }
        loading = t
        let rows = await t.value
        loading = nil
        if !rows.isEmpty { cached = rows }
        return rows
    }

    /// The frame's own row for a zone, else the row every frame prints.
    nonisolated static func rule(_ zone: String, frame: TradingCardFrame, in rows: [CardZoneRule]) -> CardZoneRule? {
        rows.first { $0.frame_key == frame.rawValue && $0.zone_key == zone }
            ?? rows.first { $0.frame_key == "*" && $0.zone_key == zone }
    }
}

/// Where a zone's value comes from: a column of the vehicle row (cited by get_field_provenance), the seller's listing
/// (vehicle_card_claims, cited on the face itself), or a reader with no single field (the rule's reader names it).
/// The claims line on the feed and board card (NukeVehicleCard `showsClaims`): the seller, the title and the
/// cylinder count from vehicle_card_face, each label beside its value at the price line's size, each opening the
/// same zone panel a trading card opens (value, rule, source, date). A fact the reader does not carry is left out;
/// with none, nothing prints.
struct NukeCardClaims: View {
    let vehicleId: String
    @State private var face: CardFace?
    @State private var tap: CardZoneTap?

    var body: some View {
        let facts = face?.listingFacts() ?? []
        HStack(alignment: .firstTextBaseline, spacing: NukeSpace.md) {
            ForEach(facts, id: \.label) { s in
                Button { tap = CardZoneTap(zone: CardFace.zone(of: s), stat: s) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: NukeSpace.xs) {
                        Text(s.presentationLabel).foregroundStyle(.secondary)
                        Text(s.value).foregroundStyle(.primary)
                    }
                    .lineLimit(1)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Shows where this comes from."))
                .accessibilityIdentifier("card-zone-\(CardFace.zone(of: s))")
            }
        }
        .font(.footnote)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("card-claims")
        .task(id: vehicleId) { face = await CardFaceReads.face(vehicleId) }
        .sheet(item: $tap) { t in
            // Its own stack so the panel's "Inspect field sources" pushes the trace inside this sheet.
            NavigationStack {
                CardZonePanel(tap: t, frame: TradingCardFrame(rawValue: face?.frameKey ?? "") ?? .house, face: face,
                              vehicleId: UUID(uuidString: vehicleId)) { tap = nil }
                    // The panel follows the reader's appearance when presented outside a printed card.
                    .frame(maxHeight: .infinity, alignment: .top)
                    .toolbarVisibility(.hidden, for: .navigationBar)
                    .hostsVehicleFieldPages()
            }
            .presentationDetents([.medium, .large])
        }
    }
}

enum CardZoneSource: Equatable {
    case record(field: String)
    case listing(field: String)
    case reader

    /// The source of one tapped zone on this car's face.
    static func of(_ tap: CardZoneTap, face: CardFace?) -> CardZoneSource {
        if let s = tap.stat, let field = s.field {
            return s.basis == "listing" ? .listing(field: field) : .record(field: field)
        }
        switch tap.zone {
        case "figure", "level":
            switch face?.headlineBasis {
            case let b? where b.hasPrefix("listing."): return .listing(field: String(b.dropFirst("listing.".count)))
            case let b? where b.hasPrefix("vehicles."): return .record(field: String(b.dropFirst("vehicles.".count)))
            default: return .record(field: "year")
            }
        // The state tab prints the card_state_marks row (Live, No reserve, For sale…), not a column of the vehicle:
        // its source is that row's reader, never a body-style or trim provenance.
        case "state": return .reader
        case "cost", "mana": return .record(field: "year")
        case "combo": return .record(field: "torque")
        case "pt": return .record(field: "horsepower")
        case "seller", "title", "cylinders":
            if let f = face?.listingFacts().first(where: { CardFace.zone(of: $0) == tap.zone }), let field = f.field {
                return f.basis == "listing" ? .listing(field: field) : .record(field: field)
            }
            return .reader
        default: return .reader
        }
    }
}

extension TradingCardPrint {
    /// The value this car's card printed in a zone, or nil when it printed none.
    func zoneValue(_ zone: String) -> String? {
        switch zone {
        case "state":
            let mark = CardStateMarks.mark(CardStatePick.key(item, now: ServerClock.now()), in: CardStateMarks.builtIn)
            return NukeDisplay.joined([face?.kindLine, mark?.label ?? phase])
        case "name": return NukeDisplay.joined([year, makeName, name])
        case "figure", "level": return headline.map { "\($0.value) \($0.label)" }
        case "art": return (face?.photos).flatMap { $0 > 0 ? "\($0) photos" : nil }
        case "credit": return "Photo · \(item.source)"
        case "move": return NukeDisplay.joined([amount, phrase])
        case "move2": return item.endsAt != nil ? (isLive ? "Hammer clock" : "Ends clock") : item.location
        case "bar", "info": return stats.isEmpty ? nil : stats.map { "\($0.label) \($0.value)" }.joined(separator: " · ")
        case "counts":
            let c = face?.counts ?? []
            return c.isEmpty ? nil : c.map { "\($0.label) \($0.value)" }.joined(separator: " · ")
        case "seller", "title", "cylinders":
            let f = face?.listingFacts().first { CardFace.zone(of: $0) == zone }
            return f.map { "\($0.label) \($0.value)" }
        case "flavor": return note ?? item.location
        case "location": return item.location
        case "imprint": return CardPrintCredit.installedNotice
        case "set":
            let current = face?.vehicleId == item.vehicleId ? face : nil
            return NukeDisplay.joined([current?.cardNumber.map { "Catalogue " + $0 }, current?.trim]) ?? item.model
        case "cost", "mana": return year
        case "combo": return face?.torque.map { "\($0) lb-ft" }
        case "pt": return face.flatMap { f in f.horsepower.flatMap { hp in f.torque.map { "\(hp) hp / \($0) lb-ft" } } }
        case "type": return "Vehicle — " + (makeName ?? "make not recorded")
        case "make": return makeName
        case "source": return item.source
        case "analysis": return analysis.map { $0.lead + " · " + $0.range }
        default: return nil
        }
    }
}

/// The one panel every zone opens, in place over the card: the value, its rule row (the school element, the
/// conversion and the reasoning), its source with its date, and its grade. Nothing here decides a value: the face
/// printed it, the rule row says why, the source row says where from.
struct CardZonePanel: View {
    let tap: CardZoneTap
    let frame: TradingCardFrame
    let face: CardFace?
    let vehicleId: UUID?
    /// The value the card printed in a zone (TradingCardPrint.zoneValue on a trading card).
    var printed: (String) -> String? = { _ in nil }
    /// The state zone's mark (card_state_marks), printed with its rule.
    var mark: CardStateMark? = nil
    /// A reader zone's own cited source (the set line's production citation), opened from the panel.
    var sourceLink: URL? = nil
    /// Card claims are selected per vehicle, so a retained report may come from another listing.
    var listingURL: URL? = nil
    var identitySubject: VehicleIdentityArtwork.Subject? = nil
    var imprintCredit: CardPrintCredit? = nil
    var printIssue: CardPrintCredit.Issue? = nil
    var showcase: CardShowcase? = nil
    let close: () -> Void

    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var session: SessionStore
    @State private var rule: CardZoneRule?
    @State private var prov: FieldProvenance?
    @State private var provFailed = false
    @State private var loaded = false
    @State private var loadedReadKey: String?
    /// The make zone's reader (get_make_market_stats); nil until read or when the read fails.
    @State private var makeStats: MakeMarketStats?
    @State private var makeModels: [LedgerNode] = []
    @State private var salesReceipt: LedgerRefreshReceipt?
    /// Explore's search, when the panel sits inside Explore: a model row searches the make and model.
    @Environment(\.exploreSearch) private var exploreSearch

    private var source: CardZoneSource { CardZoneSource.of(tap, face: face) }
    private var value: String? { tap.stat?.value ?? printed(tap.zone) }
    private var readKey: String { "\(vehicleId?.uuidString ?? "card")|\(tap.id)|\(session.viewerId ?? "visitor")" }
    private var currentSource: Bool { loadedReadKey == readKey && session.viewerId == SupabaseService.currentUserId }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center) {
                Text(tap.stat?.label ?? CardZonePresentation.title(tap.zone))
                    .font(.footnote.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 8)
                Button(action: close) {
                    Image(systemName: "xmark").font(.footnote.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Close"))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if tap.zone == "engagement" {
                        Text("Recorded auction activity for this vehicle").font(.footnote.weight(.semibold))
                    }
                    if frame == .graded, tap.zone == "set" {
                        Text("Why this frame").font(.headline)
                        Text(showcase?.explanation ?? "This is a frame preview.")
                        Text("Ungraded. The holder does not certify identity, originality or condition.")
                            .foregroundStyle(.secondary)
                    }
                    if currentSource, prov?.withheld == true {
                        Text("Restricted evidence").font(.title2.weight(.semibold))
                    } else if tap.zone == "make", let value {
                        if let identitySubject {
                            VehicleIdentityArtworkReader(subject: identitySubject) { artwork in
                                VStack(alignment: .leading, spacing: 8) {
                                    MakeIdentityView(make: value, year: identitySubject.year, height: 30, maxWidth: 230,
                                                     artwork: artwork.make, allowsBundledFallback: artwork.allowsBundledMake)
                                        .font(.title2.weight(.semibold))
                                    if let url = artwork.make?.sourceURL {
                                        Link("Artwork source", destination: url).font(.footnote).frame(minHeight: 44)
                                    }
                                }
                            }
                        } else {
                            MakeIdentityView(make: value, height: 30, maxWidth: 230)
                                .font(.title2.weight(.semibold))
                        }
                    } else {
                        Text(value ?? "Not on record")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(value == nil ? .secondary : .primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    details
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nukeSurface(radius: 20)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("card-zone-panel")
        .task(id: readKey) { await load() }
        .onChange(of: session.viewerId) { _, _ in
            prov = nil
            loadedReadKey = nil
            close()
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let m = mark {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Mark").font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                    Label(m.label, systemImage: m.symbol).font(.footnote.weight(.semibold))
                }
                .accessibilityElement(children: .combine)
                DisclosureGroup("About this status") {
                    Text(m.rule).font(.footnote).fixedSize(horizontal: false, vertical: true)
                    Text(m.reasoning).font(.footnote).foregroundStyle(.secondary)
                }
                .font(.footnote)
                Divider()
            }
            if tap.zone == "imprint" {
                CardImprintDetails(credit: imprintCredit, issue: printIssue)
            } else if currentSource {
                sourceBlock
            } else {
                ProgressView("Reading source…").controlSize(.small)
            }
            if tap.zone == "make" || tap.zone == "set" {
                EmptyView()
            } else if let r = rule {
                DisclosureGroup("How this is shown") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(r.conversion).font(.footnote)
                        Text(r.reasoning).font(.footnote).foregroundStyle(.secondary)
                        DisclosureGroup("Technical provenance") {
                            Text(r.reader).font(.caption.monospaced()).textSelection(.enabled)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .font(.footnote)
            } else if loaded {
                Text("The display explanation is unavailable.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var sourceBlock: some View {
        switch source {
        case .listing:
            let f = face
            VStack(alignment: .leading, spacing: 4) {
                grade("Seller's claim", score: f?.claimTrust, scoreLabel: "Source trust")
                if let claimKey = AuctionLocationClock.sourceKey(f?.claimURL),
                   let cardKey = AuctionLocationClock.sourceKey(listingURL?.absoluteString), claimKey == cardKey {
                    Text("Reported in this listing.").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Retained listing report · match to this listing unconfirmed")
                        .font(.footnote.weight(.semibold))
                    Text("This report does not establish the current seller or condition.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                line("Source", NukeDisplay.joined([ExploreCardDrill.host(WebLink.url(f?.claimURL)),
                                                   f?.claimAt.flatMap(Self.day)]) ?? "The listing")
                if let link = WebLink.url(f?.claimURL) {
                    Button { openURL(link) } label: {
                        Label("Open the listing", systemImage: "arrow.up.right.square").font(.footnote.weight(.semibold))
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                }
            }
        case .record(let field):
            VStack(alignment: .leading, spacing: 4) {
                if let p = prov, p.withheld == true {
                    line("Source", FieldProvenance.withheldWords(p.withheld_reason))
                } else if let o = prov?.observations.first(where: { $0.value != nil && $0.value == value }) {
                    grade(Self.gradeWords(o), score: o.trust ?? o.confidence,
                          scoreLabel: o.trust == nil ? "Reported confidence" : "Source trust")
                    Text("A recorded report with this value.").font(.caption).foregroundStyle(.secondary)
                    line("Source", NukeDisplay.joined([EvidenceWords.source(label: nil, slug: o.source_slug, kind: o.kind,
                                                                          url: WebLink.url(o.source_url)),
                                                       o.observed_at.flatMap(Self.day)]) ?? "Recorded observation")
                    if let link = WebLink.url(o.source_url) {
                        Button { openURL(link) } label: {
                            Label("Open the source", systemImage: "arrow.up.right.square").font(.footnote.weight(.semibold))
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.plain)
                    }
                } else if let e = prov?.evidence.first(where: { $0.value != nil && $0.value == value }) {
                    grade(e.verified == true ? "Accepted source" : "Recorded evidence",
                          score: e.confidence, scoreLabel: "Reported confidence")
                    line("Source", NukeDisplay.joined([EvidenceWords.source(label: e.source, kind: e.source_type), e.at.flatMap(Self.day)]) ?? "Field evidence")
                } else if let inline = prov?.inline_source {
                    line("Source recorded on this field", EvidenceWords.provenanceSource(inline))
                } else if provFailed {
                    line("Source", "Could not read the source just now.")
                } else if loaded {
                    line("Source", "No matching source is attached to this displayed value.")
                } else {
                    ProgressView().controlSize(.small)
                }
                if let prov, prov.withheld != true, let vehicleId {
                    // The full trace is a pushed page (or the vehicle's data pane), never a sheet over the card.
                    VehicleFieldButton(route: VehicleFieldRoute(
                        vehicleId: vehicleId.uuidString.lowercased(),
                        kind: .provenance(SpecDrill(label: tap.stat?.label ?? CardZonePresentation.title(tap.zone),
                                                    value: value ?? "Not on record", field: field)))) {
                        Label("Inspect field sources", systemImage: "doc.text.magnifyingglass")
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .disabled(!currentSource)
                }
            }
        case .reader:
            VStack(alignment: .leading, spacing: 4) {
                if tap.zone == "set", let vehicleId {
                    if let face, face.vehicleId == vehicleId, let n = face.cardNo, let total = face.cardTotal, n > 0, total >= n {
                        Text("Nuke recorded this car as #\(n) of \(total) in its make and model catalogue. The total grows as cars are added.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    CardProductionEvidencePanel(vehicle: vehicleId).id(vehicleId)
                } else if tap.zone == "make" {
                    if !makeModels.isEmpty {
                        modelSales
                    } else if let stats = makeStats, stats.line != nil || !stats.models().isEmpty {
                        makeMarket(stats)
                    } else {
                        Text("No market figures available for this make.").font(.footnote)
                    }
                } else {
                    line("Source", CardZonePresentation.source(tap.zone))
                    if let link = sourceLink {
                        Button { openURL(link) } label: {
                            Label("Open the source", systemImage: "arrow.up.right.square").font(.footnote.weight(.semibold))
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.plain)
                    }
                }

            }
        }
    }

    private func line(_ label: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(text).font(.footnote).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func grade(_ words: String, score: Double?, scoreLabel: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            line("Evidence", words)
            if let score {
                DisclosureGroup("Recorded source rating") {
                    Text("\(scoreLabel): \(score.formatted())")
                        .font(.footnote).monospacedDigit()
                    Text("A score recorded by the source reader; it does not establish this claim as fact.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .font(.footnote)
            }
        }
    }

    /// What kind of witness an observation is, in plain words.
    static func gradeWords(_ o: FieldProvenance.Observation) -> String {
        switch o.kind {
        case "listing"?: return "Seller's claim"
        case "specification"?: return "Specification reading"
        case "condition"?: return "Condition reading"
        default: return "Recorded observation"
        }
    }

    /// "Dec 2, 2026" from an ISO timestamp; nil when it does not parse.
    static func day(_ iso: String) -> String? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let d = f.date(from: iso) ?? {
            f.formatOptions = [.withInternetDateTime]
            return f.date(from: iso)
        }() ?? {
            // Postgres timestamptz as PostgREST prints it: "2026-12-02T23:06:56.992+00:00" parses above; a space form
            // ("2026-12-02 23:06:56+00") is cut to its date.
            let day = DateFormatter()
            day.locale = Locale(identifier: "en_US_POSIX")
            day.dateFormat = "yyyy-MM-dd"
            return day.date(from: String(iso.prefix(10)))
        }()
        return d?.formatted(date: .abbreviated, time: .omitted)
    }

    private var modelSales: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Recorded sales · all years").font(.headline)
            Text(CardZonePresentation.salesClock(salesReceipt, now: ServerClock.now()))
                .font(.caption).foregroundStyle(.secondary)
                .accessibilityIdentifier("card-sales-clock")
            Text("Model · sales · median price").font(.caption).foregroundStyle(.secondary)
            ForEach(makeModels, id: \.name) { model in
                let row = HStack {
                    Text(model.name).font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(model.count.formatted())
                    if let median = model.median_price, median > 0 {
                        Text(AskPlacement.dollars(median)).fontWeight(.semibold)
                    }
                }.monospacedDigit().frame(minHeight: 44).contentShape(Rectangle())
                if let exploreSearch, let make = printed("make") {
                    Button { close(); exploreSearch("\(make) \(model.name)") } label: { row }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("card-make-model")
                        .accessibilityHint("Search this model in Explore")
                } else { row }
                Divider()
            }
        }
    }

    /// The make's market from its reader: listings and share sold, then its most-listed models, each a search for the
    /// make and model in Explore when the panel sits there (otherwise plain rows).
    @ViewBuilder private func makeMarket(_ stats: MakeMarketStats) -> some View {
        if let market = stats.line { line("Market", market) }
        let make = printed("make") ?? ""
        ForEach(stats.models(), id: \.model) { m in
            let row = HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(m.model).font(.footnote.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 8)
                Text("\(m.count.formatted()) listed").font(.footnote).monospacedDigit().foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)
            if let exploreSearch, !make.isEmpty {
                Button { close(); exploreSearch("\(make) \(m.model)") } label: { row.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("\(m.model), \(m.count) listed"))
                    .accessibilityHint(Text("Searches \(make) \(m.model) in Explore."))
                    .accessibilityIdentifier("card-make-model")
            } else {
                row.accessibilityElement(children: .combine)
            }
        }
    }

    private func load() async {
        let requested = readKey
        let account = session.viewerId
        loadedReadKey = nil
        loaded = false
        prov = nil
        provFailed = false
        makeStats = nil
        makeModels = []
        salesReceipt = nil
        let rules = await CardZoneRules.all()
        guard !Task.isCancelled, requested == readKey, account == SupabaseService.currentUserId else { return }
        rule = CardZoneRules.rule(tap.zone, frame: frame, in: rules)
        if tap.zone == "make", let make = printed("make"), !make.isEmpty {
            async let receipt = LedgerMap.refreshReceipt()
            let models = (try? await LedgerMap.models(make: make)) ?? []
            let clock = await receipt
            guard !Task.isCancelled, requested == readKey, account == SupabaseService.currentUserId else { return }
            salesReceipt = clock
            let subject = identitySubject?.model?.lowercased() ?? ""
            let matches = models.filter { $0.count > 0 && !$0.name.isEmpty }
            let current = matches.first { $0.name.lowercased() == subject }
            makeModels = Array(([current].compactMap { $0 } + matches.filter { $0.name != current?.name }).prefix(5))
            if makeModels.isEmpty {
                let stats: MakeMarketStats? = try? await SupabaseService.client
                    .rpc("get_make_market_stats", params: ["p_make": make])
                    .execute().value
                guard !Task.isCancelled, requested == readKey, account == SupabaseService.currentUserId else { return }
                makeStats = stats
            }
        }
        if case .record(let field) = source, let vid = vehicleId {
            do {
                let provenance: FieldProvenance = try await SupabaseService.client
                    .rpc("get_field_provenance",
                         params: ["p_vehicle_id": vid.uuidString.lowercased(), "p_field": field])
                    .execute().value
                guard !Task.isCancelled, requested == readKey, account == SupabaseService.currentUserId else { return }
                prov = provenance
            } catch {
                guard !Task.isCancelled, requested == readKey, account == SupabaseService.currentUserId else { return }
                provFailed = true
            }
        }
        loadedReadKey = requested
        loaded = true
    }
}
