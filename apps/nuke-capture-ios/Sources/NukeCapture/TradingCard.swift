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
    private var cache: [String: (row: Row?, at: Date)] = [:]
    private var waiting: [String: [CheckedContinuation<Row?, Never>]] = [:]
    private var flushing = false

    init(rpc: String, key: @escaping (Row) -> UUID) {
        self.rpc = rpc
        self.key = key
    }

    func row(_ vehicleId: String?) async -> Row? {
        guard let vehicleId, let uuid = UUID(uuidString: vehicleId) else { return nil }
        let id = uuid.uuidString.lowercased()
        if let hit = cache[id], hit.at.timeIntervalSinceNow > -3600 { return hit.row }
        return await withCheckedContinuation { k in
            waiting[id, default: []].append(k)
            guard !flushing else { return }
            flushing = true
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(40))
                await self.flush()
            }
        }
    }

    /// Reads ids before their cards ask (the feed's next page), in the same batched RPC; never waits and never
    /// re-reads an id that is cached or already in flight.
    func prefetch(_ vehicleIds: [String]) {
        var added = false
        for raw in vehicleIds {
            guard let uuid = UUID(uuidString: raw) else { continue }
            let id = uuid.uuidString.lowercased()
            if let hit = cache[id], hit.at.timeIntervalSinceNow > -3600 { continue }
            if waiting[id] != nil { continue }
            waiting[id] = []
            added = true
        }
        guard added, !flushing else { return }
        flushing = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(40))
            await self.flush()
        }
    }

    private func flush() async {
        let batch = waiting
        waiting = [:]
        flushing = false
        let ids = Array(batch.keys)
        var found: [String: Row] = [:]
        var read = Set<String>()
        for start in stride(from: 0, to: ids.count, by: 200) {
            let chunk = Array(ids[start..<min(start + 200, ids.count)])
            do {
                let rows: [Row] = try await SupabaseService.client
                    .rpc(rpc, params: ["p_vehicle_ids": chunk])
                    .execute().value
                for r in rows { found[key(r).uuidString.lowercased()] = r }
                read.formUnion(chunk)
            } catch { continue }
        }
        if cache.count > 2000 { cache.removeAll() }
        for (id, ks) in batch {
            let r = found[id]
            if read.contains(id) { cache[id] = (r, .now) }
            for k in ks { k.resume(returning: r) }
        }
    }
}

@MainActor
enum CardFaceReads {
    private static let reader = VehicleBatchRead<CardFace>(rpc: "vehicle_card_face") { $0.vehicleId }
    static func face(_ vehicleId: String?) async -> CardFace? { await reader.row(vehicleId) }
    static func face(_ vehicleId: UUID?) async -> CardFace? { await reader.row(vehicleId?.uuidString) }
    /// The feed calls this with its next page's ids so those faces and foils are cached before the cards scroll in:
    /// one vehicle_card_face read and one vehicle_card_foil read for the page.
    static func prefetch(_ vehicleIds: [UUID]) {
        reader.prefetch(vehicleIds.map(\.uuidString))
        CardFoilReads.prefetch(vehicleIds)
    }
}

// MARK: Frames

enum TradingCardFrame: String, CaseIterable, Identifiable {
    case creature, battle, stages, tech, house, arcane

    var id: String { rawValue }

    /// The frame's stock, which a fitted photo sits on (card_zone_palettes 'cell' / 'stock'): the light frames print
    /// on paper, the others on night stock, and the Tech frame's night takes the venue's ink (card_venue_inks).
    func stock(venue: Color?) -> Color {
        switch self {
        case .creature, .house: return CardInk.paper
        case .tech: return venue.map { CardInk.night.mix(with: $0, by: 0.3) } ?? CardInk.night
        case .battle, .stages, .arcane: return CardInk.night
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
        }
    }
}

/// Which card the feed draws: the rule's frame, one frame pinned for every car, or the 4:3 card it replaced.
enum TradingCardChoice {
    static let key = "nuke.card.frame"
    static let rule = "rule"
    static let classic = "classic"

    /// nil draws the classic card. Until the face is read the house frame holds the card's shape.
    static func frame(pinned: String, face: CardFace?) -> TradingCardFrame? {
        let pin = ProcessInfo.processInfo.environment["NUKE_DEBUG_CARD_FRAME"] ?? pinned
        if pin == classic { return nil }
        if let f = TradingCardFrame(rawValue: pin) { return f }
        return face?.frameKey.flatMap(TradingCardFrame.init(rawValue:)) ?? .house
    }
}

// MARK: What every frame prints

/// The facts of one card, the same in every frame.
struct TradingCardPrint {
    let item: ExploreFeedItem
    let face: CardFace?
    let foil: CardFoilRecipe?
    let rail: ExplorePriceRail?
    /// The lot's finish estimate (live_finish_estimates, model 32), passed only while the feed's board is fresh.
    var estimate: FinishEstimate? = nil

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
        guard let v = face?.headlineValue, let l = face?.headlineLabel, l == "HP" else { return nil }
        return (v, l)
    }

    var stats: [CardFace.Stat] { face?.stats ?? [] }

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
        let engineText = face.headlineBasis == "listing.cylinders" ? "\(face.cylinders ?? 0) cyl" : engine
        return face.listingFacts(engineShown: engineText).filter { f in
            !printed.contains { $0.field == f.field } && !Self.placeholder(f.value)
        }
    }

    /// A listing's empty field written as a word ("unspecified", "unknown", "N/A") is not a claim: it prints nothing.
    nonisolated static func placeholder(_ value: String) -> Bool {
        ["unspecified", "unknown", "n/a", "na", "none", "not specified", "-", "–", ""]
            .contains(value.trimmingCharacters(in: .whitespaces).lowercased())
    }

    var amount: String? {
        guard let a = item.amount else { return nil }
        if a <= 0 { return isLive ? "No bids yet" : nil }
        return LiveBoardView.bidNumber(a)
    }
    /// The amount is a number (not "No bids yet" or missing): drawn large.
    var hasAmountNumber: Bool { (item.amount ?? 0) > 0 }
    /// The rail's phrase, unless the analysis line prints the range (one statement of it on the face).
    var phrase: String? { item.liveStatusUnavailable || analysis != nil ? nil : rail?.phrase }
    /// What the listing says. "No reserve" is the state mark's word on an open lot, so it is not printed again here.
    /// The listing's own claims line, less every part a spec already prints ("20,474 mi" beside MILES 20,474). The
    /// date the row was seen is not printed: it is the crawler's clock, not the car's (Skylar, 2026-12-04).
    var note: String? {
        guard !(isLive && item.noReserve), let facts = item.facts else { return nil }
        let digits = { (t: String) in t.filter(\.isNumber) }
        let printed = stats.map { digits($0.value) }.filter { $0.count >= 2 }
        let parts = facts.components(separatedBy: " · ").filter { part in
            let d = digits(part)
            return d.count < 2 || !printed.contains(d)
        }
        return NukeDisplay.joined(parts)
    }
    /// The analysis line (CardAnalysis), or nil when no reader gives one.
    var analysis: CardAnalysis? { CardAnalysis.make(item: item, estimate: estimate) }
    var isLive: Bool { item.kind == .live }
    var phase: String { isLive ? "Live" : "For sale" }

    var ink: Color { Color(hex: foil?.ink) ?? Color(red: 0.75, green: 0.78, blue: 0.8) }  // native-first-allow: printed 63x88 card (fixed ink and mm type)
    var inkName: String? { foil?.inkName }

    var tierSymbol: String? {
        switch foil?.tier {
        case "common": return "circle.fill"
        case "uncommon": return "diamond.fill"
        case "rare": return "star.fill"
        case "ultra": return "star.circle.fill"
        case "grail": return "sparkles"
        case "one_off": return "1.circle.fill"
        default: return nil
        }
    }

    /// "Wave · Refractor": the foil's set and parallel.
    var setLine: String? {
        guard let foil else { return nil }
        return foil.parallelKey == "base" ? foil.setName : foil.setName + " · " + foil.parallelName
    }

    /// "Rare · 1,200 built", when the production is cited.
    var builtLine: String? {
        guard let foil, let built = foil.builtText else { return nil }
        return foil.tierLabel + " · " + built
    }

    var productionURL: URL? { foil?.productionUrl.flatMap(URL.init(string:)) }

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

    var body: some View {
        Color.clear
            .aspectRatio(63.0 / 88.0, contentMode: .fit)
            .overlay {
                GeometryReader { g in
                    let u = g.size.width / 63
                    let kit = CardKit(u: u, print: print, onOpen: onOpen, onPrice: onPrice, onDrill: onDrill,
                                      openURL: { openURL($0) },
                                      onZone: { tap in withAnimation(ExploreGlassMotion.curve) { openZone = tap } },
                                      frame: frame, onWhy: onWhy, marks: marks, engagement: engagement,
                                      palettes: palettes, venueInks: venueInks, density: density, cohort: cohort)
                    // The art slot: every photo in it follows the art zone's doctrine (fit: whole, on the stock).
                    let slot = AnyView(art().cardArt(artFit, stock: frame.stock(venue: CardVenueInks.ink(for: print.item, in: venueInks))))
                    ZStack(alignment: .topLeading) {
                        switch frame {
                        case .creature: CreatureFrame(k: kit, art: slot)
                        case .battle: BattleFrame(k: kit, art: slot)
                        case .stages: StagesFrame(k: kit, art: slot)
                        case .tech: TechFrame(k: kit, art: slot)
                        case .house: HouseFrame(k: kit, art: slot)
                        case .arcane: ArcaneFrame(k: kit, art: slot)
                        }
                    }
                    .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
                    // The top print layer: varnish and the die-cut edge (CardPrintKit), under the zone panel.
                    .overlay { CardVarnish(u: u, dark: !(frame == .creature || frame == .house)) }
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
                                                  z == "state" ? NukeDisplay.joined([print.face?.kindLine, mark?.label]) : print.zoneValue(z)
                                              }, mark: mark,
                                              sourceLink: tap.zone == "set" ? print.productionURL : nil) {
                                    withAnimation(ExploreGlassMotion.curve) { openZone = nil }
                                }
                                .frame(maxHeight: g.size.height * 0.62)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                            }
                            .transition(.opacity)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 3.2 * u, style: .continuous))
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
                    zone(CardFace.zone(of: s), stat: s, HStack(alignment: .firstTextBaseline, spacing: mm(0.6)) {
                        // The frame's own spec type: caps and expanded, or (arcane) its serif rules text.
                        Text(serif ? s.label : s.label.uppercased())
                            .font(serif ? font(labelSize, .semibold, .serif) : font(labelSize, .black, width: .expanded))
                            .foregroundStyle(label)
                        Text(s.value)
                            .font(serif ? font(valueSize, .regular, .serif) : font(valueSize, .semibold, width: .condensed))
                            .foregroundStyle(value)
                    }
                    .lineLimit(1).minimumScaleFactor(0.9))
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

/// A metal border, a field in the make's ink screened with the era's pattern, the stage tab, name and HP across the
/// top, an inset art window in a metal frame, the spec strip, two move rows, a three-cell stat band, a flavour box
/// and the credit and set line. The border is a metal ink, never a publisher's colour.
private struct CreatureFrame: View {
    let k: CardKit
    let art: AnyView

    var body: some View {
        let p = k.print
        let metal = CardMetal.forTier(p.foil)
        let field = RoundedRectangle(cornerRadius: k.mm(1.6), style: .continuous)
        ZStack(alignment: .topLeading) {
            // Board and border: brushed metal ink to the die-cut.
            Rectangle().fill(metal.sheen)
                .printMetal(k, angle: 90, w: 63, h: 88)
            // The field: the make's ink, light to deep, screened with the era's pattern.
            field
                .fill(LinearGradient(colors: [p.ink.mix(with: .white, by: 0.74), p.ink.mix(with: .white, by: 0.5),
                                              p.ink.mix(with: .white, by: 0.38)],
                                     startPoint: .top, endPoint: .bottom))
                .printField(k, contrast: 0.075, center: CGPoint(x: 31.5, y: 26))
                .printInk(k)
                .overlay(CardBevel(shape: field, u: k.u, raised: false,
                                   keyline: p.ink.mix(with: .black, by: 0.55).opacity(0.7), depth: 0.35))
                .box(k, 2.6, 2.6, 57.8, 82.8)

            // Stage tab (Z1): the state mark (card_state_marks), then the kind of car from its trim and body.
            k.stateMark(trailing: p.face?.kindLine)
                .font(k.font(1.5, .heavy, italic: true))
                .foregroundStyle(CardInk.black.opacity(0.8))
                .minimumScaleFactor(0.7)
                .padding(.leading, k.mm(1.2)).padding(.trailing, k.mm(2.2))
                .frame(maxHeight: .infinity)
                .background(k.plate(Rectangle(), metal.hi.mix(with: p.ink, by: 0.12)))
                .clipShape(TabShape(cut: k.mm(1.6)))
                .box(k, 4.4, 3.3, 32, 2.5, .leading)
            k.name(
                PressedType(u: k.u) {
                    Text(p.name)
                        .font(k.font(3.5, .heavy, .rounded))
                        .lineLimit(1).minimumScaleFactor(0.55)
                }
                .foregroundStyle(CardInk.black)
            )
            .box(k, 5, 5.6, 33.5, 4.6, .leading)
            if let h = p.headline {
                k.zone("figure", HStack(alignment: .firstTextBaseline, spacing: k.mm(0.5)) {
                    Text(h.label).font(k.font(1.7, .heavy))
                    Text(h.value).font(k.font(3.8, .heavy, .rounded)).monospacedDigit()
                }
                .foregroundStyle(CardInk.clockRed)
                .lineLimit(1).minimumScaleFactor(0.6))
                .box(k, 37.8, 5.0, 15.4, 5.2, .trailing)
                .accessibilityLabel(Text("\(h.label) \(h.value)"))
            }
            // The type badge: the make's ink, its initial, raised; it opens the make.
            k.zone("make", ZStack {
                Circle().fill(RadialGradient(colors: [p.ink.mix(with: .white, by: 0.25), p.ink.mix(with: .black, by: 0.3)],
                                             center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: k.mm(3)))
                    .printInk(k, mottle: 0.02, tooth: 0.03, seed: 4)
                Text(String((p.make ?? "?").prefix(1))).font(k.font(2.2, .black, .rounded)).foregroundStyle(.white)
            }
            .overlay(CardBevel(shape: Circle(), u: k.u, raised: true, keyline: CardInk.black.opacity(0.7), depth: 0.3))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(p.makeName ?? "Make")))
            .box(k, 54, 5.1, 5, 5)

            // The art window in its metal frame.
            k.windowFrame(metal, 6.2, 11.2, 50.6, 30.2, band: 0.85)
            k.window(art, 6.2, 11.2, 50.6, 30.2)

            // The spec strip: a metal plate under the window.
            k.zone("info", Text(specStrip(p))
                .font(k.font(1.55, .semibold, italic: true))
                .foregroundStyle(CardInk.black.opacity(0.82))
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, k.mm(2.4))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    SlantShape(lean: k.mm(1.2)).fill(metal.sheen).printMetal(k, w: 43, h: 3)
                        .overlay(SlantShape(lean: k.mm(1.2)).stroke(metal.lo.mix(with: .black, by: 0.4), lineWidth: max(0.5, k.mm(0.12))))
                ))
                .box(k, 10, 42.5, 43, 3.1)

            // Move one: the price, with its evidence as the cost, and the analysis line under it.
            HStack(alignment: .center, spacing: k.mm(1.2)) {
                let evidence = moveOneEvidence(p)
                if !evidence.isEmpty { k.zone("move", panel: true, costDots(evidence)) }
                VStack(alignment: .leading, spacing: k.mm(0.4)) {
                    k.price(
                        HStack(alignment: .center, spacing: k.mm(1.2)) {
                            VStack(alignment: .leading, spacing: 0) {
                                CardPriceLabel(item: p.item).font(k.font(2.6, .heavy)).lineLimit(1).minimumScaleFactor(0.7)
                                if let phrase = p.phrase {
                                    Text(phrase).font(k.font(1.6, .medium)).foregroundStyle(CardInk.black.opacity(0.7)).lineLimit(1)
                                }
                            }
                            Spacer(minLength: k.mm(1))
                            Text(k.amountText).font(k.font(!p.hasAmountNumber ? 2.1 : 3.3, .heavy, .rounded)).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.6)
                        }
                    )
                    k.analysis(ink: CardInk.black, soft: CardInk.black.opacity(0.62),
                               band: p.ink.mix(with: .black, by: 0.2).opacity(0.6), size: 1.5)
                }
            }
            .foregroundStyle(CardInk.black)
            .box(k, 5.6, 46.6, 51.8, 8.6, .leading)
            k.rule(CardInk.black.opacity(0.28)).box(k, 6.4, 55.6, 50.2, 0.2)

            // Move two: the venue's mark, then the clock, else where the car is.
            HStack(spacing: k.mm(1.2)) {
                k.sourceMark(height: 3.4).font(k.font(2.6, .heavy)).minimumScaleFactor(0.7)
                if k.hasClock {
                    k.clock(
                        HStack(spacing: k.mm(1.2)) {
                            Text(p.isLive ? "Hammer" : "Ends").font(k.font(2.6, .heavy))
                            Spacer(minLength: k.mm(1))
                            CardClockText(item: p.item).font(k.font(2.7, .heavy, .rounded)).monospacedDigit()
                                .foregroundStyle(CardInk.clockRed)
                        }
                    )
                } else {
                    Spacer(minLength: k.mm(1))
                    k.zone("move2", Text(p.item.location ?? p.phase).font(k.font(1.8, .semibold)).lineLimit(1)
                        .minimumScaleFactor(0.7))
                }
            }
            .foregroundStyle(CardInk.black)
            .box(k, 5.6, 56.0, 51.8, 7.6, .leading)

            // The stat band: three cells on a metal strip, each only when the row carries it.
            let bar = barStats(p)
            ZStack {
                k.plate(Rectangle(), metal.hi.mix(with: p.ink, by: 0.1), keyline: metal.lo.mix(with: .black, by: 0.3))
                HStack(spacing: 0) {
                    ForEach(Array(bar.enumerated()), id: \.offset) { i, s in
                        if i > 0 { Rectangle().fill(CardInk.black.opacity(0.22)).frame(width: max(0.5, k.mm(0.12))).padding(.vertical, k.mm(0.8)) }
                        k.zone(CardFace.zone(of: s), stat: s, VStack(spacing: 0) {
                            Text(s.label.lowercased()).font(k.font(1.1, .heavy))
                                .foregroundStyle(CardInk.black.opacity(0.55))
                            Text(s.value).font(k.font(1.35, .bold)).lineLimit(2).minimumScaleFactor(0.75).multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .foregroundStyle(CardInk.black)
                        }
                        .padding(.horizontal, k.mm(0.6))
                        .frame(maxWidth: .infinity, maxHeight: .infinity))
                    }
                }
            }
            .box(k, 5.6, 64.2, 51.8, 7.2)

            // Flavour: what the listing says, in a sunk parchment box.
            // The claims line (seller, title, cylinders the bar did not print) over the flavour, in the sunk box.
            let facts = p.facts(besides: bar)
            VStack(alignment: .leading, spacing: k.mm(0.3)) {
                k.facts(facts, label: CardInk.black.opacity(0.55), value: CardInk.black, labelSize: 1.25)
                k.zone("flavor", Text(p.note ?? p.item.location ?? "\(p.phase) on \(p.item.source).")
                    .font(k.font(1.6, .regular, .serif, italic: true))
                    .foregroundStyle(CardInk.black.opacity(0.8))
                    .lineLimit(facts.isEmpty ? 3 : 1).minimumScaleFactor(0.8))
            }
                .padding(.horizontal, k.mm(1.6))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(k.plate(Rectangle(), CardInk.parchment.mix(with: p.ink, by: 0.06), raised: false,
                                    keyline: p.ink.mix(with: .black, by: 0.45).opacity(0.75)))
                .box(k, 6, 72.2, 51, 7.8)

            // Footer: the photo credit, the set line, the number and the set mark.
            HStack(spacing: k.mm(0.8)) {
                k.source(Text("Photo · \(p.item.source)").lineLimit(1))
                Spacer(minLength: k.mm(1))
                k.built(
                    HStack(spacing: k.mm(0.7)) {
                        Text(NukeDisplay.joined([p.face?.cardNumber, p.builtLine]) ?? p.setLine ?? p.phase)
                            .lineLimit(1).minimumScaleFactor(0.7).monospacedDigit()
                        CardSetMark(k: k, size: 2.7)
                    }
                )
            }
            .font(k.font(1.4, .bold))
            .foregroundStyle(CardInk.black.opacity(0.7))
            .box(k, 6, 81.2, 51, 3.2, .leading)
        }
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

    private func specStrip(_ p: TradingCardPrint) -> String {
        var parts: [String] = []
        if let y = p.year, !p.headlineIsYear, let m = p.makeName { parts.append("\(y) \(m)") }
        else if let m = p.makeName { parts.append(m) }
        if let body = p.stat("Body") { parts.append(body) }
        if let w = p.stat("Weight") { parts.append(w) } else if let e = p.stat("Engine") { parts.append(e) }
        return parts.isEmpty ? p.name : parts.joined(separator: ". ") + "."
    }

    private func barStats(_ p: TradingCardPrint) -> [CardFace.Stat] {
        let shown = p.stats.filter { ["Engine", "Trans", "Drive", "Miles", "Title", "Color", "Cond"].contains($0.label) }
        if !shown.isEmpty { return Array(shown.prefix(3)) }
        // No specs on the row: the bar prints how much of the car Nuke has seen (Photos · Seen · VIN).
        return Array((p.face?.counts ?? []).prefix(3))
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

/// A night-ink frame screened with the era's pattern and a speed burst, a foiled metal band with cut corners, a cost
/// gem, the power number, a slanted art window, a phase tab on the left edge, the name on a heavy slanted banner, and
/// a sunk skill panel for the price, the clock and the specs.
private struct BattleFrame: View {
    let k: CardKit
    let art: AnyView

    var body: some View {
        let p = k.print
        let metal = CardMetal.tinted(p.ink)
        ZStack(alignment: .topLeading) {
            // Board: night ink with the era's pattern reversed out, and the burst printed in the make's ink.
            CardInk.night
                .printField(k, contrast: -0.07, center: CGPoint(x: 31.5, y: 34))
                .printInk(k, mottle: 0.05, tooth: 0.06)
            BurstShape().fill(p.ink.opacity(0.2)).printInk(k, mottle: 0.08, tooth: 0.04, seed: 2).box(k, 0, 0, 63, 88)
            // The metal band, foiled, bevelled on both edges.
            k.metalBand(ChamferShape(cut: k.mm(5)), metal, width: 1.8, w: 61.4, h: 86.4, angle: 45)
                .cardFoil(p.foil, sheet: 97, moves: true)
                .box(k, 0.8, 0.8, 61.4, 86.4)

            // The art, its foot cut on a slant, sunk under the band. The photo is laid into the square part of the
            // window, above the slant's rise, so a fitted photo keeps its lower corner.
            art
                .environment(\.nukePhotoInset, EdgeInsets(top: 0, leading: 0, bottom: k.mm(4.5), trailing: 0))
                .frame(width: k.mm(56.2), height: k.mm(45))
                .overlay(CardWindowShade(u: k.u))
                .clipShape(FootSlant(rise: k.mm(4.5)))
                .overlay(FootSlant(rise: k.mm(4.5), edgeOnly: true)
                    .stroke(metal.hi, lineWidth: k.mm(0.7)).allowsHitTesting(false))
                .overlay(FootSlant(rise: k.mm(4.5)).stroke(CardInk.black, lineWidth: max(0.6, k.mm(0.15))).allowsHitTesting(false))
                .offset(x: k.mm(3.4), y: k.mm(11))

            // Cost gem: the model year (or the make's initial when the year is the headline).
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [p.ink.mix(with: .white, by: 0.45), p.ink, p.ink.mix(with: .black, by: 0.45)],
                                         center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: k.mm(6)))
                    .printInk(k, mottle: 0.03, tooth: 0.03, seed: 5)
                // The gem's facet glint.
                Ellipse().fill(.white.opacity(0.45)).frame(width: k.mm(3.4), height: k.mm(1.6))
                    .rotationEffect(.degrees(-30)).offset(x: -k.mm(1.8), y: -k.mm(2.4))
                // The gem carries no figure: the year prints in the name line and the make beside it (no repeats).
            }
            .overlay(Circle().strokeBorder(metal.sheen, lineWidth: k.mm(0.7)))
            .overlay(CardBevel(shape: Circle(), u: k.u, raised: true, keyline: CardInk.black, depth: 0.3))
            .box(k, 2.6, 2.4, 10, 10)
            .overlay { k.zone("cost", Color.clear).box(k, 2.6, 2.4, 10, 10) }
            .accessibilityHidden(true)

            // Power: the headline, labelled with what it is.
            if let h = p.headline {
                k.zone("figure", VStack(alignment: .trailing, spacing: -k.mm(0.6)) {
                    Text(h.label == "YR" ? "YEAR" : h.label == "L" ? "LITRES" : h.label == "CYL" ? "CYLINDERS" : h.label == "CI" ? "CUBIC IN" : "POWER")
                        .font(k.font(1.5, .heavy, width: .expanded)).foregroundStyle(metal.hi)
                    OutlinedText(text: h.value, font: k.font(5.2, .black, width: .condensed, italic: true),
                                 fill: .white, stroke: p.ink.mix(with: .black, by: 0.6), width: 1.4)
                })
                .box(k, 32, 2.2, 28, 9, .trailing)
                .accessibilityLabel(Text("\(h.label) \(h.value)"))
            }
            // Combo power: torque, only when both are on the row.
            if p.headline?.label == "HP", let tq = p.face?.torque {
                k.zone("combo", Text("TORQUE \(tq)")
                    .font(k.font(1.5, .black, width: .condensed, italic: true))
                    .foregroundStyle(CardInk.black)
                    .padding(.horizontal, k.mm(1.2)).padding(.vertical, k.mm(0.15))
                    .background(SlantShape(lean: k.mm(0.8)).fill(metal.sheen).printMetal(k, w: 21, h: 3)))
                    .box(k, 38, 11.2, 21.4, 3, .trailing)
                    .accessibilityLabel(Text("Torque \(tq)"))
            }

            // The phase tab on the left edge: the state mark (card_state_marks).
            // The longest mark ("STATUS UNKNOWN") is wider than the 20 mm plate: it is laid out across the plate's length
            // and scales down to fit, never past the plate's ends.
            k.stateMark(uppercased: true)
                .font(k.font(1.5, .black, width: .expanded))
                .foregroundStyle(CardInk.black)
                .minimumScaleFactor(0.5)
                .frame(width: k.mm(19), height: k.mm(3.4))
                .rotationEffect(.degrees(-90))
                .frame(width: k.mm(3.4), height: k.mm(20))
                .background(Rectangle().fill(metal.sheen).printMetal(k, angle: 90, w: 3.4, h: 20))
                .overlay(CardBevel(shape: Rectangle(), u: k.u, raised: true, keyline: CardInk.black, depth: 0.2)
                    .allowsHitTesting(false))
                .box(k, 0.6, 28, 3.4, 20)

            // The name banner: a slanted ink plate with a metal edge. The name opens the profile, the make its zone.
            VStack(alignment: .leading, spacing: 0) {
                k.name(
                    OutlinedText(text: p.name.uppercased(), font: k.font(3.4, .black, width: .condensed, italic: true),
                                 stroke: CardInk.black, width: 1.2)
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                )
                HStack(spacing: k.mm(1)) {
                    if let y = p.year, !p.headlineIsYear { k.name(Text(y)).accessibilityHidden(true) }
                    if let m = p.make { k.zone("make", Text(m.uppercased())) }
                }
                .font(k.font(1.6, .heavy, width: .expanded))
                .foregroundStyle(metal.hi)
            }
            .padding(.horizontal, k.mm(3))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(
                SlantShape(lean: k.mm(2.4)).fill(
                    LinearGradient(colors: [p.ink.mix(with: .black, by: 0.1), p.ink.mix(with: .black, by: 0.6)],
                                   startPoint: .leading, endPoint: .trailing))
                    .printInk(k, mottle: 0.05, tooth: 0.05, seed: 3)
                    .overlay(SlantShape(lean: k.mm(2.4)).stroke(metal.sheen, lineWidth: k.mm(0.45)))
            )
            .box(k, 3, 55.5, 57, 8.4)

            // The skill panel: a sunk plate.
            VStack(alignment: .leading, spacing: k.mm(0.7)) {
                HStack(spacing: k.mm(1)) {
                    k.price(HStack(spacing: k.mm(1)) {
                        Text(p.isLive ? "BID" : "ASK")
                            .font(k.font(1.5, .black, width: .expanded))
                            .foregroundStyle(CardInk.black)
                            .padding(.horizontal, k.mm(1.4)).padding(.vertical, k.mm(0.2))
                            .background(SlantShape(lean: k.mm(0.8)).fill(metal.sheen).printMetal(k, w: 8, h: 3))
                        CardPriceLabel(item: p.item).font(k.font(1.7, .semibold)).foregroundStyle(.white.opacity(0.78))
                            .lineLimit(1)
                    })
                    Spacer(minLength: 0)
                    if k.hasClock {
                        k.clock(
                            HStack(spacing: k.mm(0.6)) {
                                Image(systemName: "clock.fill")
                                CardClockText(item: p.item).monospacedDigit()
                            }
                            .font(k.font(1.9, .heavy, width: .condensed))
                            .foregroundStyle(CardInk.clockRedLight)
                        )
                    }
                }
                k.price(
                    HStack(alignment: .firstTextBaseline, spacing: k.mm(1.2)) {
                        Text(k.amountText).font(k.font(!p.hasAmountNumber ? 2.2 : 3.4, .black, width: .condensed, italic: true))
                            .monospacedDigit().foregroundStyle(.white)
                        if let phrase = p.phrase {
                            Text(phrase).font(k.font(1.65, .medium)).foregroundStyle(.white.opacity(0.72)).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                )
                k.analysis(ink: .white.opacity(0.92), soft: .white.opacity(0.65), band: p.ink.mix(with: .white, by: 0.45))
                k.rule(metal.mid.opacity(0.45), weight: 0.1)
                // The specs: a 2 x 2 grid, one type size, each its own zone; on an ask the seller and title take the place
                // of drive and transmission (TradingCardPrint.cells).
                // With the analysis line the plate holds one spec row (17.6 mm: bid, amount, analysis, specs).
                let specs = p.cells(p.analysis == nil ? 4 : 2, claims: 2)
                if specs.isEmpty {
                    if let note = p.note ?? p.item.location {
                        k.zone("flavor", Text(note).font(k.font(1.65)).foregroundStyle(.white.opacity(0.75)).lineLimit(2))
                    }
                } else {
                    Grid(alignment: .leading, horizontalSpacing: k.mm(1.6), verticalSpacing: k.mm(0.3)) {
                        ForEach(0..<((specs.count + 1) / 2), id: \.self) { r in
                            GridRow {
                                ForEach(0..<2, id: \.self) { c in
                                    if r * 2 + c < specs.count {
                                        let s = specs[r * 2 + c]
                                        k.zone(CardFace.zone(of: s), stat: s, HStack(alignment: .firstTextBaseline, spacing: k.mm(0.6)) {
                                            Text(s.label.uppercased()).font(k.font(1.3, .black, width: .expanded))
                                                .foregroundStyle(metal.hi.opacity(0.85))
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
                    if let note = p.note, p.analysis == nil {
                        k.zone("flavor", Text(note).font(k.font(1.5, .regular, italic: true)).foregroundStyle(.white.opacity(0.65))
                            .lineLimit(1))
                    }
                }
            }
            .padding(.horizontal, k.mm(2.2)).padding(.vertical, k.mm(1.3))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(k.plate(ChamferShape(cut: k.mm(2)), CardInk.night.mix(with: p.ink, by: 0.12), raised: false,
                                keyline: metal.mid.opacity(0.7)))
            .box(k, 4, 64.6, 55, 17.6)

            // Footer: the set mark, number or production, and the venue's mark.
            HStack(spacing: k.mm(0.8)) {
                k.built(HStack(spacing: k.mm(0.8)) {
                    CardSetMark(k: k, size: 2.6)
                    Text(NukeDisplay.joined([p.face?.cardNumber, p.builtLine]) ?? p.setLine ?? p.phase).lineLimit(1)
                        .monospacedDigit()
                })
                Spacer(minLength: k.mm(1))
                k.sourceMark(height: 2.6, uppercased: true)
            }
            .font(k.font(1.45, .bold, width: .expanded))
            .foregroundStyle(metal.hi.opacity(0.85))
            .box(k, 5, 82.8, 53, 3.2, .leading)
        }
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

/// A style border in the make's ink with a metal keyline, the level badge, the name bar, the art, and a stage ladder
/// down the right edge: the price range's real rungs (estimate or similar sales, high to low) with the price marked
/// between them, or the first specs when there is no range. The text panel prints the price, the clock, the specs the
/// ladder did not, and what the listing says: nothing twice.
private struct StagesFrame: View {
    let k: CardKit
    let art: AnyView

    var body: some View {
        let p = k.print
        let metal = CardMetal.forTier(p.foil)
        let ladderSpecs = ladderSpecCount(p)
        ZStack(alignment: .topLeading) {
            // Border: the make's ink with the era's pattern, a metal keyline, then the night field.
            p.ink.mix(with: .black, by: 0.2)
                .printField(k, contrast: 0.12, center: CGPoint(x: 31.5, y: 44))
                .printInk(k, mottle: 0.05, tooth: 0.05)
            k.metalBand(Rectangle(), metal, width: 0.8, w: 58.2, h: 83.2).box(k, 2.4, 2.4, 58.2, 83.2)
            CardInk.night.printInk(k, mottle: 0.04, tooth: 0.05, seed: 2).box(k, 3.2, 3.2, 56.6, 81.6)

            // The name bar: the name opens the profile, the make's wordmark its zone.
            HStack(spacing: k.mm(1.2)) {
                k.name(
                    Text(p.name.uppercased())
                        .font(k.font(3.0, .heavy, width: .condensed, italic: true))
                        .foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                )
                if let m = p.make { k.makeMark(m, height: 2.6, maxWidth: 14).foregroundStyle(.white) }
            }
            .padding(.leading, k.mm(11)).padding(.trailing, k.mm(2))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                Rectangle().fill(LinearGradient(colors: [p.ink.mix(with: .black, by: 0.05), p.ink.mix(with: .black, by: 0.6)],
                                                startPoint: .leading, endPoint: .trailing))
                    .printField(k, contrast: 0.1)
                    .printInk(k, mottle: 0.04, tooth: 0.05, seed: 3)
                    .overlay(CardBevel(shape: Rectangle(), u: k.u, raised: true, keyline: CardInk.black, depth: 0.25))
            )
            .box(k, 3.2, 3.6, 56.6, 6.4)

            // The level badge: the headline, on a metal hex.
            if let h = p.headline {
                k.zone("level", VStack(spacing: -k.mm(0.4)) {
                    Text(h.label).font(k.font(1.35, .black, width: .expanded))
                    Text(h.value).font(k.font(2.6, .black, width: .condensed)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.5)
                }
                .foregroundStyle(CardInk.black)
                .frame(width: k.mm(10), height: k.mm(10))
                .background(HexShape().fill(metal.sheen).printMetal(k, angle: 30, w: 10, h: 10))
                .overlay(HexShape().stroke(CardInk.black.opacity(0.85), lineWidth: max(0.6, k.mm(0.18))))
                .overlay(HexShape().scale(0.86).stroke(.white.opacity(0.5), lineWidth: max(0.5, k.mm(0.1)))))
                .box(k, 1.6, 1.8, 10, 10)
                .accessibilityLabel(Text("\(h.label) \(h.value)"))
            }

            // The art and the ladder beside it.
            k.window(art, 4.2, 11, 43.8, 47)
            ladder(p, specs: ladderSpecs).box(k, 48.6, 11, 10.6, 47)

            // The text panel: parchment stock, sunk.
            VStack(alignment: .leading, spacing: k.mm(0.7)) {
                // The price and the clock are two doors, side by side, never one inside the other.
                HStack(alignment: .lastTextBaseline, spacing: k.mm(1)) {
                    k.price(
                        HStack(alignment: .lastTextBaseline, spacing: k.mm(1)) {
                            VStack(alignment: .leading, spacing: 0) {
                                CardPriceLabel(item: p.item).font(k.font(1.6, .bold, width: .condensed)).foregroundStyle(CardInk.black.opacity(0.6))
                                Text(k.amountText).font(k.font(!p.hasAmountNumber ? 2.2 : 3.2, .heavy, width: .condensed))
                                    .monospacedDigit()
                            }
                            if let phrase = p.phrase {
                                Text(phrase).font(k.font(1.55, .medium)).foregroundStyle(CardInk.black.opacity(0.65)).lineLimit(1)
                            }
                        }
                    )
                    Spacer(minLength: 0)
                    // The state mark over the clock (an ask has no clock: the mark alone).
                    VStack(alignment: .trailing, spacing: 0) {
                        k.stateMark(uppercased: true)
                            .font(k.font(1.4, .black, width: .expanded)).foregroundStyle(CardInk.black.opacity(0.6))
                        if k.hasClock {
                            k.clock(
                                CardClockText(item: p.item).font(k.font(2.2, .heavy, width: .condensed)).monospacedDigit()
                                    .foregroundStyle(CardInk.clockRed)
                            )
                        }
                    }
                }
                k.analysis(ink: CardInk.black, soft: CardInk.black.opacity(0.6), band: p.ink.mix(with: .black, by: 0.2).opacity(0.6))
                k.doubleRule(p.ink.mix(with: .black, by: 0.4).opacity(0.7))
                // The specs the ladder did not print, two to a line.
                let rest = Array(p.stats.dropFirst(ladderSpecs).prefix(4))
                if !rest.isEmpty {
                    Grid(alignment: .leading, horizontalSpacing: k.mm(2), verticalSpacing: k.mm(0.2)) {
                        ForEach(0..<((rest.count + 1) / 2), id: \.self) { r in
                            GridRow {
                                ForEach(0..<2, id: \.self) { c in
                                    if r * 2 + c < rest.count {
                                        let s = rest[r * 2 + c]
                                        k.zone(CardFace.zone(of: s), stat: s, HStack(alignment: .firstTextBaseline, spacing: k.mm(0.6)) {
                                            Text(s.label.uppercased()).font(k.font(1.25, .black, width: .expanded))
                                                .foregroundStyle(p.ink.mix(with: .black, by: 0.35))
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
                k.facts(p.facts(besides: Array(p.stats.prefix(ladderSpecs + rest.count))),
                        label: p.ink.mix(with: .black, by: 0.35), value: CardInk.black, labelSize: 1.25)
                if let note = p.note {
                    k.zone("flavor", Text(note).font(k.font(1.55, .regular, italic: true))
                        .foregroundStyle(CardInk.black.opacity(0.72)).lineLimit(p.analysis == nil ? 2 : 1).minimumScaleFactor(0.8))
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(CardInk.black)
            .padding(.horizontal, k.mm(1.8)).padding(.vertical, k.mm(1.3))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(k.plate(Rectangle(), CardInk.parchment, raised: false, keyline: CardInk.black.opacity(0.8)))
            .box(k, 4.2, 59.4, 55, 21.8)

            // The bottom corners: the venue's mark, and the set line with its number, production and mark.
            HStack(spacing: k.mm(0.8)) {
                k.sourceMark(height: 2.4)
                Spacer(minLength: k.mm(1))
                k.built(HStack(spacing: k.mm(0.8)) {
                    Text(NukeDisplay.joined([p.setLine, p.face?.cardNumber, p.builtLine]) ?? p.phase).lineLimit(1).monospacedDigit()
                    CardSetMark(k: k, size: 2.5)
                })
            }
            .font(k.font(1.4, .bold, width: .condensed))
            .foregroundStyle(.white.opacity(0.8))
            .box(k, 4.4, 81.6, 54.6, 3, .leading)
        }
    }

    /// How many specs the ladder prints: none when it holds the range's rungs, else up to four.
    private func ladderSpecCount(_ p: TradingCardPrint) -> Int {
        p.rail?.high != nil && p.rail?.low != nil ? 0 : min(4, p.stats.count)
    }

    /// The rungs: the band's top, the price, the band's foot. Only numbers the rail holds; no invented steps.
    private func ladder(_ p: TradingCardPrint, specs specCount: Int) -> some View {
        let rail = p.rail
        let hi = rail?.high, lo = rail?.low, amt = p.item.amount
        let banded = hi != nil && lo != nil
        var rungs: [(String, Bool)] = []
        if banded, let hi { rungs.append((LiveBoardView.bidNumber(hi, compact: true), false)) }
        if let amt, amt > 0 { rungs.append((LiveBoardView.bidNumber(amt, compact: true), true)) }
        if banded, let lo { rungs.append((LiveBoardView.bidNumber(lo, compact: true), false)) }
        // No range: the price, then the first specs the row carries, top to bottom.
        let specs: [CardFace.Stat] = Array(p.stats.prefix(specCount))
        let metal = CardMetal.forTier(p.foil)
        return VStack(spacing: k.mm(0.5)) {
            // The rungs are the price's range: they open the price's evidence, as the price does.
            k.zone("move", VStack(spacing: k.mm(0.5)) {
            Text(banded ? (rail?.basis == .projected ? "EST" : "SALES") : (p.isLive ? "BID" : "ASK"))
                .font(k.font(1.3, .black, width: .expanded))
                .foregroundStyle(metal.hi)
            ForEach(Array(rungs.enumerated()), id: \.offset) { _, r in
                Text(r.0)
                    .font(k.font(r.1 ? 1.95 : 1.65, r.1 ? .black : .bold, width: .condensed))
                    .monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .foregroundStyle(r.1 ? CardInk.black : .white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, k.mm(0.8))
                    .background {
                        if r.1 { Rectangle().fill(metal.sheen).printMetal(k, w: 10.6, h: 3.6) }
                        else { k.plate(Rectangle(), Color.white.opacity(0.08), raised: false, keyline: .white.opacity(0.18)) }
                    }
                    .overlay(alignment: .leading) {
                        if r.1 { Image(systemName: "arrowtriangle.right.fill").font(.system(size: k.mm(1.4))).foregroundStyle(.white).offset(x: -k.mm(1.6)) }  // native-first-allow: printed 63x88 card (fixed ink and mm type)
                    }
            }
            }
            .accessibilityElement(children: .combine))
            ForEach(Array(specs.enumerated()), id: \.offset) { _, s in
                k.zone(CardFace.zone(of: s), stat: s, VStack(spacing: 0) {
                    Text(s.label.uppercased()).font(k.font(1.1, .black, width: .expanded))
                        .foregroundStyle(metal.hi.opacity(0.85))
                    Text(s.value).font(k.font(1.45, .bold, width: .condensed)).foregroundStyle(.white)
                        .lineLimit(2).minimumScaleFactor(0.5).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, k.mm(0.6))
                .background(k.plate(Rectangle(), Color.white.opacity(0.06), raised: false, keyline: .white.opacity(0.16))))
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, k.mm(0.6))
        .accessibilityElement(children: .contain)
    }
}

// MARK: Tech (2014 anime CCG revival grammar)

/// A bevelled metal frame with cut corners over full-bleed art, a hex level, the name on a chamfered plate, a two-cell
/// panel for the price and the clock, and the stats as a row of hex cells, all on a night stock screened with the
/// era's pattern.
private struct TechFrame: View {
    let k: CardKit
    let art: AnyView
    /// Where the bevel's inner keyline ends, in mm from the card's edge (the band at 1 to 2.5, the keyline to 2.9).
    static let bevel: CGFloat = 2.9
    /// The name plate's least height in mm; it rides the art's lower edge.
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
        ZStack(alignment: .topLeading) {
            stock
                .printField(k, contrast: -0.06, center: CGPoint(x: 31.5, y: 70))
                .printInk(k, mottle: 0.05, tooth: 0.06)
            VStack(spacing: k.mm(0.8)) {
                // art: the whole car, in the height the zones leave; the name plate rides its lower edge. The photo is
                // laid into what the frame leaves open (clear of the bevel at the sides and top, and of the name plate
                // at the foot), so a fitted photo is whole where it can be seen; the stock shows in the rest.
                art.environment(\.nukePhotoInset, EdgeInsets(top: k.mm(TechFrame.bevel), leading: k.mm(TechFrame.bevel),
                                                              bottom: k.mm(TechFrame.namePlate), trailing: k.mm(TechFrame.bevel)))
                    .frame(width: k.mm(63)).frame(maxHeight: .infinity).clipped()
                    .overlay(alignment: .bottom) {
                        LinearGradient(colors: [.clear, stock.opacity(0.7), stock], startPoint: .top, endPoint: .bottom)
                            .frame(height: k.mm(12))
                            .allowsHitTesting(false)
                    }
                    .overlay(alignment: .bottom) {
                        // 10.4 mm, or the height the type floor needs on a small card: the name is never cut.
                        namePlate(p).frame(minHeight: k.mm(TechFrame.namePlate)).fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, k.mm(3.4))
                    }
                Group {
                    // spec_row (3.6 mm): whole specs while the lower row prints engagement; otherwise where the car is.
                    if k.prints("specs"), e != nil, !cells.isEmpty {
                        specRow(p).frame(height: k.mm(3.6), alignment: .leading).padding(.horizontal, k.mm(1))
                    } else if k.prints("location"), let loc = p.item.location {
                        k.zone("move2", Label { Text(loc) } icon: { Image(systemName: "mappin.and.ellipse") }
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
                            Text(NukeDisplay.joined([k.cohort?.cohortLabel, p.face?.cardNumber, p.builtLine ?? rarityAbsent(p)]) ?? "Rarity not rated")
                                .lineLimit(2).minimumScaleFactor(0.85).monospacedDigit()
                        }
                    })
                    Spacer(minLength: k.mm(1))
                    k.sourceMark(height: 2.4)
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
            if k.prints("figure"), let h = p.headline, h.label == "HP" {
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
                .box(k, k.prints("figure") && p.headline?.label == "HP" ? 13.5 : 3.6, 3.9, 40, 4.6, .leading)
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
        Text(p.name.uppercased())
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
                    HStack(alignment: .firstTextBaseline, spacing: k.mm(1)) {
                        CardPriceLabel(item: p.item).font(k.font(1.3, .semibold)).foregroundStyle(.white.opacity(0.65))
                        Text(k.amountText).font(k.font(2.4, .heavy, width: .condensed)).monospacedDigit().foregroundStyle(.white)
                    }
                    .lineLimit(1).minimumScaleFactor(0.8)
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
                            Text(s.label.uppercased()).font(k.font(1.15, .black, width: .expanded))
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
                    Text(s.label.uppercased()).font(k.font(1.15, .black, width: .expanded)).foregroundStyle(p.ink.mix(with: .white, by: 0.5))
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
    private func rarityAbsent(_ p: TradingCardPrint) -> String? {
        guard let foil = p.foil else { return nil }
        return foil.tierLabel + " · production not on record"
    }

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
                        Text(p.name).font(k.font(3.3, .semibold)).lineLimit(1).minimumScaleFactor(0.55)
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
            let dy: CGFloat = cells.isEmpty && flavor == nil ? 10.4 : 0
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
                            if !k.densityStep.compact_analysis, let phrase = p.phrase {
                                Text(phrase).font(k.font(1.7)).foregroundStyle(CardInk.black.opacity(0.62)).lineLimit(1)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(CardInk.black)
            )
            .box(k, 3.6, 59 + dy, 40, 9.4, .leading)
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
            if let flavor {
                k.zone("move2", Label { Text(flavor) } icon: { Image(systemName: "mappin.and.ellipse") }
                    .font(k.font(1.8)).foregroundStyle(CardInk.black.opacity(0.68)).lineLimit(2))
                    .box(k, 3.6, 70, 55.8, 9, .leading)
            }
            HStack(spacing: k.mm(0.8)) {
                ForEach(Array(cells.enumerated()), id: \.offset) { _, s in
                    k.zone(CardFace.zone(of: s), stat: s, VStack(spacing: 0) {
                        Text(s.value).font(k.font(2.1, .semibold)).lineLimit(1).minimumScaleFactor(0.55)
                            .foregroundStyle(CardInk.black)
                        Text(s.label).font(k.font(1.4, .medium)).foregroundStyle(CardInk.black.opacity(0.55))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(k.plate(Rectangle(), CardInk.paper.mix(with: p.ink, by: 0.07), raised: false,
                                        keyline: CardInk.black.opacity(0.25))))
                }
            }
            .box(k, 3.6, 70, 55.8, 9)

            // The venue's mark (no "Photo" before it: the mark is the source) and the rarity: tier and cited
            // production, never the era's name; below the set's rank only its mark.
            HStack(spacing: k.mm(0.8)) {
                k.sourceMark(height: 2.8)
                Spacer(minLength: k.mm(1))
                k.built(HStack(spacing: k.mm(0.6)) {
                    if k.prints("set") {
                        Text(NukeDisplay.joined([k.cohort?.cohortLabel, p.face?.cardNumber,
                                                 p.builtLine ?? p.foil.map { $0.tierLabel + " · production not on record" }])
                             ?? "Rarity not rated")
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

/// A rich-black border, a textured frame in the make's ink, a bevelled title bar with the year pip, the art in a thin
/// metal frame, the type line with the set mark coloured by tier, the rules box (price, clock, the specs as rules
/// text, flavour under a rule) and a horsepower/torque box when both are known. The set line prints inside the frame.
private struct ArcaneFrame: View {
    let k: CardKit
    let art: AnyView

    var body: some View {
        let p = k.print
        let frameShape = RoundedRectangle(cornerRadius: k.mm(1.2))
        let bar = p.ink.mix(with: .white, by: 0.72)
        ZStack(alignment: .topLeading) {
            CardInk.black.printInk(k, mottle: 0.03, tooth: 0.05)
            // The frame: the make's ink, heavily textured, light at the top.
            frameShape
                .fill(LinearGradient(colors: [p.ink.mix(with: .white, by: 0.2), p.ink, p.ink.mix(with: .black, by: 0.4)],
                                     startPoint: .top, endPoint: .bottom))
                .printField(k, contrast: 0.16, center: CGPoint(x: 31.5, y: 30))
                .printInk(k, mottle: 0.09, tooth: 0.08, seed: 2)
                .overlay(CardBevel(shape: frameShape, u: k.u, raised: true, keyline: CardInk.black, depth: 0.3))
                .box(k, 3, 3, 57, 82)

            // The title bar: the name opens the profile, the year pip its mana zone.
            HStack(spacing: k.mm(1)) {
                k.name(
                    Text(p.name).font(k.font(2.9, .bold, .serif)).lineLimit(1).minimumScaleFactor(0.55)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                )
                if let y = p.shortYear { k.zone("mana", pip(y).accessibilityLabel(Text(p.year ?? y))) }
            }
            .foregroundStyle(CardInk.black)
            .padding(.horizontal, k.mm(1.8))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(k.plate(Capsule(), bar, keyline: CardInk.black.opacity(0.75)))
            .box(k, 4.2, 4.2, 54.6, 5.6)

            // The art in a thin metal frame.
            k.windowFrame(CardMetal.forTier(p.foil), 5.4, 10.9, 52.2, 38.8, band: 0.5)
            k.window(art, 5.4, 10.9, 52.2, 38.8)

            // The type line and the set mark.
            HStack(spacing: k.mm(1)) {
                k.zone("type", Text("Vehicle — " + (p.makeName ?? "make not recorded"))
                    .font(k.font(2.0, .bold, .serif)).lineLimit(1).minimumScaleFactor(0.6))
                Spacer(minLength: k.mm(0.6))
                k.stateMark().font(k.font(1.6, .semibold, .serif)).minimumScaleFactor(0.7)
                k.built(CardSetMark(k: k, size: 3.2))
            }
            .foregroundStyle(CardInk.black)
            .padding(.leading, k.mm(1.8)).padding(.trailing, k.mm(1))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(k.plate(Capsule(), bar, keyline: CardInk.black.opacity(0.75)))
            .box(k, 4.2, 50.5, 54.6, 5)

            // The rules box: price and clock, the specs as rules text, the flavour under a rule.
            VStack(alignment: .leading, spacing: k.mm(0.6)) {
                k.price(
                    HStack(alignment: .firstTextBaseline, spacing: k.mm(1)) {
                        CardPriceLabel(item: p.item).font(k.font(1.9, .bold, .serif))
                        Text("—")
                        Text(k.amountText).font(k.font(2.1, .bold, .serif)).monospacedDigit()
                        if let phrase = p.phrase { Text(phrase + ".").font(k.font(1.7, .regular, .serif)) }
                        Spacer(minLength: 0)
                    }
                    .lineLimit(1).minimumScaleFactor(0.7)
                )
                if k.hasClock {
                    k.clock(HStack(spacing: k.mm(0.8)) {
                        Text("At the hammer:").font(k.font(1.8, .semibold, .serif))
                        CardClockText(item: p.item).font(k.font(1.8, .regular, .serif)).monospacedDigit()
                            .foregroundStyle(CardInk.clockRed)
                    })
                }
                k.analysis(ink: CardInk.black.opacity(0.85), soft: CardInk.black.opacity(0.6),
                           band: p.ink.mix(with: .black, by: 0.2).opacity(0.6), size: 1.6)
                // One spec a line, each its own zone, under its own name; two columns when there are more than three.
                let specs = Array(p.stats.prefix(p.analysis == nil ? 6 : 4))
                let cols = specs.count > 3 ? 2 : 1
                Grid(alignment: .leading, horizontalSpacing: k.mm(2), verticalSpacing: k.mm(0.15)) {
                    ForEach(0..<((specs.count + cols - 1) / cols), id: \.self) { r in
                        GridRow {
                            ForEach(0..<cols, id: \.self) { c in
                                if r * cols + c < specs.count {
                                    let s = specs[r * cols + c]
                                    k.zone(CardFace.zone(of: s), stat: s, HStack(alignment: .firstTextBaseline, spacing: k.mm(0.8)) {
                                        Text(s.label).font(k.font(1.65, .semibold, .serif))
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
                k.facts(p.facts(besides: specs), label: CardInk.black.opacity(0.82), value: CardInk.black.opacity(0.82),
                        labelSize: 1.65, valueSize: 1.65, serif: true)
                if let note = p.note ?? p.item.location ?? Optional("\(p.phase) on \(p.item.source).") {
                    k.rule(CardInk.black.opacity(0.3), weight: 0.1).padding(.horizontal, k.mm(6))
                    k.zone("flavor", Text(note).font(k.font(1.65, .regular, .serif, italic: true)).foregroundStyle(CardInk.black.opacity(0.72))
                        .lineLimit(2))
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(CardInk.black)
            .padding(.horizontal, k.mm(1.8)).padding(.vertical, k.mm(1.4))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(k.plate(Rectangle(), CardInk.parchment, raised: false, keyline: CardInk.black.opacity(0.8)))
            .box(k, 5.4, 56.2, 52.2, 23.4)

            if let hp = p.face?.horsepower, let tq = p.face?.torque {
                k.zone("pt", Text("\(hp)/\(tq)")
                    .font(k.font(2.4, .bold, .serif)).monospacedDigit()
                    .foregroundStyle(CardInk.black)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(k.plate(RoundedRectangle(cornerRadius: k.mm(0.8)), bar, keyline: CardInk.black.opacity(0.75))))
                    .box(k, 45.6, 77.6, 12.4, 4.8)
                    .accessibilityLabel(Text("\(hp) horsepower, \(tq) pound-feet"))
            }

            // The set line, inside the frame: number or production, and the photo credit.
            HStack(spacing: k.mm(0.8)) {
                k.built(Text(NukeDisplay.joined([p.face?.cardNumber, p.builtLine]) ?? p.setLine ?? p.phase).lineLimit(1)
                    .monospacedDigit())
                Text("·")
                k.sourceMark(height: 2.6, prefix: "Photo")
                Spacer(minLength: 0)
            }
            .font(k.font(1.3, .semibold))
            .foregroundStyle(.white.opacity(0.85))
            .box(k, 5.6, 80.6, 39, 3.4, .leading)
        }
    }

    private func pip(_ t: String) -> some View {
        Text(t).font(k.font(1.5, .heavy)).foregroundStyle(CardInk.black)
            .frame(width: k.mm(4.4), height: k.mm(4.4))
            .background(Circle().fill(RadialGradient(colors: [CardInk.silverHi, CardInk.silver], center: UnitPoint(x: 0.35, y: 0.3),
                                                     startRadius: 0, endRadius: k.mm(3))))
            .overlay(CardBevel(shape: Circle(), u: k.u, raised: true, keyline: CardInk.black.opacity(0.6), depth: 0.2))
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
                            NukePhoto(url: photoURL, maxPixel: 1280).cardFoil(print.foil, sheet: 0)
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
                            Text(r.school_element).font(.nukeDetail.weight(.semibold))
                            Spacer()
                            Text(value(r.zone_key) ?? "Not on record").font(.nukeDetail)
                                .foregroundStyle(value(r.zone_key) == nil ? .secondary : .primary)
                                .multilineTextAlignment(.trailing)
                        }
                        Text(r.conversion).font(.nukeDetail).foregroundStyle(.secondary)
                        Text(r.reasoning).font(.nukeDetail).foregroundStyle(.secondary)
                        Text(r.reader).font(.nukeDetail.monospaced()).foregroundStyle(.tertiary)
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
                        Text(s.label).foregroundStyle(.secondary)
                        Text(s.value).foregroundStyle(.primary)
                    }
                    .lineLimit(1)
                    .frame(minHeight: 32)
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
            CardZonePanel(tap: t, frame: TradingCardFrame(rawValue: face?.frameKey ?? "") ?? .house, face: face,
                          vehicleId: UUID(uuidString: vehicleId)) { tap = nil }
                // The panel is the sheet: its rows from the top, on the same dark material it has on a printed card.
                .frame(maxHeight: .infinity, alignment: .top)
                .presentationDetents([.fraction(0.34), .medium])
                .presentationBackground(.regularMaterial)
                .preferredColorScheme(.dark)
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
        case "set": return NukeDisplay.joined([setLine, face?.cardNumber, builtLine])
        case "cost", "mana": return year
        case "combo": return face?.torque.map { "\($0) lb-ft" }
        case "pt": return face.flatMap { f in f.horsepower.flatMap { hp in f.torque.map { "\(hp) hp / \($0) lb-ft" } } }
        case "type": return "Vehicle — " + [makeName, year].compactMap { $0 }.joined(separator: " ")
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
    let close: () -> Void

    @Environment(\.openURL) private var openURL
    @State private var rule: CardZoneRule?
    @State private var prov: FieldProvenance?
    @State private var provFailed = false
    @State private var loaded = false
    /// The make zone's reader (get_make_market_stats); nil until read or when the read fails.
    @State private var makeStats: MakeMarketStats?
    /// Explore's search, when the panel sits inside Explore: a model row searches the make and model.
    @Environment(\.exploreSearch) private var exploreSearch

    private var source: CardZoneSource { CardZoneSource.of(tap, face: face) }
    private var value: String? { tap.stat.map { "\($0.label) \($0.value)" } ?? printed(tap.zone) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(rule?.school_element ?? tap.zone.capitalized)
                    .font(.footnote.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 8)
                Button(action: close) { Image(systemName: "xmark").font(.footnote.weight(.semibold)) }
                    .buttonStyle(.plain)
                    .frame(minWidth: 44, minHeight: 32, alignment: .trailing)
                    .contentShape(Rectangle())
                    .accessibilityLabel(Text("Close"))
            }
            Text(value ?? "Not on record")
                .font(.headline)
                .foregroundStyle(value == nil ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
            // Sized to its content; scrolls only when the rule is longer than the panel's room.
            ViewThatFits(in: .vertical) {
                details
                ScrollView { details }.scrollBounceBehavior(.basedOnSize)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("card-zone-panel")
        .task(id: tap.id) { await load() }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let m = mark {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Mark").font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                    Label(m.label, systemImage: m.symbol).font(.footnote.weight(.semibold))
                }
                .accessibilityElement(children: .combine)
                line("When", m.rule)
                line("Why", m.reasoning)
                Divider()
            }
            sourceBlock
            if let r = rule {
                Divider()
                line("Rule", r.conversion)
                line("Why", r.reasoning)
                Text(r.reader).font(.caption2.monospaced()).foregroundStyle(.tertiary)
            } else if loaded {
                line("Rule", "No rule row for this zone.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var sourceBlock: some View {
        switch source {
        case .listing:
            let f = face
            VStack(alignment: .leading, spacing: 4) {
                grade("Seller's claim", trust: f?.claimTrust)
                line("Source", NukeDisplay.joined([ExploreCardDrill.host(f?.claimURL.flatMap(URL.init(string:))),
                                                   f?.claimAt.flatMap(Self.day)]) ?? "The listing")
                if let link = f?.claimURL.flatMap(URL.init(string:)) {
                    Button { openURL(link) } label: {
                        Label("Open the listing", systemImage: "arrow.up.right.square").font(.footnote.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .frame(minHeight: 32)
                }
            }
        case .record(let field):
            VStack(alignment: .leading, spacing: 4) {
                if let p = prov, p.withheld == true {
                    line("Source", FieldProvenance.withheldWords(p.withheld_reason))
                } else if let o = prov?.observations.first {
                    grade(Self.gradeWords(o), trust: o.trust ?? o.confidence)
                    line("Source", NukeDisplay.joined([o.source_slug ?? ExploreCardDrill.host(o.source_url.flatMap(URL.init(string:))),
                                                       o.observed_at.flatMap(Self.day)]) ?? "Recorded observation")
                    if let link = o.source_url.flatMap(URL.init(string:)) {
                        Button { openURL(link) } label: {
                            Label("Open the source", systemImage: "arrow.up.right.square").font(.footnote.weight(.semibold))
                        }
                        .buttonStyle(.plain)
                        .frame(minHeight: 32)
                    }
                } else if let e = prov?.evidence.first {
                    grade(e.verified == true ? "Verified evidence" : "Recorded evidence", trust: e.confidence)
                    line("Source", NukeDisplay.joined([e.source ?? e.source_type, e.at.flatMap(Self.day)]) ?? "Field evidence")
                } else if let inline = prov?.inline_source {
                    line("Source", inline)
                } else if provFailed {
                    line("Source", "Could not read the source just now.")
                } else if loaded {
                    line("Source", "No source row on record for \(field.replacingOccurrences(of: "_", with: " ")).")
                } else {
                    ProgressView().controlSize(.small)
                }
            }
        case .reader:
            VStack(alignment: .leading, spacing: 4) {
                line("Source", mark?.reader ?? rule?.reader ?? "The card's reader")
                if tap.zone == "make", let stats = makeStats { makeMarket(stats) }
                if let link = sourceLink {
                    Button { openURL(link) } label: {
                        Label("Open the source", systemImage: "arrow.up.right.square").font(.footnote.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .frame(minHeight: 32)
                }
            }
        }
    }

    private func line(_ label: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
            Text(text).font(.footnote).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func grade(_ words: String, trust: Double?) -> some View {
        line("Grade", NukeDisplay.joined([words, trust.map { "trust " + String(format: "%.2f", $0) }]) ?? words)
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
            .padding(.leading, 60)
            .frame(minHeight: 28)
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
        loaded = false
        prov = nil
        provFailed = false
        makeStats = nil
        rule = CardZoneRules.rule(tap.zone, frame: frame, in: await CardZoneRules.all())
        if tap.zone == "make", let make = printed("make"), !make.isEmpty {
            makeStats = try? await SupabaseService.client
                .rpc("get_make_market_stats", params: ["p_make": make])
                .execute().value
        }
        if case .record(let field) = source, let vid = vehicleId {
            do {
                prov = try await SupabaseService.client
                    .rpc("get_field_provenance",
                         params: ["p_vehicle_id": vid.uuidString.lowercased(), "p_field": field])
                    .execute().value
            } catch {
                provFailed = true
            }
        }
        loaded = true
    }
}
