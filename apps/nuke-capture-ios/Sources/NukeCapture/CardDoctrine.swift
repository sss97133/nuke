// CardDoctrine.swift — the card's zone doctrine as the phone draws it: the engagement row, the state plate's palette
// and the market panel's position sentence.
//
// Skylar, 2026-12-04: "the zones are supposed to be doctrined and established concepts before they are used"; "the
// live and counter seem like they should be together"; "the price ... should be showing the band not just the price.
// we want to know if its performing well or not"; "none of the essential engagement metrics are visible"; "absolutely
// no repeat data allowed on a card". The rules are rows (migration 20261204131500_card_zone_doctrine_and_lot_engagement:
// card_zone_doctrine, card_zone_palettes, card_zone_datums, card_lot_engagement). The phone reads them; until the
// palette rows arrive it prints the built-in copy of the same rows. Every figure is a reader's: the phone places the
// bid against the band's three marks by comparison only and computes no number.

import SwiftUI

// MARK: Engagement (card_lot_engagement)

/// One lot's engagement: its own BaT thread folded to counts, and the venue page's views and watchers.
struct CardLotEngagement: Decodable, Equatable, Sendable {
    let vehicleId: UUID
    let bids: Int?
    let bids24h: Int?
    let bidders: Int?
    let comments: Int?
    let comments24h: Int?
    let questions: Int?
    let sellerReplies: Int?
    let lastPostedAt: String?
    let threadReadAt: String?
    let views: Int?
    let watchers: Int?
    let watchRate: Double?
    let pageBasis: String?
    /// When the venue page's views and watchers were read (the reader's page_read_at).
    var pageReadAt: String? = nil

    enum CodingKeys: String, CodingKey {
        case vehicleId = "vehicle_id", bids, bids24h = "bids_24h", bidders, comments, comments24h = "comments_24h"
        case questions, sellerReplies = "seller_replies", lastPostedAt = "last_posted_at", threadReadAt = "thread_read_at"
        case views, watchers, watchRate = "watch_rate", pageBasis = "page_basis", pageReadAt = "page_read_at"
    }

    /// The doctrine's absence rule: a lot with no thread rows and no page counts yields the row to the specs.
    var isEmpty: Bool { threadReadAt == nil && watchers == nil && views == nil }

    /// The four cells, in the doctrine's order: bids, bidders, comments, watching. A cell whose reader has nothing
    /// prints a dash, never a zero it did not read.
    var cells: [Cell] {
        let thread = threadReadAt != nil
        return [
            Cell(key: "bids", label: "Bids", value: thread ? (bids?.formatted() ?? "–") : "–",
                 sub: thread && bids != nil ? bids24h.flatMap { $0 > 0 ? "+\($0.formatted()) 24h" : nil } : nil),
            Cell(key: "bidders", label: "Bidders", value: thread ? (bidders?.formatted() ?? "–") : "–", sub: nil),
            Cell(key: "comments", label: "Comments", value: thread ? (comments?.formatted() ?? "–") : "–",
                 sub: thread && comments != nil ? questions.flatMap { $0 > 0 ? "\($0.formatted()) Q" : nil } : nil),
            Cell(key: "watchers", label: "Watching", value: watchers?.formatted() ?? "–",
                 sub: watchRate.map { Self.percent($0) + " of views" }),
        ]
    }

    /// The panel must expand the exact row that was visible, including the
    /// separate clocks for the discussion and the page. A zero needs a read.
    func evidence(for id: UUID?) -> String? {
        guard id == vehicleId, !isEmpty else { return nil }
        var lines = cells.filter { $0.value != "–" }.map { "\($0.value) \($0.label.lowercased())" }
        if let thread = ProfileClock.date(threadReadAt) {
            lines.append("Discussion · " + thread.formatted(date: .abbreviated, time: .shortened))
        }
        if let page = ProfileClock.date(pageReadAt) {
            lines.append("Page · " + page.formatted(date: .abbreviated, time: .shortened))
        }
        if let basis = NukeDisplay.text(pageBasis) { lines.append(basis) }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    struct Cell: Equatable, Identifiable {
        let key: String, label: String, value: String, sub: String?
        var id: String { key }
    }

    /// The reader's watch rate as a percent ("4.1%"): formatting only.
    static func percent(_ rate: Double) -> String {
        rate.formatted(.percent.precision(.fractionLength(rate < 0.1 ? 1 : 0)))
    }
}

@MainActor
enum CardEngagementReads {
    private static let reader = VehicleBatchRead<CardLotEngagement>(rpc: "card_lot_engagement") { $0.vehicleId }
    /// `maxAge` is how old a cached row may be: an hour for a card, seconds for a screen following a live lot.
    static func row(_ vehicleId: UUID?, maxAge: TimeInterval = 3600) async -> CardLotEngagement? {
        await reader.row(vehicleId?.uuidString, maxAge: maxAge)
    }
    static func prefetch(_ vehicleIds: [UUID]) { reader.prefetch(vehicleIds.map(\.uuidString)) }
}

// MARK: Palettes (card_zone_palettes)

struct CardZonePalette: Decodable, Equatable, Sendable {
    let palette_key: String
    let case_key: String
    let fill_hex: String?
    let ink_hex: String
    let accent_hex: String?
}

@MainActor
enum CardZonePalettes {
    private(set) static var table: [CardZonePalette]?
    private static var loading: Task<[CardZonePalette], Never>?

    static func load() async -> [CardZonePalette] {
        if let table { return table }
        if let loading { return await loading.value }
        let t = Task { () -> [CardZonePalette] in
            (try? await SupabaseService.client.from("card_zone_palettes")
                .select("palette_key,case_key,fill_hex,ink_hex,accent_hex")
                .is("retired_at", value: nil)
                .execute().value) ?? []
        }
        loading = t
        let rows = await t.value
        loading = nil
        if !rows.isEmpty { table = rows }
        return table ?? builtIn
    }

    nonisolated static func row(_ palette: String, _ key: String, in rows: [CardZonePalette]) -> CardZonePalette? {
        rows.first { $0.palette_key == palette && $0.case_key == key }
            ?? builtIn.first { $0.palette_key == palette && $0.case_key == key }
    }

    /// The state and band rows of migration 20261204131500, value for value.
    nonisolated static let builtIn: [CardZonePalette] = [
        .init(palette_key: "state", case_key: "live", fill_hex: "#B3261E", ink_hex: "#FFFFFF", accent_hex: "#FFB4A9"),
        .init(palette_key: "state", case_key: "final_day", fill_hex: "#E8590C", ink_hex: "#FFFFFF", accent_hex: "#FFE066"),
        .init(palette_key: "state", case_key: "live_no_reserve", fill_hex: "#B3261E", ink_hex: "#FFFFFF", accent_hex: "#FFE066"),
        .init(palette_key: "state", case_key: "ended", fill_hex: "#3A3A3C", ink_hex: "#FFFFFF", accent_hex: "#AEAEB2"),
        .init(palette_key: "state", case_key: "for_sale", fill_hex: "venue_ink", ink_hex: "#FFFFFF", accent_hex: "#FFFFFF"),
        .init(palette_key: "state", case_key: "status_unknown", fill_hex: "#3A3A3C", ink_hex: "#FFFFFF", accent_hex: "#FFD60A"),
        .init(palette_key: "band", case_key: "below_low", fill_hex: nil, ink_hex: "#FFFFFF", accent_hex: "#64D2FF"),
        .init(palette_key: "band", case_key: "low_half", fill_hex: nil, ink_hex: "#FFFFFF", accent_hex: "#5AC8FA"),
        .init(palette_key: "band", case_key: "high_half", fill_hex: nil, ink_hex: "#FFFFFF", accent_hex: "#FFD60A"),
        .init(palette_key: "band", case_key: "above_high", fill_hex: nil, ink_hex: "#FFFFFF", accent_hex: "#FF9F0A"),
        .init(palette_key: "band", case_key: "no_band", fill_hex: nil, ink_hex: "#FFFFFF", accent_hex: "#8E8E93"),
    ]

    /// The state palette's case for a card at `now`: the state mark's key, or final_day for an open lot with under
    /// 24 hours left (the doctrine's state rule).
    nonisolated static func stateCase(_ item: ExploreFeedItem, now: Date) -> String {
        let key = CardStatePick.key(item, now: now)
        if key == CardStatePick.live || key == CardStatePick.liveNoReserve,
           let ends = item.endsAt, ends.timeIntervalSince(now) < 24 * 3600 { return "final_day" }
        return key
    }

    /// A palette hex as a colour; "make_ink" and "venue_ink" are the ink the caller passes (the venue's, else the
    /// make's).
    nonisolated static func color(_ hex: String?, makeInk: Color) -> Color? {
        guard let hex else { return nil }
        if hex == "make_ink" || hex == "venue_ink" { return makeInk }
        return Color(hex: hex)  // native-first-allow: printed 63x88 card (ink from card_zone_palettes rows)
    }
}

// MARK: Where the price sits (card_zone_palettes 'band' cases)

extension CardAnalysis {
    /// Where the bid or ask sits against the range's low, middle and high marks, by comparison only.
    enum Position: String { case belowLow = "below_low", lowHalf = "low_half", highHalf = "high_half", aboveHigh = "above_high" }

    var position: Position? {
        guard let at else { return nil }
        if at < low { return .belowLow }
        if at > high { return .aboveHigh }
        if let mid { return at < mid ? .lowHalf : .highHalf }
        return nil
    }

    /// The marks' names in the range's own terms.
    private var cohort: String {
        switch basis {
        case .estimate: return "model 32"
        case .band, .ask: return lead.replacingOccurrences(of: " similar sales", with: "").replacingOccurrences(of: " sales", with: "") + " similar sales"
        }
    }

    /// One sentence placing the price: "Under the low end of 73 similar sales". Nil before the first bid.
    var verdict: String? {
        guard let position else { return nil }
        let who = basis == .ask ? "Ask" : "Bid"
        switch (position, basis) {
        case (.belowLow, .estimate): return "\(who) below the estimate's 80% range"
        case (.aboveHigh, .estimate): return "\(who) above the estimate's 80% range"
        case (.lowHalf, .estimate): return "\(who) inside the range, under the estimate"
        case (.highHalf, .estimate): return "\(who) inside the range, over the estimate"
        case (.belowLow, _): return "\(who) under the low end of \(cohort)"
        case (.aboveHigh, _): return "\(who) over the high end of \(cohort)"
        case (.lowHalf, _): return "\(who) between the low end and the median of \(cohort)"
        case (.highHalf, _): return "\(who) between the median and the high end of \(cohort)"
        }
    }
}

// MARK: The engagement row

/// Four cells on the frame's stock: label in the make's ink, the count, and its second figure under it. Each cell is
/// one zone ('engagement') and opens the activity panel.
struct CardEngagementRow: View {
    let k: CardKit
    let e: CardLotEngagement
    let labelInk: Color
    let stroke: Color

    var body: some View {
        HStack(spacing: k.mm(0.6)) {
            ForEach(e.cells) { c in
                VStack(spacing: 0) {
                    // Standard width, not expanded: at 340 pt a card millimetre is ~5.4 pt and the kit's 10.5 pt floor
                    // outgrows a 13 mm cell; the word scales to the label role's floor rather than being cut.
                    Text(c.label.uppercased()).font(k.font(1.2, .black)).foregroundStyle(labelInk)
                        .lineLimit(1).minimumScaleFactor(0.75).allowsTightening(true)
                    Text(c.value).font(k.font(2.0, .heavy, width: .condensed)).monospacedDigit().foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.85)
                    Text(c.sub ?? " ").font(k.font(1.15, .semibold, width: .condensed)).monospacedDigit()
                        .foregroundStyle(.white.opacity(0.62)).lineLimit(1).minimumScaleFactor(0.85)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(HexShape().fill(.white.opacity(0.07)).printInk(k, mottle: 0.0, tooth: 0.08, seed: 8))
                .overlay(HexShape().stroke(stroke, lineWidth: max(0.6, k.mm(0.15))))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(NukeDisplay.joined([c.label, c.value, c.sub]) ?? c.label))
            }
        }
        .modifier(CardZoneWrap(k: k, key: "engagement"))
    }
}

/// Wraps a view as one tappable zone of the kit.
struct CardZoneWrap: ViewModifier {
    let k: CardKit
    let key: String
    func body(content: Content) -> some View { k.zone(key, content) }
}

// MARK: Venue inks (card_venue_inks)

/// One venue's ink, read from the saturated pixels of its own mark; the card stock takes it.
struct CardVenueInk: Decodable, Equatable, Sendable {
    let mark_file: String
    let ink_hex: String
}

@MainActor
enum CardVenueInks {
    private(set) static var table: [CardVenueInk]?
    private static var loading: Task<[CardVenueInk], Never>?

    static func load() async -> [CardVenueInk] {
        if let table { return table }
        if let loading { return await loading.value }
        let t = Task { () -> [CardVenueInk] in
            (try? await SupabaseService.client.from("card_venue_inks")
                .select("mark_file,ink_hex")
                .is("retired_at", value: nil)
                .execute().value) ?? []
        }
        loading = t
        let rows = await t.value
        loading = nil
        if !rows.isEmpty { table = rows }
        return table ?? builtIn
    }

    /// The venue's ink for a feed item: its mark file (the logo URL's file name) looked up in the rows. A venue whose
    /// mark has no saturated colour has no row: nil, and the card keeps the make's ink.
    nonisolated static func ink(for item: ExploreFeedItem, in rows: [CardVenueInk]) -> Color? {
        guard let url = item.sourceLogoURL else { return nil }
        let file = url.deletingPathExtension().lastPathComponent
        let hex = (rows.first { $0.mark_file == file } ?? builtIn.first { $0.mark_file == file })?.ink_hex
        return hex.flatMap { Color(hex: $0) }  // native-first-allow: printed 63x88 card (ink from card_venue_inks rows)
    }

    /// The registered inks, available on the first frame.
    nonisolated static let builtIn: [CardVenueInk] = [
        .init(mark_file: "cars-and-bids", ink_hex: "#4AD291"),
        .init(mark_file: "gr-auto-gallery", ink_hex: "#D24446"),
        .init(mark_file: "craigslist", ink_hex: "#8B12CB"),
        .init(mark_file: "facebook_marketplace", ink_hex: "#0866FE"),
        .init(mark_file: "ebay-motors", ink_hex: "#FCB401"),
        .init(mark_file: "ksl", ink_hex: "#0D73DA"),
        .init(mark_file: "mecum", ink_hex: "#FEF300"),
        .init(mark_file: "barrett-jackson", ink_hex: "#C22127"),
        .init(mark_file: "classiccars-com", ink_hex: "#83090A"),
        .init(mark_file: "gateway-classic-cars", ink_hex: "#CA181E"),
        .init(mark_file: "streetside-classics", ink_hex: "#004B8C"),
        .init(mark_file: "pcarmarket", ink_hex: "#CD2127"),
        .init(mark_file: "collecting-cars", ink_hex: "#3A82F6"),
        .init(mark_file: "hemmings", ink_hex: "#006341"),
    ]
}

// MARK: Density (card_density_steps × card_zone_doctrine.density_rank)

/// One size step: a card drawn at `min_pt_per_mm` or more (width in pt / 63) prints zones ranked up to
/// `max_density_rank`; `compact_analysis` prints the band as its bar alone.
struct CardDensityStep: Decodable, Equatable, Sendable {
    let step_key: String
    let min_pt_per_mm: Double
    let max_density_rank: Int
    let compact_analysis: Bool
}

private struct CardZoneRankRow: Decodable, Sendable {
    let zone_key: String
    let density_rank: Int
}

@MainActor
enum CardDensity {
    struct Rules: Sendable, Equatable {
        var steps: [CardDensityStep]
        var ranks: [String: Int]
    }
    private(set) static var table: Rules?
    private static var loading: Task<Rules?, Never>?

    static func load() async -> Rules {
        if let table { return table }
        if let loading { return await loading.value ?? builtIn }
        let t = Task { () -> Rules? in
            async let s: [CardDensityStep]? = try? await SupabaseService.client.from("card_density_steps")
                .select("step_key,min_pt_per_mm,max_density_rank,compact_analysis").execute().value
            async let r: [CardZoneRankRow]? = try? await SupabaseService.client.from("card_zone_doctrine")
                .select("zone_key,density_rank").execute().value
            guard let steps = await s, !steps.isEmpty, let ranks = await r, !ranks.isEmpty else { return nil }
            return Rules(steps: steps, ranks: Dictionary(ranks.map { ($0.zone_key, $0.density_rank) }, uniquingKeysWith: min))
        }
        loading = t
        let rules = await t.value
        loading = nil
        if let rules { table = rules }
        return table ?? builtIn
    }

    /// The step for a card `u` points to the millimetre wide: the largest step whose floor it meets.
    nonisolated static func step(u: CGFloat, in rules: Rules) -> CardDensityStep {
        rules.steps.filter { Double(u) >= $0.min_pt_per_mm }.max { $0.min_pt_per_mm < $1.min_pt_per_mm }
            ?? rules.steps.min { $0.min_pt_per_mm < $1.min_pt_per_mm }
            ?? builtIn.steps[0]
    }

    /// Fallback for the registered density steps and the latest doctrine ranks.
    nonisolated static let builtIn = Rules(
        steps: [
            .init(step_key: "full", min_pt_per_mm: 4.6, max_density_rank: 9, compact_analysis: false),
            .init(step_key: "mid", min_pt_per_mm: 3.6, max_density_rank: 5, compact_analysis: false),
            .init(step_key: "thumb", min_pt_per_mm: 0, max_density_rank: 2, compact_analysis: true),
        ],
        ranks: ["art": 1, "state": 1, "name": 1, "price": 1, "source": 1, "analysis": 2, "engagement": 3, "figure": 3,
                "make": 4, "location": 5, "specs": 6, "set": 7]
    )
}

extension CardKit {
    /// The size step this card is drawn at.
    var densityStep: CardDensityStep { CardDensity.step(u: u, in: density) }
    /// Whether a doctrine zone prints at this card's size (an unranked zone prints only on a full-size card).
    func prints(_ zone: String) -> Bool { (density.ranks[zone] ?? 9) <= densityStep.max_density_rank }
}

// MARK: Art (card_zone_doctrine.photo_fit)

/// How the art zone lays a photo into its window: the art row's `photo_fit`. One cached read; the built-in copy
/// (the row of migration 20261204190500) holds until the table answers or when the read fails.
enum CardArtFit: String, Sendable {
    /// The whole photo inside the window, centred, the card stock showing in what is left over.
    case fit
    /// The photo covers the window and what does not fit is cut off.
    case fill

    nonisolated static let builtIn: CardArtFit = .fit

    /// The art row's value; nil when no art row states one this build knows.
    nonisolated static func decode(_ rows: [Row]) -> CardArtFit? {
        rows.first { $0.zone_key == "art" }?.photo_fit.flatMap(CardArtFit.init(rawValue:))
    }

    struct Row: Decodable, Sendable {
        let zone_key: String
        let photo_fit: String?
    }

    @MainActor private(set) static var table: CardArtFit?
    @MainActor private static var loading: Task<CardArtFit?, Never>?

    @MainActor static func load() async -> CardArtFit {
        if let table { return table }
        if let loading { return await loading.value ?? builtIn }
        let t = Task { () -> CardArtFit? in
            let rows: [Row]? = try? await SupabaseService.client.from("card_zone_doctrine")
                .select("zone_key,photo_fit").eq("zone_key", value: "art").execute().value
            return decode(rows ?? [])
        }
        loading = t
        let read = await t.value
        loading = nil
        if let read { table = read }
        return table ?? builtIn
    }
}

extension View {
    /// The card's art slot: the photos in it are laid in the way the art zone's doctrine says, on the frame's stock.
    func cardArt(_ fit: CardArtFit, stock: Color) -> some View {
        environment(\.nukePhotoWholeSubject, fit == .fit).environment(\.nukePhotoMatte, stock)
    }
}

// MARK: Cohort (card_cohort: the set the data places the car in, its cabinet and its earned dress)

/// One car's cohort row. The set is never a name we give it: `cohortLabel` is the cohort's own definition (price
/// bucket · decade · body) and changes as the car's data changes; `cabinet` 1 is the top case, 5 the commons.
struct CardCohort: Decodable, Equatable, Sendable {
    let vehicleId: UUID
    let cohortKey: String
    let cohortLabel: String
    let cabinet: Int
    let cabinetLabel: String
    let dressTier: String
    let pointsTotal: Int?
    struct Point: Decodable, Equatable, Sendable {
        let key: String?
        enum CodingKeys: String, CodingKey { case key = "case" }
    }
    var points: [String: Point]? = nil
    var asOf: String? = nil

    enum CodingKeys: String, CodingKey {
        case vehicleId = "vehicle_id", cohortKey = "cohort_key", cohortLabel = "cohort_label", cabinet
        case asOf = "as_of", points, cabinetLabel = "cabinet_label", dressTier = "dress_tier", pointsTotal = "points_total"
    }
}

@MainActor
enum CardCohortReads {
    private static let reader = VehicleBatchRead<CardCohort>(rpc: "card_cohort") { $0.vehicleId }
    static func row(_ vehicleId: UUID?) async -> CardCohort? { await reader.row(vehicleId?.uuidString) }
    static func prefetch(_ vehicleIds: [UUID]) { reader.prefetch(vehicleIds.map(\.uuidString)) }
}
