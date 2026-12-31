// ProfileDocument.swift — the kit's shapes, in Swift.
//
// The web has `nuke_frontend/src/kit/types.ts`: the only shapes a page may render. This file is
// the same contract for the phone. `vehicle_profile_read(uuid)` (migration 20261013143000) returns
// one ProfileRead: every fact is a Claim with its source, clock and trust, and every strip states
// its Coverage (n of N, as of a clock). A raw column has no way onto a screen without becoming a
// Claim; a number has no way onto a screen without its Coverage. The read is SECURITY INVOKER, so
// the viewer's own row policies decide what the document carries: the app never reasons about
// which table a fact came from, and never widens what the database let it see.
//
// Keep this file in step with kit/types.ts. When the read grows a section (gallery, timeline,
// measures), add its case here and render it through the same primitives; never add a second
// client-side query for something the document should carry.

import Foundation

/// Who the database says is reading: decided by auth.uid() inside the read, never by the client.
/// A viewer value the app does not know fails closed to anon.
enum ProfileViewer: String, Decodable {
    case anon, contributor, owner
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ProfileViewer(rawValue: raw) ?? .anon
    }
}

/// Optional broadcast / auction video moment for a sale claim (`kit/types.ts` #1823).
struct SaleVideoMoment: Decodable, Equatable {
    var url: String? = nil
    var startSeconds: Int? = nil
    var endSeconds: Int? = nil
    var lotNumber: String? = nil
    var auctionName: String? = nil
    var searchQuery: String? = nil
    var lotUrl: String? = nil
    var title: String? = nil
    var priceText: String? = nil
    var imageUrl: String? = nil

    private enum CodingKeys: String, CodingKey {
        case url
        case startSeconds, start_seconds
        case endSeconds, end_seconds
        case lotNumber, lot_number
        case auctionName, auction_name
        case searchQuery, search_query
        case lotUrl, lot_url
        case title
        case priceText, price_text
        case imageUrl, image_url
    }

    init(
        url: String? = nil,
        startSeconds: Int? = nil,
        endSeconds: Int? = nil,
        lotNumber: String? = nil,
        auctionName: String? = nil,
        searchQuery: String? = nil,
        lotUrl: String? = nil,
        title: String? = nil,
        priceText: String? = nil,
        imageUrl: String? = nil
    ) {
        self.url = url
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
        self.lotNumber = lotNumber
        self.auctionName = auctionName
        self.searchQuery = searchQuery
        self.lotUrl = lotUrl
        self.title = title
        self.priceText = priceText
        self.imageUrl = imageUrl
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.url = try? c.decodeIfPresent(String.self, forKey: .url)
        self.startSeconds = (try? c.decodeIfPresent(Int.self, forKey: .startSeconds))
            ?? (try? c.decodeIfPresent(Int.self, forKey: .start_seconds))
        self.endSeconds = (try? c.decodeIfPresent(Int.self, forKey: .endSeconds))
            ?? (try? c.decodeIfPresent(Int.self, forKey: .end_seconds))
        self.lotNumber = (try? c.decodeIfPresent(String.self, forKey: .lotNumber))
            ?? (try? c.decodeIfPresent(String.self, forKey: .lot_number))
        self.auctionName = (try? c.decodeIfPresent(String.self, forKey: .auctionName))
            ?? (try? c.decodeIfPresent(String.self, forKey: .auction_name))
        self.searchQuery = (try? c.decodeIfPresent(String.self, forKey: .searchQuery))
            ?? (try? c.decodeIfPresent(String.self, forKey: .search_query))
        self.lotUrl = (try? c.decodeIfPresent(String.self, forKey: .lotUrl))
            ?? (try? c.decodeIfPresent(String.self, forKey: .lot_url))
        self.title = try? c.decodeIfPresent(String.self, forKey: .title)
        self.priceText = (try? c.decodeIfPresent(String.self, forKey: .priceText))
            ?? (try? c.decodeIfPresent(String.self, forKey: .price_text))
        self.imageUrl = (try? c.decodeIfPresent(String.self, forKey: .imageUrl))
            ?? (try? c.decodeIfPresent(String.self, forKey: .image_url))
    }

    /// Formats `startSeconds` as `m:ss` or `h:mm:ss` (`Claim.tsx`).
    var startLabel: String? {
        guard let s = startSeconds, s >= 0 else { return nil }
        let h = s / 3600
        let m = (s % 3600) / 60
        let sec = s % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, sec) }
        return String(format: "%d:%02d", m, sec)
    }

    /// Resolves a direct or YouTube watch URL (`https://www.youtube.com/watch?v=...&t=...`) when `url` is a URL or 11-char YouTube ID.
    var watchableURL: URL? {
        guard let raw = url?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if raw.lowercased().hasPrefix("http"), var comps = URLComponents(string: raw) {
            if let s = startSeconds, s > 0, comps.host?.contains("youtube.com") == true || comps.host?.contains("youtu.be") == true {
                var items = comps.queryItems ?? []
                if !items.contains(where: { $0.name == "t" || $0.name == "start" }) {
                    items.append(URLQueryItem(name: "t", value: "\(s)s"))
                    comps.queryItems = items
                }
            }
            return comps.url
        }
        // Bare 11-char YouTube video ID
        let idChars = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-")
        if raw.count == 11, raw.unicodeScalars.allSatisfy({ idChars.contains($0) }) {
            var s = "https://www.youtube.com/watch?v=\(raw)"
            if let start = startSeconds, start > 0 { s += "&t=\(start)s" }
            return URL(string: s)
        }
        return nil
    }
}

/// Where a claim came from: the evidence class, and a pointer at the evidence.
struct ClaimSource: Decodable, Equatable {
    /// An evidence class the app does not know is read as the record (legacy), dim and open,
    /// never as a reason to drop the whole document.
    enum Kind: String, Decodable, Equatable {
        case listing, owner, image, document, agent, model, legacy
        init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Kind(rawValue: raw) ?? .legacy
        }
        /// The web's SOURCE_KIND_LABEL, used when a source carries no label of its own.
        var displayName: String {
            switch self {
            case .listing: return "Listing"
            case .owner: return "Owner"
            case .image: return "Image"
            case .document: return "Document"
            case .agent: return "Agent"
            case .model: return "Model"
            case .legacy: return "Legacy record"
            }
        }
    }
    let kind: Kind
    var url: String?
    let id: String?
    let method: String?
    let label: String?
    var logoUrl: String? = nil
    var lotNumber: String? = nil
    var auctionName: String? = nil
    var video: SaleVideoMoment? = nil

    private enum CodingKeys: String, CodingKey {
        case kind, url, id, method, label, name, video
        case logoUrl, logo_url
        case lotNumber, lot_number
        case auctionName, auction_name
    }

    init(
        kind: Kind,
        url: String? = nil,
        id: String? = nil,
        method: String? = nil,
        label: String? = nil,
        logoUrl: String? = nil,
        lotNumber: String? = nil,
        auctionName: String? = nil,
        video: SaleVideoMoment? = nil
    ) {
        self.kind = kind
        self.url = url
        self.id = id
        self.method = method
        self.label = label
        self.logoUrl = logoUrl
        self.lotNumber = lotNumber
        self.auctionName = auctionName
        self.video = video
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.kind = (try? c.decode(Kind.self, forKey: .kind)) ?? .legacy
        self.url = try? c.decodeIfPresent(String.self, forKey: .url)
        self.id = try? c.decodeIfPresent(String.self, forKey: .id)
        self.method = try? c.decodeIfPresent(String.self, forKey: .method)
        self.label = (try? c.decodeIfPresent(String.self, forKey: .label))
            ?? (try? c.decodeIfPresent(String.self, forKey: .name))
        self.logoUrl = (try? c.decodeIfPresent(String.self, forKey: .logoUrl))
            ?? (try? c.decodeIfPresent(String.self, forKey: .logo_url))
        self.lotNumber = (try? c.decodeIfPresent(String.self, forKey: .lotNumber))
            ?? (try? c.decodeIfPresent(String.self, forKey: .lot_number))
        self.auctionName = (try? c.decodeIfPresent(String.self, forKey: .auctionName))
            ?? (try? c.decodeIfPresent(String.self, forKey: .auction_name))
        self.video = try? c.decodeIfPresent(SaleVideoMoment.self, forKey: .video)
    }

    /// A URL only when it is one the phone can open; the read ships listing URLs, never storage keys.
    var openableURL: URL? {
        WebLink.url(url)
    }

    var effectiveLotNumber: String? {
        if let lotNumber, !lotNumber.isEmpty { return lotNumber }
        if let vLot = video?.lotNumber, !vLot.isEmpty { return vLot }
        return nil
    }

    var effectiveAuctionName: String? {
        if let auctionName, !auctionName.isEmpty { return auctionName }
        if let vName = video?.auctionName, !vName.isEmpty { return vName }
        return nil
    }

    var lotLine: String? {
        let parts = [
            effectiveLotNumber.map { "Lot \($0)" },
            effectiveAuctionName
        ].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// A claim's value is a JSON scalar: the read puts strings and numbers in it.
enum ClaimValue: Decodable {
    case string(String)
    case number(Double)

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let n = try? c.decode(Double.self) { self = .number(n); return }
        if let s = try? c.decode(String.self) { self = .string(s); return }
        if let b = try? c.decode(Bool.self) { self = .string(b ? "yes" : "no"); return }
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "Claim value is not a scalar")
    }

    var number: Double? { if case .number(let n) = self { return n } else { return nil } }
    var text: String {
        switch self {
        case .string(let s): return s
        case .number(let n):
            // A whole number prints without a fraction; never through Int(n), which traps past Int range.
            if n.isFinite, n == n.rounded(), abs(n) < 1e15 { return n.formatted(.number.precision(.fractionLength(0)).grouping(.never)) }
            return String(n)
        }
    }
}

/// Limits returned by the same reader as the value. A seller's specification is
/// not proof of either factory equipment or the vehicle's present configuration.
struct ClaimQualification: Decodable, Equatable {
    let role: String?
    let factory_configuration_status: String?
    let current_configuration_status: String?
    let limitation: String?

    var hasContent: Bool {
        !rows.isEmpty || !(limitation?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    var rows: [(label: String, value: String)] {
        [("Claim basis", role), ("Factory configuration", factory_configuration_status),
         ("Current configuration", current_configuration_status)].compactMap { label, value in
            guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return (label, value.replacingOccurrences(of: "_", with: " ").capitalized)
        }
    }
}

/// One attributed fact: a value, who said it, when it was observed, how far to trust it (0 to 1).
struct Claim: Decodable {
    let value: ClaimValue
    let unit: String?
    var source: ClaimSource
    var observed_at: String?
    let trust: Double
    var qualification: ClaimQualification? = nil

    /// Trust as the web shows it: a whole percentage, clamped.
    var trustPercent: Int { Int((min(1, max(0, trust)) * 100).rounded()) }

    /// The claim on the app's one trust ladder (RootedValue.swift), as the web's ClaimView treats
    /// it: every claim opens to its source and trust. A legacy claim is the record itself, dim but
    /// open; an attributed claim carries a source; a model output is projected. Nothing is "proven"
    /// from the read alone: the read does not say a row was owner-confirmed, so no seal is filled.
    var rootStatus: RootStatus {
        switch source.kind {
        case .owner, .document, .listing, .image, .agent: return .attributed
        case .model: return .projected
        case .legacy: return .recorded
        }
    }

    /// The line under a value: the observed day when the claim carries a clock, and for a legacy
    /// value the record it is and its verification status, since no observation stands beneath it.
    var decayLine: String? {
        let day = ProfileClock.day(observed_at)
        if source.kind == .legacy {
            let trustLabel = trustPercent >= 80 ? "verified" : (trustPercent >= 50 ? "partial" : "unverified")
            return [source.label ?? "vehicle record", day, trustLabel].compactMap { $0 }.joined(separator: " · ")
        }
        return day
    }

    /// The source line of the web's SourceView: the label the read gave, or the class name, then the method.
    var sourceLine: String {
        let base = source.label?.isEmpty == false ? source.label! : source.kind.displayName
        if let m = source.method, !m.isEmpty, m != source.label { return "\(base) · \(m)" }
        return base
    }

    /// True when this claim represents an auction sale or carries a broadcast video moment (`Claim.tsx`).
    var isAuctionSaleClaim: Bool {
        if source.video != nil { return true }
        if source.method == "sold" || unit == "USD" {
            let combined = "\(source.label ?? "") \(source.url ?? "")".lowercased()
            let knownHouses = ["mecum", "bring a trailer", "bringatrailer", "bat", "cars & bids", "cars and bids", "carsandbids", "rm sotheby", "rmsothebys", "gooding", "bonhams", "broad arrow", "broadarrow", "sbx", "barrett"]
            if knownHouses.contains(where: { combined.contains($0) }) || source.effectiveLotNumber != nil {
                return true
            }
        }
        return false
    }

    /// Fallback YouTube search URL for finding the auction sale broadcast moment (`Claim.tsx`).
    func youtubeSearchURL(vehicleTitle: String? = nil) -> URL? {
        let sourceName = source.label?.isEmpty == false ? source.label! : source.kind.displayName
        let q: String
        if let sq = source.video?.searchQuery, !sq.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            q = sq
        } else {
            q = [
                sourceName,
                source.effectiveAuctionName,
                source.effectiveLotNumber.map { "Lot \($0)" },
                source.video?.title ?? vehicleTitle,
                "auction sold"
            ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        }
        var comps = URLComponents(string: "https://www.youtube.com/results")
        comps?.queryItems = [URLQueryItem(name: "search_query", value: q)]
        return comps?.url
    }
}

/// The denominator every number carries: n of `of` members of `grain`, as of a clock.
struct Coverage: Decodable {
    let n: Int
    let of: Int
    let grain: String
    let as_of: String?

    /// The web CoverageView's sentence: "1 of 5 facts attributed · as of Jun 23, 2026". Nil when there was nothing to
    /// count; a clock the server didn't send is left out.
    var sentence: String? {
        guard of > 0 else { return nil }
        let counted = "\(n.formatted()) of \(of.formatted()) \(grain)"
        return ProfileClock.day(as_of).map { "\(counted) · as of \($0)" } ?? counted
    }
}

/// A computed number with its method and coverage. A rank renders only above the floor.
struct Measure: Decodable {
    struct Rank: Decodable { let p: Double; let n: Int }
    let label: String
    let value: Double
    let unit: String
    let method: String
    let coverage: Coverage
    let rank: Rank?

    /// Equal to the kit's RANK_FLOOR and the stacks' MIN_DISTRIBUTION: fewer measured peers and no percentile is shown.
    static let rankFloor = 5

    /// "P62" only when enough peers were measured; otherwise nil, never a number.
    var rankLabel: String? {
        guard let rank, rank.n >= Self.rankFloor, rank.p.isFinite else { return nil }
        return "P\(Int(min(100, max(0, rank.p)).rounded()))"
    }
}

/// A gallery image the read admitted. `gate` is typed as the one value the kit allows, so an
/// image the vision gate did not approve cannot exist in a document.
struct GalleryImageDoc: Decodable {
    let id: String
    let url: String
    let taken_at: String?
    let gate: String
    var isApproved: Bool { gate == "approved" }
}

/// Orthogonal vehicle configuration facets (`series`, `trim_facet`, `body_facet`) decoded from
/// `vehicle_profile_read` or classified from the record's masthead/strip fields, matching web `VehicleBadgeBar`.
struct ProfileVehicleFacets: Decodable, Equatable {
    let series: String?
    let trim_facet: String?
    let body_facet: String?

    var trimFacet: String? { trim_facet }
    var bodyFacet: String? { body_facet }
    var trim: String? { trim_facet }
    var body: String? { body_facet }

    var isEmpty: Bool {
        series == nil && trim_facet == nil && body_facet == nil
    }

    private enum CodingKeys: String, CodingKey {
        case series, series_facet, seriesFacet
        case trim_facet, trimFacet, trim
        case body_facet, bodyFacet, body_style_facet, bodyStyleFacet, body, body_style
    }

    init(series: String? = nil, trim_facet: String? = nil, body_facet: String? = nil) {
        self.series = Self.clean(series)
        self.trim_facet = Self.clean(trim_facet)
        self.body_facet = Self.clean(body_facet)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func firstString(_ keys: [CodingKeys]) -> String? {
            for k in keys {
                if let val = try? c.decodeIfPresent(String.self, forKey: k),
                   let cleaned = Self.clean(val) {
                    return cleaned
                }
            }
            return nil
        }
        let s = firstString([.series, .series_facet, .seriesFacet])
        let t = firstString([.trim_facet, .trimFacet, .trim])
        let b = firstString([.body_facet, .bodyFacet, .body_style_facet, .bodyStyleFacet, .body, .body_style])
        self.init(series: s, trim_facet: t, body_facet: b)
    }

    static func clean(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    /// A value's words, lowercased, for telling whether two fields hold the same token.
    static func words(_ value: String) -> [String] {
        value.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    /// Fields joined with " · ", less any field whose every word an earlier field already holds: a model of
    /// "Impala SS Coupe" and a body of "Coupe" read "Impala SS Coupe", not "Impala SS Coupe · Coupe".
    static func joinDistinct(_ parts: [String]) -> String {
        var kept: [String] = []
        var seen = Set<String>()
        for part in parts.flatMap({ $0.components(separatedBy: " · ") }) {
            let w = words(part)
            guard !w.isEmpty, !w.allSatisfy(seen.contains) else { continue }
            kept.append(part.trimmingCharacters(in: .whitespaces))
            seen.formUnion(w)
        }
        return kept.joined(separator: " · ")
    }
}

/// The masthead as the read ships it: raw identity columns for the client's display hygiene.
struct IdentitySource: Decodable {
    let year: Int?
    let make: String?
    let model: String?
    let normalized_model: String?
    let series: String?
    let series_facet: String?
    let trim: String?
    let trim_facet: String?
    let body_style: String?
    let canonical_body_style: String?
    let body_facet: String?
    let transmission: String?
    let transmission_model: String?

    init(
        year: Int? = nil,
        make: String? = nil,
        model: String? = nil,
        normalized_model: String? = nil,
        series: String? = nil,
        series_facet: String? = nil,
        trim: String? = nil,
        trim_facet: String? = nil,
        body_style: String? = nil,
        canonical_body_style: String? = nil,
        body_facet: String? = nil,
        transmission: String? = nil,
        transmission_model: String? = nil
    ) {
        self.year = year
        self.make = make
        self.model = model
        self.normalized_model = normalized_model
        self.series = series
        self.series_facet = series_facet
        self.trim = trim
        self.trim_facet = trim_facet
        self.body_style = body_style
        self.canonical_body_style = canonical_body_style
        self.body_facet = body_facet
        self.transmission = transmission
        self.transmission_model = transmission_model
    }
}

/// One section of the document. Unknown kinds decode to `.unknown` and render nothing: a newer
/// read never breaks an older app, and an older read never makes the app invent a section.
enum ProfileSection: Decodable {
    struct Masthead: Decodable {
        let identity_source: IdentitySource
        let year: Int?
        let make: String?
        let model: String?
        let price: Claim?
        let priceLabel: String?
        let identityMarks: [VehicleIdentityMark]?
        let facets: ProfileVehicleFacets?
        /// Every header token's line items (`vehicle_facet_items`), keyed by token. Location is not
        /// carried; it is read when its token opens. Missing or malformed decodes to empty.
        let tokenItems: TokenItems
        /// The auction form the reader qualified for the existing header (`masthead.header_form`,
        /// docs/market/VEHICLE_HEADER_FORM_RULES.md). Nil when the reader holds none; a malformed one decodes to nil
        /// and never fails the read.
        let headerForm: AuctionHeaderForm?

        private enum CodingKeys: String, CodingKey {
            case identity_source, year, make, model, price, priceLabel
            case identityMarks, identity_marks
            case facets, vehicle_facets
            case token_items
            case header_form
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.identity_source = try c.decode(IdentitySource.self, forKey: .identity_source)
            self.year = try c.decodeIfPresent(Int.self, forKey: .year)
            self.make = try c.decodeIfPresent(String.self, forKey: .make)
            self.model = try c.decodeIfPresent(String.self, forKey: .model)
            self.price = try c.decodeIfPresent(Claim.self, forKey: .price)
            self.priceLabel = try c.decodeIfPresent(String.self, forKey: .priceLabel)
            self.identityMarks = (try? c.decodeIfPresent([VehicleIdentityMark].self, forKey: .identityMarks))
                ?? (try? c.decodeIfPresent([VehicleIdentityMark].self, forKey: .identity_marks))
            self.facets = (try? c.decodeIfPresent(ProfileVehicleFacets.self, forKey: .facets))
                ?? (try? c.decodeIfPresent(ProfileVehicleFacets.self, forKey: .vehicle_facets))
            self.tokenItems = TokenItems.decode(from: c, forKey: .token_items)
            self.headerForm = (try? c.decodeIfPresent(AuctionHeaderForm.self, forKey: .header_form)) ?? nil
        }
    }
    struct Facet: Decodable {
        let dimension: String
        let label: String
        let member: Claim
    }
    /// A header token the read has no established member for; it opens what would establish it.
    struct Gap: Decodable, Equatable {
        /// The reader's best non-established item for the token (`gaps[].lead`, #3500): the first item with a value
        /// whose status is established, reading, claim or conflict, current facet first. The gap stays a gap.
        struct Lead: Decodable, Equatable {
            let key: String?
            let value: ItemJSON?
            let status: String?
        }
        let dimension: String
        let label: String
        var lead: Lead? = nil

        private enum CodingKeys: String, CodingKey { case dimension, label, lead }
        init(dimension: String, label: String, lead: Lead? = nil) {
            self.dimension = dimension; self.label = label; self.lead = lead
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            dimension = try c.decode(String.self, forKey: .dimension)
            label = try c.decode(String.self, forKey: .label)
            // Optional and new: a malformed lead must not drop the gap.
            lead = (try? c.decodeIfPresent(Lead.self, forKey: .lead)) ?? nil
        }

        /// "RWD · reading": the lead's value, with its status when it is not established. Nil without a usable lead.
        var leadText: String? {
            guard let lead, let v = ItemText.valueText(lead.value) else { return nil }
            guard let st = lead.status, !st.isEmpty, st != "established" else { return v }
            return "\(v) · \(st)"
        }
    }
    struct Strip: Decodable {
        let coverage: Coverage
        let facets: [Facet]
        let odometer: Claim?
        /// Tokens not established (`strip.gaps`); an older read without them decodes to empty.
        let gaps: [Gap]

        private enum CodingKeys: String, CodingKey { case coverage, facets, odometer, gaps }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.coverage = try c.decode(Coverage.self, forKey: .coverage)
            self.facets = try c.decode([Facet].self, forKey: .facets)
            self.odometer = try c.decodeIfPresent(Claim.self, forKey: .odometer)
            self.gaps = ((try? c.decodeIfPresent(LossyList<Gap>.self, forKey: .gaps)) ?? nil)?.items ?? []
        }
    }
    struct Measures: Decodable {
        let stack: String
        let title: String
        let coverage: Coverage
        let items: [Measure]
    }
    struct TimelineDay: Decodable {
        let day: String
        let kinds: [String: Int]
    }
    struct Timeline: Decodable {
        let coverage: Coverage
        let days: [TimelineDay]
    }
    struct Table: Decodable {
        let title: String
        let coverage: Coverage
        let columns: [String]
        let rows: [[Claim]]
    }
    struct Gallery: Decodable {
        let coverage: Coverage
        let images: [GalleryImageDoc]
    }

    case masthead(Masthead)
    case strip(Strip)
    case measures(Measures)
    case timeline(Timeline)
    case table(Table)
    case gallery(Gallery)
    case unknown(kind: String)

    private enum KindKey: String, CodingKey { case kind }

    init(from decoder: Decoder) throws {
        let kind = try decoder.container(keyedBy: KindKey.self).decode(String.self, forKey: .kind)
        let body = try decoder.singleValueContainer()
        switch kind {
        case "masthead": self = .masthead(try body.decode(Masthead.self))
        case "strip": self = .strip(try body.decode(Strip.self))
        case "measures": self = .measures(try body.decode(Measures.self))
        case "timeline": self = .timeline(try body.decode(Timeline.self))
        case "table": self = .table(try body.decode(Table.self))
        case "gallery": self = .gallery(try body.decode(Gallery.self))
        default: self = .unknown(kind: kind)
        }
    }
}

/// The seller or auction description carried by `vehicle_profile_read` (`profileDocument.ts`).
struct ProfileDescription: Decodable, Equatable {
    let text: String
    let length: Int
    let source: ClaimSource
    let observed_at: String?
}

/// Full-record testimony counts returned by `vehicle_testimony_summary(p_vehicle_id)`.
struct VehicleTestimonySummary: Decodable, Equatable {
    let total: Int
    let events: Int
    let images: Int
    let observations: Int
    let documents: Int
    let service: Int

    var sentence: String {
        var parts: [String] = []
        if events > 0 { parts.append("\(events.formatted()) \(events == 1 ? "event" : "events")") }
        if images > 0 { parts.append("\(images.formatted()) \(images == 1 ? "photo" : "photos")") }
        if observations > 0 { parts.append("\(observations.formatted()) \(observations == 1 ? "observation" : "observations")") }
        if documents > 0 { parts.append("\(documents.formatted()) \(documents == 1 ? "document" : "documents")") }
        if service > 0 { parts.append("\(service.formatted()) service") }
        let breakdown = parts.isEmpty ? "" : " (\(parts.joined(separator: " · ")))"
        return "\(total.formatted()) testimony items\(breakdown)"
    }
}

/// One page, as a document: sections in the order the data supports, for one viewer, at one clock.
struct ProfileRead: Decodable {
    let vehicle_id: String
    let viewer: ProfileViewer
    let read_at: String
    let sections: [ProfileSection]
    let description: ProfileDescription?
    let identityMarks: [VehicleIdentityMark]?
    let facets: ProfileVehicleFacets?

    private enum CodingKeys: String, CodingKey {
        case vehicle_id, viewer, read_at, sections, description
        case identityMarks, identity_marks
        case facets, vehicle_facets
        case series, series_facet, trim_facet, body_facet
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.vehicle_id = try c.decode(String.self, forKey: .vehicle_id)
        self.viewer = try c.decode(ProfileViewer.self, forKey: .viewer)
        self.read_at = try c.decode(String.self, forKey: .read_at)
        self.sections = try c.decode([ProfileSection].self, forKey: .sections)
        self.description = try c.decodeIfPresent(ProfileDescription.self, forKey: .description)

        let topMarks = (try? c.decodeIfPresent([VehicleIdentityMark].self, forKey: .identityMarks))
            ?? (try? c.decodeIfPresent([VehicleIdentityMark].self, forKey: .identity_marks))
        var mastheadSection: ProfileSection.Masthead?
        for s in self.sections {
            if case .masthead(let m) = s {
                mastheadSection = m
                break
            }
        }
        self.identityMarks = topMarks ?? mastheadSection?.identityMarks

        if let explicitFacets = (try? c.decodeIfPresent(ProfileVehicleFacets.self, forKey: .facets))
            ?? (try? c.decodeIfPresent(ProfileVehicleFacets.self, forKey: .vehicle_facets))
            ?? mastheadSection?.facets {
            self.facets = explicitFacets
        } else {
            let topSeries = (try? c.decodeIfPresent(String.self, forKey: .series_facet))
                ?? (try? c.decodeIfPresent(String.self, forKey: .series))
            let topTrim = try? c.decodeIfPresent(String.self, forKey: .trim_facet)
            let topBody = try? c.decodeIfPresent(String.self, forKey: .body_facet)
            let idSrc = mastheadSection?.identity_source
            let hasExplicitIdSrcFacet = idSrc?.series_facet != nil || idSrc?.trim_facet != nil || idSrc?.body_facet != nil
            if topSeries != nil || topTrim != nil || topBody != nil || hasExplicitIdSrcFacet {
                self.facets = ProfileVehicleFacets(
                    series: topSeries ?? idSrc?.series_facet ?? idSrc?.series,
                    trim_facet: topTrim ?? idSrc?.trim_facet ?? idSrc?.trim,
                    body_facet: topBody ?? idSrc?.body_facet ?? idSrc?.canonical_body_style ?? idSrc?.body_style
                )
            } else {
                self.facets = nil
            }
        }
    }

    var masthead: ProfileSection.Masthead? {
        for s in sections { if case .masthead(let m) = s { return m } }
        return nil
    }
    var strip: ProfileSection.Strip? {
        for s in sections { if case .strip(let st) = s { return st } }
        return nil
    }
    var timeline: ProfileSection.Timeline? {
        for s in sections { if case .timeline(let t) = s { return t } }
        return nil
    }

    /// Decoded identity marks carried directly by `vehicle_profile_read` (root or `masthead`).
    var resolvedIdentityMarks: [VehicleIdentityMark] {
        identityMarks ?? masthead?.identityMarks ?? []
    }

    /// Words actually carried by the reader. A series, trim or body inferred
    /// from a grouping rule must never be labelled a recorded fact.
    var recordedFacets: ProfileVehicleFacets {
        let source = masthead?.identity_source
        func first(_ candidates: String?...) -> String? {
            candidates.lazy.compactMap(ProfileVehicleFacets.clean).first
        }
        func stripValue(_ dimensions: String...) -> String? {
            strip?.facets.lazy.filter { dimensions.contains($0.dimension) }
                .compactMap { ProfileVehicleFacets.clean($0.label) }.first
        }
        let series = first(facets?.series, source?.series_facet, stripValue("series", "series_facet"), source?.series)
        let trim = first(facets?.trim_facet, source?.trim_facet, stripValue("trim", "trim_facet"), source?.trim)
        let body = first(facets?.body_facet, source?.body_facet, stripValue("body_facet", "body_style_facet"),
                         stripValue("body_style"), source?.canonical_body_style, source?.body_style)
        return ProfileVehicleFacets(series: series, trim_facet: trim, body_facet: body)
    }

    var resolvedFacets: ProfileVehicleFacets {
        let recorded = recordedFacets
        let m = masthead
        let source = m?.identity_source
        let parts = [m?.model ?? source?.model, recorded.series, recorded.trim, recorded.body]
        let descriptor = ProfileVehicleFacets.joinDistinct(parts.compactMap(ProfileVehicleFacets.clean))
        guard let brand = ProfileVehicleFacets.clean(m?.make ?? source?.make), !descriptor.isEmpty else { return recorded }
        let group = VehicleFacetClassifier.classify(make: brand, familyLabel: source?.normalized_model ?? m?.model ?? source?.model,
                                                    rawModel: descriptor, year: m?.year ?? source?.year)
        // Preserve a recognized group such as Stepside / Flareside only
        // when the stated style is a member. Never replace a different word.
        func category(_ recorded: String?, _ classified: String?) -> String? {
            guard let recorded, let classified else { return recorded ?? classified }
            let aliases = classified.components(separatedBy: " / ")
            return aliases.contains { $0.caseInsensitiveCompare(recorded) == .orderedSame } ? classified : recorded
        }
        return ProfileVehicleFacets(series: category(recorded.series, group.series),
                                    trim_facet: recorded.trim ?? group.trim,
                                    body_facet: category(recorded.body, group.body))
    }
}

// ─── Header token line items (`kit/types.ts` FacetItem / TokenItems) ─────────────────────────────
// `vehicle_facet_items` returns one row per line item of a header token: its facet, value, status,
// sources (with a photo witness), rule, equation and what would establish it. The profile read
// carries every token's items in its masthead (`token_items`); location is read when it opens.
// Decoding is tolerant per item: one malformed item drops only itself, never the header.

/// Any JSON value. Item values are scalars, sequences (gear ratios) or the area shapes location carries.
indirect enum ItemJSON: Decodable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([ItemJSON])
    case object([String: ItemJSON])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let b = try? c.decode(Bool.self) { self = .bool(b); return }
        if let n = try? c.decode(Double.self) { self = .number(n); return }
        if let s = try? c.decode(String.self) { self = .string(s); return }
        if let a = try? c.decode([ItemJSON].self) { self = .array(a); return }
        if let o = try? c.decode([String: ItemJSON].self) { self = .object(o); return }
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unreadable JSON value")
    }

    var string: String? { if case .string(let s) = self { return s } else { return nil } }
    var number: Double? { if case .number(let n) = self { return n } else { return nil } }
    var object: [String: ItemJSON]? { if case .object(let o) = self { return o } else { return nil } }
    var array: [ItemJSON]? { if case .array(let a) = self { return a } else { return nil } }
    var isNull: Bool { self == .null }
    subscript(_ key: String) -> ItemJSON? { object?[key] }
}

/// An array whose unreadable members are skipped instead of failing the whole array.
struct LossyList<Element: Decodable>: Decodable {
    let items: [Element]
    private struct Skip: Decodable {}
    init(from decoder: Decoder) throws {
        // Not an array (null, an object): nothing to read, and nothing to fail the parent over.
        guard var c = try? decoder.unkeyedContainer() else { items = []; return }
        var out: [Element] = []
        while !c.isAtEnd {
            if let e = try? c.decode(Element.self) { out.append(e) }
            // A failed decode does not advance the container; read the member as plain JSON to step past it.
            else if (try? c.decode(ItemJSON.self)) == nil { break }
        }
        items = out
    }
}

/// One source of an item: who said it, when, what they said, and the photo it was read from.
struct FacetItemSource: Decodable, Equatable {
    struct Witness: Decodable, Equatable {
        let kind: String
        let id: String
        let thumb: String?
    }
    var slug: String? = nil
    var label: String? = nil
    var kind: String? = nil
    var url: String? = nil
    var method: String? = nil
    var observed_at: String? = nil
    var value: ItemJSON? = nil
    var value_label: String? = nil
    var limitation: String? = nil
    var decoded: [String: ItemJSON]? = nil
    var witness: Witness? = nil

    private enum CodingKeys: String, CodingKey {
        case slug, label, kind, url, method, observed_at, value, value_label, limitation, decoded, witness
    }

    init(slug: String? = nil, label: String? = nil, kind: String? = nil, url: String? = nil, method: String? = nil,
         observed_at: String? = nil, value: ItemJSON? = nil, value_label: String? = nil, limitation: String? = nil,
         decoded: [String: ItemJSON]? = nil, witness: Witness? = nil) {
        self.slug = slug; self.label = label; self.kind = kind; self.url = url; self.method = method
        self.observed_at = observed_at; self.value = value; self.value_label = value_label
        self.limitation = limitation; self.decoded = decoded; self.witness = witness
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        slug = try? c.decodeIfPresent(String.self, forKey: .slug)
        label = try? c.decodeIfPresent(String.self, forKey: .label)
        kind = try? c.decodeIfPresent(String.self, forKey: .kind)
        url = try? c.decodeIfPresent(String.self, forKey: .url)
        method = try? c.decodeIfPresent(String.self, forKey: .method)
        observed_at = try? c.decodeIfPresent(String.self, forKey: .observed_at)
        value = try? c.decodeIfPresent(ItemJSON.self, forKey: .value)
        value_label = try? c.decodeIfPresent(String.self, forKey: .value_label)
        limitation = try? c.decodeIfPresent(String.self, forKey: .limitation)
        decoded = try? c.decodeIfPresent([String: ItemJSON].self, forKey: .decoded)
        witness = try? c.decodeIfPresent(Witness.self, forKey: .witness)
    }
}

/// One line item of a header token, exactly as `vehicle_facet_items` returns it. `facet` and `status`
/// stay the reader's words: a value this app does not know is shown as written, never dropped.
struct FacetItem: Decodable, Equatable {
    struct Side: Decodable, Equatable {
        let value: ItemJSON?
        let sources: [FacetItemSource]
        private enum CodingKeys: String, CodingKey { case value, sources }
        init(value: ItemJSON?, sources: [FacetItemSource]) { self.value = value; self.sources = sources }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            value = try? c.decodeIfPresent(ItemJSON.self, forKey: .value)
            sources = ((try? c.decodeIfPresent(LossyList<FacetItemSource>.self, forKey: .sources)) ?? nil)?.items ?? []
        }
    }

    let key: String
    /// as_built | current | decode | derived
    let facet: String
    var value: ItemJSON? = nil
    var unit: String? = nil
    /// established | reading | claim | conflict | missing
    let status: String
    var sources: [FacetItemSource] = []
    var rule: [String: ItemJSON]? = nil
    var equation: [String: ItemJSON]? = nil
    var needed: String? = nil
    var stated: String? = nil
    var lead: Bool = false
    var sides: [Side] = []
    var candidates: [[String: ItemJSON]] = []
    var examined: [[String: ItemJSON]] = []
    var availability: [[String: ItemJSON]] = []

    private enum CodingKeys: String, CodingKey {
        case key, facet, value, unit, status, sources, rule, equation, needed, stated, lead
        case sides, candidates, examined, availability
    }

    init(key: String, facet: String, value: ItemJSON? = nil, unit: String? = nil, status: String,
         sources: [FacetItemSource] = [], rule: [String: ItemJSON]? = nil, equation: [String: ItemJSON]? = nil,
         needed: String? = nil, stated: String? = nil, lead: Bool = false, sides: [Side] = [],
         candidates: [[String: ItemJSON]] = [], examined: [[String: ItemJSON]] = [], availability: [[String: ItemJSON]] = []) {
        self.key = key; self.facet = facet; self.value = value; self.unit = unit; self.status = status
        self.sources = sources; self.rule = rule; self.equation = equation; self.needed = needed
        self.stated = stated; self.lead = lead; self.sides = sides; self.candidates = candidates
        self.examined = examined; self.availability = availability
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // An item without its key, facet or status cannot be placed; it is skipped by the list.
        key = try c.decode(String.self, forKey: .key)
        facet = try c.decode(String.self, forKey: .facet)
        status = try c.decode(String.self, forKey: .status)
        value = try? c.decodeIfPresent(ItemJSON.self, forKey: .value)
        unit = try? c.decodeIfPresent(String.self, forKey: .unit)
        sources = ((try? c.decodeIfPresent(LossyList<FacetItemSource>.self, forKey: .sources)) ?? nil)?.items ?? []
        rule = try? c.decodeIfPresent([String: ItemJSON].self, forKey: .rule)
        equation = try? c.decodeIfPresent([String: ItemJSON].self, forKey: .equation)
        needed = try? c.decodeIfPresent(String.self, forKey: .needed)
        stated = try? c.decodeIfPresent(String.self, forKey: .stated)
        lead = ((try? c.decodeIfPresent(Bool.self, forKey: .lead)) ?? nil) ?? false
        sides = ((try? c.decodeIfPresent(LossyList<Side>.self, forKey: .sides)) ?? nil)?.items ?? []
        func objects(_ k: CodingKeys) -> [[String: ItemJSON]] {
            (((try? c.decodeIfPresent(LossyList<ItemJSON>.self, forKey: k)) ?? nil)?.items ?? []).compactMap(\.object)
        }
        candidates = objects(.candidates)
        examined = objects(.examined)
        availability = objects(.availability)
    }
}

/// Every token's items, keyed by token (year, make, model, body_style, trim, engine, transmission,
/// drivetrain). Location is read on open (`vehicle_facet_items(p_dimension: 'location')`).
struct TokenItems: Equatable {
    var byToken: [String: [FacetItem]] = [:]

    subscript(_ token: String) -> [FacetItem] { byToken[token] ?? [] }
    var tokens: [String] { byToken.keys.sorted() }
    var isEmpty: Bool { byToken.values.allSatisfy(\.isEmpty) }

    static func decode<K: CodingKey>(from c: KeyedDecodingContainer<K>, forKey key: K) -> TokenItems {
        guard let raw = (try? c.decodeIfPresent([String: LossyList<FacetItem>].self, forKey: key)) ?? nil else { return TokenItems() }
        return TokenItems(byToken: raw.mapValues(\.items))
    }
}

// MARK: - The header's auction form (masthead.header_form)

/// `vehicle_profile_read`'s `masthead.header_form` (auction_header_v1): the form the existing header takes for a
/// source-qualified auction appearance, and its functional items. Day precision: there is no lot time, so nothing
/// here supports a live mark or a clock in seconds. Every field is optional but `form`; an item that does not
/// decode is left out, never a reason to lose the form or the read.
struct AuctionHeaderForm: Decodable, Equatable {
    struct Action: Decodable, Equatable {
        let kind: String?
        let route: String?
    }
    struct Auctioneer: Decodable, Equatable {
        let name: String?
        let logo_url: String?
        let organization_id: String?
    }
    struct State: Decodable, Equatable {
        let offer: String?
        let reported: String?
        let freshness: String?
        let result_kind: String?
    }
    struct Schedule: Decodable, Equatable {
        let lot: String?
        let run_on: String?
        let precision: String?
        let days_until: Int?
        let calendar_basis: String?
    }
    struct Evidence: Decodable, Equatable {
        let source_url: String?
        let roster_checked_at: String?
        let source_checked_at: String?
    }
    /// One of several equally ranked appearances (`appearance_selection`). Every field is read on its own, so
    /// an entry is never dropped for one field it does not carry: the reader's count is the count drawn.
    struct Candidate: Decodable, Equatable {
        var event_id: String? = nil
        var source_listing_id: String? = nil
        var source_url: String? = nil
        var source_organization_id: String? = nil
        var run_on: String? = nil
        var action: Action? = nil

        private enum CodingKeys: String, CodingKey { case event_id, source_listing_id, source_url, source_organization_id, run_on, action }

        init(event_id: String? = nil, source_listing_id: String? = nil, source_url: String? = nil,
             source_organization_id: String? = nil, run_on: String? = nil, action: Action? = nil) {
            self.event_id = event_id; self.source_listing_id = source_listing_id; self.source_url = source_url
            self.source_organization_id = source_organization_id; self.run_on = run_on; self.action = action
        }

        init(from decoder: Decoder) throws {
            guard let c = try? decoder.container(keyedBy: CodingKeys.self) else { return }
            event_id = (try? c.decodeIfPresent(String.self, forKey: .event_id)) ?? nil
            source_listing_id = (try? c.decodeIfPresent(String.self, forKey: .source_listing_id)) ?? nil
            source_url = (try? c.decodeIfPresent(String.self, forKey: .source_url)) ?? nil
            source_organization_id = (try? c.decodeIfPresent(String.self, forKey: .source_organization_id)) ?? nil
            run_on = (try? c.decodeIfPresent(String.self, forKey: .run_on)) ?? nil
            action = (try? c.decodeIfPresent(Action.self, forKey: .action)) ?? nil
        }
    }
    struct Item: Decodable, Equatable {
        let key: String
        let status: String?
        let reason: String?
        let action: Action?
        var auctioneer: Auctioneer? = nil
        var state: State? = nil
        var schedule: Schedule? = nil
        /// For the `appearance` item of an ambiguous selection: the equally ranked appearances, in the reader's
        /// order. None of them is the chosen one.
        var candidates: [Candidate] = []

        private enum CodingKeys: String, CodingKey { case key, status, reason, action, value, candidates }

        init(key: String, status: String? = nil, reason: String? = nil, action: Action? = nil,
             auctioneer: Auctioneer? = nil, state: State? = nil, schedule: Schedule? = nil, candidates: [Candidate] = []) {
            self.key = key; self.status = status; self.reason = reason; self.action = action
            self.auctioneer = auctioneer; self.state = state; self.schedule = schedule; self.candidates = candidates
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            key = try c.decode(String.self, forKey: .key)
            status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? nil
            reason = (try? c.decodeIfPresent(String.self, forKey: .reason)) ?? nil
            action = (try? c.decodeIfPresent(Action.self, forKey: .action)) ?? nil
            switch key {
            case "auctioneer": auctioneer = (try? c.decodeIfPresent(Auctioneer.self, forKey: .value)) ?? nil
            case "auction_state": state = (try? c.decodeIfPresent(State.self, forKey: .value)) ?? nil
            case "schedule": schedule = (try? c.decodeIfPresent(Schedule.self, forKey: .value)) ?? nil
            case "appearance": candidates = ((try? c.decodeIfPresent([Candidate].self, forKey: .candidates)) ?? nil) ?? []
            default: break
            }
        }
    }

    let form: String
    let items: [Item]
    let evidence: Evidence?
    let price_scope: String?

    private enum CodingKeys: String, CodingKey { case form, items, evidence, price_scope }
    private struct Lenient: Decodable {
        let item: Item?
        init(from decoder: Decoder) throws { item = try? Item(from: decoder) }
    }

    init(form: String, items: [Item], evidence: Evidence? = nil, price_scope: String? = nil) {
        self.form = form; self.items = items; self.evidence = evidence; self.price_scope = price_scope
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        form = try c.decode(String.self, forKey: .form)
        items = ((try? c.decodeIfPresent([Lenient].self, forKey: .items)) ?? nil)?.compactMap(\.item) ?? []
        evidence = (try? c.decodeIfPresent(Evidence.self, forKey: .evidence)) ?? nil
        price_scope = (try? c.decodeIfPresent(String.self, forKey: .price_scope)) ?? nil
    }

    func item(_ key: String) -> Item? { items.first { $0.key == key } }
}
