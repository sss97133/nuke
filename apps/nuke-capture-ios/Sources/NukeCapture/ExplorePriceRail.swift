// ExplorePriceRail.swift — the one compact price state on a photo, and the stack behind it.
//
// The rail replaces the bare amount. It places the amount inside a range that has evidence behind it,
// and says which range it is:
//   • a classified ask: the row's AskPosition sold slice, p25..p75, labelled "Rough · cohort sold range".
//     It is a cohort's sold spread, not a condition-adjusted value, so it never says "fair value". It shows
//     only with at least five sales and a slice not marked thin; otherwise the amount stands alone with
//     "No opinion yet".
//   • an auction lot: the live finish estimate's low..high from FinishBoard (read once per feed load),
//     labelled "Vehicle estimate", only while the board is fresh and the current bid sits at or under the
//     band's top. No action zone: the repo has no validated one.
// Tapping the price opens its evidence sheet: cohort size and period, basis, venues, mileage, source,
// and as-of; for lots the model, grade, comps date, factors and the analog lots with their links. The
// sheet says "Why this range" only when the card actually displays a range.

import SwiftUI

// MARK: Rail math (pure)

struct ExplorePriceRail: Equatable {
    enum Basis: Equatable { case cohort, projected, none }

    let basis: Basis
    /// "Rough · cohort sold range", "Vehicle estimate", "No opinion yet", or nil (a lot with no projection).
    let caption: String?
    let low: Double?
    let high: Double?
    /// 0...1 positions along the track.
    let bandStart: Double
    let bandEnd: Double
    let marker: Double
    /// A sold spread too thin to gate a range (fewer than five sales, or marked thin). Never a range on the
    /// card: the view draws it dashed and pale with "Few sales, rough guess", and the caption stays "No opinion yet".
    var rough: RoughBand? = nil
    /// The cohort is matched on family and year only (AskPosition.match "year" | "decade"), never on drivetrain,
    /// body or bed configuration, or condition, so a cohort placement is always a loose match today.
    var looseMatch = false

    struct RoughBand: Equatable {
        let n: Int
        let low: Double
        let high: Double
        let bandStart: Double
        let bandEnd: Double
        let marker: Double
    }

    /// Where the amount sits against the band. A position against similar sales is not a buy verdict: the
    /// wording stays neutral ("Under similar sales"), never praise like "cheap".
    enum Relation: Equatable { case under, within, over }

    var relation: Relation? {
        guard hasBand else { return nil }
        if marker < bandStart { return .under }
        if marker > bandEnd { return .over }
        return .within
    }

    /// The card's one plain phrase (five words or fewer) for the relationship the rail draws.
    var phrase: String? {
        switch basis {
        case .projected:
            return rangeText.map { "Likely " + $0 }
        case .cohort:
            switch relation {
            case .under: return "Under similar sales"
            case .over: return "Over similar sales"
            case .within: return "In line with similar sales"
            case nil: return caption
            }
        case .none:
            return rough != nil ? "Few sales, rough guess" : caption
        }
    }

    var hasBand: Bool { basis != .none }
    /// A plain price has context too, but there is no range to explain.
    var detailsTitle: String { hasBand ? "Why this range" : "Price details" }

    static func plain(caption: String?) -> ExplorePriceRail {
        ExplorePriceRail(basis: .none, caption: caption, low: nil, high: nil, bandStart: 0, bandEnd: 0, marker: 0)
    }

    static let cohortCaption = "Rough · cohort sold range"
    static let projectedCaption = "Vehicle estimate"
    static let noOpinion = "No opinion yet"

    /// Where `v` sits on a track from `lo` to `hi`, held inside 0...1 (a value outside, or a track with no
    /// width, never leaves the track).
    static func fraction(_ v: Double, lo: Double, hi: Double) -> Double {
        guard v.isFinite, lo.isFinite, hi.isFinite, hi > lo else { return 0 }
        return min(1, max(0, (v - lo) / (hi - lo)))
    }

    /// The track runs a little beyond the band and the marker so neither sits on an end (AskPlacement's margins).
    static func build(basis: Basis, caption: String, low: Double, high: Double, at: Double) -> ExplorePriceRail {
        let lo = min(low, at) * 0.85
        let hi = max(high, at) * 1.1
        return ExplorePriceRail(basis: basis, caption: caption, low: low, high: high,
                                bandStart: fraction(low, lo: lo, hi: hi), bandEnd: fraction(high, lo: lo, hi: hi),
                                marker: fraction(at, lo: lo, hi: hi))
    }

    /// An ask against its cohort's sold p25..p75; thin, short or missing cohorts read "No opinion yet".
    static func cohort(ask: Double?, position: AskPosition?) -> ExplorePriceRail {
        guard let ask, ask.isFinite, ask > 0 else { return .plain(caption: nil) }
        guard let b = ExploreAnalytics.soldBracket(position) else {
            if let context = ExploreAnalytics.askContext(position) { return .plain(caption: context) }
            var out = ExplorePriceRail.plain(caption: noOpinion)
            out.rough = roughBand(ask: ask, position: position)
            return out
        }
        var out = build(basis: .cohort, caption: cohortCaption, low: b.p25, high: b.p75, at: ask)
        out.looseMatch = true
        return out
    }

    /// A thin sold slice drawn only as a rough hint: at least two sales and a real p25..p75.
    static func roughBand(ask: Double, position: AskPosition?) -> RoughBand? {
        guard let s = position?.sold, s.n >= 2, s.thin == true || s.n < ExploreAnalytics.minSales,
              let a = s.p25, let b = s.p75, a > 0, b >= a else { return nil }
        let r = build(basis: .cohort, caption: "", low: a, high: b, at: ask)
        return RoughBand(n: s.n, low: a, high: b, bandStart: r.bandStart, bandEnd: r.bandEnd, marker: r.marker)
    }

    /// A current bid against the lot's projected hammer band; only from a fresh board, and only while the bid
    /// is positive and at or under the band's top.
    static func projected(bid: Double?, estimate: FinishEstimate?, fresh: Bool) -> ExplorePriceRail {
        guard fresh, let e = estimate, let bid, bid.isFinite, bid > 0,
              e.low > 0, e.high >= e.low, bid <= e.high else { return .plain(caption: nil) }
        return build(basis: .projected, caption: projectedCaption, low: e.low, high: e.high, at: bid)
    }

    static func make(item: ExploreFeedItem, estimate: FinishEstimate?, fresh: Bool) -> ExplorePriceRail {
        switch item.kind {
        case .classified: return cohort(ask: item.amount, position: item.position)
        case .live where item.house != nil: return .plain(caption: nil)
        case .live: return projected(bid: item.amount, estimate: estimate, fresh: fresh)
        }
    }

    /// "$16k", "$16.5k", "$850": short enough for the photo.
    static func compact(_ v: Double) -> String {
        guard v.isFinite else { return "—" }
        guard v >= 1000 else { return "$" + Int(v.rounded()).formatted() }
        let k = v / 1000
        if k >= 100 || k.rounded() == k { return "$" + Int(k.rounded()).formatted() + "k" }
        return "$" + String(format: "%.1f", k) + "k"
    }

    var rangeText: String? {
        guard let low, let high else { return nil }
        return Self.compact(low) + " – " + Self.compact(high)
    }
}

extension ExploreAnalytics {
    /// The sold slice a rail may show: at least five sales, not thin, sold basis, with p25 and p75.
    static func soldBracket(_ pos: AskPosition?) -> (n: Int, p25: Double, p50: Double?, p75: Double,
                                                      slice: AskPosition.PopulationSlice?)? {
        guard let pos = usableCohort(pos) else { return nil }
        if let s = pos.sold {
            guard s.thin != true, s.n >= minSales, let a = s.p25, let b = s.p75, a > 0, b >= a else { return nil }
            return (s.n, a, s.p50, b, s)
        }
        guard pos.asked == nil, pos.p25 > 0, pos.p75 >= pos.p25 else { return nil }
        return (pos.sales, pos.p25, pos.p50, pos.p75, nil)
    }
}

// MARK: The rail on the photo

struct ExplorePriceRailView: View {
    let item: ExploreFeedItem
    let rail: ExplorePriceRail
    /// The card's price chip draws the label (with its chevron) itself.
    var showsLabel = true
    /// On Liquid Glass the system picks light or dark ink for the backdrop; on the old scrim it is always white.
    var onGlass = false

    private var softInk: Color { onGlass ? .secondary : .white.opacity(0.85) }
    private var inlineInk: Color { onGlass ? .primary : .white.opacity(0.92) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if showsLabel {
                Text(item.amountLabel)
                    .font(.system(.caption, design: .rounded).weight(.semibold))
                    .foregroundStyle(softInk)
            }
            // The relationship is the emphasis: where this amount sits against the range, with the range's
            // origin mark at the start of the track. The dollar figure is small and never stands alone.
            if rail.hasBand || rail.rough != nil {
                HStack(spacing: 6) {
                    if let url = item.sourceLogoURL { ExploreOriginMark(url: url, name: item.source) }
                    ExploreRelationTrack(rail: rail)
                }
            }
            Text(ExplorePriceRailView.inline(item: item, rail: rail))
                .font(.caption.monospacedDigit())
                .foregroundStyle(inlineInk)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: 210, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibility))
        .accessibilityHint(Text(rail.hasBand ? "Tap for why this range." : (item.kind == .classified ? "Tap for price details." : "")))
    }

    /// "$5,800 · Likely $7.5k – $11.8k": the amount, small, always with what it means against the range.
    static func inline(item: ExploreFeedItem, rail: ExplorePriceRail) -> String {
        ExploreCardCopy.inline(item: item, rail: rail)
    }

    static func legend(_ rail: ExplorePriceRail) -> String? {
        switch (rail.caption, rail.hasBand ? rail.rangeText : nil) {
        case let (c?, r?): return c + " · " + r
        case let (c?, nil): return c
        case let (nil, r?): return r
        default: return nil
        }
    }

    private var accessibility: String {
        var parts = ["\(item.amountLabel), \(item.displayedAmount)"]
        if let caption = rail.caption { parts.append(caption) }
        if let range = rail.rangeText { parts.append(range) }
        return parts.joined(separator: ", ")
    }
}

/// The range as one track: the dim capsule is the scale, the bright band is the range the phrase names, the
/// ringed dot is this amount. A rough (thin) band is dashed and pale.
struct ExploreRelationTrack: View {
    let rail: ExplorePriceRail
    var height: CGFloat = 18

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let band: (Double, Double, Double)? = rail.hasBand ? (rail.bandStart, rail.bandEnd, rail.marker)
                : rail.rough.map { ($0.bandStart, $0.bandEnd, $0.marker) }
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.22)).frame(height: 6)
                if let band {
                    let bw = max(8, w * (band.1 - band.0))
                    if rail.rough != nil && !rail.hasBand {
                        Capsule().strokeBorder(.white.opacity(0.7), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                            .frame(width: bw, height: 10)
                            .offset(x: w * band.0)
                    } else {
                        Capsule()
                            .fill(LinearGradient(colors: rail.basis == .projected
                                                 ? [Color.accentColor.opacity(0.65), Color.accentColor]
                                                 : [.white.opacity(0.45), .white.opacity(0.8)],
                                                 startPoint: .leading, endPoint: .trailing))
                            .frame(width: bw, height: 10)
                            .offset(x: w * band.0)
                    }
                    Circle().fill(.white)
                        .overlay(Circle().stroke(.black.opacity(0.55), lineWidth: 1.5))
                        .shadow(color: .black.opacity(0.3), radius: 2, y: 1) // native-first-allow: relationship-track marker dot needs lift over any photo
                        .frame(width: 14, height: 14)
                        .offset(x: min(max(0, w * band.2 - 7), max(0, w - 14)))
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: height)
    }
}

/// The origin-of-data mark at its smallest: the venue's real logo file (nuke.ag/source-logos) on
/// Liquid Glass shaped to its own bounds, or its name.
struct ExploreOriginMark: View {
    let url: URL
    let name: String
    var height: CGFloat = 16

    var body: some View {
        CachedAsyncImage(url: url, maxPixel: 96) { image in
            image.resizable().scaledToFit()
                .frame(height: height - 4)
                .padding(2)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        } placeholder: {
            Text(name).font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
        }
        .accessibilityLabel(Text(name))
    }
}

// MARK: Why this range (pure rows)

struct ExploreWhyRow: Equatable, Identifiable {
    let label: String
    let value: String
    /// A row that opens its source listing.
    var url: URL? = nil
    /// A row that opens the existing cohort page.
    var cohort: CohortTarget? = nil
    var technical = false
    var id: String { label + "|" + value }
}

enum ExploreWhyStack {
    static func dollars(_ v: Double?) -> String? { v.flatMap { $0.isFinite && $0 > 0 ? AskPlacement.dollars($0) : nil } }

    /// What stands behind the rail, one fact per row, each served here and not on the rail. Nothing is invented:
    /// a row appears only when the record carries it.
    static func rows(item: ExploreFeedItem, estimate: FinishEstimate?, fresh: Bool, now: Date = Date()) -> [ExploreWhyRow] {
        var out: [ExploreWhyRow] = []
        switch item.kind {
        case .classified:
            let cohortTarget: CohortTarget? = {
                guard let y = item.year, let mk = item.make, !mk.isEmpty, let md = item.model, !md.isEmpty else { return nil }
                return CohortTarget(year: y, make: mk, model: md)
            }()
            // Make the actual offer the first door on an unusually low ask.
            let low = item.lowAsk(at: now)
            if let low {
                out.append(ExploreWhyRow(label: "Low ask", value: low))
                out.append(sourceRow(item))
            }
            if let note = item.odometerNote {
                out.append(ExploreWhyRow(label: "Odometer · listing", value: note))
            }
            // Keep the existing sales-only breakdown when it is the only evidence.
            if let position = item.position, let asks = position.asked, asks.n > 0 {
                let comparisons = position.comparisons(ask: item.amount)
                for comparison in comparisons {
                    out.append(ExploreWhyRow(label: comparison.title, value: comparison.lines.joined(separator: "\n")))
                }
                out.append(ExploreWhyRow(label: "Comparison limits", value: AskComparison.caution))
                if let cohortTarget {
                    out.append(ExploreWhyRow(label: "Explore separately", value: "Open model history", cohort: cohortTarget))
                }
            } else if let b = ExploreAnalytics.soldBracket(item.position), let pos = ExploreAnalytics.usableCohort(item.position) {
                let name = [pos.cohort, pos.family].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
                out.append(ExploreWhyRow(label: "Cohort", value: name.isEmpty ? "Recorded sales" : name, cohort: cohortTarget))
                out.append(ExploreWhyRow(label: "Sales", value: b.n.formatted()))
                if let a = b.slice?.first_on, let z = b.slice?.last_on {
                    out.append(ExploreWhyRow(label: "Period", value: "\(a) to \(z)"))
                } else if let span = b.slice?.yearSpan {
                    out.append(ExploreWhyRow(label: "Model years", value: span))
                }
                out.append(ExploreWhyRow(label: "Price basis", value: "Recorded sale prices"))
                if let m = dollars(b.p50) { out.append(ExploreWhyRow(label: "Cohort median", value: m)) }
                if let ask = item.amount, let place = AskPlacement.placement(pos: pos, ask: ask) {
                    out.append(ExploreWhyRow(label: "This ask", value: place.headline))
                }
                if let day = ProfileClock.day(b.slice?.as_of) {
                    out.append(ExploreWhyRow(label: "Sales updated", value: day))
                }
                if let venues = AskPlacement.formatHouses(b.slice?.by_source ?? pos.houses, limit: .max) {
                    out.append(ExploreWhyRow(label: "By venue", value: venues))
                }
                if let m = ExploreAnalytics.mileage(miles: item.miles, cohort: pos) {
                    out.append(ExploreWhyRow(label: "Mileage", value: m))
                }
                out.append(ExploreWhyRow(label: "Comparison limits", value: AskComparison.caution))
            } else {
                out.append(ExploreWhyRow(label: "Cohort", value: ExploreAnalytics.notEnoughSales, cohort: cohortTarget))
            }
            if low == nil { out.append(sourceRow(item)) }
            if let asOf = item.asOf {
                out.append(ExploreWhyRow(label: "As of", value: asOf.formatted(date: .abbreviated, time: .shortened)))
            }
        case .live:
            if fresh, let e = estimate {
                if let price = dollars(e.estimate) {
                    out.append(ExploreWhyRow(label: "Projected closing bid", value: price))
                }
                if let match = comparisonScope(e.grade, model: e.model) {
                    out.append(ExploreWhyRow(label: "Comparable auction matches", value: match))
                }
                if let measured = rangeHistory(e) {
                    out.append(ExploreWhyRow(label: "Past range performance", value: measured))
                }
                if let date = comparisonCutoff(e.compsThrough) {
                    out.append(ExploreWhyRow(label: "Comparable sales through", value: date))
                }
                if let bid = dollars(e.bidAtEstimate) {
                    out.append(ExploreWhyRow(label: "Bid when estimated", value: bid))
                }
                if let model = NukeDisplay.text(e.model) {
                    out.append(ExploreWhyRow(label: "Model version", value: model, technical: true))
                }
                if let grade = NukeDisplay.text(e.grade) {
                    out.append(ExploreWhyRow(label: "Match grade", value: grade, technical: true))
                }
                for factor in e.factors {
                    out.append(ExploreWhyRow(label: "Model factor", value: factor, technical: true))
                }
                out.append(ExploreWhyRow(label: "Estimated", value: e.estimatedAt.formatted(date: .abbreviated, time: .shortened)))
            } else {
                out.append(ExploreWhyRow(label: "Closing bid projection", value: "No fresh projection was returned for this lot"))
                // The card's analysis line falls back to the lot's similar-sales band (market_pulse_live): its rows here.
                if let b = item.band {
                    if b.comps > 0 { out.append(ExploreWhyRow(label: "Similar sales", value: b.comps.formatted())) }
                    if let lo = dollars(b.p10), let mid = dollars(b.p50), let hi = dollars(b.p90) {
                        out.append(ExploreWhyRow(label: "Sales band", value: "\(lo) (p10) · \(mid) (median) · \(hi) (p90)"))
                    }
                    out.append(ExploreWhyRow(label: "Basis", value: "Sale prices from auction listings with similar titles"))
                }
            }
            out.append(sourceRow(item))
        }
        return out
    }

    private static func sourceRow(_ item: ExploreFeedItem) -> ExploreWhyRow {
        let url = WebLink.url(item.link?.absoluteString)
        return ExploreWhyRow(label: "Source", value: EvidenceWords.source(label: item.source, kind: "listing", url: url),
                             url: url)
    }

    private static func comparisonCutoff(_ raw: String?) -> String? {
        if let day = ProfileClock.day(raw) { return day }
        guard let raw, raw.count == 10 else { return nil }
        // The writers also return a calendar date. Keep it in UTC so it cannot
        // become the preceding day when shown in the viewer's local time zone.
        let format = Date.ISO8601FormatStyle().year().month().day().dateSeparator(.dash)
        guard let day = try? format.parse(raw), day.formatted(format) == raw else { return nil }
        let calendarDate = Date.FormatStyle()
            .month(.abbreviated).day().year()
            .locale(Locale(identifier: "en_US_POSIX"))
        var display = calendarDate
        display.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return day.formatted(display)
    }

    // The batch and episode readers' model 32/33 grades describe historical match depth.
    private static func comparisonScope(_ grade: String?, model: String?) -> String? {
        guard model == "32" || model == "33" else { return nil }
        switch grade {
        case "A": return "At least five close matches from the same model page"
        case "B": return "Few close matches from the same model page"
        case "C": return "Broader comparisons with fewer past sales of this model"
        default: return nil
        }
    }

    private static func rangeHistory(_ estimate: FinishEstimate) -> String? {
        guard estimate.model == "32" || estimate.model == "33",
              let share = estimate.coverage, share.isFinite, (0...1).contains(share)
        else { return nil }
        // Both writers store measured historical in-range share in this field.
        let percent = share.formatted(.percent.precision(.fractionLength(0)))
        return "\(percent) of historical closing bids fell within their projected ranges."
    }
}

// MARK: Why this range (sheet)

struct ExploreWhy: Identifiable, Equatable {
    let item: ExploreFeedItem
    let estimate: FinishEstimate?
    let fresh: Bool
    var sourceBound = false
    var id: String { item.id }

    var rail: ExplorePriceRail { .make(item: item, estimate: estimate, fresh: fresh) }
    var footer: String? {
        switch item.kind {
        case .live:
            guard fresh, ExploreWhyStack.dollars(estimate?.estimate) != nil else { return nil }
            return sourceBound
                ? "This projection is tied to this listing. It is not a guarantee."
                : "Vehicle-level estimate; its match to this auction is unconfirmed."
        case .classified:
            guard rail.hasBand else { return nil }
            return "A cohort's sold spread. It is not a condition-adjusted value."
        }
    }
}

/// The price stack itself: the band against similar cars, the finish estimate, the cohort and the comparable lots.
/// The sheet presents it; on a wide screen it is the card's back, beside the card (ExplorePagerCard).
struct ExploreWhyContent: View {
    let why: ExploreWhy
    /// Opens the existing cohort page; the feed closes this sheet first.
    let onCohort: (CohortTarget) -> Void
    private enum AnalogState { case loading, failed(String, episode: Bool), loaded([FinishAnalog]) }
    @State private var analogs: AnalogState = .loading
    @State private var episode: EpisodeFinish?
    @State private var loadedKey: String?
    @State private var readGeneration = UUID()
    @State private var readTask: Task<Void, Never>?
    @State private var estimateClock = ServerClock.now()

    private var displayedWhy: ExploreWhy {
        let current = loadedKey == readKey && episode.map({ FinishBoard.isRecent($0.estimate.estimatedAt, now: estimateClock) }) == true ? episode : nil
        return ExploreWhy(item: why.item, estimate: current?.estimate ?? why.estimate,
                          fresh: current != nil || why.fresh, sourceBound: current != nil)
    }
    private var readKey: String {
        "\(why.item.id)|\(why.item.link?.absoluteString ?? "")|\(why.item.liveStatusUnavailable)|\(why.estimate == nil)|\(why.item.amount.map { String($0.bitPattern) } ?? "missing")"
    }

    var body: some View {
            List {
                Section {
                    VehiclePopupIdentity(item: why.item)
                }
                .listRowBackground(Color.clear)
                if why.item.liveStatusUnavailable {
                    Section {
                        Text("Auction status unavailable")
                        Text("The latest board did not return this listing. Its last recorded bid may have changed.")
                            .font(.footnote).foregroundStyle(.secondary)
                        if let url = why.item.link { Link("Open original listing", destination: url) }
                    }
                } else {
                    if let disclosure = why.item.offerDisclosure {
                        Section("Listing") {
                            Text(disclosure).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if why.rail.hasBand || why.rail.rough != nil {
                        Section { ExploreRelationChart(item: why.item, rail: displayedWhy.rail) }
                    }
                    ExploreConfigSection(item: why.item)
                    if let note = ExploreUserNote.matching(why.item) {
                        ExploreUserNoteSection(note: note)
                    }
                    let rows = ExploreWhyStack.rows(item: why.item, estimate: displayedWhy.estimate,
                                                     fresh: displayedWhy.fresh)
                    Section {
                        ForEach(rows.filter { !$0.technical }) { row in rowView(row) }
                        let technical = rows.filter(\.technical)
                        if !technical.isEmpty {
                            DisclosureGroup("Technical details") {
                                ForEach(technical) { row in rowView(row) }
                            }
                        }
                    } footer: {
                        if let footer = displayedWhy.footer { Text(footer) }
                    }
                    // The comparable-lots reader is Bring a Trailer's; the other houses' lots carry no verdict.
                    if why.item.kind == .live, why.item.house == nil {
                        Section("Comparable lots") {
                            switch loadedKey == readKey ? analogs : .loading {
                            case .loading:
                                ProgressView()
                            case .failed(let reason, let episode):
                                Text(episode ? "Couldn't load price context." : "Couldn't load comparable lots.")
                                    .font(.footnote).foregroundStyle(.secondary)
                                Text(reason).font(.footnote).foregroundStyle(.secondary)
                                    .accessibilityIdentifier("comparable-read-failure")
                                Button(episode ? "Retry price context" : "Retry comparable lots") { startRead() }
                            case .loaded(let rows):
                                if rows.isEmpty {
                                    Text("No comparable lots were returned for this one.").font(.footnote).foregroundStyle(.secondary)
                                }
                                ForEach(rows) { a in analogView(a) }
                            }
                        }
                    }
                }
            }
            .onChange(of: readKey, initial: true) { _, _ in startRead() }
            .onDisappear {
                readTask?.cancel()
                readGeneration = UUID()
                loadedKey = nil
            }
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(60))
                    guard !Task.isCancelled else { return }
                    estimateClock = ServerClock.now()
                    if let episode, !FinishBoard.isRecent(episode.estimate.estimatedAt, now: estimateClock) {
                        startRead()
                    }
                }
            }
    }

    @ViewBuilder private func rowView(_ row: ExploreWhyRow) -> some View {
        let content = VStack(alignment: .leading, spacing: 2) {
            Text(row.label).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(row.value).font(.body).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        if let c = row.cohort {
            Button { onCohort(c) } label: { content }.buttonStyle(.plain)
        } else if let url = row.url {
            Link(destination: url) { content }
        } else {
            content
        }
    }

    @ViewBuilder private func analogView(_ a: FinishAnalog) -> some View {
        let line = [a.closed.map { "Closed " + $0 }, a.recordedResult]
            .compactMap { $0 }.joined(separator: " · ")
        let content = VStack(alignment: .leading, spacing: 2) {
            Text(a.title).font(.footnote.weight(.semibold)).lineLimit(2)
            if !line.isEmpty { Text(line).font(.caption).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        if let url = WebLink.url(a.url) {
            Link(destination: url) { content }
        } else {
            content
        }
    }

    /// Start and cancel every read, including retries, under the current listing identity.
    private func startRead() {
        readTask?.cancel()
        estimateClock = ServerClock.now()
        let generation = UUID()
        readGeneration = generation
        loadedKey = readKey
        episode = nil
        guard why.item.kind == .live, why.item.house == nil, !why.item.liveStatusUnavailable, let id = why.item.lotId else { return }
        analogs = .loading
        let url = why.item.link?.absoluteString
        let useExact = why.estimate == nil && url.flatMap(EpisodeFinish.canonicalListing) != nil
        readTask = Task { await loadAnalogs(id: id, url: url, useExact: useExact, generation: generation) }
    }

    /// The same read the Market board's bid sheet makes; lots only, one vehicle.
    private func loadAnalogs(id: String, url: String?, useExact: Bool, generation: UUID) async {
        // The older reader is vehicle-keyed and may withhold a relisted lot. Ask the
        // source-bound reader only when the card did not already receive an estimate.
        if useExact, let url {
            do {
                let exact = try await EpisodeFinish.read(vehicleId: id, listingURL: url)
                guard !Task.isCancelled, readGeneration == generation else { return }
                if let exact {
                    // The source board can advance between rendering the card and
                    // answering this request. Do not attach that later reading to
                    // the earlier bid still displayed in the open sheet.
                    guard FinishBoard.isRecent(exact.estimate.estimatedAt, now: ServerClock.now()),
                          let bid = why.item.amount, bid.isFinite, bid > 0,
                          exact.estimate.bidAtEstimate == bid else {
                        analogs = .loaded([])
                        return
                    }
                    episode = exact
                    analogs = .loaded(exact.analogs)
                    return
                }
                // A vehicle-only fallback could name an earlier or simultaneous auction.
                analogs = .loaded([])
                return
            } catch {
                guard !Task.isCancelled, readGeneration == generation else { return }
                analogs = .failed(ReadFailure.text(error, fallback: "The price details couldn’t be read."), episode: true)
                return
            }
        }
        do {
            let rows = try await FinishBoard.readAnalogs(vehicleId: id)
            guard !Task.isCancelled, readGeneration == generation else { return }
            analogs = .loaded(rows)
        } catch {
            guard !Task.isCancelled, readGeneration == generation else { return }
            analogs = .failed(ReadFailure.text(error, fallback: "The price details couldn’t be read."), episode: false)
        }
    }
}

struct ExploreWhySheet: View {
    let why: ExploreWhy
    /// Opens the existing cohort page; the feed closes this sheet first.
    let onCohort: (CohortTarget) -> Void
    @Environment(\.dismiss) private var dismiss
    // Opens large: the unified identity header and taller rows pushed the comparable-lots
    // section below the medium detent's fold, where a List does not materialise its rows
    // (the failure state and its retry were unreachable without scrolling). Medium remains
    // available by dragging down.
    @State private var detent: PresentationDetent = .large

    var body: some View {
        NavigationStack {
            ExploreWhyContent(why: why, onCohort: onCohort)
                .navigationTitle(why.item.liveStatusUnavailable ? "Price details" : why.rail.detailsTitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationDragIndicator(.visible)
    }
}

/// Vehicle configuration, each row named with its origin. Nothing is inferred from photos.
struct ExploreConfigSection: View {
    let item: ExploreFeedItem
    private var traits: ExploreVehicleTraits { .of(item) }

    var body: some View {
        if traits.bed != nil || (traits.drive != nil && !item.drivetrainAbsent) {
            Section("Vehicle details") {
                if let d = traits.drive, !item.drivetrainAbsent {
                    LabeledContent(d.value.rawValue) { Text(d.origin).foregroundStyle(.secondary) }
                }
                if let b = traits.bed {
                    LabeledContent(b.value.rawValue) { Text(b.origin).foregroundStyle(.secondary) }
                }
            }
        }
    }
}

/// A named expert note, labelled as such. Dollar figures here are the author's, not Nuke's.
struct ExploreUserNoteSection: View {
    let note: ExploreUserNote

    var body: some View {
        Section {
            Text(note.text)
            if let floor = note.partsFloor {
                LabeledContent("Frame and cab") {
                    Text(ExplorePriceRail.compact(floor) + " · " + note.credit)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(note.credit).font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text(note.credit)
        } footer: {
            Text("This is a user note, not a market figure from Nuke.")
        }
    }
}

