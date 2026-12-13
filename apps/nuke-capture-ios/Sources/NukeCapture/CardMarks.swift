// CardMarks.swift — what a printed card's zones open, the state mark it prints, and its analysis line.
//
// Skylar, 2026-12-04: "i need to see source logos state logos i need the auctions to show more canalysis type data all
// zones must be clickable". Three pieces, each a rule row the phone renders, never a value the phone decides:
//   • every zone key a frame prints (TradingCardFrame.printedZones) has one route (CardZoneKey.route): the profile, the
//     zone's panel, the source sheet, the why sheet or the clock sheet. CardKit.zone asserts in DEBUG that a frame only
//     prints keys it declares, and CardZoneRoutingTests checks the declarations against the frames' source.
//   • the state mark (card_state_marks): the word and SF Symbol for the lot's state, picked by CardStatePick (pure).
//     The rows are read like card_frame_zones; until they arrive, or when the read fails or is empty, the built-in
//     copy of the same five rows prints, so a card never waits on the table for its state.
//   • the analysis line (card_frame_zones 'analysis'): model 32's finish estimate and its range (live_finish_estimates,
//     fresh board only), else the lot's similar-sales band (market_pulse_live band_p10..p90, band_comps), else an
//     ask's sold slice (classified_ask_board AskPosition, the rail's gate). The phone places a marker on a bar; it
//     computes no figure. Nothing to show, no line.

import SwiftUI

// MARK: Zone keys and their routes

/// Every zone a printed card can carry (card_frame_zones.zone_key). A key the enum lacks cannot be printed.
enum CardZoneKey: String, CaseIterable {
    case state, name, figure, art, credit, move, move2, bar, counts, flavor, set
    case seller, title, cylinders, source, analysis, make
    case info, level, cost, mana, combo, pt, type
    case engagement, specs, location, imprint
}

/// Where a tap on a zone goes. The photo pager's page bar and counter are not zones: they sit over the art with hit
/// testing off so the pager pages (PR #4452).
enum CardZoneRoute: Equatable {
    /// The vehicle profile.
    case profile
    /// The price's evidence (the why sheet, else the bid reading); the move panel when the card has no price door.
    case price
    /// The why sheet (the analysis behind the line); the price door, else the zone's panel, when it is not wired.
    case why
    /// The clock sheet on a live lot with a running clock; the zone's panel otherwise.
    case clock
    /// The source sheet (the venue's mark, the kind of record, the original listing).
    case source
    /// The zone's own panel in place: the value, its rule row, its source and grade.
    case panel
    /// The county sheet: the car's county on a small map and its folded numbers (card_county); the zone's panel when
    /// the card has no sheet host or no vehicle.
    case county
}

extension CardZoneKey {
    /// The one route for each key. Exhaustive: a new key does not compile without one.
    var route: CardZoneRoute {
        switch self {
        case .name, .art: return .profile
        case .move: return .price
        case .analysis: return .why
        case .move2: return .clock
        case .source, .credit: return .source
        case .location: return .county
        case .state, .figure, .bar, .counts, .flavor, .set, .seller, .title, .cylinders, .make, .info, .level, .cost,
             .mana, .combo, .pt, .type, .engagement, .specs, .imprint:
            return .panel
        }
    }
}

extension TradingCardFrame {
    /// Every zone this frame can print, including the spec cells' dynamic keys (CardFace.zone(of:)). CardKit.zone
    /// asserts in DEBUG that nothing else prints.
    var printedZones: Set<CardZoneKey> {
        let specs: Set<CardZoneKey> = [.bar, .counts, .seller, .title, .cylinders]
        let every: Set<CardZoneKey> = [.state, .name, .art, .move, .move2, .flavor, .set, .source, .analysis, .make,
                                       .location, .imprint]
        switch self {
        case .creature: return every.union(specs).union([.figure, .info, .credit, .engagement])
        case .battle: return every.union(specs).union([.figure, .cost, .combo, .engagement])
        case .stages: return every.union(specs).union([.level, .engagement])
        case .tech: return every.union(specs).union([.figure, .engagement, .specs])
        case .house: return every.union(specs)
        case .arcane: return every.union(specs).union([.mana, .type, .pt, .engagement])
        case .graded: return specs.union([.state, .name, .art, .move, .move2, .source, .set, .make, .imprint, .engagement])
        }
    }
}

// MARK: State marks

/// One row of card_state_marks: the word and SF Symbol a card prints for its state, and the rule that picks it.
struct CardStateMark: Decodable, Equatable, Sendable, Identifiable {
    let state_key: String
    let ord: Int
    let label: String
    let symbol: String
    let rule: String
    let reader: String
    let reasoning: String
    var id: String { state_key }
}

/// Which state a card is in. Pure, so the rule is unit-tested (CardStateMarkTests); the rows say the same in words.
enum CardStatePick {
    static let statusUnknown = "status_unknown"
    static let liveNoReserve = "live_no_reserve"
    static let live = "live"
    static let ended = "ended"
    static let forSale = "for_sale"

    /// liveStatusUnavailable → status unknown; an ask → for sale; a lot past its end → ended; an open lot → live, or
    /// live with no reserve. A lot on the open board with no end time recorded is open (the board lists it).
    static func key(_ item: ExploreFeedItem, now: Date) -> String {
        if item.liveStatusUnavailable { return statusUnknown }
        switch item.kind {
        case .classified: return forSale
        case .live:
            if let ends = item.endsAt, ends <= now { return ended }
            return item.noReserve ? liveNoReserve : live
        }
    }
}

/// card_state_marks, read once per launch like card_frame_zones. `current` is the table's rows once read, else the
/// built-in copy of the same rows (a failed or empty read never replaces it, and is never cached as the table).
@MainActor
enum CardStateMarks {
    private(set) static var table: [CardStateMark]?
    private static var loading: Task<[CardStateMark], Never>?
    /// When the last read failed or came back empty: no card asks again for ten minutes (the built-in rows print).
    private static var missedAt: Date?

    static var current: [CardStateMark] { table ?? builtIn }

    static func load() async -> [CardStateMark] {
        if let table { return table }
        if let missedAt, Date().timeIntervalSince(missedAt) < 600 { return builtIn }
        if let loading { return await loading.value }
        let t = Task { () -> [CardStateMark] in
            (try? await SupabaseService.client.from("card_state_marks")
                .select("state_key,ord,label,symbol,rule,reader,reasoning")
                .is("retired_at", value: nil)
                .order("ord")
                .execute().value) ?? []
        }
        loading = t
        let rows = await t.value
        loading = nil
        if rows.isEmpty { missedAt = Date() } else { table = rows; missedAt = nil }
        return current
    }

    /// The mark for a key: the table's row, else the built-in row.
    nonisolated static func mark(_ key: String, in rows: [CardStateMark]) -> CardStateMark? {
        rows.first { $0.state_key == key } ?? builtIn.first { $0.state_key == key }
    }

    /// The rows of migration 20261204093000_card_source_state_analysis.sql, word for word.
    nonisolated static let builtIn: [CardStateMark] = [
        CardStateMark(state_key: CardStatePick.statusUnknown, ord: 1, label: "Status unknown", symbol: "questionmark.circle",
                      rule: "The feed row says its live status could not be read (liveStatusUnavailable).",
                      reader: "the feed row (ExploreFeedItem.liveStatusUnavailable)",
                      reasoning: "A clock or a bid that may be stale is not printed as live; the card says it does not know."),
        CardStateMark(state_key: CardStatePick.liveNoReserve, ord: 2, label: "No reserve", symbol: "bolt.fill",
                      rule: "An open auction lot (ends_at in the future) that the venue lists with no reserve.",
                      reader: "market_pulse_live (no_reserve, ends_at)",
                      reasoning: "With no reserve the high bid at the close is the sale; that changes how every other figure on the card reads."),
        CardStateMark(state_key: CardStatePick.live, ord: 3, label: "Live", symbol: "dot.radiowaves.left.and.right",
                      rule: "An open auction lot (ends_at in the future).",
                      reader: "market_pulse_live (ends_at)",
                      reasoning: "Bidding is open: the card's price is a bid, not a sale, and the clock is running."),
        CardStateMark(state_key: CardStatePick.ended, ord: 4, label: "Ended", symbol: "flag.checkered",
                      rule: "An auction lot whose ends_at has passed and whose result is not on the row yet.",
                      reader: "market_pulse_live (ends_at)",
                      reasoning: "The bidding is over but the result has not landed; the last bid is not a sale price."),
        CardStateMark(state_key: CardStatePick.forSale, ord: 5, label: "For sale", symbol: "tag",
                      rule: "A classified listing with an asking price (the ask board).",
                      reader: "classified_ask_board",
                      reasoning: "An ask is the seller's number, not a market result; the card prints it as an ask beside where similar cars sold."),
    ]
}

// MARK: Analysis line

/// The card's one analysis line: a lead ("Est. $48k", "14 sales"; short so the narrowest cell never cuts it), a bar with the range and the amount marked
/// on it, and the range in words. Every figure is a reader's; the positions only place it on the bar.
struct CardAnalysis: Equatable {
    enum Basis: Equatable { case estimate, band, ask }
    let basis: Basis
    let lead: String
    let range: String
    let low: Double
    let high: Double
    /// The estimate or the band's median, ticked on the bar.
    let mid: Double?
    /// The current bid or the ask, marked on the bar; nil before the first bid.
    let at: Double?
    /// 0...1 along the bar.
    let bandStart: Double
    let bandEnd: Double
    let midMark: Double?
    let marker: Double?

    /// Model 32's estimate when the board is fresh (`estimate` is nil otherwise), else the lot's similar-sales band,
    /// else an ask's sold slice under the rail's gate (five sales or more, not thin). Nil when none holds.
    static func make(item: ExploreFeedItem, estimate: FinishEstimate?) -> CardAnalysis? {
        guard !item.liveStatusUnavailable else { return nil }
        let at = item.amount.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        switch item.kind {
        case .live:
            if let e = estimate, e.estimate.isFinite, e.estimate > 0, e.low > 0, e.high >= e.low {
                return build(.estimate, lead: "Est. " + ExplorePriceRail.compact(e.estimate),
                             low: e.low, high: e.high, mid: e.estimate, at: at)
            }
            if let b = item.band, b.p10 > 0, b.p90 >= b.p10 {
                return build(.band, lead: b.comps > 0 ? "\(b.comps.formatted()) sales" : "Sold range",
                             low: b.p10, high: b.p90, mid: b.p50 > 0 ? b.p50 : nil, at: at)
            }
            return nil
        case .classified:
            guard let s = ExploreAnalytics.soldBracket(item.position) else { return nil }
            return build(.ask, lead: "\(s.n.formatted()) sales", low: s.p25, high: s.p75,
                         mid: s.p50.flatMap { $0 > 0 ? $0 : nil }, at: at)
        }
    }

    private static func build(_ basis: Basis, lead: String, low: Double, high: Double, mid: Double?, at: Double?) -> CardAnalysis {
        // The bar runs a little past the range and the amount so neither sits on an end.
        let lo = min(low, at ?? low) * 0.9
        let hi = max(high, at ?? high) * 1.1
        func f(_ v: Double) -> Double { ExplorePriceRail.fraction(v, lo: lo, hi: hi) }
        return CardAnalysis(basis: basis, lead: lead,
                            range: ExplorePriceRail.compact(low) + "–" + ExplorePriceRail.compact(high),
                            low: low, high: high, mid: mid, at: at,
                            bandStart: f(low), bandEnd: f(high), midMark: mid.map(f), marker: at.map(f))
    }

    /// The range's name in the line's words: what the low and high are.
    var rangeName: String {
        switch basis {
        case .estimate: return "80% range"
        case .band: return "10th to 90th percentile"
        case .ask: return "middle half"
        }
    }

    var accessibility: String {
        // Spoken in full: the printed "14 sales" is "14 similar sales".
        let spoken = basis == .estimate ? lead : lead.replacingOccurrences(of: " sales", with: " similar sales")
        var parts = [spoken, "\(rangeName) \(AskPlacement.dollars(low)) to \(AskPlacement.dollars(high))"]
        if let at { parts.append("\(basis == .ask ? "asking" : "current bid") \(AskPlacement.dollars(at))") }
        return parts.joined(separator: ", ")
    }
}

/// The analysis bar in the frame's inks: a hairline scale, the range as a band, the estimate or median as a tick, the
/// amount as a ringed dot. Flat ink, no shadow.
struct CardAnalysisBar: View {
    let a: CardAnalysis
    let u: CGFloat
    let ink: Color
    let band: Color

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack(alignment: .leading) {
                Rectangle().fill(ink.opacity(0.3)).frame(height: max(0.5, 0.15 * u))
                Rectangle().fill(band)
                    .frame(width: max(2, w * (a.bandEnd - a.bandStart)), height: h * 0.45)
                    .offset(x: w * a.bandStart)
                if let m = a.midMark {
                    Rectangle().fill(ink.opacity(0.8)).frame(width: max(1, 0.2 * u), height: h * 0.8)
                        .offset(x: min(max(0, w * m - 0.1 * u), w - 1))
                }
                if let m = a.marker {
                    let d = h * 0.7
                    Circle().fill(ink)
                        .overlay(Circle().strokeBorder(band.opacity(0.9), lineWidth: max(0.5, 0.12 * u)))
                        .frame(width: d, height: d)
                        .offset(x: min(max(0, w * m - d / 2), max(0, w - d)))
                }
            }
            .frame(maxHeight: .infinity)
        }
        .accessibilityHidden(true)
    }
}

// MARK: The kit's printed doors

extension CardKit {
    /// The state mark (card_state_marks): its symbol and word, on the lot's clock so an open lot reads Ended when its
    /// end passes on screen. A tap opens the state panel with the mark's rule.
    func stateMark(uppercased: Bool = false, trailing: String? = nil) -> some View {
        let item = print.item
        return zone("state", TimelineView(ExploreClockSchedule(ends: item.endsAt)) { ctx in
            let mark = stateMarkRow(now: ServerClock.now(ctx.date))
            HStack(spacing: mm(0.5)) {
                if let mark { Image(systemName: mark.symbol).imageScale(.small) }
                Text(NukeDisplay.joined([mark.map { uppercased ? $0.label.uppercased() : $0.label }, trailing]) ?? print.phase)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(NukeDisplay.joined([mark?.label, trailing]) ?? print.phase))
        })
    }

    /// The card_state_marks row for this card at `now` (the table's rows once read, else the built-in copy).
    func stateMarkRow(now: Date) -> CardStateMark? {
        CardStateMarks.mark(CardStatePick.key(print.item, now: now), in: marks)
    }

    /// The venue's mark (NukeSourceLogo) at a line's height, its name when no mark is known or until it loads; a tap
    /// opens the source sheet. `prefix` prints before it ("Photo").
    func sourceMark(height: CGFloat, prefix: String? = nil, uppercased: Bool = false) -> some View {
        let name = print.item.source
        return zone("source", HStack(spacing: mm(0.6)) {
            if let prefix { Text(prefix).lineLimit(1) }
            if let url = print.item.sourceLogoURL {
                NukeSourceLogo(url: url, name: name, height: mm(height), plainFallback: true, bare: true)
            } else {
                Text(uppercased ? name.uppercased() : name).lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(NukeDisplay.joined([prefix, name]) ?? name)))
    }

    /// The make's wordmark; a tap opens the make zone.
    func makeMark(_ make: String, height: CGFloat, maxWidth: CGFloat) -> some View {
        // A make with no wordmark asset prints its name in the line's font: it shrinks to fit, never "Dat…".
        // The car's year picks the mark: a wordmark newer than the car is not printed on its card.
        zone("make", MakeIdentityView(make: print.makeName ?? make, year: print.item.year, height: mm(height), maxWidth: mm(maxWidth),
                                      artwork: identityArtwork?.make,
                                      allowsBundledFallback: identityArtwork?.allowsBundledMake ?? true)
            .font(font(height * 0.85, .semibold)).lineLimit(1).minimumScaleFactor(0.4))
    }

    @ViewBuilder func modelName(_ title: String, height: CGFloat) -> some View {
        if let model = print.item.model, let mark = identityArtwork?.model {
            VehicleModelIdentityView(model: model, artwork: mark, height: mm(height), maxWidth: mm(29), title: title)
        } else {
            // Preserve model codes, promote only an all-lowercase leading letter.
            Text(title == title.lowercased() ? title.prefix(1).uppercased() + title.dropFirst() : title)
        }
    }

    /// The analysis line, or nothing. Label beside value, one line, the frame's own inks; a tap opens the why sheet.
    @ViewBuilder func analysis(ink: Color, soft: Color, band: Color, size: CGFloat = 1.5) -> some View {
        if let a = print.analysis {
            // A narrow cell drops the range words before it cuts the lead; the bar still draws the range.
            zone("analysis", ViewThatFits(in: .horizontal) {
                analysisLine(a, ink: ink, soft: soft, band: band, size: size, range: true)
                analysisLine(a, ink: ink, soft: soft, band: band, size: size, range: false)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(a.accessibility)))
        }
    }

    private func analysisLine(_ a: CardAnalysis, ink: Color, soft: Color, band: Color, size: CGFloat, range: Bool) -> some View {
        HStack(spacing: mm(1)) {
            Text(a.lead).font(font(size, .semibold)).foregroundStyle(ink).monospacedDigit()
                .fixedSize()
            CardAnalysisBar(a: a, u: u, ink: ink, band: band)
                .frame(minWidth: mm(8), maxWidth: .infinity)
                .frame(height: mm(size * 1.25))
            if range {
                Text(a.range).font(font(size * 0.95)).foregroundStyle(soft).monospacedDigit()
                    .fixedSize()
            }
        }
        .lineLimit(1)
    }
}

/// The make zone's reader: get_make_market_stats(p_make) (anon). The panel prints the listing count, the share sold
/// and the make's most-listed models; no price figure from this reader prints (its averages mix every year and trim).
struct MakeMarketStats: Decodable, Equatable {
    struct Model: Decodable, Equatable {
        let model: String
        let count: Int
    }
    let total_listings: Int?
    let sell_through_pct: Double?
    let top_models: [Model]?

    /// "708 listings · 78% sold"; either half alone when the other is missing; nil with neither.
    var line: String? {
        let listings = total_listings.flatMap { $0 > 0 ? "\($0.formatted()) listing\($0 == 1 ? "" : "s")" : nil }
        // sell_through_pct is a fraction (0…1).
        let sold = sell_through_pct.flatMap { $0.isFinite && $0 >= 0 && $0 <= 1 ? "\(Int(($0 * 100).rounded()))% sold" : nil }
        return NukeDisplay.joined([listings, sold])
    }

    /// The most-listed models, most first (ties by name), blank names and zero counts left out.
    func models(_ limit: Int = 5) -> [Model] {
        (top_models ?? [])
            .filter { $0.count > 0 && !$0.model.trimmingCharacters(in: .whitespaces).isEmpty }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.model < $1.model }
            .prefix(limit).map { $0 }
    }
}
