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

    enum CodingKeys: String, CodingKey {
        case vehicleId = "vehicle_id", frameKey = "frame_key", frameName = "frame_name", frameRule = "frame_rule"
        case headlineValue = "headline_value", headlineLabel = "headline_label", headlineBasis = "headline_basis"
        case horsepower, torque, stats, trim, body, photos, seen
        case vinPresent = "vin_present", vinConfidence = "vin_confidence"
        case cardNo = "card_no", cardTotal = "card_total"
        case cylinders, condition, fuel, interior
        case engineText = "engine_text"
        case titleStatus = "title_status", claimObservationId = "claim_observation_id", claimURL = "claim_url"
        case claimAt = "claim_at", claimTrust = "claim_trust"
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

    var headline: (value: String, label: String)? {
        guard let v = face?.headlineValue, let l = face?.headlineLabel else { return year.map { ($0, "YR") } }
        return (v, l)
    }

    var stats: [CardFace.Stat] { face?.stats ?? [] }

    var amount: String? {
        guard let a = item.amount else { return nil }
        if a <= 0 { return isLive ? "No bids yet" : nil }
        return LiveBoardView.bidNumber(a)
    }
    /// The amount is a number (not "No bids yet" or missing): drawn large.
    var hasAmountNumber: Bool { (item.amount ?? 0) > 0 }
    var phrase: String? { item.liveStatusUnavailable ? nil : rail?.phrase }
    var note: String? { NukeDisplay.joined([item.facts, item.seen]) }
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
    @ViewBuilder let art: () -> Art

    @Environment(\.openURL) private var openURL
    /// The zone tapped on this card: its panel opens in place, over the card's lower half.
    @State private var openZone: CardZoneTap?

    var body: some View {
        Color.clear
            .aspectRatio(63.0 / 88.0, contentMode: .fit)
            .overlay {
                GeometryReader { g in
                    let u = g.size.width / 63
                    let kit = CardKit(u: u, print: print, onOpen: onOpen, onPrice: onPrice, onDrill: onDrill,
                                      openURL: { openURL($0) },
                                      onZone: { tap in withAnimation(ExploreGlassMotion.curve) { openZone = tap } })
                    ZStack(alignment: .topLeading) {
                        switch frame {
                        case .creature: CreatureFrame(k: kit, art: AnyView(art()))
                        case .battle: BattleFrame(k: kit, art: AnyView(art()))
                        case .stages: StagesFrame(k: kit, art: AnyView(art()))
                        case .tech: TechFrame(k: kit, art: AnyView(art()))
                        case .house: HouseFrame(k: kit, art: AnyView(art()))
                        case .arcane: ArcaneFrame(k: kit, art: AnyView(art()))
                        }
                    }
                    .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
                    .overlay(alignment: .bottom) {
                        if let tap = openZone {
                            ZStack(alignment: .bottom) {
                                // Tapping the card outside the panel closes it.
                                Color.black.opacity(0.28)
                                    .contentShape(Rectangle())
                                    .onTapGesture { withAnimation(ExploreGlassMotion.curve) { openZone = nil } }
                                    .accessibilityHidden(true)
                                CardZonePanel(tap: tap, frame: frame, print: print, u: u) {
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

    func mm(_ v: CGFloat) -> CGFloat { v * u }

    /// A zone of the card: tapping it opens its panel in place (the value, its rule row, its source and grade).
    /// `stat` names the one spec a bar cell prints, so the panel cites that field.
    @ViewBuilder func zone<L: View>(_ key: String, stat: CardFace.Stat? = nil, _ label: L) -> some View {
        if let onZone {
            Button {
                Haptics.drill(depth: 1)
                onZone(CardZoneTap(zone: key, stat: stat))
            } label: { label.contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Shows where this comes from."))
            .accessibilityIdentifier("card-zone-\(key)")
        } else {
            label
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
        } else {
            label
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
            label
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
            label
        }
    }

    /// The production line: opens its source; without a cited production, the set zone's panel.
    @ViewBuilder func built<L: View>(_ label: L) -> some View {
        if let url = print.productionURL {
            Button { openURL(url) } label: { label.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("explore-card-scarcity")
        } else {
            zone("set", label)
        }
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

/// Name and HP across the top, an inset art window, the spec strip, two move rows, a three-column stat bar, a flavour
/// box and the set line. The field takes the make's ink; the border is a pale metal, never a publisher's colour.
private struct CreatureFrame: View {
    let k: CardKit
    let art: AnyView

    var body: some View {
        let p = k.print
        ZStack(alignment: .topLeading) {
            // Border and field.
            LinearGradient(colors: [Color(white: 0.93), Color(red: 0.80, green: 0.79, blue: 0.75)],  // native-first-allow: printed 63x88 card (fixed ink and mm type)
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RoundedRectangle(cornerRadius: k.mm(1.6), style: .continuous)
                .fill(LinearGradient(colors: [p.ink.mix(with: .white, by: 0.72), p.ink.mix(with: .white, by: 0.45)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(
                    RoundedRectangle(cornerRadius: k.mm(1.6), style: .continuous)
                        .strokeBorder(p.ink.mix(with: .black, by: 0.25).opacity(0.5), lineWidth: 0.8))
                .box(k, 2.6, 2.6, 57.8, 82.8)

            // Stage tag (Z1): the kind of car, from its trim and body; else its set.
            k.zone("state", Text(p.face?.kindLine ?? (p.foil?.setName).map { "\($0) set" } ?? p.phase)
                .font(k.font(1.55, .semibold, italic: true))
                .foregroundStyle(.black.opacity(0.6)))
                .box(k, 5, 3.2, 30, 2.6)
            k.name(
                Text(p.name)
                    .font(k.font(3.5, .heavy, .rounded))
                    .foregroundStyle(.black.opacity(0.88))
                    .lineLimit(1).minimumScaleFactor(0.55)
            )
            .box(k, 5, 5.3, 33.5, 4.6, .leading)
            if let h = p.headline {
                k.zone("figure", HStack(alignment: .firstTextBaseline, spacing: k.mm(0.5)) {
                    Text(h.label).font(k.font(1.7, .heavy))
                    Text(h.value).font(k.font(3.8, .heavy, .rounded)).monospacedDigit()
                }
                .foregroundStyle(Color(red: 0.75, green: 0.1, blue: 0.08))  // native-first-allow: printed 63x88 card (fixed ink and mm type)
                .lineLimit(1).minimumScaleFactor(0.6))
                .box(k, 38.6, 4.9, 14.9, 5.2, .trailing)
                .accessibilityLabel(Text("\(h.label) \(h.value)"))
            }
            Circle().fill(p.ink.mix(with: .black, by: 0.15))
                .overlay(Circle().strokeBorder(.white.opacity(0.8), lineWidth: k.mm(0.35)))
                .overlay(Text(String((p.make ?? "?").prefix(1))).font(k.font(2.2, .black, .rounded)).foregroundStyle(.white))
                .box(k, 54, 5.0, 5, 5)

            // The art window: a silver bevel around the pager.
            art.artBox(k, 6.2, 11, 50.6, 30.5)
            Rectangle()
                .strokeBorder(LinearGradient(colors: [Color(white: 0.97), Color(white: 0.62), Color(white: 0.92)],  // native-first-allow: printed 63x88 card (fixed ink and mm type)
                                             startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: k.mm(0.9))
                .allowsHitTesting(false)
                .box(k, 5.4, 10.2, 52.2, 32.1)

            // The spec strip.
            k.zone("info", Text(specStrip(p))
                .font(k.font(1.6, .medium, italic: true))
                .foregroundStyle(.black.opacity(0.75))
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, k.mm(2))
                .frame(maxWidth: .infinity)
                .background(SlantShape(lean: k.mm(1.2)).fill(Color(white: 0.92)).overlay(  // native-first-allow: printed 63x88 card (fixed ink and mm type)
                    SlantShape(lean: k.mm(1.2)).stroke(Color(white: 0.6), lineWidth: 0.6))))  // native-first-allow: printed 63x88 card (fixed ink and mm type)
                .box(k, 10, 42.6, 43, 3.2)

            // Move one: the price.
            k.price(
                HStack(alignment: .center, spacing: k.mm(1.4)) {
                    // Energy cost: the evidence the price is read against (C similar sales, E an estimate).
                    costDots(moveOneEvidence(p))
                    VStack(alignment: .leading, spacing: 0) {
                        CardPriceLabel(item: p.item).font(k.font(2.35, .heavy)).lineLimit(1).minimumScaleFactor(0.7)
                        if let phrase = p.phrase {
                            Text(phrase).font(k.font(1.6)).foregroundStyle(.black.opacity(0.65)).lineLimit(1)
                        }
                    }
                    Spacer(minLength: k.mm(1))
                    Text(k.amountText).font(k.font(!p.hasAmountNumber ? 2 : 3.0, .heavy, .rounded)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
                .foregroundStyle(.black.opacity(0.88))
            )
            .box(k, 5.5, 47, 52, 9, .leading)
            Rectangle().fill(.black.opacity(0.25)).frame(height: 0.6).box(k, 7, 56.6, 49, 0.2)

            // Move two: the clock, else the listing's note.
            Group {
                if k.hasClock {
                    k.clock(
                        HStack(spacing: k.mm(1.4)) {
                            // The venue keeps the clock: its initial is the cost.
                            costDots([venueInitial(p)])
                            Text(p.isLive ? "Hammer" : "Ends").font(k.font(2.35, .heavy))
                            Spacer(minLength: k.mm(1))
                            CardClockText(item: p.item).font(k.font(2.4, .heavy, .rounded)).monospacedDigit()
                                .foregroundStyle(Color(red: 0.75, green: 0.1, blue: 0.08))  // native-first-allow: printed 63x88 card (fixed ink and mm type)
                        }
                    )
                } else {
                    HStack(spacing: k.mm(1.4)) {
                        costDots([venueInitial(p)])
                        Text(p.item.source).font(k.font(2.35, .heavy)).lineLimit(1)
                        Spacer(minLength: k.mm(1))
                        Text(p.item.location ?? p.phase).font(k.font(1.8, .semibold)).lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
            }
            .foregroundStyle(.black.opacity(0.88))
            .box(k, 5.5, 57.4, 52, 8.4, .leading)

            // The stat bar: three columns, each only when the row carries it.
            HStack(spacing: 0) {
                ForEach(Array(barStats(p).enumerated()), id: \.offset) { i, s in
                    if i > 0 { Rectangle().fill(.black.opacity(0.2)).frame(width: 0.6) }
                    k.zone(s.field == nil ? "counts" : "bar", stat: s, VStack(spacing: 0) {
                        Text(s.label.lowercased()).font(k.font(1.45, .semibold))
                            .foregroundStyle(.black.opacity(0.55))
                        Text(s.value).font(k.font(1.75, .bold)).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .frame(maxWidth: .infinity))
                }
            }
            .foregroundStyle(.black.opacity(0.85))
            .box(k, 5.5, 67.3, 52, 5.4)
            .overlay(alignment: .topLeading) {
                Rectangle().fill(.black.opacity(0.25)).frame(height: 0.6).box(k, 7, 66.6, 49, 0.2)
            }

            // Flavour: what the listing says.
            k.zone("flavor", Text(p.note ?? p.item.location ?? "\(p.phase) on \(p.item.source).")
                .font(k.font(1.6, .regular, italic: true))
                .foregroundStyle(.black.opacity(0.72))
                .lineLimit(2).minimumScaleFactor(0.8)
                .padding(.horizontal, k.mm(1.4))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading))
                .overlay(RoundedRectangle(cornerRadius: k.mm(0.6)).strokeBorder(p.ink.mix(with: .black, by: 0.3).opacity(0.55), lineWidth: 0.7))
                .box(k, 6, 74, 51, 7.4)

            // Footer: the photo credit and the set line with its mark.
            HStack(spacing: k.mm(0.8)) {
                k.source(Text("Photo · \(p.item.source)").lineLimit(1))
                Spacer(minLength: k.mm(1))
                k.built(
                    HStack(spacing: k.mm(0.6)) {
                        Text(NukeDisplay.joined([p.face?.cardNumber, p.builtLine]) ?? p.setLine ?? p.phase)
                            .lineLimit(1).minimumScaleFactor(0.7).monospacedDigit()
                        if let s = p.tierSymbol { Image(systemName: s) }
                    }
                )
            }
            .font(k.font(1.45, .semibold))
            .foregroundStyle(.black.opacity(0.6))
            .box(k, 6, 82.2, 51, 2.8, .leading)
        }
    }

    /// The cost circles: one lettered circle per piece of evidence the move rests on. No evidence, no circle (the
    /// school's free move), never a filler dot.
    private func costDots(_ letters: [String]) -> some View {
        HStack(spacing: k.mm(0.4)) {
            ForEach(Array(letters.enumerated()), id: \.offset) { _, letter in
                Circle().fill(k.print.ink.mix(with: .black, by: 0.2))
                    .overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: k.mm(0.25)))
                    .overlay(Text(letter).font(k.font(1.6, .black, .rounded)).foregroundStyle(.white))
                    .frame(width: k.mm(3), height: k.mm(3))
            }
        }
        .frame(width: k.mm(6.6), alignment: .leading)
        .accessibilityHidden(true)
    }

    /// Move one's evidence: C when the rail is read against similar sales, E when it is the vehicle's estimate.
    private func moveOneEvidence(_ p: TradingCardPrint) -> [String] {
        switch p.rail?.basis {
        case .cohort?: return p.rail?.hasBand == true ? ["C"] : []
        case .projected?: return ["E"]
        default: return []
        }
    }

    private func venueInitial(_ p: TradingCardPrint) -> String {
        String(p.item.source.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased()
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

// MARK: Battle (anime battle-card grammar)

/// A dark angled frame with a metal band, a cost gem, the power number, a speed burst behind a slanted art window, a
/// phase tab on the left edge, the name on a heavy slanted banner, and a skill panel for the price and the clock.
private struct BattleFrame: View {
    let k: CardKit
    let art: AnyView

    var body: some View {
        let p = k.print
        ZStack(alignment: .topLeading) {
            Color(red: 0.05, green: 0.05, blue: 0.08)  // native-first-allow: printed 63x88 card (fixed ink and mm type)
            BurstShape().fill(p.ink.opacity(0.22)).box(k, 0, 0, 63, 88)
            // The metal band, foiled.
            ChamferShape(cut: k.mm(5))
                .strokeBorder(LinearGradient(colors: [p.ink.mix(with: .white, by: 0.55), p.ink, p.ink.mix(with: .black, by: 0.35)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: k.mm(1.8))
                .cardFoil(p.foil, sheet: 97, moves: true)
                .allowsHitTesting(false)
                .box(k, 0.8, 0.8, 61.4, 86.4)

            // The art, its foot cut on a slant.
            art
                .frame(width: k.mm(56.2), height: k.mm(45))
                .clipShape(FootSlant(rise: k.mm(4.5)))
                .overlay(FootSlant(rise: k.mm(4.5), edgeOnly: true).stroke(p.ink.mix(with: .white, by: 0.4), lineWidth: k.mm(0.6))
                    .allowsHitTesting(false))
                .offset(x: k.mm(3.4), y: k.mm(11))

            // Cost gem: the model year.
            Circle()
                .fill(RadialGradient(colors: [p.ink.mix(with: .white, by: 0.4), p.ink.mix(with: .black, by: 0.3)],
                                     center: .topLeading, startRadius: 0, endRadius: k.mm(9)))
                .overlay(Circle().strokeBorder(.white, lineWidth: k.mm(0.5)))
                .overlay(OutlinedText(text: p.headlineIsYear ? String((p.makeName ?? "?").prefix(1)) : (p.shortYear ?? "—"),
                                      font: k.font(p.headlineIsYear ? 4.2 : 3.1, .black, width: .condensed, italic: true),
                                      width: 1))
                .box(k, 2.6, 2.4, 10, 10)
                .overlay { k.zone("cost", Color.clear).box(k, 2.6, 2.4, 10, 10) }
                .accessibilityHidden(true)

            // Power: the headline.
            if let h = p.headline {
                k.zone("figure", VStack(alignment: .trailing, spacing: -k.mm(0.6)) {
                    Text(h.label == "YR" ? "YEAR" : h.label == "L" ? "LITRES" : h.label == "CYL" ? "CYLINDERS" : h.label == "CI" ? "CUBIC IN" : "POWER")
                        .font(k.font(1.5, .heavy, width: .expanded)).foregroundStyle(p.ink.mix(with: .white, by: 0.5))
                    OutlinedText(text: h.value, font: k.font(5.2, .black, width: .condensed, italic: true),
                                 fill: .white, stroke: p.ink.mix(with: .black, by: 0.5), width: 1.4)
                })
                .box(k, 32, 2.2, 28, 9, .trailing)
                .accessibilityLabel(Text("\(h.label) \(h.value)"))
            }
            // Combo power: torque, the number that backs the power, only when both are on the row.
            if p.headline?.label == "HP", let tq = p.face?.torque {
                k.zone("combo", Text("TORQUE \(tq)")
                    .font(k.font(1.5, .black, width: .condensed, italic: true))
                    .foregroundStyle(.black)
                    .padding(.horizontal, k.mm(1.2)).padding(.vertical, k.mm(0.15))
                    .background(SlantShape(lean: k.mm(0.8)).fill(p.ink.mix(with: .white, by: 0.45))))
                    .box(k, 38, 11.2, 21.4, 3, .trailing)
                    .accessibilityLabel(Text("Torque \(tq)"))
            }

            // The phase tab on the left edge.
            Text(p.phase.uppercased())
                .font(k.font(1.5, .black, width: .expanded))
                .foregroundStyle(.black)
                .fixedSize()
                .rotationEffect(.degrees(-90))
                .frame(width: k.mm(3.4), height: k.mm(16))
                .background(p.ink.mix(with: .white, by: 0.2))
                .box(k, 0.6, 30, 3.4, 16)

            // The name banner.
            k.name(
                VStack(alignment: .leading, spacing: 0) {
                    OutlinedText(text: p.name.uppercased(), font: k.font(3.4, .black, width: .condensed, italic: true),
                                 width: 1.2)
                        .lineLimit(1).minimumScaleFactor(0.5)
                    HStack(spacing: k.mm(1)) {
                        if let y = p.year, !p.headlineIsYear { Text(y) }
                        if let m = p.make { Text(m.uppercased()) }
                    }
                    .font(k.font(1.6, .heavy, width: .expanded))
                    .foregroundStyle(.white.opacity(0.85))
                }
                .padding(.horizontal, k.mm(3))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(SlantShape(lean: k.mm(2.4)).fill(
                    LinearGradient(colors: [p.ink.mix(with: .black, by: 0.15), p.ink.mix(with: .black, by: 0.55)],
                                   startPoint: .leading, endPoint: .trailing)))
            )
            .box(k, 3, 55.5, 57, 8.4)

            // The skill panel.
            VStack(alignment: .leading, spacing: k.mm(0.7)) {
                HStack(spacing: k.mm(1)) {
                    Text(p.isLive ? "BID" : "ASK")
                        .font(k.font(1.5, .black, width: .expanded))
                        .foregroundStyle(.black)
                        .padding(.horizontal, k.mm(1.4)).padding(.vertical, k.mm(0.2))
                        .background(SlantShape(lean: k.mm(0.8)).fill(p.ink.mix(with: .white, by: 0.35)))
                    CardPriceLabel(item: p.item).font(k.font(1.7, .semibold)).foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                }
                k.price(
                    HStack(alignment: .firstTextBaseline, spacing: k.mm(1.2)) {
                        Text(k.amountText).font(k.font(!p.hasAmountNumber ? 2.2 : 3.4, .black, width: .condensed, italic: true))
                            .monospacedDigit().foregroundStyle(.white)
                        if let phrase = p.phrase {
                            Text(phrase).font(k.font(1.65, .medium)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                )
                if k.hasClock {
                    k.clock(
                        HStack(spacing: k.mm(1)) {
                            Image(systemName: "clock.fill")
                            CardClockText(item: p.item).monospacedDigit()
                            Spacer(minLength: 0)
                        }
                        .font(k.font(1.9, .heavy, width: .condensed))
                        .foregroundStyle(Color(red: 1, green: 0.42, blue: 0.3))  // native-first-allow: printed 63x88 card (fixed ink and mm type)
                    )
                } else if let note = p.note ?? p.item.location {
                    k.zone("flavor", Text(note).font(k.font(1.65)).foregroundStyle(.white.opacity(0.75)).lineLimit(1))
                }
                if !p.stats.isEmpty {
                    HStack(spacing: k.mm(1.6)) {
                        ForEach(Array(p.stats.prefix(4).enumerated()), id: \.offset) { _, s in
                            k.zone("bar", stat: s, Text("\(s.label) \(s.value)").lineLimit(1))
                        }
                    }
                    .font(k.font(1.5, .semibold)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    .minimumScaleFactor(0.6)
                }
            }
            .padding(.horizontal, k.mm(2.2)).padding(.vertical, k.mm(1.4))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(ChamferShape(cut: k.mm(2)).fill(.white.opacity(0.07)).overlay(
                ChamferShape(cut: k.mm(2)).stroke(p.ink.opacity(0.5), lineWidth: 0.8)))
            .box(k, 4, 64.6, 55, 17.6)

            // Footer.
            HStack(spacing: k.mm(0.8)) {
                if let s = p.tierSymbol { Image(systemName: s).foregroundStyle(p.ink.mix(with: .white, by: 0.4)) }
                k.built(Text(NukeDisplay.joined([p.face?.cardNumber, p.builtLine]) ?? p.setLine ?? p.phase).lineLimit(1)
                    .monospacedDigit())
                Spacer(minLength: k.mm(1))
                k.source(Text(p.item.source.uppercased()).lineLimit(1))
            }
            .font(k.font(1.45, .bold, width: .expanded))
            .foregroundStyle(.white.opacity(0.65))
            .box(k, 5, 83, 53, 3, .leading)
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

/// A style border in the make's ink, the level badge, the name bar, the art, and a stage ladder down the right edge:
/// the price range's real rungs (estimate or similar sales, high to low) with the price marked between them.
private struct StagesFrame: View {
    let k: CardKit
    let art: AnyView

    var body: some View {
        let p = k.print
        ZStack(alignment: .topLeading) {
            p.ink.mix(with: .black, by: 0.2)
            Rectangle().strokeBorder(p.ink.mix(with: .black, by: 0.55), lineWidth: k.mm(0.5)).box(k, 2.4, 2.4, 58.2, 83.2)
            Color(red: 0.07, green: 0.07, blue: 0.09).box(k, 3.2, 3.2, 56.6, 81.6)  // native-first-allow: printed 63x88 card (fixed ink and mm type)

            // The name bar.
            k.name(
                HStack(spacing: k.mm(1.2)) {
                    Text(p.name.uppercased())
                        .font(k.font(3.0, .heavy, width: .condensed, italic: true))
                        .foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.5)
                    Spacer(minLength: 0)
                    if let m = p.make { MakeIdentityView(make: m, height: k.mm(2.6), maxWidth: k.mm(14)).foregroundStyle(.white) }
                }
                .padding(.leading, k.mm(11)).padding(.trailing, k.mm(2))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(LinearGradient(colors: [p.ink.mix(with: .black, by: 0.05), p.ink.mix(with: .black, by: 0.6)],
                                           startPoint: .leading, endPoint: .trailing))
            )
            .box(k, 3.2, 3.6, 56.6, 6.4)

            // The level badge: the headline.
            if let h = p.headline {
                k.zone("level", VStack(spacing: -k.mm(0.4)) {
                    Text(h.label).font(k.font(1.35, .black, width: .expanded))
                    Text(h.value).font(k.font(2.6, .black, width: .condensed)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.5)
                }
                .foregroundStyle(.black)
                .frame(width: k.mm(10), height: k.mm(10))
                .background(HexShape().fill(LinearGradient(colors: [Color(white: 0.97), p.ink.mix(with: .white, by: 0.5)],  // native-first-allow: printed 63x88 card (fixed ink and mm type)
                                                           startPoint: .top, endPoint: .bottom)))
                .overlay(HexShape().stroke(.black.opacity(0.6), lineWidth: 1)))
                .box(k, 1.6, 1.8, 10, 10)
                .accessibilityLabel(Text("\(h.label) \(h.value)"))
            }

            // The art and the ladder beside it.
            art.artBox(k, 4.2, 11, 43.8, 47)
            ladder(p).box(k, 48.6, 11, 10.6, 47)

            // The text panel.
            VStack(alignment: .leading, spacing: k.mm(0.8)) {
                k.price(
                    VStack(alignment: .leading, spacing: 0) {
                        CardPriceLabel(item: p.item).font(k.font(1.75, .bold, width: .condensed)).foregroundStyle(.black.opacity(0.6))
                        HStack(alignment: .firstTextBaseline, spacing: k.mm(1)) {
                            Text(k.amountText).font(k.font(!p.hasAmountNumber ? 2.2 : 3.2, .heavy, width: .condensed))
                                .monospacedDigit()
                            if let phrase = p.phrase {
                                Text(phrase).font(k.font(1.6, .medium)).foregroundStyle(.black.opacity(0.65)).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                )
                Rectangle().fill(.black.opacity(0.2)).frame(height: 0.6)
                if k.hasClock {
                    k.clock(
                        HStack(spacing: k.mm(1)) {
                            Text("ENDS").font(k.font(1.5, .black, width: .expanded))
                            CardClockText(item: p.item).font(k.font(2.0, .heavy, width: .condensed)).monospacedDigit()
                                .foregroundStyle(Color(red: 0.7, green: 0.08, blue: 0.05))  // native-first-allow: printed 63x88 card (fixed ink and mm type)
                            Spacer(minLength: 0)
                        }
                    )
                }
                k.zone(p.note == nil ? "bar" : "flavor",
                       Text(p.note ?? p.stats.prefix(4).map { "\($0.label) \($0.value)" }.joined(separator: " · "))
                    .font(k.font(1.6)).foregroundStyle(.black.opacity(0.75)).lineLimit(2).minimumScaleFactor(0.8))
                Spacer(minLength: 0)
            }
            .foregroundStyle(.black.opacity(0.88))
            .padding(k.mm(1.8))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(red: 0.95, green: 0.93, blue: 0.88))  // native-first-allow: printed 63x88 card (fixed ink and mm type)
            .box(k, 4.2, 59.4, 55, 21.8)

            // The bottom corners: production and the set mark.
            HStack(spacing: k.mm(0.8)) {
                k.built(Text(p.builtLine ?? p.phase).lineLimit(1))
                Spacer(minLength: k.mm(1))
                Text(p.setLine ?? p.item.source).lineLimit(1)
                if let s = p.tierSymbol { Image(systemName: s) }
            }
            .font(k.font(1.45, .bold, width: .condensed))
            .foregroundStyle(.white.opacity(0.75))
            .box(k, 4.4, 81.6, 54.6, 3, .leading)
        }
    }

    /// The rungs: the band's top, the price, the band's foot. Only numbers the rail holds; no invented steps.
    private func ladder(_ p: TradingCardPrint) -> some View {
        let rail = p.rail
        let hi = rail?.high, lo = rail?.low, amt = p.item.amount
        let banded = hi != nil && lo != nil
        var rungs: [(String, Bool)] = []
        if banded, let hi { rungs.append((LiveBoardView.bidNumber(hi, compact: true), false)) }
        if let amt, amt > 0 { rungs.append((LiveBoardView.bidNumber(amt, compact: true), true)) }
        if banded, let lo { rungs.append((LiveBoardView.bidNumber(lo, compact: true), false)) }
        // No range: the price, then the specs the row carries, top to bottom.
        let specs: [CardFace.Stat] = banded ? [] : Array(p.stats.prefix(5))
        return VStack(spacing: k.mm(0.5)) {
            Text(banded ? (rail?.basis == .projected ? "EST" : "SALES") : (p.isLive ? "BID" : "ASK"))
                .font(k.font(1.3, .black, width: .expanded))
                .foregroundStyle(p.ink.mix(with: .white, by: 0.5))
            ForEach(Array(rungs.enumerated()), id: \.offset) { _, r in
                Text(r.0)
                    .font(k.font(r.1 ? 1.95 : 1.65, r.1 ? .black : .bold, width: .condensed))
                    .monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .foregroundStyle(r.1 ? .black : .white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, k.mm(0.8))
                    .background(r.1 ? AnyShapeStyle(p.ink.mix(with: .white, by: 0.45)) : AnyShapeStyle(.white.opacity(0.08)))
                    .overlay(alignment: .leading) {
                        if r.1 { Image(systemName: "arrowtriangle.right.fill").font(.system(size: k.mm(1.4))).offset(x: -k.mm(1.6)) }  // native-first-allow: printed 63x88 card (fixed ink and mm type)
                    }
            }
            ForEach(Array(specs.enumerated()), id: \.offset) { _, s in
                k.zone("bar", stat: s, VStack(spacing: 0) {
                    Text(s.label.uppercased()).font(k.font(1.1, .black, width: .expanded))
                        .foregroundStyle(p.ink.mix(with: .white, by: 0.5))
                    Text(s.value).font(k.font(1.45, .bold, width: .condensed)).foregroundStyle(.white)
                        .lineLimit(2).minimumScaleFactor(0.5).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, k.mm(0.6))
                .background(.white.opacity(0.06)))
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, k.mm(0.6))
        .accessibilityElement(children: .combine)
    }
}

// MARK: Tech (2014 anime CCG revival grammar)

/// A bevelled metal frame with cut corners over full-bleed art, a hex level, the name on a chamfered plate, a two-cell
/// panel for the price and the clock, and the stats as a row of hex cells.
private struct TechFrame: View {
    let k: CardKit
    let art: AnyView

    var body: some View {
        let p = k.print
        ZStack(alignment: .topLeading) {
            Color(red: 0.04, green: 0.05, blue: 0.07)  // native-first-allow: printed 63x88 card (fixed ink and mm type)
            art.artBox(k, 0, 0, 63, 60)
            LinearGradient(colors: [.clear, Color(red: 0.04, green: 0.05, blue: 0.07)], startPoint: .top, endPoint: .bottom)  // native-first-allow: printed 63x88 card (fixed ink and mm type)
                .allowsHitTesting(false)
                .box(k, 0, 48, 63, 12)
            // The metal frame, foiled.
            ChamferShape(cut: k.mm(4))
                .strokeBorder(LinearGradient(colors: [Color(white: 0.92), Color(white: 0.55), p.ink, Color(white: 0.85)],  // native-first-allow: printed 63x88 card (fixed ink and mm type)
                                             startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: k.mm(1.5))
                .cardFoil(p.foil, sheet: 98, moves: true)
                .allowsHitTesting(false)
                .box(k, 1, 1, 61, 86)

            // The type tab and the hex level.
            Text(p.phase.uppercased())
                .font(k.font(1.4, .black, width: .expanded))
                .foregroundStyle(.white)
                .padding(.horizontal, k.mm(1.6)).padding(.vertical, k.mm(0.4))
                .background(ChamferShape(cut: k.mm(0.8)).fill(p.isLive ? Color(red: 0.8, green: 0.15, blue: 0.1) : p.ink.mix(with: .black, by: 0.3)))  // native-first-allow: printed 63x88 card (fixed ink and mm type)
                .box(k, 13.5, 4.2, 30, 4, .leading)
            if let h = p.headline {
                k.zone("figure", VStack(spacing: -k.mm(0.4)) {
                    Text(h.value).font(k.font(2.6, .black, width: .condensed)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.5)
                    Text(h.label).font(k.font(1.3, .black, width: .expanded))
                }
                .foregroundStyle(.white)
                .frame(width: k.mm(10), height: k.mm(8.6))
                .background(HexShape().fill(p.ink.mix(with: .black, by: 0.35)))
                .overlay(HexShape().stroke(Color(white: 0.85), lineWidth: k.mm(0.4))))  // native-first-allow: printed 63x88 card (fixed ink and mm type)
                .box(k, 2.6, 2.6, 10, 8.6)
                .accessibilityLabel(Text("\(h.label) \(h.value)"))
            }

            // The name plate.
            k.name(
                HStack(spacing: k.mm(1.2)) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(p.name.uppercased())
                            .font(k.font(3.0, .heavy, width: .condensed))
                            .lineLimit(1).minimumScaleFactor(0.5)
                        if let y = p.year, !p.headlineIsYear {
                            Text(y).font(k.font(1.5, .bold, width: .expanded)).foregroundStyle(.white.opacity(0.7))
                        }
                    }
                    Spacer(minLength: 0)
                    if let m = p.make { MakeIdentityView(make: m, height: k.mm(3), maxWidth: k.mm(16)) }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, k.mm(2.4))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(ChamferShape(cut: k.mm(2)).fill(Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.92)))  // native-first-allow: printed 63x88 card (fixed ink and mm type)
                .overlay(ChamferShape(cut: k.mm(2)).stroke(p.ink.mix(with: .white, by: 0.3), lineWidth: k.mm(0.35)))
            )
            .box(k, 3.4, 51.5, 56.2, 8.6)

            // The two cells: price, clock (or where).
            HStack(spacing: k.mm(1)) {
                k.price(
                    VStack(alignment: .leading, spacing: 0) {
                        CardPriceLabel(item: p.item).font(k.font(1.5, .semibold)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                        Text(k.amountText).font(k.font(!p.hasAmountNumber ? 2 : 2.9, .heavy, width: .condensed)).monospacedDigit()
                            .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                        if let phrase = p.phrase {
                            Text(phrase).font(k.font(1.4)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .padding(.horizontal, k.mm(1.6))
                    .background(cell)
                )
                Group {
                    if k.hasClock {
                        k.clock(
                            VStack(alignment: .leading, spacing: 0) {
                                Text("ENDS").font(k.font(1.4, .black, width: .expanded)).foregroundStyle(.white.opacity(0.6))
                                CardClockText(item: p.item).font(k.font(2.3, .heavy, width: .condensed)).monospacedDigit()
                                    .foregroundStyle(Color(red: 1, green: 0.45, blue: 0.35)).lineLimit(1).minimumScaleFactor(0.6)  // native-first-allow: printed 63x88 card (fixed ink and mm type)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        )
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(p.item.source.uppercased()).font(k.font(1.4, .black, width: .expanded)).foregroundStyle(.white.opacity(0.6))
                            Text(p.item.location ?? p.note ?? p.phase).font(k.font(1.7, .semibold)).foregroundStyle(.white)
                                .lineLimit(2).minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, k.mm(1.6))
                .background(cell)
                .frame(width: k.mm(20))
            }
            .box(k, 3.4, 61.2, 56.2, 10)

            // The hex cells.
            HStack(spacing: k.mm(0.6)) {
                ForEach(Array(p.stats.prefix(4).enumerated()), id: \.offset) { _, s in
                    k.zone("bar", stat: s, VStack(spacing: -k.mm(0.2)) {
                        Text(s.label.uppercased()).font(k.font(1.15, .black, width: .expanded)).foregroundStyle(p.ink.mix(with: .white, by: 0.45))
                        Text(s.value).font(k.font(1.5, .bold, width: .condensed)).foregroundStyle(.white)
                            .lineLimit(1).minimumScaleFactor(0.5)
                    }
                    .padding(.horizontal, k.mm(2))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(HexShape().fill(.white.opacity(0.07)))
                    .overlay(HexShape().stroke(.white.opacity(0.25), lineWidth: 0.7)))
                }
                if p.stats.isEmpty, let note = p.note {
                    k.zone("flavor", Text(note).font(k.font(1.6)).foregroundStyle(.white.opacity(0.7)).lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading))
                }
            }
            .box(k, 3.4, 72.4, 56.2, 7.6)

            // Footer.
            HStack(spacing: k.mm(0.8)) {
                if let s = p.tierSymbol { Image(systemName: s) }
                k.built(Text(p.builtLine ?? p.setLine ?? p.phase).lineLimit(1))
                Spacer(minLength: k.mm(1))
                Text(p.inkName ?? p.item.source).lineLimit(1)
            }
            .font(k.font(1.4, .bold, width: .condensed))
            .foregroundStyle(.white.opacity(0.65))
            .box(k, 5, 81.4, 53, 3.2, .leading)
        }
    }

    private var cell: some View {
        ChamferShape(cut: k.mm(1.4)).fill(.white.opacity(0.06))
            .overlay(ChamferShape(cut: k.mm(1.4)).stroke(.white.opacity(0.22), lineWidth: 0.7))
    }
}

// MARK: House (the working group's skeleton B)

/// A 2 mm frame in the make's ink, the header strip (year, name, wordmark), a 6:5 photo, one move (the price and the
/// clock), three stats and the set line.
private struct HouseFrame: View {
    let k: CardKit
    let art: AnyView

    var body: some View {
        let p = k.print
        ZStack(alignment: .topLeading) {
            p.ink.mix(with: .black, by: 0.1)
            Color(white: 0.985).box(k, 2, 2, 59, 84)  // native-first-allow: printed 63x88 card (fixed ink and mm type)

            k.name(
                HStack(alignment: .firstTextBaseline, spacing: k.mm(1.4)) {
                    if let y = p.year { Text(y).font(k.font(4.2, .heavy)).monospacedDigit() }
                    Text(p.name).font(k.font(3.3, .semibold)).lineLimit(1).minimumScaleFactor(0.55)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.black.opacity(0.9))
            )
            .box(k, 3.4, 3, 44, 6.6, .leading)
            if let m = p.make {
                MakeIdentityView(make: m, height: k.mm(3.2), maxWidth: k.mm(12)).foregroundStyle(.black.opacity(0.85))
                    .box(k, 47.6, 4.6, 12, 3.4, .trailing)
            }

            art.artBox(k, 3, 10.6, 57, 47.5)

            k.price(
                HStack(alignment: .center, spacing: k.mm(1)) {
                    VStack(alignment: .leading, spacing: 0) {
                        CardPriceLabel(item: p.item).font(k.font(1.9, .semibold)).foregroundStyle(.black.opacity(0.55)).lineLimit(1)
                        HStack(alignment: .firstTextBaseline, spacing: k.mm(1)) {
                            Text(k.amountText).font(k.font(!p.hasAmountNumber ? 2.4 : 4.0, .bold)).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.6)
                            if let phrase = p.phrase {
                                Text(phrase).font(k.font(1.7)).foregroundStyle(.black.opacity(0.6)).lineLimit(1)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.black.opacity(0.9))
            )
            .box(k, 3.4, 59.4, 40, 9.4, .leading)
            if k.hasClock {
                k.clock(
                    HStack(spacing: k.mm(0.8)) {
                        Image(systemName: "clock")
                        CardClockText(item: p.item).monospacedDigit()
                    }
                    .font(k.font(2.0, .semibold))
                    .foregroundStyle(Color.red)
                )
                .box(k, 40, 59.4, 19.6, 9.4, .trailing)
            }

            Rectangle().fill(.black.opacity(0.12)).box(k, 3.4, 69.4, 56.2, 0.15)
            if counts(p).isEmpty {
                k.zone("flavor", Text(p.note ?? p.item.location ?? p.phase)
                    .font(k.font(1.8)).foregroundStyle(.black.opacity(0.65)).lineLimit(2))
                    .box(k, 3.4, 70.4, 56.2, 8.6, .leading)
            }
            HStack(spacing: 0) {
                ForEach(Array(counts(p).enumerated()), id: \.offset) { i, s in
                    if i > 0 { Rectangle().fill(.black.opacity(0.12)).frame(width: 0.6) }
                    k.zone(s.field == nil ? "counts" : "bar", stat: s, VStack(spacing: 0) {
                        Text(s.value).font(k.font(2.1, .semibold)).lineLimit(1).minimumScaleFactor(0.55)
                        Text(s.label).font(k.font(1.45)).foregroundStyle(.black.opacity(0.5))
                    }
                    .frame(maxWidth: .infinity))
                }
            }
            .foregroundStyle(.black.opacity(0.85))
            .box(k, 3.4, 70.4, 56.2, 8.6)
            Rectangle().fill(.black.opacity(0.12)).box(k, 3.4, 79.6, 56.2, 0.15)

            HStack(spacing: k.mm(0.8)) {
                Text(p.setLine ?? p.item.source).lineLimit(1)
                if let ink = p.inkName { Text("· \(ink)").lineLimit(1) }
                Spacer(minLength: k.mm(1))
                k.built(HStack(spacing: k.mm(0.5)) {
                    Text(NukeDisplay.joined([p.face?.cardNumber, p.builtLine]) ?? p.phase).lineLimit(1).monospacedDigit()
                    if let s = p.tierSymbol { Image(systemName: s) }
                })
            }
            .font(k.font(1.45, .medium))
            .foregroundStyle(.black.opacity(0.55))
            .box(k, 3.4, 80.6, 56.2, 4, .leading)
        }
    }

    /// Z8: the working group's three counts (Photos · Seen · VIN) when the reader has them; else the row's specs.
    private func counts(_ p: TradingCardPrint) -> [CardFace.Stat] {
        if let c = p.face?.counts, !c.isEmpty { return c }
        var out = Array(p.stats.prefix(3))
        if out.isEmpty, let h = p.headline, h.label != "YR" { out.append(.init(label: h.label, value: h.value)) }
        return out
    }
}

// MARK: Arcane (fantasy TCG creature-frame grammar)

/// A black border, a frame in the make's ink, a rounded title bar with the rarity pips, the art box, the type line
/// with a set mark coloured by tier, the rules box (price, clock, flavour) and a horsepower/torque box when both are
/// known.
private struct ArcaneFrame: View {
    let k: CardKit
    let art: AnyView

    var body: some View {
        let p = k.print
        ZStack(alignment: .topLeading) {
            Color.black
            RoundedRectangle(cornerRadius: k.mm(1.2))
                .fill(LinearGradient(colors: [p.ink.mix(with: .white, by: 0.15), p.ink.mix(with: .black, by: 0.35)],
                                     startPoint: .top, endPoint: .bottom))
                .box(k, 3, 3, 57, 82)

            k.name(
                HStack(spacing: k.mm(1)) {
                    Text(p.name).font(k.font(2.9, .bold, .serif)).lineLimit(1).minimumScaleFactor(0.55)
                    Spacer(minLength: 0)
                    if let y = p.shortYear { pip(y) }
                }
                .foregroundStyle(.black)
                .padding(.horizontal, k.mm(1.8))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Capsule().fill(p.ink.mix(with: .white, by: 0.7)))
                .overlay(Capsule().stroke(.black.opacity(0.5), lineWidth: 0.8))
            )
            .box(k, 4.2, 4.2, 54.6, 5.6)

            art.artBox(k, 5.2, 10.8, 52.6, 39)
            Rectangle().strokeBorder(.black.opacity(0.7), lineWidth: 1).allowsHitTesting(false).box(k, 5.2, 10.8, 52.6, 39)

            HStack(spacing: k.mm(1)) {
                k.zone("type", Text("Vehicle — " + [p.makeName, p.headlineIsYear ? nil : p.year].compactMap { $0 }.joined(separator: " "))
                    .font(k.font(2.0, .bold, .serif)).lineLimit(1).minimumScaleFactor(0.6))
                Spacer(minLength: 0)
                Image(systemName: p.tierSymbol ?? "circle.fill")
                    .font(.system(size: k.mm(2.4)))  // native-first-allow: printed 63x88 card (fixed ink and mm type)
                    .foregroundStyle(markColor(p.foil?.tier))
            }
            .foregroundStyle(.black)
            .padding(.horizontal, k.mm(1.8))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Capsule().fill(p.ink.mix(with: .white, by: 0.7)))
            .overlay(Capsule().stroke(.black.opacity(0.5), lineWidth: 0.8))
            .box(k, 4.2, 50.6, 54.6, 5)

            VStack(alignment: .leading, spacing: k.mm(0.8)) {
                k.price(
                    HStack(alignment: .firstTextBaseline, spacing: k.mm(1)) {
                        CardPriceLabel(item: p.item).font(k.font(1.9, .bold, .serif))
                        Text("—")
                        Text(k.amountText).font(k.font(2.1, .bold, .serif)).monospacedDigit()
                        Spacer(minLength: 0)
                    }
                    .lineLimit(1).minimumScaleFactor(0.7)
                )
                if let phrase = p.phrase { Text(phrase + ".").font(k.font(1.8, .regular, .serif)) }
                if k.hasClock {
                    k.clock(HStack(spacing: k.mm(0.8)) {
                        Text("At the hammer:").font(k.font(1.8, .semibold, .serif))
                        CardClockText(item: p.item).font(k.font(1.8, .regular, .serif)).monospacedDigit()
                    })
                }
                // The rules text: one spec a line, each its own zone, under its own name.
                ForEach(Array(p.stats.prefix(4).enumerated()), id: \.offset) { _, s in
                    k.zone("bar", stat: s, HStack(alignment: .firstTextBaseline, spacing: k.mm(1)) {
                        Text(s.label).font(k.font(1.6, .semibold, .serif))
                        Text(s.value).font(k.font(1.6, .regular, .serif)).lineLimit(1).minimumScaleFactor(0.6)
                        Spacer(minLength: 0)
                    })
                    .foregroundStyle(.black.opacity(0.78))
                }
                if let note = p.note {
                    k.zone("flavor", Text(note).font(k.font(1.7, .regular, .serif, italic: true)).foregroundStyle(.black.opacity(0.7))
                        .lineLimit(2))
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.black.opacity(0.9))
            .padding(k.mm(1.8))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(red: 0.96, green: 0.94, blue: 0.9))  // native-first-allow: printed 63x88 card (fixed ink and mm type)
            .box(k, 5.2, 56.4, 52.6, 24.4)

            if let hp = p.face?.horsepower, let tq = p.face?.torque {
                k.zone("pt", Text("\(hp)/\(tq)")
                    .font(k.font(2.4, .bold, .serif)).monospacedDigit()
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: k.mm(0.8)).fill(p.ink.mix(with: .white, by: 0.7)))
                    .overlay(RoundedRectangle(cornerRadius: k.mm(0.8)).stroke(.black.opacity(0.5), lineWidth: 0.8)))
                    .box(k, 46, 78.6, 12, 4.6)
                    .accessibilityLabel(Text("\(hp) horsepower, \(tq) pound-feet"))
            }

            HStack(spacing: k.mm(0.8)) {
                k.built(Text(p.builtLine ?? p.setLine ?? p.item.source).lineLimit(1))
                Spacer(minLength: 0)
            }
            .font(k.font(1.35, .semibold))
            .foregroundStyle(.white.opacity(0.75))
            .box(k, 5, 84.4, 40, 2.6, .leading)
        }
    }

    private func pip(_ t: String) -> some View {
        Text(t).font(k.font(1.5, .heavy)).foregroundStyle(.black)
            .frame(width: k.mm(4.4), height: k.mm(4.4))
            .background(Circle().fill(Color(white: 0.85)))  // native-first-allow: printed 63x88 card (fixed ink and mm type)
            .overlay(Circle().stroke(.black.opacity(0.4), lineWidth: 0.6))
    }

    private func markColor(_ tier: String?) -> Color {
        switch tier {
        case "uncommon": return Color(white: 0.75)  // native-first-allow: printed 63x88 card (fixed ink and mm type)
        case "rare": return Color(red: 0.85, green: 0.68, blue: 0.25)  // native-first-allow: printed 63x88 card (fixed ink and mm type)
        case "ultra", "grail", "one_off": return Color(red: 0.92, green: 0.38, blue: 0.12)  // native-first-allow: printed 63x88 card (fixed ink and mm type)
        default: return .black
        }
    }
}

// MARK: Gallery

/// Every frame on the same car, side by side: the trimming view.
struct TradingCardGallery: View {
    let print: TradingCardPrint
    let photoURL: URL?

    var body: some View {
        VStack(spacing: 0) {
        ScrollView(.horizontal) {
            LazyHStack(spacing: NukeSpace.lg) {
                ForEach(TradingCardFrame.allCases) { frame in
                    VStack(spacing: NukeSpace.sm) {
                        TradingCard(frame: frame, print: print) {
                            NukePhoto(url: photoURL, maxPixel: 1280).cardFoil(print.foil, sheet: 0)
                        }
                        .frame(width: 300)
                        Text(frame.name).font(.nukeDetail).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(NukeSpace.lg)
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .fixedSize(horizontal: false, vertical: true)
        CardZoneList(print: print)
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
        case "state": return face?.trim != nil ? .record(field: "trim") : .record(field: "canonical_body_style")
        case "cost", "mana": return .record(field: "year")
        case "combo": return .record(field: "torque")
        case "pt": return .record(field: "horsepower")
        default: return .reader
        }
    }
}

extension TradingCardPrint {
    /// The value this car's card printed in a zone, or nil when it printed none.
    func zoneValue(_ zone: String) -> String? {
        switch zone {
        case "state": return NukeDisplay.joined([face?.kindLine, phase])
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
        case "flavor": return note ?? item.location
        case "set": return NukeDisplay.joined([setLine, face?.cardNumber, builtLine])
        case "cost", "mana": return year
        case "combo": return face?.torque.map { "\($0) lb-ft" }
        case "pt": return face.flatMap { f in f.horsepower.flatMap { hp in f.torque.map { "\(hp) hp / \($0) lb-ft" } } }
        case "type": return "Vehicle — " + [makeName, year].compactMap { $0 }.joined(separator: " ")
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
    let print: TradingCardPrint
    let u: CGFloat
    let close: () -> Void

    @Environment(\.openURL) private var openURL
    @State private var rule: CardZoneRule?
    @State private var prov: FieldProvenance?
    @State private var provFailed = false
    @State private var loaded = false

    private var source: CardZoneSource { CardZoneSource.of(tap, face: print.face) }
    private var value: String? { tap.stat.map { "\($0.label) \($0.value)" } ?? print.zoneValue(tap.zone) }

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
            let f = print.face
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
            line("Source", rule?.reader ?? "The card's reader")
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

    private func load() async {
        loaded = false
        prov = nil
        provFailed = false
        rule = CardZoneRules.rule(tap.zone, frame: frame, in: await CardZoneRules.all())
        if case .record(let field) = source, let vid = print.item.vehicleId {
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
