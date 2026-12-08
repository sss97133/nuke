import SwiftUI

// The sold form of the vehicle screen's price headline: where the recorded sale sat among like sales when it
// happened, and what the same rank is worth now. Every figure printed is a value the reader returned.
//
//   vehicle_sale_read(p_vehicle_id)                          the sale, its verdict, the rank-held range, every rung,
//                                                            the lot's price remarks and what is not known
//   vehicle_sale_read_members(p_vehicle_id, p_rung_key,      the sales one rung counted, in its then or now window
//                             p_window, p_limit)
//   sale_read_verdict_rules                                  the percentile ranges behind under | on_the_money | over
//
// The block is drawn under the existing price headline, with no card of its own, and is one door: the sheet lists
// every rung, the deciding one marked; a rung opens its cited sales; a sale opens that vehicle.

// MARK: The document

/// Reads a JSON object's members one at a time. A missing, null or wrongly typed member is nil and never fails
/// the document: the reader adds keys over time, and a key this build does not know is ignored.
struct SoftObject {
    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ s: String) { stringValue = s }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
    private let c: KeyedDecodingContainer<Key>?

    init(_ decoder: Decoder) { c = try? decoder.container(keyedBy: Key.self) }

    func value<T: Decodable>(_ key: String, as type: T.Type = T.self) -> T? {
        guard let c else { return nil }
        return (try? c.decodeIfPresent(T.self, forKey: Key(key))) ?? nil
    }
    func string(_ key: String) -> String? { value(key) }
    func bool(_ key: String) -> Bool? { value(key) }
    func double(_ key: String) -> Double? {
        guard let d: Double = value(key), d.isFinite else { return nil }
        return d
    }
    /// A count: a JSON integer, or a number with no fraction.
    func int(_ key: String) -> Int? {
        if let i: Int = value(key) { return i }
        guard let d = double(key), d == d.rounded(), abs(d) < 1e15 else { return nil }
        return Int(d)
    }
    func list<T: Decodable>(_ key: String, of type: T.Type = T.self) -> [T] {
        (value(key, as: LossyList<T>.self))?.items ?? []
    }
}

/// `vehicle_sale_read`'s document. Unknown keys are ignored and missing keys are nil.
struct VehicleSaleRead: Decodable, Equatable {
    struct Sale: Decodable, Equatable {
        let price: Double?
        let currency: String?
        let soldOn: String?
        let venue: String?
        let venueSlug: String?
        let eventId: String?
        let source: String?
        init(from decoder: Decoder) throws {
            let o = SoftObject(decoder)
            price = o.double("price"); currency = o.string("currency"); soldOn = o.string("sold_on")
            venue = o.string("venue"); venueSlug = o.string("venue_slug"); eventId = o.string("event_id")
            source = o.string("source")
        }
    }
    struct Verdict: Decodable, Equatable {
        /// under | on_the_money | over | unknown
        let label: String?
        let pct: Double?
        let n: Int?
        let rungKey: String?
        let ruleId: String?
        let condition: String?
        let conditionAdjusted: Bool?
        init(from decoder: Decoder) throws {
            let o = SoftObject(decoder)
            label = o.string("label"); pct = o.double("pct"); n = o.int("n"); rungKey = o.string("rung_key")
            ruleId = o.string("rule_id"); condition = o.string("condition"); conditionAdjusted = o.bool("condition_adjusted")
        }
    }
    /// The index-held figure (a second method): never blended with the rank-held range.
    struct IndexHeld: Decodable, Equatable {
        let low: Double?
        let mid: Double?
        let high: Double?
        let method: String?
        let change: Double?
        let n: Int?
        let verdict: String?
        init(from decoder: Decoder) throws {
            let o = SoftObject(decoder)
            low = o.double("low"); mid = o.double("mid"); high = o.double("high"); method = o.string("method")
            change = o.double("change"); n = o.int("n"); verdict = o.string("verdict")
        }
    }
    struct WorthNow: Decodable, Equatable {
        let low: Double?
        let mid: Double?
        let high: Double?
        let method: String?
        let asOf: String?
        let newestSaleOn: String?
        let midRungKey: String?
        let rungsUsed: [String]
        /// The family index's state as a word ("unbuilt"); anything else the reader puts here is left unread.
        let index: String?
        let indexHeld: IndexHeld?
        /// Why there is no index-held figure (no_family | no_index | no_series | series_does_not_cover_sale | currency).
        let indexHeldReason: String?
        init(from decoder: Decoder) throws {
            let o = SoftObject(decoder)
            low = o.double("low"); mid = o.double("mid"); high = o.double("high"); method = o.string("method")
            asOf = o.string("as_of"); newestSaleOn = o.string("newest_sale_on"); midRungKey = o.string("mid_rung_key")
            rungsUsed = o.list("rungs_used"); index = o.string("index")
            // An object with none of its figures is not a figure.
            let held: IndexHeld? = o.value("index_held")
            indexHeld = held.flatMap { $0.low == nil && $0.mid == nil && $0.high == nil ? nil : $0 }
            indexHeldReason = o.string("index_held_reason")
        }
    }
    struct Rung: Decodable, Equatable, Identifiable {
        let rungKey: String
        let rank: Int?
        let label: String?
        let predicate: String?
        let minN: Int?
        let nBefore: Int?
        let pctThen: Double?
        let nNow: Int?
        let rankHeldNow: Double?
        let eligibleThen: Bool
        let eligibleNow: Bool
        let decides: Bool
        /// Whether the rung's same-rank figure is one of those the worth-now range spans; nil when not said.
        let inRange: Bool?
        var id: String { rungKey }
        init(from decoder: Decoder) throws {
            let o = SoftObject(decoder)
            // A rung with no key cannot be opened or cited: it is left out of the list.
            guard let key = o.string("rung_key"), !key.isEmpty else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "rung without a key"))
            }
            rungKey = key; rank = o.int("rank"); label = o.string("label"); predicate = o.string("predicate")
            minN = o.int("min_n"); nBefore = o.int("n_before"); pctThen = o.double("pct_then"); nNow = o.int("n_now")
            rankHeldNow = o.double("rank_held_now"); eligibleThen = o.bool("eligible_then") ?? false
            eligibleNow = o.bool("eligible_now") ?? false; decides = o.bool("decides") ?? false
            inRange = o.bool("in_range")
        }
    }
    struct Remark: Decodable, Equatable {
        let commentId: String?
        let postedAt: String?
        let isSeller: Bool
        /// true, false, or not known (nil).
        let afterClose: Bool?
        let kind: String?
        let stance: String?
        let low: Double?
        let high: Double?
        let excerpt: String?
        /// The highest bid on the listing at or before the comment, when the reader gives it.
        let standingBid: Double?
        init(from decoder: Decoder) throws {
            let o = SoftObject(decoder)
            commentId = o.string("comment_id"); postedAt = o.string("posted_at"); isSeller = o.bool("is_seller") ?? false
            afterClose = o.bool("after_close"); kind = o.string("kind"); stance = o.string("stance")
            low = o.double("low"); high = o.double("high"); excerpt = o.string("excerpt")
            standingBid = o.double("standing_bid")
        }
    }
    struct Remarks: Decodable, Equatable {
        let nComments: Int?
        let nAnalysed: Int?
        let items: [Remark]
        init(from decoder: Decoder) throws {
            let o = SoftObject(decoder)
            nComments = o.int("n_comments"); nAnalysed = o.int("n_analysed"); items = o.list("items")
        }
    }

    let sale: Sale?
    let verdict: Verdict?
    let worthNow: WorthNow?
    let rungs: [Rung]
    let remarks: Remarks?
    let unknowns: [String]

    init(from decoder: Decoder) throws {
        let o = SoftObject(decoder)
        sale = o.value("sale"); verdict = o.value("verdict_then"); worthNow = o.value("worth_now")
        rungs = o.list("rungs"); remarks = o.value("remarks"); unknowns = o.list("unknowns")
    }

    private struct Params: Encodable { let p_vehicle_id: String }

    static func fetch(vehicleId: String) async throws -> VehicleSaleRead {
        let res = try await SupabaseService.client.rpc("vehicle_sale_read", params: Params(p_vehicle_id: vehicleId)).execute()
        return try JSONDecoder().decode(VehicleSaleRead.self, from: res.data)
    }
}

/// One sale a rung counted (`vehicle_sale_read_members`).
struct VehicleSaleMember: Decodable, Equatable {
    let vehicleId: String?
    let year: Int?
    let model: String?
    let soldOn: String?
    let price: Double?
    let venue: String?
    let page: String?
    init(from decoder: Decoder) throws {
        let o = SoftObject(decoder)
        vehicleId = o.string("vehicle_id"); year = o.int("year"); model = o.string("model"); soldOn = o.string("sold_on")
        price = o.double("price"); venue = o.string("venue"); page = o.string("page")
    }

    /// The members reader returns at most this many rows whatever is asked.
    static let readerCap = 500
    private struct Params: Encodable {
        let p_vehicle_id: String
        let p_rung_key: String
        let p_window: String
        let p_limit: Int
    }

    static func fetch(vehicleId: String, rungKey: String, window: String, limit: Int) async throws -> [VehicleSaleMember] {
        let res = try await SupabaseService.client
            .rpc("vehicle_sale_read_members",
                 params: Params(p_vehicle_id: vehicleId, p_rung_key: rungKey, p_window: window,
                                p_limit: min(max(limit, 1), readerCap)))
            .execute()
        return try JSONDecoder().decode(LossyList<VehicleSaleMember>.self, from: res.data).items
    }
}

/// One row of `sale_read_verdict_rules`: the percentile range a verdict word stands for, in the table's words.
struct SaleVerdictRule: Decodable, Equatable {
    let ruleId: String?
    let label: String?
    let note: String?
    let active: Bool
    init(from decoder: Decoder) throws {
        let o = SoftObject(decoder)
        ruleId = o.string("rule_id"); label = o.string("label"); note = o.string("note"); active = o.bool("active") ?? true
    }

    static func fetch() async -> [SaleVerdictRule] {
        guard let res = try? await SupabaseService.client.from("sale_read_verdict_rules")
            .select("rule_id,label,note,active,pct_range").order("pct_range").execute() else { return [] }
        return ((try? JSONDecoder().decode(LossyList<SaleVerdictRule>.self, from: res.data))?.items ?? []).filter(\.active)
    }
}

// MARK: The words

/// Where the sale mark sits on the worth-now range. The positions are layout, not figures.
struct SaleSpectrum: Equatable {
    enum Pin: Equatable { case inside, below, above }
    /// The range is one figure (low equals high): a point, not a bar.
    let point: Bool
    /// 0...1 along the range; nil when the reader gave no middle.
    let mid: Double?
    let sale: Double
    let pin: Pin
    /// The sale price, printed beside its mark only when the mark is pinned at an end.
    let pinnedValue: String?
}

enum VehicleSaleRules {
    /// The block is the sold form of the price headline: drawn only for a recorded sale, and only under the
    /// price it is about. A car with no recorded sale also answers "unknown"; that is not "too few to judge".
    static func draws(_ read: VehicleSaleRead?, headlinePrice: Double?) -> Bool {
        guard let read, read.verdict != nil, let sold = read.sale?.price, let headlinePrice else { return false }
        return sold == headlinePrice
    }

    /// A verdict label in the owner's words; nil for a label that is not a verdict.
    static func verdictName(_ label: String?) -> String? {
        switch label {
        case "under": return "Undersold"
        case "on_the_money": return "Right on the money"
        case "over": return "Oversold"
        default: return nil
        }
    }

    /// The verdict in the owner's words. An unknown verdict says why the sale was not judged: "too few" is a
    /// claim about the like sales, and it is not made when the reader names another cause.
    static func verdictWords(_ read: VehicleSaleRead) -> String {
        if let words = verdictName(read.verdict?.label) { return words }
        do {
            if read.unknowns.contains("currency") { return "Not judged: sale currency not confirmed" }
            if read.unknowns.contains("family") { return "Not judged: model family not resolved" }
            return "Too few like sales to judge"
        }
    }

    /// "79th percentile · 19 like sales then": the sale's percentile in the deciding rung and that rung's count.
    static func verdictBasis(_ verdict: VehicleSaleRead.Verdict?) -> String? {
        guard let verdict, ["under", "on_the_money", "over"].contains(verdict.label ?? ""),
              let pct = verdict.pct, let n = verdict.n, n > 0 else { return nil }
        return "\(ordinal(pct)) percentile · \(n) like \(n == 1 ? "sale" : "sales") then"
    }

    static func verdictLine(_ read: VehicleSaleRead) -> String {
        [verdictWords(read), verdictBasis(read.verdict)].compactMap { $0 }.joined(separator: " · ")
    }

    /// A percentile as an ordinal: 86.7 is "87th", 71.4 is "71st".
    static func ordinal(_ pct: Double) -> String {
        let n = Int(pct.rounded())
        let suffix: String
        switch (n % 100, n % 10) {
        case (11...13, _): suffix = "th"
        case (_, 1): suffix = "st"
        case (_, 2): suffix = "nd"
        case (_, 3): suffix = "rd"
        default: suffix = "th"
        }
        return "\(n)\(suffix)"
    }

    /// A reader figure in the fewest characters that drop none of its digits: 44000 is "$44k", 35900 is
    /// "$35.9k", 16250 is "$16,250". Nothing is rounded.
    static func money(_ value: Double) -> String {
        guard value.isFinite, value >= 0, value == value.rounded(), value < 1e12 else {
            return value.formatted(.currency(code: "USD").precision(.fractionLength(0...2)))
        }
        let whole = Int(value)
        if whole >= 1000, whole < 1_000_000 {
            if whole % 1000 == 0 { return "$\(whole / 1000)k" }
            if whole % 100 == 0 { return "$\(whole / 1000).\(whole % 1000 / 100)k" }
        }
        return "$" + whole.formatted()
    }

    /// "Worth now $27.3k–$51.4k · $35.9k at the same rank". A range that is one figure is said as one figure.
    static func worthLine(_ worth: VehicleSaleRead.WorthNow?) -> String? {
        guard let worth else { return nil }
        let rank = worth.mid.map { "\(money($0)) at the same rank" }
        guard let low = worth.low, let high = worth.high else { return rank.map { "Worth now \($0)" } }
        if low == high {
            if let mid = worth.mid, mid != low { return "Worth now \(money(low)) · \(money(mid)) at the same rank" }
            return "Worth now \(money(low)) at the same rank"
        }
        return (["Worth now \(money(low))–\(money(high))"] + [rank].compactMap { $0 }).joined(separator: " · ")
    }

    /// The index-held figure: the sale carried by the family price index, a second method. Its own line, its
    /// own name, never mixed into the rank-held range. The index's verdict is printed as the reader worded it
    /// unless it is a plain direction (up, down, flat).
    static func indexHeldLine(_ held: VehicleSaleRead.IndexHeld?) -> String? {
        guard let held else { return nil }
        let middle = held.mid.map { money($0) }
        var parts: [String]
        if let low = held.low, let high = held.high, low != high {
            parts = ["Index-held \(money(low))–\(money(high))"] + [middle].compactMap { $0 }
        } else if let one = middle ?? held.low.map({ money($0) }) ?? held.high.map({ money($0) }) {
            parts = ["Index-held \(one)"]
        } else {
            return nil
        }
        if let verdict = NukeDisplay.text(held.verdict), !["up", "down", "flat"].contains(verdict) { parts.append(verdict) }
        return parts.joined(separator: " · ")
    }

    /// Where the sale sits against the worth-now range. Outside it, the mark is pinned at that end and the
    /// sale price is printed. Nil when the reader gave no range.
    static func spectrum(sale: Double?, worth: VehicleSaleRead.WorthNow?) -> SaleSpectrum? {
        guard let sale, let low = worth?.low, let high = worth?.high, high >= low else { return nil }
        let pin: SaleSpectrum.Pin = sale < low ? .below : (sale > high ? .above : .inside)
        let printed = pin == .inside ? nil : money(sale)
        if high == low {
            return SaleSpectrum(point: true, mid: 0.5, sale: pin == .below ? 0 : (pin == .above ? 1 : 0.5),
                                pin: pin, pinnedValue: printed)
        }
        let at: (Double) -> Double = { min(1, max(0, ($0 - low) / (high - low))) }
        return SaleSpectrum(point: false, mid: worth?.mid.map(at), sale: at(sale), pin: pin, pinnedValue: printed)
    }

    /// "$30,700 · Jun 14, 2022 · Example Auctions", in full.
    static func saleLine(_ sale: VehicleSaleRead.Sale?) -> String? {
        guard let sale else { return nil }
        let parts = [NukeDisplay.money(sale.price), VehicleScreenRules.runDayText(sale.soldOn), NukeDisplay.text(sale.venue)]
            .compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// A rung's then window: its count and where the sale ranked in it.
    static func rungThen(_ rung: VehicleSaleRead.Rung) -> String {
        guard let n = rung.nBefore else { return "Then: not counted" }
        guard n > 0 else { return "Then: no like sales" }
        let ranked = rung.pctThen.map { "\(ordinal($0)) percentile · \(n) \(n == 1 ? "sale" : "sales")" } ?? "\(n) \(n == 1 ? "sale" : "sales")"
        return "Then: \(ranked)" + (rung.eligibleThen ? "" : tooFew(rung))
    }

    /// A rung's now window: its count and the price at the same rank.
    static func rungNow(_ rung: VehicleSaleRead.Rung) -> String {
        guard let n = rung.nNow else { return "Now: not counted" }
        guard n > 0 else { return "Now: no like sales" }
        let count = "\(n) \(n == 1 ? "sale" : "sales")"
        guard let held = NukeDisplay.money(rung.rankHeldNow) else { return "Now: \(count)" + (rung.eligibleNow ? "" : tooFew(rung)) }
        // A figure the reader left out of the worth-now range is still listed, and marked.
        return "Now: \(count) · \(held) at the same rank" + (rung.inRange == false ? " · outside the range" : "")
    }

    private static func tooFew(_ rung: VehicleSaleRead.Rung) -> String {
        rung.minN.map { " · under \($0), not read" } ?? " · too few, not read"
    }

    /// A remark's line under its excerpt: who, when against the close, and a guessed range as the reader gave it.
    static func remarkLine(_ remark: VehicleSaleRead.Remark) -> String {
        var parts: [String] = []
        if remark.isSeller { parts.append("Seller") }
        if let after = remark.afterClose { parts.append(after ? "after close" : "before close") }
        if remark.kind == "guess" {
            if let low = NukeDisplay.money(remark.low), let high = NukeDisplay.money(remark.high) {
                parts.append(low == high ? "guessed \(low)" : "guessed \(low) to \(high)")
            } else if let one = NukeDisplay.money(remark.low) ?? NukeDisplay.money(remark.high) {
                parts.append("guessed \(one)")
            }
        }
        if let bid = NukeDisplay.money(remark.standingBid) { parts.append("at \(bid) bid") }
        if let day = ProfileClock.day(remark.postedAt) { parts.append(day) }
        return parts.joined(separator: " · ")
    }

    /// Comments were read and none spoke about the price: said with the reader's two counts.
    static func noRemarksLine(_ remarks: VehicleSaleRead.Remarks) -> String? {
        guard remarks.items.isEmpty, let analysed = remarks.nAnalysed, let all = remarks.nComments, all > 0 else { return nil }
        return "No price remarks among the \(analysed) of \(all) comments read."
    }

    /// What the read does not know, in plain words, in the reader's order. A key this build has no words for
    /// prints nothing.
    static func unknownLines(_ read: VehicleSaleRead) -> [String] {
        read.unknowns.compactMap { key in
            switch key {
            case "condition": return "Condition is not measured. This compares price only."
            case "knowledge_as_of":
                if let day = VehicleScreenRules.runDayText(read.worthNow?.newestSaleOn) { return "Newest sale in the data: \(day)." }
                return "The newest sale in the data is not stated."
            case "index_held":
                switch read.worthNow?.indexHeldReason {
                case "series_does_not_cover_sale": return "The price index does not reach back to the sale, so there is no index-held figure."
                case "currency": return "The sale's currency is not confirmed, so the price index is not applied."
                case "no_family": return "The model family is not resolved, so no price index applies."
                default: return "No price index series is fitted for this model family, so there is no index-held figure."
                }
            case "close_instant": return "The closing time is not recorded, only the day. A remark is marked before or after close only where that is certain."
            case "sale": return "No sale is recorded."
            case "sale_amount_withheld": return "The sale amount is withheld."
            case "sale_not_admitted": return "The recorded sale is not confirmed as sold."
            case "currency": return "The sale's currency is not confirmed, so it is not ranked against dollar sales."
            case "fold_sale_date_differs": return "Two records give different dates for the sale."
            case "label_variant": return "The model label carries no variant word to match on."
            case "gearbox": return "The gearbox is not recorded, so the gearbox groups are left out."
            case "family": return "The model family is not resolved, so there are no like sales to compare."
            case "verdict": return "No group has enough like sales to judge the sale."
            case "worth_now": return "No group has enough recent like sales to hold a rank today."
            case "remark_episode": return "The remarks are matched to the sale by date, not by its listing page."
            default: return nil
            }
        }
    }

    /// The rule behind the verdict and the ranges supplied by the rule reader.
    static func ruleLines(_ read: VehicleSaleRead, rules: [SaleVerdictRule]) -> [String] {
        var lines: [String] = []
        let minN = (read.rungs.first(where: \.decides) ?? read.rungs.first)?.minN
        lines.append(minN.map { "The nearest group with at least \($0) like sales before the sale decides." }
                     ?? "The nearest group with enough like sales before the sale decides.")
        let ranges = rules.compactMap { rule -> String? in
            guard let note = NukeDisplay.text(rule.note), let words = verdictName(rule.label) else { return nil }
            return "\(words): \(note)."
        }
        if !ranges.isEmpty { lines.append(contentsOf: ranges) }
        else if ruleIdentifier(read) != nil { lines.append("The verdict's detailed ranges are unavailable.") }
        return lines
    }

    static func ruleIdentifier(_ read: VehicleSaleRead) -> String? {
        NukeDisplay.text(read.verdict?.ruleId)
    }

    static func rungTitle(_ rung: VehicleSaleRead.Rung) -> String {
        if let label = NukeDisplay.text(rung.label), label != rung.rungKey { return label }
        switch rung.rungKey {
        case "year_variant_gearbox": return "Same model year, variant and gearbox"
        case "year_variant": return "Same model year and variant"
        case "year_gearbox": return "Same model year and gearbox"
        case "year": return "Same model year"
        case "span_variant_gearbox": return "Nearby model years, same variant and gearbox"
        case "span_variant": return "Nearby model years, same variant"
        case "span": return "Nearby model years"
        case "family": return "All model years in the family"
        default: return rung.rank.map { "Comparison group \($0)" } ?? "Comparison group"
        }
    }

    /// How many rows to ask the members reader for, and what to say when it cannot return them all.
    static func membersLimit(expected: Int?) -> Int { min(max(expected ?? 200, 1), VehicleSaleMember.readerCap) }
    static func membersShortfall(shown: Int, expected: Int?) -> String? {
        guard let expected, shown < expected else { return nil }
        return "Showing the newest \(shown) of \(expected)."
    }
}

// MARK: The block under the price

/// The sold form of the price headline: the verdict line, the worth-now range with the sale marked on it, and
/// its caption. One door. Drawn only once the reader has answered for a recorded sale at the price above.
struct VehicleSaleVerdictBlock: View {
    let vehicleId: String
    /// The price the headline above is showing; the block is about that price or it is not drawn.
    let headlinePrice: Double?
    let recordedSaleHeadline: Bool

    @State private var read: VehicleSaleRead?
    @State private var open = false
    @State private var failed = false
    @State private var retry = 0

    var body: some View {
        // A stack, not a Group: it is there before the read lands, so the read is asked for at all (a task on
        // a Group with nothing in it never starts). The header's stack has no spacing, so empty it takes no room.
        VStack(spacing: 0) {
            if let read, VehicleSaleRules.draws(read, headlinePrice: headlinePrice) {
                Button { open = true } label: { label(read) }
                    .buttonStyle(.plain)
                    .padding(.horizontal, NukeSpace.lg)
                    .padding(.top, NukeSpace.xs)
                    // Room under the last line, so the strip below does not sit against it.
                    .padding(.bottom, NukeSpace.sm)
                    .accessibilityIdentifier("vehicle.sale.block")
                    .accessibilityHint(Text("Shows the like sales behind this"))
                    .sheet(isPresented: $open) { VehicleSaleReadSheet(vehicleId: vehicleId, read: read) }
            } else if recordedSaleHeadline && failed {
                Button("Couldn’t load like sales. Retry") { retry += 1 }
                    .font(.footnote)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, NukeSpace.lg)
                    .padding(.vertical, NukeSpace.sm)
                    .accessibilityIdentifier("vehicle.sale.retry")
            } else if recordedSaleHeadline && read == nil {
                ProgressView("Loading like sales")
                    .font(.footnote)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, NukeSpace.lg)
                    .padding(.vertical, NukeSpace.sm)
            }
        }
        .task(id: retry) { await load() }
    }

    private func label(_ read: VehicleSaleRead) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(VehicleSaleRules.verdictWords(read))
                    .font(.subheadline.weight(.semibold))
                    .layoutPriority(1)
                if let basis = VehicleSaleRules.verdictBasis(read.verdict) {
                    Text(basis).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("vehicle.sale.verdict")
            if let spec = VehicleSaleRules.spectrum(sale: read.sale?.price, worth: read.worthNow) {
                VehicleSaleSpectrumView(spec: spec)
                    .accessibilityHidden(true)
            }
            if let worth = VehicleSaleRules.worthLine(read.worthNow) {
                Text(worth).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .accessibilityIdentifier("vehicle.sale.worth")
            }
            if let held = VehicleSaleRules.indexHeldLine(read.worthNow?.indexHeld) {
                Text(held).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .accessibilityIdentifier("vehicle.sale.index_held")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// A read that fails is asked once more: a failure is not "no sale".
    private func load() async {
        failed = false
        for attempt in 0..<2 {
            do {
                let answer = try await VehicleSaleRead.fetch(vehicleId: vehicleId)
                guard !Task.isCancelled else { return }
                read = answer
                return
            } catch {
                guard !Task.isCancelled else { return }
                guard attempt == 0 else { failed = true; return }
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
    }
}

/// The worth-now range as one horizontal line: its ends are the range's low and high, the tick is the middle,
/// the dot is the sale. A sale outside the range sits at that end with its price printed.
struct VehicleSaleSpectrumView: View {
    let spec: SaleSpectrum

    private var caption: String { spec.pinnedValue.map { "sold \($0)" } ?? "sold" }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let inset: CGFloat = 5
            let x: (Double) -> CGFloat = { inset + CGFloat($0) * max(0, width - inset * 2) }
            ZStack(alignment: .topLeading) {
                Capsule().fill(Color.primary.opacity(0.16))
                    .frame(width: width, height: spec.point ? 2 : 6)
                    .offset(y: spec.point ? 6 : 4)
                if let mid = spec.mid {
                    Rectangle().fill(Color.primary.opacity(0.6))
                        .frame(width: 2, height: 14)
                        .offset(x: x(mid) - 1)
                }
                Circle().fill(Color.primary)
                    .frame(width: 10, height: 10)
                    .overlay(Circle().stroke(.background, lineWidth: 2))
                    .offset(x: x(spec.sale) - 5, y: 2)
                Text(caption)
                    .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                    .fixedSize()
                    .alignmentGuide(.leading) { d in -min(max(x(spec.sale) - d.width / 2, 0), max(0, width - d.width)) }
                    .offset(y: 16)
            }
        }
        .frame(height: 30)
        .accessibilityIdentifier("vehicle.sale.spectrum")
    }
}

// MARK: The door

/// Everything behind the verdict, in place: the sale, every rung with its counts (the deciding one marked, each
/// opening its cited sales), what was said about the price, what is not known, and the rule.
struct VehicleSaleReadSheet: View {
    let vehicleId: String
    let read: VehicleSaleRead

    @Environment(\.dismiss) private var dismiss
    @State private var rules: [SaleVerdictRule] = []

    var body: some View {
        NavigationStack {
            List {
                Section("The sale") {
                    // One line each, shrunk before it would wrap; never cut short.
                    Group {
                        if let sale = VehicleSaleRules.saleLine(read.sale) {
                            Text("Sold \(sale)").monospacedDigit()
                        }
                        Text(VehicleSaleRules.verdictLine(read)).font(.body.weight(.semibold))
                        if let worth = VehicleSaleRules.worthLine(read.worthNow) { Text(worth).monospacedDigit() }
                        if let held = VehicleSaleRules.indexHeldLine(read.worthNow?.indexHeld) { Text(held).monospacedDigit() }
                    }
                    .lineLimit(1).minimumScaleFactor(0.6)
                }
                if !read.rungs.isEmpty {
                    Section("Like sales, nearest group first") {
                        ForEach(read.rungs) { rung in
                            NavigationLink {
                                VehicleSaleRungSales(vehicleId: vehicleId, rung: rung)
                            } label: { rungLabel(rung) }
                            .accessibilityIdentifier("vehicle.sale.rung.\(rung.rungKey)")
                        }
                    }
                }
                if let remarks = read.remarks, !remarks.items.isEmpty {
                    Section {
                        ForEach(Array(remarks.items.enumerated()), id: \.offset) { _, remark in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(remark.excerpt ?? "").font(.callout)
                                let line = VehicleSaleRules.remarkLine(remark)
                                if !line.isEmpty { Text(line).font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                    } header: {
                        Text("What was said about the price")
                    } footer: {
                        if let analysed = remarks.nAnalysed, let all = remarks.nComments {
                            Text("\(analysed) of \(all) comments were read for price remarks.")
                        }
                    }
                }
                if let remarks = read.remarks, remarks.items.isEmpty, let line = VehicleSaleRules.noRemarksLine(remarks) {
                    Section("What was said about the price") { Text(line).font(.callout).foregroundStyle(.secondary) }
                }
                let unknowns = VehicleSaleRules.unknownLines(read)
                if !unknowns.isEmpty {
                    Section("Not known") {
                        ForEach(Array(unknowns.enumerated()), id: \.offset) { _, line in Text(line).font(.callout) }
                    }
                }
                Section("The rule") {
                    ForEach(Array(VehicleSaleRules.ruleLines(read, rules: rules).enumerated()), id: \.offset) { _, line in
                        Text(line).font(.callout)
                    }
                    if let identifier = VehicleSaleRules.ruleIdentifier(read) {
                        DisclosureGroup("Technical details") {
                            LabeledContent("Rule identifier", value: identifier)
                        }
                    }
                }
            }
            .navigationTitle("Like sales")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task { rules = await SaleVerdictRule.fetch() }
        .accessibilityIdentifier("vehicle.sale.sheet")
    }

    private func rungLabel(_ rung: VehicleSaleRead.Rung) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(VehicleSaleRules.rungTitle(rung)).font(.body.weight(rung.decides ? .semibold : .regular))
                if rung.decides {
                    Text("decides").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                }
            }
            Text(VehicleSaleRules.rungThen(rung)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            Text(VehicleSaleRules.rungNow(rung)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
    }
}

/// The sales one rung counted, then or now, as the members reader returns them. Each sale opens its vehicle.
struct VehicleSaleRungSales: View {
    let vehicleId: String
    let rung: VehicleSaleRead.Rung

    @State private var window = "then"
    @State private var rows: [VehicleSaleMember] = []
    @State private var loadedKey: String?
    @State private var failed = false

    private var expected: Int? { window == "then" ? rung.nBefore : rung.nNow }

    var body: some View {
        List {
            Section {
                Picker("Window", selection: $window) {
                    Text("Then").tag("then")
                    Text("Now").tag("now")
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("vehicle.sale.members.window")
            }
            Section {
                if loadedKey != window, !failed {
                    ProgressView().frame(maxWidth: .infinity)
                } else if failed {
                    Button("These sales could not be read. Try again.") { Task { await load() } }
                } else if rows.isEmpty {
                    Text("No like sales in this window.").foregroundStyle(.secondary)
                } else {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        if let id = row.vehicleId, UUID(uuidString: id) != nil {
                            NavigationLink {
                                VehicleDetailView(vehicleId: id.lowercased(), embedInNavigationStack: false)
                            } label: { rowLabel(row) }
                        } else {
                            rowLabel(row)
                        }
                    }
                }
            } header: {
                Text(window == "then" ? VehicleSaleRules.rungThen(rung) : VehicleSaleRules.rungNow(rung))
            } footer: {
                if loadedKey == window, let short = VehicleSaleRules.membersShortfall(shown: rows.count, expected: expected) {
                    Text(short)
                }
            }
            DisclosureGroup("Technical details") {
                LabeledContent("Comparison group identifier", value: rung.rungKey)
            }
        }
        .navigationTitle(VehicleSaleRules.rungTitle(rung))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: window) { await load() }
    }

    private func rowLabel(_ row: VehicleSaleMember) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text([row.year.map(String.init), NukeDisplay.text(row.model)].compactMap { $0 }.joined(separator: " "))
            Text([NukeDisplay.money(row.price), VehicleScreenRules.runDayText(row.soldOn), NukeDisplay.text(row.venue)]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    private func load() async {
        let asked = window
        failed = false
        do {
            let found = try await VehicleSaleMember.fetch(vehicleId: vehicleId, rungKey: rung.rungKey, window: asked,
                                                          limit: VehicleSaleRules.membersLimit(expected: expected))
            guard !Task.isCancelled, asked == window else { return }
            rows = found
            loadedKey = asked
        } catch {
            guard !Task.isCancelled, asked == window else { return }
            failed = true
        }
    }
}
