// LedgerMap.swift — the market map (HomePage.tsx on a phone).
//
// Reads the same database functions and tables the web's Market Map reads:
//   - treemap_refreshes          (refresh clock, public_records, mapped_sales, by_house venue mix)
//   - treemap_by_brand           + treemap_brand_market (brands with 12m BaT relative move & confirmed USD)
//   - treemap_brand_family_map   (brands with canonical model families nested inside)
//   - treemap_brand_families     (canonical model families within a brand, mv_family_market)
//   - treemap_family_models      (sub-models within a canonical family)
//   - treemap_models_by_brand    (fallback when family grouping is unavailable)
//   - treemap_years              (model years within a brand + model)
//   - treemap_sales              (confirmed sales leaf records — replaces raw vehicles table query)
//   - treemap_family_sales       (5-year confirmed sales scatter + direct family year drill)
//   - family_price_index_read    (hedonic like-for-like price index, same car & same miles)
//   - treemap_family_share_movers(Relativity indicator & 8-horizon market/supply movers)

import SwiftUI
import Charts
import Supabase

// MARK: - Core Map Nodes & Leaves

struct LedgerNode: Decodable, Identifiable, Equatable {
    let name: String
    let count: Int
    let value: Double?
    let median_price: Double?
    let min_price: Double?
    let max_price: Double?
    let sold_count: Int?
    let auction_count: Int?
    let avg_bids: Double?
    let avg_watchers: Double?

    // Canonical market & family measures (treemap_brand_market / treemap_brand_families / treemap_family_models)
    var usd: Double?
    var sold_any: Int?
    var offered: Int?
    var dated: Int?
    var sold_12m: Int?
    var sold_prior_12m: Int?
    var usd_12m: Double?
    var usd_prior_12m: Double?
    var familyKey: String?
    var models: Int?
    var facetRepresentativeModel: String? = nil

    var id: String { familyKey ?? name }

    /// Area measure for squarified layout under the chosen basis.
    func area(basis: LedgerMapScale.MapBasis, isBrandOrFamily: Bool) -> Double {
        if isBrandOrFamily {
            let v = basis == .bat12 ? (usd_12m ?? 0) : (usd ?? value ?? 0)
            if v > 0 { return v }
        }
        if let u = usd, u > 0 { return u }
        return Double(max(count, 1))
    }
}

struct BrandMarketRow: Decodable, Equatable {
    let brand: String
    let sales: Int?
    let usd: Double?
    let sold_any: Int?
    let offered: Int?
    let p10: Double?
    let p50: Double?
    let p90: Double?
    let year_p50: Int?
    let dated: Int?
    let sold_12m: Int?
    let sold_prior_12m: Int?
    let usd_12m: Double?
    let usd_prior_12m: Double?

    private enum CodingKeys: String, CodingKey {
        case brand, name
        case sales, sold
        case usd, sold_any, offered, p10, p50, p90, year_p50, dated
        case sold_12m, sold_prior_12m, usd_12m, usd_prior_12m
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.brand = (try? c.decode(String.self, forKey: .name))
            ?? (try? c.decode(String.self, forKey: .brand))
            ?? ""
        self.sales = (try? c.decodeIfPresent(Int.self, forKey: .sold))
            ?? (try? c.decodeIfPresent(Int.self, forKey: .sales))
        self.usd = try? c.decodeIfPresent(Double.self, forKey: .usd)
        self.sold_any = try? c.decodeIfPresent(Int.self, forKey: .sold_any)
        self.offered = try? c.decodeIfPresent(Int.self, forKey: .offered)
        self.p10 = try? c.decodeIfPresent(Double.self, forKey: .p10)
        self.p50 = try? c.decodeIfPresent(Double.self, forKey: .p50)
        self.p90 = try? c.decodeIfPresent(Double.self, forKey: .p90)
        self.year_p50 = try? c.decodeIfPresent(Int.self, forKey: .year_p50)
        self.dated = try? c.decodeIfPresent(Int.self, forKey: .dated)
        self.sold_12m = try? c.decodeIfPresent(Int.self, forKey: .sold_12m)
        self.sold_prior_12m = try? c.decodeIfPresent(Int.self, forKey: .sold_prior_12m)
        self.usd_12m = try? c.decodeIfPresent(Double.self, forKey: .usd_12m)
        self.usd_prior_12m = try? c.decodeIfPresent(Double.self, forKey: .usd_prior_12m)
    }
}

struct FamilyMarketRow: Decodable, Equatable {
    let family_key: String
    let family_name: String
    let models: Int?
    let sales: Int
    let usd: Double?
    let median_price: Double?
    let min_price: Double?
    let max_price: Double?
    let sold_any: Int?
    let offered: Int?
    let dated: Int?
    let sold_12m: Int?
    let sold_prior_12m: Int?
    let usd_12m: Double?
    let usd_prior_12m: Double?

    private enum CodingKeys: String, CodingKey {
        case family_key
        case family_name, family
        case models
        case sales, sold
        case usd, median_price, min_price, max_price, p10, p50, p90
        case sold_any, offered, dated
        case sold_12m, sold_prior_12m, usd_12m, usd_prior_12m
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fk = (try? c.decode(String.self, forKey: .family_key)) ?? "other"
        self.family_key = fk
        let fam = (try? c.decodeIfPresent(String.self, forKey: .family))
            ?? (try? c.decodeIfPresent(String.self, forKey: .family_name))
        self.family_name = (fam?.isEmpty == false) ? fam! : (fk == "other" ? "Model not in a family" : fk)
        self.models = try? c.decodeIfPresent(Int.self, forKey: .models)
        self.sales = (try? c.decodeIfPresent(Int.self, forKey: .sold))
            ?? (try? c.decodeIfPresent(Int.self, forKey: .sales))
            ?? 0
        self.usd = try? c.decodeIfPresent(Double.self, forKey: .usd)
        self.median_price = (try? c.decodeIfPresent(Double.self, forKey: .median_price))
            ?? (try? c.decodeIfPresent(Double.self, forKey: .p50))
        self.min_price = (try? c.decodeIfPresent(Double.self, forKey: .min_price))
            ?? (try? c.decodeIfPresent(Double.self, forKey: .p10))
        self.max_price = (try? c.decodeIfPresent(Double.self, forKey: .max_price))
            ?? (try? c.decodeIfPresent(Double.self, forKey: .p90))
        self.sold_any = try? c.decodeIfPresent(Int.self, forKey: .sold_any)
        self.offered = try? c.decodeIfPresent(Int.self, forKey: .offered)
        self.dated = try? c.decodeIfPresent(Int.self, forKey: .dated)
        self.sold_12m = try? c.decodeIfPresent(Int.self, forKey: .sold_12m)
        self.sold_prior_12m = try? c.decodeIfPresent(Int.self, forKey: .sold_prior_12m)
        self.usd_12m = try? c.decodeIfPresent(Double.self, forKey: .usd_12m)
        self.usd_prior_12m = try? c.decodeIfPresent(Double.self, forKey: .usd_prior_12m)
    }

    func toLedgerNode() -> LedgerNode {
        let displayName = family_key == "other" ? "other models" : family_name
        return LedgerNode(
            name: displayName,
            count: sales,
            value: usd,
            median_price: median_price,
            min_price: min_price,
            max_price: max_price,
            sold_count: sales,
            auction_count: offered,
            avg_bids: nil,
            avg_watchers: nil,
            usd: usd,
            sold_any: sold_any,
            offered: offered,
            dated: dated,
            sold_12m: sold_12m,
            sold_prior_12m: sold_prior_12m,
            usd_12m: usd_12m,
            usd_prior_12m: usd_prior_12m,
            familyKey: family_key,
            models: models
        )
    }
}

struct FamilyModelRow: Decodable, Equatable {
    let model: String
    let sales: Int
    let usd: Double?
    let median_price: Double?
    let min_price: Double?
    let max_price: Double?
    let sold_any: Int?
    let offered: Int?
    let dated: Int?
    let sold_12m: Int?
    let sold_prior_12m: Int?
    let usd_12m: Double?
    let usd_prior_12m: Double?

    private enum CodingKeys: String, CodingKey {
        case model
        case sales, sold
        case usd, median_price, min_price, max_price
        case sold_any, offered, dated
        case sold_12m, sold_prior_12m, usd_12m, usd_prior_12m
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let m = try? c.decodeIfPresent(String.self, forKey: .model)
        self.model = (m?.isEmpty == false) ? m! : "Model not given"
        self.sales = (try? c.decodeIfPresent(Int.self, forKey: .sold))
            ?? (try? c.decodeIfPresent(Int.self, forKey: .sales))
            ?? 0
        self.usd = try? c.decodeIfPresent(Double.self, forKey: .usd)
        self.median_price = try? c.decodeIfPresent(Double.self, forKey: .median_price)
        self.min_price = try? c.decodeIfPresent(Double.self, forKey: .min_price)
        self.max_price = try? c.decodeIfPresent(Double.self, forKey: .max_price)
        self.sold_any = try? c.decodeIfPresent(Int.self, forKey: .sold_any)
        self.offered = try? c.decodeIfPresent(Int.self, forKey: .offered)
        self.dated = try? c.decodeIfPresent(Int.self, forKey: .dated)
        self.sold_12m = try? c.decodeIfPresent(Int.self, forKey: .sold_12m)
        self.sold_prior_12m = try? c.decodeIfPresent(Int.self, forKey: .sold_prior_12m)
        self.usd_12m = try? c.decodeIfPresent(Double.self, forKey: .usd_12m)
        self.usd_prior_12m = try? c.decodeIfPresent(Double.self, forKey: .usd_prior_12m)
    }

    func toLedgerNode() -> LedgerNode {
        LedgerNode(
            name: model,
            count: sales,
            value: usd,
            median_price: median_price,
            min_price: min_price,
            max_price: max_price,
            sold_count: sales,
            auction_count: offered,
            avg_bids: nil,
            avg_watchers: nil,
            usd: usd,
            sold_any: sold_any,
            offered: offered,
            dated: dated,
            sold_12m: sold_12m,
            sold_prior_12m: sold_prior_12m,
            usd_12m: usd_12m,
            usd_prior_12m: usd_prior_12m,
            familyKey: nil,
            models: nil
        )
    }
}

struct BrandFamilyMapRow: Decodable, Equatable, Identifiable {
    let brand: String
    let brand_usd: Double
    let brand_rank: Int
    let family_key: String
    let family: String?
    let usd: Double?
    let sold: Int?
    let sold_any: Int?
    let offered: Int?
    let dated: Int?
    let sold_12m: Int?
    let sold_prior_12m: Int?
    let usd_12m: Double?
    let usd_prior_12m: Double?
    let families: Int

    var id: String { "\(brand)|\(family_key)" }
    var displayLabel: String {
        if family_key == "more" { return "more families" }
        if family_key == "other" { return "other models" }
        return family ?? family_key
    }

    func toLedgerNode() -> LedgerNode {
        LedgerNode(
            name: displayLabel,
            count: sold ?? 0,
            value: usd,
            median_price: nil,
            min_price: nil,
            max_price: nil,
            sold_count: sold,
            auction_count: offered,
            avg_bids: nil,
            avg_watchers: nil,
            usd: usd,
            sold_any: sold_any,
            offered: offered,
            dated: dated,
            sold_12m: sold_12m,
            sold_prior_12m: sold_prior_12m,
            usd_12m: usd_12m,
            usd_prior_12m: usd_prior_12m,
            familyKey: family_key,
            models: nil
        )
    }
}

/// Decodes `treemap_sales` rows (`sold_amount`, `sale_basis`, `listing_title`, `primary_image_url`, `mileage`)
/// as well as `title`, `price`, `sale_price`, `sold_price`, `sale_date`, `source`, `url`, `image`.
struct LedgerVehicle: Decodable, Identifiable, Equatable {
    let id: UUID
    let year: Int?
    let make: String?
    let model: String?
    let listing_title: String?
    let bat_listing_title: String?
    let sale_price: Double?
    let sold_price: Double?
    let primary_image_url: String?
    let mileage: Double?
    let sale_date: String?
    let source: String?
    let url: String?

    enum CodingKeys: String, CodingKey {
        case id, year, make, model
        case listing_title, bat_listing_title, title
        case sale_price, sold_price, sold_amount, price
        case primary_image_url, image
        case mileage, sale_date, source, sale_basis, url
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        year = try? c.decodeIfPresent(Int.self, forKey: .year)
        make = try? c.decodeIfPresent(String.self, forKey: .make)
        model = try? c.decodeIfPresent(String.self, forKey: .model)
        let directTitle = try? c.decodeIfPresent(String.self, forKey: .title)
        let lt = try? c.decodeIfPresent(String.self, forKey: .listing_title)
        listing_title = directTitle ?? lt
        bat_listing_title = try? c.decodeIfPresent(String.self, forKey: .bat_listing_title)
        let directPrice = try? c.decodeIfPresent(Double.self, forKey: .price)
        let soldAmt = try? c.decodeIfPresent(Double.self, forKey: .sold_amount)
        let sp = try? c.decodeIfPresent(Double.self, forKey: .sale_price)
        sale_price = directPrice ?? soldAmt ?? sp
        sold_price = try? c.decodeIfPresent(Double.self, forKey: .sold_price)
        let directImage = try? c.decodeIfPresent(String.self, forKey: .image)
        let pi = try? c.decodeIfPresent(String.self, forKey: .primary_image_url)
        primary_image_url = directImage ?? pi
        mileage = try? c.decodeIfPresent(Double.self, forKey: .mileage)
        sale_date = try? c.decodeIfPresent(String.self, forKey: .sale_date)
        source = (try? c.decodeIfPresent(String.self, forKey: .source))
            ?? (try? c.decodeIfPresent(String.self, forKey: .sale_basis))
        url = try? c.decodeIfPresent(String.self, forKey: .url)
    }

    init(id: UUID, year: Int?, make: String?, model: String?, title: String?, price: Double?,
         image: String?, mileage: Double?, sale_date: String? = nil, source: String? = nil, url: String? = nil) {
        self.id = id
        self.year = year
        self.make = make
        self.model = model
        self.listing_title = title
        self.bat_listing_title = nil
        self.sale_price = price
        self.sold_price = nil
        self.primary_image_url = image
        self.mileage = mileage
        self.sale_date = sale_date
        self.source = source
        self.url = url
    }

    var price: Double { (sale_price ?? 0) > 0 ? (sale_price ?? 0) : (sold_price ?? 0) }
    var name: String {
        if let t = listing_title ?? bat_listing_title, !t.isEmpty { return t }
        return [year.map(String.init), make, model].compactMap { $0 }.joined(separator: " ")
    }
    var headerRow: VehicleHeaderRow {
        VehicleHeaderRow(id: id, year: year, make: make, model: model, trim: nil, primary_image_url: primary_image_url, city: nil, state: nil)
    }
}

// MARK: - Refresh Receipt & Venue Mix (treemap_refreshes)

struct LedgerRefreshReceipt: Decodable, Equatable {
    struct HouseRow: Decodable, Equatable, Identifiable {
        let house: String?
        let sales: Int
        let amount: Double
        var id: String { house ?? "other" }
    }
    struct Populations: Decodable, Equatable {
        let measure: String?
        let public_records: Int?
        let mapped_sales: Int?
        let by_house: [HouseRow]?
    }
    let refreshed_at: String?
    let populations: Populations?

    var isConfirmedSaleMeasure: Bool {
        populations?.measure == "confirmed_sale_v1"
    }

    func refreshClock(now: Date = Date()) -> String {
        guard let raw = refreshed_at, let d = ProfileClock.date(raw) else { return "" }
        let mins = Int(floor(now.timeIntervalSince(d) / 60.0))
        if mins < 0 { return "" }
        if mins < 1 { return " · updated just now" }
        if mins < 60 { return " · updated \(mins) min ago" }
        let hrs = mins / 60
        if hrs < 24 { return " · updated \(hrs) h ago" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "MMM d"
        return " · updated \(f.string(from: d))"
    }
}

// MARK: - Map Scale & Relative Move (mapScale.ts twin)

enum LedgerMapScale {
    enum MapBasis: String, CaseIterable, Equatable {
        case ledger = "ledger"
        case bat12 = "bat12"

        var label: String {
            switch self {
            case .ledger: return "All sales"
            case .bat12: return "Measured 12 mo"
            }
        }
    }

    enum BrandViewMode: String, CaseIterable, Equatable {
        case brands = "brands"
        case families = "families"

        var label: String {
            switch self {
            case .brands: return "Brands"
            case .families: return "Families inside"
            }
        }
    }

    static let gateMin = 20

    struct Baseline: Equatable {
        let sold: Int
        let prior: Int
        let move: Double
    }

    enum FewReason: String, Equatable {
        case count
        case share
    }

    enum Move: Equatable {
        case move(rel: Double, raw: Double, sold: Int, prior: Int)
        case few(sold: Int, prior: Int, why: FewReason)
        case none
    }

    struct Callout: Equatable, Identifiable {
        enum Kind: String, Equatable {
            case gain, loss, largest
            var label: String {
                switch self {
                case .gain: return "Biggest gain"
                case .loss: return "Biggest drop"
                case .largest: return "Biggest"
                }
            }
        }
        let kind: Kind
        let name: String
        let rel: Double
        let sold: Int
        let prior: Int
        var id: String { kind.rawValue }
    }

    static func batBaseline(_ nodes: [LedgerNode]) -> Baseline? {
        var sold = 0
        var prior = 0
        for n in nodes {
            guard let s = n.sold_12m, let p = n.sold_prior_12m else { continue }
            sold += s
            prior += p
        }
        guard prior > 0 else { return nil }
        return Baseline(sold: sold, prior: prior, move: Double(sold) / Double(prior) - 1.0)
    }

    static func relativeMove(_ n: LedgerNode, base: Baseline?, allVenues: Bool = false) -> Move {
        guard let sold = n.sold_12m, let prior = n.sold_prior_12m, sold + prior > 0 else {
            return .none
        }
        if sold < gateMin || prior < gateMin {
            return .few(sold: sold, prior: prior, why: .count)
        }
        if allVenues {
            let dated = n.dated ?? 0
            if Double(dated) < 0.5 * Double(n.count) {
                return .few(sold: sold, prior: prior, why: .share)
            }
        }
        let raw = Double(sold) / Double(prior) - 1.0
        let rel = base.map { (1.0 + raw) / (1.0 + $0.move) - 1.0 } ?? raw
        return .move(rel: rel, raw: raw, sold: sold, prior: prior)
    }

    static func pct(_ v: Double) -> String {
        let r = Int((v * 100.0).rounded())
        if r == 0 { return "0%" }
        return "\(v > 0 ? "▲" : "▼")\(abs(r))%"
    }

    /// A tile prints the plain change of the counts beside it (old → new); the market-relative figure lives in the
    /// details sheet as "vs market". Same words as the web map (nuke.ag, #4436), so one tile reads the same on both.
    static func moveText(_ m: Move) -> String {
        switch m {
        case .move(_, let raw, _, _): return pct(raw)
        case .few(_, _, let why): return why == .share ? "mostly unmeasured houses" : "too few sales"
        case .none: return ""
        }
    }

    static func moveTextShort(_ m: Move) -> String {
        switch m {
        case .move(_, let raw, _, _): return pct(raw)
        case .few(_, _, let why): return why == .share ? "unmeasured" : "few sales"
        case .none: return ""
        }
    }

    /// Five times the colour gate (the web map uses the same multiple of its window's gate).
    static let calloutFloor = 5 * gateMin
    static var calloutFloorText: String { "among makes with \(calloutFloor)+ sales in both windows" }

    static func callouts(_ nodes: [LedgerNode], base: Baseline?) -> [Callout] {
        struct Scored {
            let node: LedgerNode
            let rel: Double
            let sold: Int
            let prior: Int
        }
        // Ranked by the number the tile prints (the plain change), among makes with enough sales in both windows
        // that the change means something; the floor is printed with the callouts (calloutFloorText).
        let moved: [Scored] = nodes.compactMap { n in
            guard case .move(_, let raw, let sold, let prior) = relativeMove(n, base: base) else { return nil }
            return Scored(node: n, rel: raw, sold: sold, prior: prior)
        }
        let clear = moved.filter { $0.sold >= calloutFloor && $0.prior >= calloutFloor }
        var out: [Callout] = []
        // A gain rounds above 0% and a drop below it; otherwise that callout is left out.
        let gain = clear.filter { Int(($0.rel * 100).rounded()) > 0 }.max(by: { $0.rel < $1.rel })
        let loss = clear.filter { Int(($0.rel * 100).rounded()) < 0 }.min(by: { $0.rel < $1.rel })
        let largest = moved.max(by: { ($0.node.usd_12m ?? 0) < ($1.node.usd_12m ?? 0) })
        if let g = gain {
            out.append(Callout(kind: .gain, name: g.node.name, rel: g.rel, sold: g.sold, prior: g.prior))
        }
        if let l = loss {
            out.append(Callout(kind: .loss, name: l.node.name, rel: l.rel, sold: l.sold, prior: l.prior))
        }
        if let lg = largest, lg.node.name != gain?.node.name, lg.node.name != loss?.node.name {
            out.append(Callout(kind: .largest, name: lg.node.name, rel: lg.rel, sold: lg.sold, prior: lg.prior))
        }
        return out
    }

    static func tileColor(_ m: Move) -> Color {
        switch m {
        case .none:
            return Color(.tertiarySystemFill)
        case .few:
            return Color(.secondarySystemFill)
        case .move(_, let raw, _, _):
            let clamped = max(-0.5, min(0.5, raw))
            let t = abs(clamped) / 0.5
            if abs(clamped) < 0.03 {
                return Color(.secondarySystemBackground)
            } else if clamped > 0 {
                return Color.green.opacity(0.14 + 0.34 * t)
            } else {
                return Color.red.opacity(0.14 + 0.34 * t)
            }
        }
    }
}

// MARK: - Relativity & Horizon Movers (FamilyMovers.tsx twin)

enum MoverHorizon: String, CaseIterable, Equatable, Identifiable {
    case upcoming = "upcoming"
    case d1 = "1d"
    case w1 = "1w"
    case m1 = "1m"
    case m3 = "3m"
    case m6 = "6m"
    case y1 = "1y"
    case y5 = "5y"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .upcoming: return "UPCOMING"
        case .d1: return "1D"
        case .w1: return "1W"
        case .m1: return "1M"
        case .m3: return "3M"
        case .m6: return "6M"
        case .y1: return "1Y"
        case .y5: return "5Y"
        }
    }

    var windowText: String {
        switch self {
        case .upcoming: return "scheduled & live pipeline vs last 30 days"
        case .d1: return "last 24 hours vs prior 24 hours"
        case .w1: return "last 7 days vs prior 7 days"
        case .m1: return "last 30 days vs prior 30 days"
        case .m3: return "last 90 days vs prior 90 days"
        case .m6: return "last 6 months vs prior 6 months"
        case .y1: return "last 12 months vs prior 12 months"
        case .y5: return "last 2.5 years vs prior 2.5 years"
        }
    }

    var gateMinSales: Int {
        switch self {
        case .upcoming: return 4
        case .d1: return 1
        case .w1: return 2
        case .m1: return 5
        case .m3: return 10
        case .m6: return 15
        case .y1: return 20
        case .y5: return 30
        }
    }
}

enum BaselineHorizon: String, CaseIterable, Equatable, Identifiable {
    case prior = "prior"
    case d1 = "1d"
    case w1 = "1w"
    case m1 = "1m"
    case m3 = "3m"
    case m6 = "6m"
    case y1 = "1y"
    case y5 = "5y"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .prior: return "PRIOR"
        case .d1: return "1D"
        case .w1: return "1W"
        case .m1: return "1M"
        case .m3: return "3M"
        case .m6: return "6M"
        case .y1: return "1Y"
        case .y5: return "5Y"
        }
    }

    var moverHorizon: MoverHorizon? {
        MoverHorizon(rawValue: rawValue)
    }
}

struct ShareMover: Equatable, Identifiable {
    let brand: String
    let familyKey: String
    let family: String
    let sold: Int
    let prior: Int
    let usd: Double
    let usdPrior: Double
    let ratio: Double
    let lo: Double
    let hi: Double
    let move: Double
    let se: Double
    let z: Double
    var avgPriceMove: Double? = nil
    var bins: [Double]? = nil

    var id: String { "\(brand)|\(familyKey)" }
}

struct ShareMoversRead: Equatable {
    struct MoveTuple: Equatable {
        let sold12m: Int
        let soldPrior12m: Int
        let usd12m: Double
        let usdPrior12m: Double
    }
    struct UpcomingSources: Equatable {
        let batLive: Int
        let auctionCalendar: Int
        let facebookMarketplace: Int
    }

    let marketSold: Int
    let marketPrior: Int
    var marketUsd: Double = 0
    var marketUsdPrior: Double = 0
    let marketMove: Double
    let candidates: Int
    var families: Int = 0
    var significant: Int = 0
    var sources: UpcomingSources? = nil
    var brandMoves: [String: MoveTuple] = [:]
    var familyMoves: [String: MoveTuple] = [:]
    let gaining: [ShareMover]
    let losing: [ShareMover]

    static func parse(_ data: Data) -> ShareMoversRead? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let gainingRaw = obj["gaining"] as? [[String: Any]],
              let losingRaw = obj["losing"] as? [[String: Any]] else {
            return nil
        }
        func num(_ v: Any?) -> Double? {
            if let d = v as? Double, d.isFinite { return d }
            if let i = v as? Int { return Double(i) }
            if let s = v as? String, let d = Double(s.trimmingCharacters(in: .whitespaces)), d.isFinite { return d }
            return nil
        }
        let bat = obj["bat"] as? [String: Any]
        let market = obj["market"] as? [String: Any]
        guard let mSold = num(bat?["sold_12m"]) ?? num(market?["sold"]),
              let mPrior = num(bat?["sold_prior_12m"]) ?? num(market?["prior"]) else { return nil }
        let mUsd = num(bat?["usd_12m"]) ?? 0
        let mUsdPrior = num(bat?["usd_prior_12m"]) ?? 0
        let mMove = num(market?["move"]) ?? (mPrior > 0 ? (mSold - mPrior) / mPrior : 0)

        func row(_ r: [String: Any]) -> ShareMover? {
            guard let brand = r["brand"] as? String, !brand.isEmpty,
                  let fk = r["family_key"] as? String, !fk.isEmpty,
                  let fam = r["family"] as? String, !fam.isEmpty,
                  let sold = num(r["sold_12m"]) ?? num(r["sold"]),
                  let prior = num(r["sold_prior_12m"]) ?? num(r["prior"]),
                  let move = num(r["share_move"]) ?? num(r["move"]),
                  let lo = num(r["share_lo"]) ?? num(r["lo"]),
                  let hi = num(r["share_hi"]) ?? num(r["hi"]),
                  let se = num(r["se"]) else { return nil }
            let ratio = num(r["ratio"]) ?? (1.0 + move)
            let z = num(r["z"]) ?? (se > 0 ? log(max(0.01, ratio)) / se : 0)
            let usd = num(r["usd_12m"]) ?? num(r["usd"]) ?? 0
            let usdPrior = num(r["usd_prior_12m"]) ?? num(r["usd_prior"]) ?? 0
            let avgPriceMove = num(r["avg_price_move"])
            let bins: [Double]? = (r["bins"] as? [Any])?.compactMap(num)
            return ShareMover(
                brand: brand,
                familyKey: fk,
                family: fam,
                sold: Int(sold.rounded()),
                prior: Int(prior.rounded()),
                usd: usd,
                usdPrior: usdPrior,
                ratio: ratio,
                lo: lo,
                hi: hi,
                move: move,
                se: se,
                z: z,
                avgPriceMove: avgPriceMove,
                bins: (bins?.isEmpty == false) ? bins : nil
            )
        }
        let g = gainingRaw.compactMap(row)
        let l = losingRaw.compactMap(row)
        guard g.count == gainingRaw.count, l.count == losingRaw.count else { return nil }

        func parseMoves(_ raw: Any?, isFamily: Bool) -> [String: MoveTuple] {
            var out: [String: MoveTuple] = [:]
            if let dict = raw as? [String: Any] {
                for (k, val) in dict {
                    guard let arr = val as? [Any], arr.count >= 4,
                          let s12 = num(arr[0]), let sp12 = num(arr[1]),
                          let u12 = num(arr[2]), let up12 = num(arr[3]) else { continue }
                    let normKey = k.replacingOccurrences(of: "::", with: "|")
                    out[normKey] = MoveTuple(sold12m: Int(s12.rounded()), soldPrior12m: Int(sp12.rounded()), usd12m: u12, usdPrior12m: up12)
                }
            } else if let list = raw as? [[String: Any]] {
                for item in list {
                    guard let brand = item["brand"] as? String, !brand.isEmpty,
                          let s12 = num(item["sold_12m"]) ?? num(item["sold"]),
                          let sp12 = num(item["sold_prior_12m"]) ?? num(item["prior"]) else { continue }
                    let u12 = num(item["usd_12m"]) ?? num(item["usd"]) ?? 0
                    let up12 = num(item["usd_prior_12m"]) ?? num(item["usd_prior"]) ?? 0
                    let key: String
                    if isFamily {
                        guard let fk = item["family_key"] as? String, !fk.isEmpty else { continue }
                        key = "\(brand)|\(fk)"
                    } else {
                        key = brand
                    }
                    out[key] = MoveTuple(sold12m: Int(s12.rounded()), soldPrior12m: Int(sp12.rounded()), usd12m: u12, usdPrior12m: up12)
                }
            }
            return out
        }

        let sources: UpcomingSources? = {
            guard let s = obj["sources"] as? [String: Any],
                  let bl = num(s["bat_live"]),
                  let ac = num(s["auction_calendar"]),
                  let fb = num(s["facebook_marketplace"]) else { return nil }
            return UpcomingSources(batLive: Int(bl.rounded()), auctionCalendar: Int(ac.rounded()), facebookMarketplace: Int(fb.rounded()))
        }()

        let eligible = Int((num(obj["eligible"]) ?? num(obj["candidates"]) ?? 0).rounded())
        let families = Int((num(obj["families"]) ?? Double(eligible)).rounded())
        let significant = Int((num(obj["significant"]) ?? Double(g.count + l.count)).rounded())

        return ShareMoversRead(
            marketSold: Int(mSold.rounded()),
            marketPrior: Int(mPrior.rounded()),
            marketUsd: mUsd,
            marketUsdPrior: mUsdPrior,
            marketMove: mMove,
            candidates: eligible,
            families: families,
            significant: significant,
            sources: sources,
            brandMoves: parseMoves(obj["brand_moves"], isFamily: false),
            familyMoves: parseMoves(obj["family_moves"], isFamily: true),
            gaining: g,
            losing: l
        )
    }

    /// Dual-window comparator (`combineShareMovers` in `FamilyMovers.tsx` #1819):
    /// compares `target`'s current window against `baseline`'s current window using log-share standard error.
    static func combine(target: ShareMoversRead, baseline: ShareMoversRead, targetHorizon: MoverHorizon, limit: Int = 5) -> ShareMoversRead {
        let bSoldTotal = max(1, baseline.marketSold)
        let tSoldTotal = max(1, target.marketSold)
        let minGate = targetHorizon.gateMinSales

        var combinedBrands: [String: MoveTuple] = [:]
        let allBrands = Set(target.brandMoves.keys).union(baseline.brandMoves.keys)
        for b in allBrands {
            let tm = target.brandMoves[b]
            let bm = baseline.brandMoves[b]
            combinedBrands[b] = MoveTuple(
                sold12m: tm?.sold12m ?? 0,
                soldPrior12m: bm?.sold12m ?? 0,
                usd12m: tm?.usd12m ?? 0,
                usdPrior12m: bm?.usd12m ?? 0
            )
        }

        var combinedFamilies: [String: MoveTuple] = [:]
        let allFams = Set(target.familyMoves.keys).union(baseline.familyMoves.keys)
        var nameByKey: [String: String] = [:]
        var binsByKey: [String: [Double]] = [:]
        for r in target.gaining + target.losing + baseline.gaining + baseline.losing {
            let k = "\(r.brand)|\(r.familyKey)"
            nameByKey[k] = r.family
            if let b = r.bins, binsByKey[k] == nil { binsByKey[k] = b }
        }

        var scored: [ShareMover] = []
        var eligibleCount = 0

        for k in allFams {
            let tm = target.familyMoves[k]
            let bm = baseline.familyMoves[k]
            let s12 = tm?.sold12m ?? 0
            let sp12 = bm?.sold12m ?? 0
            let u12 = tm?.usd12m ?? 0
            let up12 = bm?.usd12m ?? 0
            combinedFamilies[k] = MoveTuple(sold12m: s12, soldPrior12m: sp12, usd12m: u12, usdPrior12m: up12)

            guard s12 >= minGate && sp12 >= minGate else { continue }
            eligibleCount += 1
            let parts = k.split(separator: "|", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            let brand = parts[0], fk = parts[1]
            let family = nameByKey[k] ?? fk

            let logRatio = log((Double(s12) / Double(tSoldTotal)) / (Double(sp12) / Double(bSoldTotal)))
            let se = sqrt(1.0 / Double(s12) + 1.0 / Double(sp12))
            let ratio = exp(logRatio)
            let shareMove = ratio - 1.0
            let shareLo = exp(logRatio - 1.96 * se) - 1.0
            let shareHi = exp(logRatio + 1.96 * se) - 1.0
            let z = se > 0 ? logRatio / se : 0
            let avgPriceMove: Double? = (s12 >= 3 && sp12 >= 3 && u12 > 0 && up12 > 0)
                ? ((u12 / Double(s12)) / (up12 / Double(sp12)) - 1.0)
                : nil

            scored.append(ShareMover(
                brand: brand,
                familyKey: fk,
                family: family,
                sold: s12,
                prior: sp12,
                usd: u12,
                usdPrior: up12,
                ratio: ratio,
                lo: shareLo,
                hi: shareHi,
                move: shareMove,
                se: se,
                z: z,
                avgPriceMove: avgPriceMove,
                bins: binsByKey[k]
            ))
        }

        let sigGaining = scored.filter { $0.lo > 0 }.sorted { $0.lo > $1.lo }
        let sigLosing = scored.filter { $0.hi < 0 }.sorted { $0.hi < $1.hi }
        let gaining = Array((sigGaining.isEmpty ? scored.filter { $0.move > 0 }.sorted { $0.move > $1.move } : sigGaining).prefix(limit))
        let losing = Array((sigLosing.isEmpty ? scored.filter { $0.move < 0 }.sorted { $0.move < $1.move } : sigLosing).prefix(limit))

        return ShareMoversRead(
            marketSold: target.marketSold,
            marketPrior: baseline.marketSold,
            marketUsd: target.marketUsd,
            marketUsdPrior: baseline.marketUsd,
            marketMove: baseline.marketSold > 0 ? Double(target.marketSold - baseline.marketSold) / Double(baseline.marketSold) : 0,
            candidates: eligibleCount,
            families: allFams.count,
            significant: sigGaining.count + sigLosing.count,
            sources: target.sources,
            brandMoves: combinedBrands,
            familyMoves: combinedFamilies,
            gaining: gaining,
            losing: losing
        )
    }
}

/// Family upcoming supply & live finish estimates (`treemap_family_upcoming_supply` in `FamilySalesChart.tsx` #1819).
struct FamilyUpcomingSupply: Equatable {
    struct Counts: Equatable {
        let batLive: Int
        let auctionCalendar: Int
        let facebookMarketplace: Int
        let total: Int
    }
    struct LiveLot: Equatable, Identifiable {
        let vehicleId: String
        let year: Int?
        let make: String?
        let model: String?
        let title: String
        let currentBid: Double?
        let endsAt: String?
        let sourceUrl: String?
        let noReserve: Bool
        let finishEstimate: Double?
        let finishLow: Double?
        let finishHigh: Double?
        let finishGrade: String?
        var id: String { vehicleId }
        var vehicleUUID: UUID? { UUID(uuidString: vehicleId) }
    }
    struct CalendarLot: Equatable, Identifiable {
        let id: String
        let vehicleId: String?
        let year: Int?
        let title: String
        let house: String?
        let saleName: String?
        let runOn: String?
        let estimateLow: Double?
        let estimateHigh: Double?
        var vehicleUUID: UUID? { vehicleId.flatMap(UUID.init(uuidString:)) }
    }
    struct ClassifiedLot: Equatable, Identifiable {
        let id: String
        let vehicleId: String?
        let year: Int?
        let title: String
        let price: Double?
        let location: String?
        var vehicleUUID: UUID? { vehicleId.flatMap(UUID.init(uuidString:)) }
    }

    let finishModel: Int?
    let finishFresh: Bool
    let counts: Counts
    let liveLots: [LiveLot]
    let calendarLots: [CalendarLot]
    let classifiedLots: [ClassifiedLot]

    static func parse(_ data: Data) -> FamilyUpcomingSupply? {
        guard let v = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let countsObj = v["counts"] as? [String: Any] else { return nil }
        func num(_ x: Any?) -> Double? {
            if let d = x as? Double, d.isFinite { return d }
            if let i = x as? Int { return Double(i) }
            if let s = x as? String, let d = Double(s.trimmingCharacters(in: .whitespaces)), d.isFinite { return d }
            return nil
        }
        func str(_ x: Any?) -> String? {
            guard let s = x as? String else { return nil }
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        let batLive = Int((num(countsObj["bat_live"]) ?? 0).rounded())
        let calCount = Int((num(countsObj["auction_calendar"]) ?? 0).rounded())
        let fbCount = Int((num(countsObj["facebook_marketplace"]) ?? 0).rounded())
        let total = Int((num(countsObj["total"]) ?? Double(batLive + calCount + fbCount)).rounded())

        let liveLots: [LiveLot] = ((v["live_lots"] as? [[String: Any]]) ?? []).compactMap { o in
            guard let vid = str(o["vehicle_id"]) else { return nil }
            return LiveLot(
                vehicleId: vid,
                year: num(o["year"]).map { Int($0.rounded()) },
                make: str(o["make"]),
                model: str(o["model"]),
                title: str(o["title"]) ?? vid,
                currentBid: num(o["current_bid"]),
                endsAt: str(o["ends_at"]),
                sourceUrl: str(o["source_url"]),
                noReserve: (o["no_reserve"] as? Bool) == true,
                finishEstimate: num(o["finish_estimate"]),
                finishLow: num(o["finish_low"]),
                finishHigh: num(o["finish_high"]),
                finishGrade: str(o["finish_grade"])
            )
        }
        let calLots: [CalendarLot] = ((v["calendar_lots"] as? [[String: Any]]) ?? []).enumerated().map { idx, o in
            let vid = str(o["vehicle_id"])
            let eid = str(o["event_id"])
            return CalendarLot(
                id: eid ?? vid ?? "cal-\(idx)",
                vehicleId: vid,
                year: num(o["year"]).map { Int($0.rounded()) },
                title: str(o["title"]) ?? "Scheduled lot",
                house: str(o["house"]),
                saleName: str(o["sale_name"]),
                runOn: str(o["run_on"]),
                estimateLow: num(o["estimate_low"]),
                estimateHigh: num(o["estimate_high"])
            )
        }
        let fbLots: [ClassifiedLot] = ((v["classified_lots"] as? [[String: Any]]) ?? []).enumerated().map { idx, o in
            let vid = str(o["vehicle_id"])
            let id = str(o["id"]) ?? vid ?? "fb-\(idx)"
            return ClassifiedLot(
                id: id,
                vehicleId: vid,
                year: num(o["year"]).map { Int($0.rounded()) },
                title: str(o["title"]) ?? "Classified listing",
                price: num(o["price"]),
                location: str(o["location"])
            )
        }
        return FamilyUpcomingSupply(
            finishModel: num(v["finish_model"]).map { Int($0.rounded()) },
            finishFresh: (v["finish_fresh"] as? Bool) == true,
            counts: Counts(batLive: batLive, auctionCalendar: calCount, facebookMarketplace: fbCount, total: total),
            liveLots: liveLots,
            calendarLots: calLots,
            classifiedLots: fbLots
        )
    }
}

// MARK: - Family Sales & Like-for-Like Price Index (FamilySalesChart.tsx & FamilyPriceIndex.tsx twins)

struct FamilySalesData: Equatable {
    struct Sale: Equatable, Identifiable {
        let vehicle_id: String
        let sale_date: String
        let usd: Double
        let source: String?
        let year: Int?
        let model: String?
        var id: String { "\(vehicle_id)|\(sale_date)|\(Int(usd))" }
    }
    let sales: [Sale]
    let n: Int
    let truncated: Bool

    static let priceFloor: Double = 500

    static func parse(_ data: Data) -> FamilySalesData? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let n = obj["n"] as? Int,
              let rows = obj["rows"] as? [[Any]] else { return nil }
        var out: [Sale] = []
        out.reserveCapacity(rows.count)
        for r in rows {
            guard r.count == 6,
                  let vid = r[0] as? String,
                  let date = r[1] as? String else { return nil }
            let usd: Double?
            if let d = r[2] as? Double { usd = d }
            else if let i = r[2] as? Int { usd = Double(i) }
            else { usd = nil }
            guard let price = usd else { return nil }
            let source = r[3] as? String
            let year: Int?
            if let y = r[4] as? Int { year = y }
            else if let d = r[4] as? Double { year = Int(d) }
            else { year = nil }
            let model = r[5] as? String
            out.append(Sale(vehicle_id: vid, sale_date: date, usd: price, source: source, year: year, model: model))
        }
        let truncated = (obj["truncated"] as? Bool) == true
        return FamilySalesData(sales: out, n: n, truncated: truncated)
    }
}

struct FamilyIndex: Equatable {
    struct Point: Equatable, Identifiable {
        let t: Date
        let usd: Double
        let lo: Double
        let hi: Double
        let n: Int
        let median: Double?
        var id: TimeInterval { t.timeIntervalSince1970 }
    }
    struct Segment: Equatable, Identifiable {
        let key: String
        let label: String
        let change: Double?
        let lo: Double?
        let hi: Double?
        let nPrior: Int
        let nLast: Int
        let verdict: String
        var id: String { key }
    }
    let verdict: String // "up", "down", "flat", "too few to tell"
    let change: Double?
    let lo: Double?
    let hi: Double?
    let nPrior: Int
    let nLast: Int
    let periodKind: String?
    let series: [Point]
    let segments: [Segment]
    let rawChange: Double?
    let pairs: Int?
    let repeatChange: Double?
    let fittedAt: String?
    let stale: Bool

    static let validVerdicts: Set<String> = ["up", "down", "flat", "too few to tell"]

    static func parse(_ data: Data) -> FamilyIndex? {
        guard let v = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func num(_ x: Any?) -> Double? {
            if let d = x as? Double, d.isFinite { return d }
            if let i = x as? Int { return Double(i) }
            if let s = x as? String, !s.trimmingCharacters(in: .whitespaces).isEmpty, let d = Double(s), d.isFinite { return d }
            return nil
        }
        let counts = (v["counts"] as? [String: Any]) ?? [:]
        let changeObj = v["change"] as? [String: Any]
        let fitted = changeObj != nil
        if !fitted {
            let floor = (v["floor"] as? [String: Any]) ?? [:]
            if let yr = num(floor["sales_each_year"]),
               let tot = num(floor["sales_total"]),
               (num(counts["n_last12"]) ?? 0) >= yr,
               (num(counts["n_prior12"]) ?? 0) >= yr,
               (num(counts["n_total"]) ?? 0) >= tot {
                return nil
            }
        }
        let c: [String: Any]
        if let changeObj {
            c = changeObj
        } else if v["counts"] != nil {
            c = [
                "verdict": "too few to tell",
                "n_last12": counts["n_last12"] as Any,
                "n_prior12": counts["n_prior12"] as Any
            ]
        } else {
            return nil
        }
        let verdict = String(describing: c["verdict"] ?? "")
        guard validVerdicts.contains(verdict) else { return nil }

        let rawSeries = (v["series"] as? [[String: Any]]) ?? []
        let series: [Point] = fitted ? rawSeries.compactMap { r in
            guard let ps = r["period_start"] as? String,
                  let d = ProfileClock.date(ps.count <= 10 ? "\(ps)T00:00:00Z" : ps),
                  let usd = num(r["index_usd"]), usd > 0,
                  let lo = num(r["lo_usd"]), lo > 0,
                  let hi = num(r["hi_usd"]), hi > 0 else { return nil }
            return Point(t: d, usd: usd, lo: lo, hi: hi, n: Int(num(r["n"]) ?? 0), median: num(r["raw_median_usd"]))
        }.sorted(by: { $0.t < $1.t }) : []

        let segsRaw = (c["chips"] as? [[String: Any]]) ?? (c["segments"] as? [[String: Any]]) ?? []
        let segments: [Segment] = segsRaw.compactMap { r in
            let label = String(describing: r["label"] ?? r["key"] ?? "")
            guard !label.isEmpty else { return nil }
            let key = String(describing: r["key"] ?? label)
            return Segment(
                key: key,
                label: label,
                change: num(r["change"] ?? r["change_12m"]),
                lo: num(r["lo"]),
                hi: num(r["hi"]),
                nPrior: Int(num(r["n_prior12"]) ?? 0),
                nLast: Int(num(r["n_last12"]) ?? 0),
                verdict: String(describing: r["verdict"] ?? "too few to tell")
            )
        }
        let pk = v["period_kind"] as? String
        let periodKind = (pk == "month" || pk == "quarter") ? pk : (series.isEmpty ? nil : "quarter")
        return FamilyIndex(
            verdict: verdict,
            change: num(c["change_12m"]),
            lo: num(c["lo"]),
            hi: num(c["hi"]),
            nPrior: Int(num(c["n_prior12"]) ?? 0),
            nLast: Int(num(c["n_last12"]) ?? 0),
            periodKind: periodKind,
            series: series,
            segments: segments,
            rawChange: num(c["raw_change"]),
            pairs: num(c["pairs"]).map { Int($0) },
            repeatChange: num(c["rs_change"]),
            fittedAt: (v["fitted_at"] as? String) ?? (c["fitted_at"] as? String),
            stale: (v["stale"] as? Bool) == true
        )
    }

    var answerText: String {
        if verdict == "too few to tell" || change == nil { return "Too few sales to tell" }
        if verdict == "flat", let c = change {
            let w: Double
            if let lo, let hi { w = max(abs(lo), abs(hi)) } else { w = abs(c) }
            return "Flat: within ±\(max(1, Int((w * 100.0).rounded())))% in 12 months"
        }
        guard let c = change else { return "Too few sales to tell" }
        return "\(LedgerMapScale.pct(c)) in 12 months"
    }

    var evidenceText: String {
        var parts: [String] = []
        if let lo, let hi, verdict != "too few to tell" {
            let pts = Int((((hi - lo) / 2.0) * 100.0).rounded())
            parts.append("±\(pts) points (95%)")
        }
        parts.append("\((nPrior + nLast).formatted()) sales in the two years")
        if verdict == "too few to tell" && change == nil {
            parts.append("needs 30 a year")
        }
        if let rc = rawChange {
            parts.append("plain median said \(LedgerMapScale.pct(rc))")
        }
        if stale, let fa = fittedAt, let d = ProfileClock.date(fa) {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(secondsFromGMT: 0)
            f.dateFormat = "MMM d"
            parts.append("measured \(f.string(from: d))")
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Generation / Era Cohorts (familyEras.ts twin)

struct FamilyEraCohort: Equatable, Identifiable {
    let id: String
    let label: String
    let shortLabel: String
    let yearStart: Int
    let yearEnd: Int
    var count: Int = 0

    static let ckTruckEras: [FamilyEraCohort] = [
        .init(id: "1960-1966", label: "1st Gen '60–'66", shortLabel: "'60–'66", yearStart: 1960, yearEnd: 1966),
        .init(id: "1967-1972", label: "Action Line '67–'72", shortLabel: "Action Line '67–'72", yearStart: 1967, yearEnd: 1972),
        .init(id: "1973-1987", label: "Squarebody '73–'87", shortLabel: "Squarebody '73–'87", yearStart: 1973, yearEnd: 1987),
        .init(id: "1988-1998", label: "GMT400 '88–'98", shortLabel: "GMT400 '88–'98", yearStart: 1988, yearEnd: 1998)
    ]

    static let curated: [String: [FamilyEraCohort]] = [
        "ford:mustang": [
            .init(id: "1964-1973", label: "1st Gen '64–'73", shortLabel: "1st Gen '64–'73", yearStart: 1964, yearEnd: 1973),
            .init(id: "1974-1978", label: "Mustang II '74–'78", shortLabel: "Mustang II", yearStart: 1974, yearEnd: 1978),
            .init(id: "1979-1993", label: "Fox Body '79–'93", shortLabel: "Fox Body '79–'93", yearStart: 1979, yearEnd: 1993),
            .init(id: "1994-2004", label: "SN95 '94–'04", shortLabel: "SN95 '94–'04", yearStart: 1994, yearEnd: 2004),
            .init(id: "2005-2014", label: "S197 '05–'14", shortLabel: "S197 '05–'14", yearStart: 2005, yearEnd: 2014),
            .init(id: "2015-2023", label: "S550 '15–'23", shortLabel: "S550 '15–'23", yearStart: 1915, yearEnd: 2023),
            .init(id: "2024-2030", label: "S650 '24+", shortLabel: "S650 '24+", yearStart: 2024, yearEnd: 2030)
        ],
        "chevrolet:corvette": [
            .init(id: "1953-1962", label: "C1 '53–'62", shortLabel: "C1", yearStart: 1953, yearEnd: 1962),
            .init(id: "1963-1967", label: "C2 '63–'67", shortLabel: "C2", yearStart: 1963, yearEnd: 1967),
            .init(id: "1968-1982", label: "C3 '68–'82", shortLabel: "C3", yearStart: 1968, yearEnd: 1982),
            .init(id: "1984-1996", label: "C4 '84–'96", shortLabel: "C4", yearStart: 1984, yearEnd: 1996),
            .init(id: "1997-2004", label: "C5 '97–'04", shortLabel: "C5", yearStart: 1997, yearEnd: 2004),
            .init(id: "2005-2013", label: "C6 '05–'13", shortLabel: "C6", yearStart: 2005, yearEnd: 2013),
            .init(id: "2014-2019", label: "C7 '14–'19", shortLabel: "C7", yearStart: 2014, yearEnd: 2019),
            .init(id: "2020-2030", label: "C8 '20+", shortLabel: "C8", yearStart: 2020, yearEnd: 2030)
        ],
        "porsche:911": [
            .init(id: "1964-1973", label: "F-Body '64–'73", shortLabel: "F-Body", yearStart: 1964, yearEnd: 1973),
            .init(id: "1974-1988", label: "G-Body '74–'88", shortLabel: "G-Body", yearStart: 1974, yearEnd: 1988),
            .init(id: "1989-1994", label: "964 '89–'94", shortLabel: "964", yearStart: 1989, yearEnd: 1994),
            .init(id: "1995-1998", label: "993 '95–'98", shortLabel: "993", yearStart: 1995, yearEnd: 1998),
            .init(id: "1999-2004", label: "996 '99–'04", shortLabel: "996", yearStart: 1999, yearEnd: 2004),
            .init(id: "2005-2012", label: "997 '05–'12", shortLabel: "997", yearStart: 2005, yearEnd: 2012),
            .init(id: "2013-2019", label: "991 '13–'19", shortLabel: "991", yearStart: 2013, yearEnd: 2019),
            .init(id: "2020-2030", label: "992 '20+", shortLabel: "992", yearStart: 2020, yearEnd: 2030)
        ],
        "bmw:m3": [
            .init(id: "1986-1991", label: "E30 '86–'91", shortLabel: "E30", yearStart: 1986, yearEnd: 1991),
            .init(id: "1992-1999", label: "E36 '92–'99", shortLabel: "E36", yearStart: 1992, yearEnd: 1999),
            .init(id: "2000-2006", label: "E46 '00–'06", shortLabel: "E46", yearStart: 2000, yearEnd: 2006),
            .init(id: "2007-2013", label: "E90/E92 '07–'13", shortLabel: "E90/E92", yearStart: 2007, yearEnd: 2013),
            .init(id: "2014-2018", label: "F80 '14–'18", shortLabel: "F80", yearStart: 2014, yearEnd: 2018),
            .init(id: "2021-2030", label: "G80 '21+", shortLabel: "G80", yearStart: 2021, yearEnd: 2030)
        ],
        "ford:bronco": [
            .init(id: "1966-1977", label: "Early Bronco '66–'77", shortLabel: "'66–'77", yearStart: 1966, yearEnd: 1977),
            .init(id: "1978-1979", label: "2nd Gen '78–'79", shortLabel: "'78–'79", yearStart: 1978, yearEnd: 1979),
            .init(id: "1980-1986", label: "Bullnose '80–'86", shortLabel: "'80–'86", yearStart: 1980, yearEnd: 1986),
            .init(id: "1987-1991", label: "Bricknose '87–'91", shortLabel: "'87–'91", yearStart: 1987, yearEnd: 1991),
            .init(id: "1992-1996", label: "OBS '92–'96", shortLabel: "'92–'96", yearStart: 1992, yearEnd: 1996),
            .init(id: "2021-2030", label: "6th Gen '21+", shortLabel: "'21+", yearStart: 2021, yearEnd: 2030)
        ],
        "chevrolet:c/k pickup": ckTruckEras,
        "chevrolet:c10": ckTruckEras,
        "chevrolet:k10": ckTruckEras,
        "chevrolet:k5 blazer": ckTruckEras
    ]

    static func cohorts(brand: String?, familyName: String?, years: [Int]) -> [FamilyEraCohort] {
        let valid = years.filter { $0 >= 1886 && $0 <= 2100 }
        let key = "\((brand ?? "").trimmingCharacters(in: .whitespaces).lowercased()):\((familyName ?? "").trimmingCharacters(in: .whitespaces).lowercased())"
        if let list = curated[key] {
            if valid.isEmpty { return list }
            let withCounts = list.map { c -> FamilyEraCohort in
                var copy = c
                copy.count = valid.filter { $0 >= c.yearStart && $0 <= c.yearEnd }.count
                return copy
            }.filter { $0.count > 0 }
            return withCounts.count >= 2 ? withCounts : list
        }
        guard !valid.isEmpty else { return [] }
        var byDecade: [Int: Int] = [:]
        for y in valid {
            let d = (y / 10) * 10
            byDecade[d, default: 0] += 1
        }
        let decades = byDecade.filter { $0.value >= 3 }.sorted(by: { $0.key < $1.key }).map { d, cnt in
            FamilyEraCohort(id: "\(d)-\(d + 9)", label: "\(d)s", shortLabel: "\(d)s", yearStart: d, yearEnd: d + 9, count: cnt)
        }
        return decades.count >= 2 ? decades : []
    }

    static func matches(year: Int?, eraId: String?) -> Bool {
        guard let eraId, !eraId.isEmpty else { return true }
        let parts = eraId.split(whereSeparator: { $0 == "-" || $0 == "–" })
        guard parts.count == 2, let lo = Int(parts[0]), let hi = Int(parts[1]), lo <= hi else { return true }
        guard let year else { return false }
        return year >= lo && year <= hi
    }
}

// MARK: - Pickup Umbrella & 4-Way Facet Axis Re-Keying (familyFacetsAndEmblems.ts twin)

enum FamilyFacetAxis: String, CaseIterable, Identifiable {
    case raw
    case series
    case trim
    case body

    var id: String { rawValue }

    var label: String {
        switch self {
        case .raw: return "SUB-MODELS"
        case .series: return "SERIES"
        case .trim: return "TRIM"
        case .body: return "BODY STYLE"
        }
    }
}

struct VehicleFacetClassification: Equatable {
    let series: String?
    let trim: String?
    let body: String?
}

enum VehicleFacetClassifier {
    static let pickupFamilies: Set<String> = [
        "pickup",
        "c10", "k10", "c20", "k20", "c30", "k30",
        "3100", "3600", "3800", "apache", "cameo",
        "silverado", "sierra",
        "c1500", "k1500", "c2500", "k2500", "c3500", "k3500", "3500",
        "454 ss", "s10", "s-10 pickup", "syclone", "sonoma", "s15 pickup", "caballero",
        "f-series", "f-100", "f-150", "f-250", "f-350", "f-450", "f-1", "f-2", "f-3",
        "power wagon", "d100", "d150", "w100", "w150"
    ]

    static func isPickupFamilyLabel(_ familyLabel: String?) -> Bool {
        guard let raw = familyLabel?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else {
            return false
        }
        if pickupFamilies.contains(raw) { return true }
        return raw.range(of: #"\b(pickup|truck|c10|k10|c20|k20|c30|k30|3100|apache|f-100|f-150|f-250|f-350|silverado|sierra)\b"#, options: .regularExpression) != nil
    }

    static func consolidateBrandPickupFamilies(
        make: String?,
        families: [LedgerNode],
        groupPickups: Bool
    ) -> [LedgerNode] {
        guard groupPickups, families.count > 1 else { return families }
        let pickupNodes = families.filter { isPickupFamilyLabel($0.name) }
        guard pickupNodes.count > 1 else { return families }

        let primary = pickupNodes.max(by: { $0.count < $1.count }) ?? pickupNodes[0]
        var totalCount = 0
        var totalValue = 0.0
        var totalUsd = 0.0
        var totalSoldAny = 0
        var totalOffered = 0
        var totalDated = 0
        var totalSold12m = 0
        var totalSoldPrior12m = 0
        var totalUsd12m = 0.0
        var totalUsdPrior12m = 0.0
        var totalModels = 0
        var weightedMedianNum = 0.0
        var weightedMedianDen = 0
        var minPrice = Double.infinity
        var maxPrice = 0.0

        for n in pickupNodes {
            totalCount += n.count
            totalValue += n.value ?? 0
            totalUsd += n.usd ?? n.value ?? 0
            totalSoldAny += n.sold_any ?? n.count
            totalOffered += n.offered ?? n.count
            totalDated += n.dated ?? n.count
            totalSold12m += n.sold_12m ?? 0
            totalSoldPrior12m += n.sold_prior_12m ?? 0
            totalUsd12m += n.usd_12m ?? 0
            totalUsdPrior12m += n.usd_prior_12m ?? 0
            totalModels += n.models ?? 1
            if let med = n.median_price, med > 0 {
                weightedMedianNum += med * Double(n.count)
                weightedMedianDen += n.count
            }
            if let lo = n.min_price, lo > 0, lo < minPrice { minPrice = lo }
            if let hi = n.max_price, hi > maxPrice { maxPrice = hi }
        }

        let mk = (make ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let umbrellaName: String
        if mk == "chevrolet" {
            umbrellaName = "C/K & Pickup Trucks"
        } else if mk == "gmc" {
            umbrellaName = "Sierra & C/K Pickups"
        } else if mk == "ford" {
            umbrellaName = "F-Series & Pickups"
        } else {
            umbrellaName = primary.name
        }

        let medianPrice = weightedMedianDen > 0
            ? (weightedMedianNum / Double(weightedMedianDen)).rounded()
            : primary.median_price

        let mergedNode = LedgerNode(
            name: umbrellaName,
            count: totalCount,
            value: totalValue,
            median_price: medianPrice,
            min_price: minPrice.isFinite ? minPrice : primary.min_price,
            max_price: maxPrice > 0 ? maxPrice : primary.max_price,
            sold_count: totalCount,
            auction_count: totalOffered,
            avg_bids: primary.avg_bids,
            avg_watchers: primary.avg_watchers,
            usd: totalUsd,
            sold_any: totalSoldAny,
            offered: totalOffered,
            dated: totalDated,
            sold_12m: totalSold12m,
            sold_prior_12m: totalSoldPrior12m,
            usd_12m: totalUsd12m,
            usd_prior_12m: totalUsdPrior12m,
            familyKey: primary.familyKey,
            models: totalModels
        )

        let nonPickups = families.filter { !isPickupFamilyLabel($0.name) }
        return ([mergedNode] + nonPickups).sorted(by: { $0.count > $1.count })
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func classify(
        make: String?,
        familyLabel: String?,
        rawModel: String?,
        year: Int? = nil
    ) -> VehicleFacetClassification {
        let mk = (make ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let fam = (familyLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let raw = (rawModel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let m = raw.lowercased()

        // 1. GM / Ford / Dodge Trucks & SUVs
        if isPickupFamilyLabel(fam) || isPickupFamilyLabel(m) || matches(fam, #"\b(blazer|jimmy|suburban|bronco|ramcharger)\b"#) {
            var series: String?
            if matches(m, #"\b(c10|c-10|c15|c-15|c1500|1500\s*2wd)\b"#) { series = "C10 / C1500 (1/2-Ton 2WD)" }
            else if matches(m, #"\b(k10|k-10|k15|k-15|k1500|1500\s*4wd|1500\s*4x4)\b"#) { series = "K10 / K1500 (1/2-Ton 4x4)" }
            else if matches(m, #"\b(c20|c-20|c25|c-25|c2500|2500\s*2wd)\b"#) { series = "C20 / C2500 (3/4-Ton 2WD)" }
            else if matches(m, #"\b(k20|k-20|k25|k-25|k2500|2500\s*4wd|2500\s*4x4)\b"#) { series = "K20 / K2500 (3/4-Ton 4x4)" }
            else if matches(m, #"\b(c30|c-30|c35|c-35|c3500|3500\s*2wd)\b"#) { series = "C30 / C3500 (1-Ton 2WD)" }
            else if matches(m, #"\b(k30|k-30|k35|k-35|k3500|v30|v3500|3500\s*4wd|3500\s*4x4)\b"#) { series = "K30 / K3500 (1-Ton 4x4)" }
            else if matches(m, #"\b(r10|r1500|r20|r2500|r30|r3500)\b"#) { series = "R-Series ('87–'91 2WD)" }
            else if matches(m, #"\b(v10|v1500|v20|v2500)\b"#) { series = "V-Series ('87–'91 4x4)" }
            else if matches(m, #"\b(3100|3600|3800)\b"#) { series = "Advance-Design / Task Force (3100–3800)" }
            else if matches(m, #"\b(apache|viking|spartan)\b"#) { series = "Task Force Apache" }
            else if matches(m, #"\b(s10|s-10|s15|s-15|sonoma|syclone)\b"#) { series = "S-10 / S-15 / Sonoma Compact" }
            else if matches(m, #"\b(f-?100|f-?1)\b"#) { series = "F-1 / F-100 (1/2-Ton)" }
            else if matches(m, #"\b(f-?150)\b"#) { series = "F-150 (1/2-Ton)" }
            else if matches(m, #"\b(f-?250|f-?2)\b"#) { series = "F-2 / F-250 (3/4-Ton)" }
            else if matches(m, #"\b(f-?350|f-?3|f-?450)\b"#) { series = "F-350+ (1-Ton+)" }
            else if matches(m, #"\b(w100|w150|w200|w250|w300|w350|power\s*wagon)\b"#) { series = "Power Wagon / W-Series (4x4)" }
            else if matches(m, #"\b(d100|d150|d200|d250|d300|d350)\b"#) { series = "D-Series (2WD)" }
            else if let y = year {
                // Year-based fallback series - only for GM trucks (Chevy/GMC)
                let isGM = mk == "chevrolet" || mk == "chevy" || mk == "gmc"
                let isDodge = mk == "dodge" || mk == "ram"
                let isFord = mk == "ford"
                if isGM {
                    if y >= 1947 && y <= 1955 { series = "Advance-Design ('47–'55)" }
                    else if y >= 1955 && y <= 1959 { series = "Task Force ('55–'59)" }
                    else if y >= 1960 && y <= 1966 { series = "1st Gen C/K ('60–'66)" }
                    else if y >= 1967 && y <= 1972 { series = "Action Line ('67–'72)" }
                    else if y >= 1973 && y <= 1987 { series = "Squarebody ('73–'87)" }
                    else if y >= 1988 && y <= 1998 { series = "GMT400 ('88–'98)" }
                    else if y >= 1999 { series = "Modern Truck ('99+)" }
                } else if isDodge {
                    if y >= 1972 && y <= 1993 { series = "D/W-Series ('72–'93)" }
                    else if y >= 1994 && y <= 2001 { series = "2nd Gen Ram ('94–'01)" }
                    else if y >= 2002 && y <= 2008 { series = "3rd Gen Ram ('02–'08)" }
                    else if y >= 2009 { series = "4th Gen+ Ram ('09+)" }
                } else if isFord {
                    if y >= 1948 && y <= 1952 { series = "F-Series 1st Gen ('48–'52)" }
                    else if y >= 1953 && y <= 1956 { series = "F-Series 2nd Gen ('53–'56)" }
                    else if y >= 1957 && y <= 1960 { series = "F-Series 3rd Gen ('57–'60)" }
                    else if y >= 1961 && y <= 1966 { series = "F-Series 4th Gen ('61–'66)" }
                    else if y >= 1967 && y <= 1972 { series = "Bumpside ('67–'72)" }
                    else if y >= 1973 && y <= 1979 { series = "Dentside ('73–'79)" }
                    else if y >= 1980 && y <= 1986 { series = "Bullnose ('80–'86)" }
                    else if y >= 1987 && y <= 1991 { series = "Brick Nose ('87–'91)" }
                    else if y >= 1992 && y <= 1996 { series = "9th Gen F-Series ('92–'96)" }
                    else if y >= 1997 { series = "Modern F-Series ('97+)" }
                }
            }
            if series == nil { series = raw.isEmpty ? "Standard Pickup" : raw }

            var trim: String?
            if matches(m, #"\b(454\s*ss)\b"#) { trim = "454 SS" }
            else if matches(m, #"\b(syclone)\b"#) { trim = "Syclone" }
            else if matches(m, #"\b(cameo)\b"#) { trim = "Cameo Carrier" }
            else if matches(m, #"\b(cheyenne\s*super)\b"#) { trim = "Cheyenne Super" }
            else if matches(m, #"\b(cheyenne)\b"#) { trim = "Cheyenne" }
            else if matches(m, #"\b(silverado)\b"#) { trim = "Silverado" }
            else if matches(m, #"\b(scottsdale)\b"#) { trim = "Scottsdale" }
            else if matches(m, #"\b(custom\s*deluxe|deluxe)\b"#) { trim = "Custom Deluxe" }
            else if matches(m, #"\b(cst|custom\s*sport)\b"#) { trim = "CST (Custom Sport Truck)" }
            else if matches(m, #"\b(high\s*sierra)\b"#) { trim = "High Sierra" }
            else if matches(m, #"\b(sierra\s*classic)\b"#) { trim = "Sierra Classic" }
            else if matches(m, #"\b(sierra\s*grande)\b"#) { trim = "Sierra Grande" }
            else if matches(m, #"\b(sierra)\b"#) && mk == "gmc" { trim = "Sierra" }
            else if matches(m, #"\b(indy|pace\s*truck)\b"#) { trim = "Indy Hauler / Special" }
            else if matches(m, #"\b(big\s*10|big\s*ten)\b"#) { trim = "Big 10" }
            else if matches(m, #"\b(heavy\s*half)\b"#) { trim = "Heavy Half" }
            else if matches(m, #"\b(chalet|casa\s*grande)\b"#) { trim = "Chalet Camper" }
            else if matches(m, #"\b(raptor)\b"#) { trim = "Raptor" }
            else if matches(m, #"\b(lightning)\b"#) { trim = "SVT Lightning" }
            else if matches(m, #"\b(harley)\b"#) { trim = "Harley-Davidson" }
            else if matches(m, #"\b(king\s*ranch)\b"#) { trim = "King Ranch" }
            else if matches(m, #"\b(platinum|limited)\b"#) { trim = "Platinum / Limited" }
            else if matches(m, #"\b(lariat)\b"#) { trim = "Lariat" }
            else if matches(m, #"\b(ranger\s*xlt|xlt)\b"#) { trim = "Ranger / XLT" }
            else if matches(m, #"\b(explorer)\b"#) { trim = "Explorer Special" }
            else if matches(m, #"\b(custom\s*cab|custom)\b"#) { trim = "Custom" }
            else { trim = "Standard / Unspecified Trim" }

            var body: String?
            if matches(m, #"\b(stepside|step-side|flareside|flare-side|thriftside|utiline|fenderside)\b"#) {
                body = "Stepside / Flareside"
            } else if matches(m, #"\b(fleetside|fleet-side|styleside|style-side|wideside|wide-side|sweptline)\b"#) {
                body = "Fleetside / Styleside"
            } else if matches(m, #"\b(crew\s*cab|4-door|four-door|bonus\s*cab)\b"#) {
                body = "Crew Cab"
            } else if matches(m, #"\b(extended\s*cab|ext\s*cab|supercab|super\s*cab|club\s*cab)\b"#) {
                body = "Extended / SuperCab"
            } else if matches(m, #"\b(dually|dual\s*rear|drw)\b"#) {
                body = "Dually (DRW)"
            } else if matches(m, #"\b(panel|suburban|carryall)\b"#) {
                body = "Panel / Carryall"
            } else if matches(m, #"\b(stake|flatbed|chassis\s*cab|cab\s*&\s*chassis|dump|tow|wrecker)\b"#) {
                body = "Flatbed / Commercial"
            } else if matches(m, #"\b(short\s*bed|shortbed|swb)\b"#) {
                body = "Short-Bed Regular Cab"
            } else if matches(m, #"\b(long\s*bed|longbed|lwb)\b"#) {
                body = "Long-Bed Regular Cab"
            } else {
                body = "Regular Cab Pickup"
            }

            return VehicleFacetClassification(series: series, trim: trim, body: body)
        }

        // 2. Ford Mustang
        if fam.contains("mustang") || m.contains("mustang") {
            let series: String = {
                if let y = year {
                    if y <= 1973 { return "1st Gen ('64½–'73)" }
                    if y <= 1978 { return "Mustang II ('74–'78)" }
                    if y <= 1993 { return "Fox Body ('79–'93)" }
                    if y <= 2004 { return "SN95 / New Edge ('94–'04)" }
                    if y <= 2014 { return "S197 ('05–'14)" }
                    if y <= 2023 { return "S550 ('15–'23)" }
                    return "S650 ('24+)"
                }
                if matches(m, #"\b(gt350|gt500|shelby)\b"#) { return "Shelby Mustang" }
                if matches(m, #"\b(boss)\b"#) { return "Boss Series" }
                if matches(m, #"\b(mach\s*1)\b"#) { return "Mach 1 Series" }
                if matches(m, #"\b(cobra|svt)\b"#) { return "SVT Cobra Series" }
                return "Mustang Standard"
            }()

            let trim: String = {
                if matches(m, #"\b(gt500kr|gt500)\b"#) { return "Shelby GT500" }
                if matches(m, #"\b(gt350r|gt350h|gt350)\b"#) { return "Shelby GT350" }
                if matches(m, #"\b(boss\s*429)\b"#) { return "Boss 429" }
                if matches(m, #"\b(boss\s*302)\b"#) { return "Boss 302" }
                if matches(m, #"\b(boss\s*351)\b"#) { return "Boss 351" }
                if matches(m, #"\b(mach\s*1)\b"#) { return "Mach 1" }
                if matches(m, #"\b(cobra\s*r|svt\s*cobra|cobra\s*jet|cobra)\b"#) { return "SVT Cobra" }
                if matches(m, #"\b(bullitt)\b"#) { return "Bullitt" }
                if matches(m, #"\b(saleen)\b"#) { return "Saleen" }
                if matches(m, #"\b(roush)\b"#) { return "Roush" }
                if matches(m, #"\b(dark\s*horse)\b"#) { return "Dark Horse" }
                if matches(m, #"\b(california\s*special|gt/cs)\b"#) { return "California Special" }
                if matches(m, #"\b(k-code|hi-po|289\s*hi-po)\b"#) { return "K-Code 289 Hi-Po" }
                if matches(m, #"\b(lx\s*5\.0|5\.0\s*lx)\b"#) { return "LX 5.0" }
                if matches(m, #"\b(svo)\b"#) { return "SVO" }
                if matches(m, #"\b(gt)\b"#) { return "Mustang GT" }
                return "Base / Standard"
            }()

            let body: String = {
                if matches(m, #"\b(fastback|sportsroof|2\+2|mach\s*1|boss|gt350|gt500)\b"#) { return "Fastback / SportsRoof" }
                if matches(m, #"\b(convertible|cabriolet)\b"#) { return "Convertible" }
                if matches(m, #"\b(notchback|coupe|hardtop)\b"#) { return "Coupe / Hardtop" }
                if matches(m, #"\b(hatchback)\b"#) { return "Hatchback" }
                return "Coupe / Fastback"
            }()

            return VehicleFacetClassification(series: series, trim: trim, body: body)
        }

        // 3. Chevrolet Corvette
        if fam.contains("corvette") || m.contains("corvette") {
            let series: String = {
                if matches(m, #"\bc1\b"#) || (year != nil && year! <= 1962) { return "C1 ('53–'62)" }
                if matches(m, #"\bc2\b"#) || (year != nil && year! >= 1963 && year! <= 1967) { return "C2 Sting Ray ('63–'67)" }
                if matches(m, #"\bc3\b"#) || (year != nil && year! >= 1968 && year! <= 1982) { return "C3 ('68–'82)" }
                if matches(m, #"\bc4\b"#) || (year != nil && year! >= 1984 && year! <= 1996) { return "C4 ('84–'96)" }
                if matches(m, #"\bc5\b"#) || (year != nil && year! >= 1997 && year! <= 2004) { return "C5 ('97–'04)" }
                if matches(m, #"\bc6\b"#) || (year != nil && year! >= 2005 && year! <= 2013) { return "C6 ('05–'13)" }
                if matches(m, #"\bc7\b"#) || (year != nil && year! >= 2014 && year! <= 2019) { return "C7 ('14–'19)" }
                if matches(m, #"\bc8\b"#) || (year != nil && year! >= 2020) { return "C8 ('20+)" }
                return raw.isEmpty ? "Corvette" : raw
            }()

            let trim: String = {
                if matches(m, #"\b(zr-?1)\b"#) { return "ZR-1 / ZR1" }
                if matches(m, #"\b(z06)\b"#) { return "Z06" }
                if matches(m, #"\b(l88)\b"#) { return "L88 427" }
                if matches(m, #"\b(427|l71|l72|l36|l68)\b"#) { return "Big-Block 427" }
                if matches(m, #"\b(454|ls5|ls6)\b"#) { return "Big-Block 454" }
                if matches(m, #"\b(fuel\s*injected|fuelie)\b"#) { return "Fuelie (283 / 327 FI)" }
                if matches(m, #"\b(grand\s*sport)\b"#) { return "Grand Sport" }
                if matches(m, #"\b(pace\s*car)\b"#) { return "Indy Pace Car" }
                if matches(m, #"\b(callaway)\b"#) { return "Callaway Twin-Turbo" }
                if matches(m, #"\b(e-ray)\b"#) { return "E-Ray" }
                if matches(m, #"\b(sting\s*ray|stingray)\b"#) { return "Stingray" }
                return "Standard Corvette"
            }()

            let body: String = {
                if matches(m, #"\b(split-window|split\s*window)\b"#) || (year == 1963 && matches(m, #"\bcoupe\b"#)) {
                    return "Split-Window Coupe ('63)"
                }
                if matches(m, #"\b(convertible|roadster)\b"#) { return "Convertible / Roadster" }
                if matches(m, #"\b(t-top|targa)\b"#) { return "T-Top / Targa Coupe" }
                if matches(m, #"\b(frc|fixed\s*roof|z06)\b"#) && (year == nil || (year! >= 1999 && year! <= 2004)) {
                    return "Fixed-Roof Coupe (FRC)"
                }
                return "Coupe"
            }()

            return VehicleFacetClassification(series: series, trim: trim, body: body)
        }

        // 4. Porsche 911
        if fam.contains("911") || matches(m, #"\b(911|930|964|993|996|997|991|992)\b"#) {
            let series: String = {
                if matches(m, #"\b930\b"#) { return "930 Turbo ('75–'89)" }
                if matches(m, #"\b964\b"#) || (year != nil && year! >= 1989 && year! <= 1994) { return "964 ('89–'94)" }
                if matches(m, #"\b993\b"#) || (year != nil && year! >= 1995 && year! <= 1998) { return "993 ('95–'98)" }
                if matches(m, #"\b996\b"#) || (year != nil && year! >= 1999 && year! <= 2004) { return "996 ('99–'04)" }
                if matches(m, #"\b997\b"#) || (year != nil && year! >= 2005 && year! <= 2012) { return "997 ('05–'12)" }
                if matches(m, #"\b991\b"#) || (year != nil && year! >= 2013 && year! <= 2019) { return "991 ('13–'19)" }
                if matches(m, #"\b992\b"#) || (year != nil && year! >= 2020) { return "992 ('20+)" }
                if let y = year, y <= 1973 { return "F-Body Longhood ('64–'73)" }
                if let y = year, y >= 1974 && y <= 1988 { return "G-Body ('74–'88)" }
                return raw.isEmpty ? "911" : raw
            }()

            let trim: String = {
                if matches(m, #"\b(gt2\s*rs|gt2)\b"#) { return "GT2 / GT2 RS" }
                if matches(m, #"\b(gt3\s*rs)\b"#) { return "GT3 RS" }
                if matches(m, #"\b(gt3\s*touring|gt3)\b"#) { return "GT3 / Touring" }
                if matches(m, #"\b(carrera\s*rs|rs\s*america|2\.7\s*rs)\b"#) { return "Carrera RS" }
                if matches(m, #"\b(turbo\s*s|turbo|930)\b"#) { return "Turbo / Turbo S" }
                if matches(m, #"\b(gts)\b"#) { return "Carrera GTS" }
                if matches(m, #"\b(carrera\s*4s|c4s|4s)\b"#) { return "Carrera 4S" }
                if matches(m, #"\b(carrera\s*s)\b"#) { return "Carrera S" }
                if matches(m, #"\b(carrera\s*4|c4)\b"#) { return "Carrera 4" }
                if matches(m, #"\b(911s|\bs\b)\b"#) && (year == nil || year! <= 1977) { return "911S" }
                if matches(m, #"\b(911e|\be\b)\b"#) && (year == nil || year! <= 1973) { return "911E" }
                if matches(m, #"\b(911t|\bt\b)\b"#) && (year == nil || year! <= 1973) { return "911T" }
                if matches(m, #"\b(sc)\b"#) { return "911 SC" }
                if matches(m, #"\b(carrera)\b"#) { return "Carrera" }
                return "Base 911"
            }()

            let body: String = {
                if matches(m, #"\b(targa)\b"#) { return "Targa" }
                if matches(m, #"\b(speedster)\b"#) { return "Speedster" }
                if matches(m, #"\b(cabriolet|convertible)\b"#) { return "Cabriolet" }
                return "Coupe"
            }()

            return VehicleFacetClassification(series: series, trim: trim, body: body)
        }

        // 5. Generic fallback for any other family
        let seriesFallback = raw.isEmpty ? (familyLabel ?? "Standard") : raw
        let trimFallback: String = {
            if matches(m, #"\b(ss|super\s*sport)\b"#) { return "SS (Super Sport)" }
            if matches(m, #"\b(rs|rally\s*sport)\b"#) { return "RS (Rally Sport)" }
            if matches(m, #"\b(z/?28)\b"#) { return "Z/28" }
            if matches(m, #"\b(yenko|copo|baldwin)\b"#) { return "COPO / Yenko" }
            if matches(m, #"\b(iroc-?z|z28)\b"#) { return "Z28 / IROC-Z" }
            if matches(m, #"\b(zl1)\b"#) { return "ZL1" }
            if matches(m, #"\b(r/t|rt)\b"#) { return "R/T" }
            if matches(m, #"\b(hemi)\b"#) { return "426 Hemi" }
            if matches(m, #"\b(hellcat|demon|redeye)\b"#) { return "SRT Hellcat / Demon" }
            if matches(m, #"\b(amg)\b"#) { return "AMG" }
            if matches(m, #"\b(alpina)\b"#) { return "Alpina" }
            if matches(m, #"\b(competition|cs|csl)\b"#) { return "Competition / CSL" }
            if matches(m, #"\b(type\s*r|nsx-r)\b"#) { return "Type R" }
            if matches(m, #"\b(gt)\b"#) { return "GT" }
            return raw.isEmpty ? "Standard" : raw
        }()
        let bodyFallback: String = {
            if matches(m, #"\b(convertible|cabriolet|roadster|spider|spyder)\b"#) { return "Convertible / Roadster" }
            if matches(m, #"\b(wagon|estate|touring|avant|shooting\s*brake)\b"#) { return "Wagon / Touring" }
            if matches(m, #"\b(sedan|saloon|4-door)\b"#) { return "Sedan" }
            if matches(m, #"\b(fastback|hatchback)\b"#) { return "Fastback / Hatchback" }
            if matches(m, #"\b(targa|t-top)\b"#) { return "Targa / T-Top" }
            return "Coupe / Hardtop"
        }()

        return VehicleFacetClassification(series: seriesFallback, trim: trimFallback, body: bodyFallback)
    }

    static func buildFacetNodes(
        axis: FamilyFacetAxis,
        make: String?,
        familyLabel: String?,
        baseModels: [LedgerNode],
        salesData: [FamilySalesData.Sale]?,
        eraId: String? = nil
    ) -> [LedgerNode] {
        guard axis != .raw else { return baseModels }

        let pickFacet: (VehicleFacetClassification) -> String = { c in
            switch axis {
            case .raw: return "Unspecified"
            case .series: return c.series ?? "Unspecified"
            case .trim: return c.trim ?? "Unspecified"
            case .body: return c.body ?? "Unspecified"
            }
        }

        if let sales = salesData, sales.count >= 10 {
            struct Bucket {
                var prices: [Double] = []
                var totalUsd: Double = 0
                var modelCounts: [String: Int] = [:]
            }
            var buckets: [String: Bucket] = [:]
            for s in sales {
                guard s.usd > 0 else { continue }
                if !FamilyEraCohort.matches(year: s.year, eraId: eraId) { continue }
                let cls = classify(make: make, familyLabel: familyLabel, rawModel: s.model, year: s.year)
                let label = pickFacet(cls)
                var b = buckets[label] ?? Bucket()
                b.prices.append(s.usd)
                b.totalUsd += s.usd
                if let rawMdl = s.model {
                    let canonical = rawMdl.components(separatedBy: " · ").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if !canonical.isEmpty {
                        b.modelCounts[canonical, default: 0] += 1
                    }
                }
                buckets[label] = b
            }

            if buckets.count > 1 {
                return buckets.map { label, b -> LedgerNode in
                    let sorted = b.prices.sorted()
                    let mid = sorted.count / 2
                    let median = sorted.isEmpty
                        ? 0
                        : (sorted.count % 2 == 0
                            ? ((sorted[mid - 1] + sorted[mid]) / 2.0).rounded()
                            : sorted[mid])
                    let repModel = b.modelCounts.max(by: { $0.value < $1.value })?.key
                    return LedgerNode(
                        name: label,
                        count: sorted.count,
                        value: b.totalUsd,
                        median_price: median,
                        min_price: sorted.first,
                        max_price: sorted.last,
                        sold_count: sorted.count,
                        auction_count: sorted.count,
                        avg_bids: nil,
                        avg_watchers: nil,
                        usd: b.totalUsd,
                        sold_any: sorted.count,
                        offered: sorted.count,
                        dated: sorted.count,
                        facetRepresentativeModel: repModel
                    )
                }.sorted(by: { $0.count > $1.count })
            }
        }

        // Fallback: aggregate baseModels by facet classification
        struct Agg {
            var count: Int = 0
            var value: Double = 0
            var usd: Double = 0
            var weightedMedNum: Double = 0
            var weightedMedDen: Int = 0
            var minPrice: Double = .infinity
            var maxPrice: Double = 0
            var topRepModel: String?
            var topRepCount: Int = 0
        }
        var grouped: [String: Agg] = [:]
        for n in baseModels {
            let cls = classify(make: make, familyLabel: familyLabel, rawModel: n.name)
            let label = pickFacet(cls)
            var prev = grouped[label] ?? Agg()
            prev.count += n.count
            prev.value += n.value ?? 0
            prev.usd += n.usd ?? n.value ?? 0
            if let med = n.median_price, med > 0 {
                prev.weightedMedNum += med * Double(n.count)
                prev.weightedMedDen += n.count
            }
            if let lo = n.min_price, lo > 0, lo < prev.minPrice { prev.minPrice = lo }
            if let hi = n.max_price, hi > prev.maxPrice { prev.maxPrice = hi }
            if n.count > prev.topRepCount {
                prev.topRepCount = n.count
                prev.topRepModel = n.name
            }
            grouped[label] = prev
        }

        return grouped.map { label, g -> LedgerNode in
            let med = g.weightedMedDen > 0 ? (g.weightedMedNum / Double(g.weightedMedDen)).rounded() : 0
            return LedgerNode(
                name: label,
                count: g.count,
                value: g.value,
                median_price: med,
                min_price: g.minPrice.isFinite ? g.minPrice : 0,
                max_price: g.maxPrice,
                sold_count: g.count,
                auction_count: g.count,
                avg_bids: nil,
                avg_watchers: nil,
                usd: g.usd,
                sold_any: g.count,
                offered: g.count,
                dated: g.count,
                facetRepresentativeModel: g.topRepModel
            )
        }.sorted(by: { $0.count > $1.count })
    }

    static func matchesSaleSubModel(
        saleModel: String?,
        selectedModel: String?,
        brand: String? = nil,
        family: String? = nil,
        year: Int? = nil
    ) -> Bool {
        guard let selected = selectedModel?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !selected.isEmpty else {
            return true
        }
        let raw = (saleModel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let m = raw.lowercased()
        let canonical = m.components(separatedBy: " · ").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? m
        if m == selected || canonical == selected ||
            m.hasPrefix("\(selected) ") || m.hasPrefix("\(selected)-") ||
            canonical.hasPrefix("\(selected) ") || canonical.hasPrefix("\(selected)-") {
            return true
        }
        let facets = classify(make: brand, familyLabel: family, rawModel: raw, year: year)
        if facets.series?.lowercased() == selected ||
            facets.trim?.lowercased() == selected ||
            facets.body?.lowercased() == selected {
            return true
        }
        return false
    }

    static func filterSalesBySubModel(
        _ sales: [FamilySalesData.Sale],
        selectedModel: String?,
        brand: String? = nil,
        family: String? = nil
    ) -> [FamilySalesData.Sale] {
        guard let selected = selectedModel?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !selected.isEmpty else {
            return sales
        }
        let exact = sales.filter { s in
            let raw = (s.model ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let canonical = raw.components(separatedBy: " · ").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? raw
            return raw == selected || canonical == selected
        }
        if !exact.isEmpty { return exact }
        return sales.filter { s in
            matchesSaleSubModel(saleModel: s.model, selectedModel: selectedModel, brand: brand, family: family, year: s.year)
        }
    }
}

// MARK: - RPC Client & Formatting Surface

enum LedgerMap {
    private struct MakeParams: Encodable { let p_make: String }
    private struct BrandParams: Encodable { let p_brand: String }
    private struct FamilyParams: Encodable { let p_brand: String; let p_family_key: String }
    struct YearParams: Encodable {
        let p_source: String?
        let p_make: String
        let p_model: String
        /// true: the model alone, so its years sum to its treemap_family_models row (migration
        /// 20261203151500). nil: the reader's family-wide default.
        var p_exact: Bool? = nil

        private enum CodingKeys: String, CodingKey { case p_source, p_make, p_model, p_exact }
        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            // The RPC requires this key even when all sources are selected.
            // Synthesized optional encoding omits nil and selects no matching function.
            try values.encode(p_source, forKey: .p_source)
            try values.encode(p_make, forKey: .p_make)
            try values.encode(p_model, forKey: .p_model)
            if let p_exact { try values.encode(p_exact, forKey: .p_exact) }
        }
    }
    /// The whole family (migration 20261203193000: p_limit clamps at 3000; the largest family, Porsche 911,
    /// had 1,859 models on 2026-12-03), so every model is a cell and none is a remainder.
    private struct FamilyModelsParams: Encodable { let p_brand: String; let p_family_key: String; let p_limit = 3000 }
    private struct SalesParams: Encodable { let p_make: String; let p_model: String; let p_year: Int? }
    /// treemap_sales with p_exact (migration 20261203183000): the model alone, the rows behind its year cell.
    private struct ExactSalesParams: Encodable { let p_make: String; let p_model: String; let p_year: Int?; let p_exact = true }
    private struct MapParams: Encodable { let p_brands: Int; let p_families: Int }
    private struct ShareMapParams: Encodable { let p_brands: Int; let p_families: Int; let p_min_share: Double }
    private struct ShareMoverParams: Encodable { let p_limit: Int; let p_min_sales: Int; let p_horizon: String }

    static func oneDecimal(_ x: Double) -> String {
        String(format: "%.1f", (x * 10).rounded(.toNearestOrAwayFromZero) / 10)
    }

    static func money(_ n: Double) -> String {
        guard n > 0, n.isFinite else { return "--" }
        if n >= 1_000_000_000 { return "$" + oneDecimal(n / 1_000_000_000) + "B" }
        if n >= 1_000_000 { return "$" + oneDecimal(n / 1_000_000) + "M" }
        if n >= 1_000 { return "$\(Int((n / 1_000).rounded()).formatted())K" }
        return "$" + Int(n.rounded()).formatted()
    }

    static func color(median: Int?) -> Color {
        guard let m = median, m > 0 else { return Color(.tertiarySystemFill) }
        let step: Double = m < 10_000 ? 1 : m < 25_000 ? 2 : m < 50_000 ? 3 : m < 100_000 ? 4 : m < 250_000 ? 5 : 6
        return Color.orange.opacity(0.12 + 0.13 * step)
    }

    static func makes() async throws -> [LedgerNode] {
        try await brands()
    }

    static func refreshReceipt() async -> LedgerRefreshReceipt? {
        let rows: [LedgerRefreshReceipt]? = try? await SupabaseService.client
            .from("treemap_refreshes")
            .select("refreshed_at,populations")
            .order("refreshed_at", ascending: false)
            .limit(1)
            .execute()
            .value
        return rows?.first
    }

    static func brands() async throws -> [LedgerNode] {
        async let rawBrands: [LedgerNode] = SupabaseService.client.rpc("treemap_by_brand").execute().value
        async let marketRows: [BrandMarketRow]? = try? SupabaseService.client.rpc("treemap_brand_market").execute().value
        let list = try await rawBrands
        let mRows = await marketRows ?? []
        var byBrand: [String: BrandMarketRow] = [:]
        for r in mRows { byBrand[r.brand.uppercased()] = r }
        return list.map { b in
            var copy = b
            if let m = byBrand[b.name.uppercased()] {
                copy.usd = m.usd
                copy.sold_any = m.sold_any
                copy.offered = m.offered
                copy.dated = m.dated
                copy.sold_12m = m.sold_12m
                copy.sold_prior_12m = m.sold_prior_12m
                copy.usd_12m = m.usd_12m
                copy.usd_prior_12m = m.usd_prior_12m
            }
            return copy
        }
    }

    static func brandFamilyMap() async -> [BrandFamilyMapRow]? {
        // Every family worth 0.2% of its make is named, so a make's "+N families" remainder stays under 5% of it
        // (20261203200000): with the top 12 alone it held 36% of Ferrari and 39% of BMW.
        if let rows: [BrandFamilyMapRow] = try? await SupabaseService.client
            .rpc("treemap_brand_family_map", params: ShareMapParams(p_brands: 60, p_families: 12, p_min_share: 0.002))
            .execute().value {
            return rows
        }
        // A database without that migration takes two arguments.
        return try? await SupabaseService.client
            .rpc("treemap_brand_family_map", params: MapParams(p_brands: 60, p_families: 12))
            .execute().value
    }

    static func families(brand: String) async throws -> (nodes: [LedgerNode], isCanonicalFamilies: Bool) {
        if let rows: [FamilyMarketRow] = try? await SupabaseService.client
            .rpc("treemap_brand_families", params: BrandParams(p_brand: brand))
            .execute().value, !rows.isEmpty {
            return (rows.map { $0.toLedgerNode() }, true)
        }
        let fallback: [LedgerNode] = try await SupabaseService.client
            .rpc("treemap_models_by_brand", params: MakeParams(p_make: brand))
            .execute().value
        return (fallback, false)
    }

    static func familyModels(brand: String, familyKey: String) async throws -> [LedgerNode] {
        // PostgREST answers at most 1,000 rows, so read the family in pages (offset/limit; the reader orders
        // by usd desc, model_key, so pages do not overlap). Porsche 911, 2026-12-03: 1,000 + 859 rows =
        // $2,184,403,625 / 18,733 sold, the family row.
        let page = 1000
        var rows: [FamilyModelRow] = []
        while rows.count < 3000 {
            let next: [FamilyModelRow] = try await SupabaseService.client
                .rpc("treemap_family_models", params: FamilyModelsParams(p_brand: brand, p_family_key: familyKey))
                .range(from: rows.count, to: rows.count + page - 1)
                .execute().value
            rows += next
            if next.count < page { break }
        }
        return rows.map { $0.toLedgerNode() }
    }

    static func models(make: String) async throws -> [LedgerNode] {
        try await SupabaseService.client.rpc("treemap_models_by_brand", params: MakeParams(p_make: make)).execute().value
    }

    /// Years of one model. `exact` asks for that model alone (its years then add up to it); a server
    /// without the p_exact argument answers the three-argument call instead.
    static func years(make: String, model: String, exact: Bool = false) async throws -> [LedgerNode] {
        if exact {
            // No fallback to the widened call: it would put the family's years under one model.
            return try await SupabaseService.client
                .rpc("treemap_years", params: YearParams(p_source: nil, p_make: make, p_model: model, p_exact: true))
                .execute().value
        }
        return try await SupabaseService.client.rpc("treemap_years", params: YearParams(p_source: nil, p_make: make, p_model: model)).execute().value
    }

    static func sales(make: String, model: String, year: Int?, exact: Bool = false) async throws -> [LedgerVehicle] {
        if exact {
            // No fallback to the widened call: it would list other models' sales under this one.
            return try await SupabaseService.client
                .rpc("treemap_sales", params: ExactSalesParams(p_make: make, p_model: model, p_year: year))
                .execute().value
        }
        return try await SupabaseService.client
            .rpc("treemap_sales", params: SalesParams(p_make: make, p_model: model, p_year: year))
            .execute().value
    }

    /// Throws on a failed read so the years and vehicles levels can show "We couldn't load this"
    /// with Try again; nil still means the server answered with nothing usable.
    static func familySales(brand: String, familyKey: String) async throws -> FamilySalesData? {
        let res = try await SupabaseService.client
            .rpc("treemap_family_sales", params: FamilyParams(p_brand: brand, p_family_key: familyKey))
            .execute()
        return FamilySalesData.parse(res.data)
    }

    static func familyPriceIndex(brand: String, familyKey: String) async -> FamilyIndex? {
        guard let res = try? await SupabaseService.client
            .rpc("family_price_index_read", params: FamilyParams(p_brand: brand, p_family_key: familyKey))
            .execute() else { return nil }
        return FamilyIndex.parse(res.data)
    }

    static func familyUpcomingSupply(brand: String, familyKey: String) async -> FamilyUpcomingSupply? {
        guard let res = try? await SupabaseService.client
            .rpc("treemap_family_upcoming_supply", params: FamilyParams(p_brand: brand, p_family_key: familyKey))
            .execute() else { return nil }
        return FamilyUpcomingSupply.parse(res.data)
    }

    static func identityMarks(
        brand: String?,
        family: String? = nil,
        year: Int? = nil,
        eraId: String? = nil
    ) async -> [VehicleIdentityMark] {
        await VehicleIdentityMark.resolve(brand: brand, family: family, year: year, eraId: eraId)
    }

    static func shareMovers(horizon: MoverHorizon) async throws -> ShareMoversRead? {
        let res = try await SupabaseService.client
            .rpc("treemap_family_share_movers", params: ShareMoverParams(p_limit: 5, p_min_sales: horizon.gateMinSales, p_horizon: horizon.rawValue))
            .execute()
        return ShareMoversRead.parse(res.data)
    }
}

// MARK: - LedgerMapView

/// The current browse cohort. Presentation changes never change this path.
struct LedgerBrowsePath: Equatable {
    enum Level: Equatable { case brands, families, models, years, vehicles }
    var make: String?
    var familyKey: String?
    var familyName: String?
    var model: String?
    var facetLabel: String?
    var year: Int?
    var era: String?

    var level: Level {
        if make == nil { return .brands }
        if familyKey == nil && model == nil { return .families }
        if model == nil && year == nil { return .models }
        if year == nil { return .years }
        return .vehicles
    }

    var prompt: String {
        switch level {
        case .brands: return "Choose a make to explore its confirmed sales."
        case .families: return "Choose a family to explore its confirmed sales."
        case .models: return "Choose a model to explore its years and sales."
        case .years: return "Choose a year to open its confirmed sales."
        case .vehicles: return "Confirmed sale records for this selection."
        }
    }

    var scopeLabel: String {
        switch level {
        case .brands: return "Market"
        case .families: return "Make"
        case .models: return "Family"
        case .years: return "Model"
        case .vehicles: return "Year"
        }
    }

    func opening(_ node: LedgerNode) -> Self {
        var next = self
        switch level {
        case .brands: next.make = node.name; next.facetLabel = nil
        case .families:
            next.facetLabel = nil
            if let key = node.familyKey { next.familyKey = key; next.familyName = node.name }
            else { next.model = node.name }
        case .models: next.facetLabel = node.name; next.model = node.facetRepresentativeModel ?? node.name
        case .years: next.year = Int(node.name)
        case .vehicles: break
        }
        return next
    }

    func steppingBack() -> Self {
        var next = self
        if year != nil { next.year = nil }
        else if model != nil { next.model = nil; next.facetLabel = nil }
        else if familyKey != nil { next.familyKey = nil; next.familyName = nil; next.era = nil }
        else { next = Self() }
        return next
    }
}

enum LedgerBrowsePresentation: String, CaseIterable {
    case map = "Map", list = "List", chart = "Chart"
    func afterDrill() -> Self { self == .chart ? .map : self }
}

struct LedgerMapView: View {
    @GestureState private var backSwipeTranslation: CGFloat = 0
    var onSelectVehicle: ((UUID) -> Void)? = nil

    typealias Level = LedgerBrowsePath.Level

    @State private var selectedMake: String?
    @State private var selectedFamilyKey: String?
    @State private var selectedFamilyName: String?
    @State private var selectedModel: String?
    @State private var selectedFacetLabel: String?
    @State private var selectedYear: Int?
    @State private var selectedEra: String?

    @State private var groupBrandPickups: Bool = true
    @State private var facetAxis: FamilyFacetAxis = .raw

    @State private var basis: LedgerMapScale.MapBasis = .ledger
    @State private var brandViewMode: LedgerMapScale.BrandViewMode = .families
    @State private var presentation: LedgerBrowsePresentation = .map
    @State private var comparisonEnabled = false

    @State private var nodes: [LedgerNode] = []
    @State private var brandNodesCache: [LedgerNode] = []
    @State private var familyNodesCache: [LedgerNode] = []
    @State private var modelNodesCache: [LedgerNode] = []
    @State private var yearNodesCache: [LedgerNode] = []
    @State private var brandFamilyRows: [BrandFamilyMapRow] = []
    /// A make's family cells from the root map, shown while its own families load, so each family glides
    /// from its place in the make's group into the frame instead of the frame opening empty.
    @State private var seedChildren: [TreemapDatum] = []
    /// The rolled-out market (ZoomTreemap.swift): where the canvas is, the path it is at, and a fly-to request.
    @State private var zoomMemory = ZoomMemory()
    @State private var zoomPath: [TreemapDatum] = []
    @State private var zoomTarget: String?
    /// The path a cell on the canvas opened; back from it returns to the canvas where you were, not the stepped make.
    @State private var canvasOpenedKey: String?
    /// The screen's width, for the bar's path limit.
    @State private var barWidth: CGFloat = 390
    /// 1 = the market fits on one screen; 1.6 = it rolls out taller and scrolls at rest. Skylar is choosing (12-03).
    @AppStorage("ledger.treemap.roll") private var treemapRoll: Double = 1
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    @State private var vehicles: [LedgerVehicle] = []
    @State private var receipt: LedgerRefreshReceipt?
    @State private var familySalesData: FamilySalesData?
    /// The chart's reader is still running after the map has drawn (see load(), .models).
    @State private var familyExtrasPending = false
    @State private var familyIndex: FamilyIndex?
    @State private var familyUpcomingSupply: FamilyUpcomingSupply?
    @State private var identityMarks: [VehicleIdentityMark] = []
    @State private var inspectedIdentityMark: VehicleIdentityMark?

    @State private var moverHorizon: MoverHorizon = .y1
    @State private var baselineHorizon: BaselineHorizon = .prior
    @State private var movers: ShareMoversRead?
    @State private var baselineMovers: ShareMoversRead?
    @State private var moversLoading = false
    @State private var moversFailed = false
    @State private var moverRetry = 0
    @State private var showRelativityInfo = false

    @State private var loading = true
    @State private var failed = false

    @State private var inspectedNode: LedgerNode?

    private var browsePath: LedgerBrowsePath {
        LedgerBrowsePath(make: selectedMake, familyKey: selectedFamilyKey, familyName: selectedFamilyName,
                         model: selectedModel, facetLabel: selectedFacetLabel, year: selectedYear, era: selectedEra)
    }
    private var level: Level { browsePath.level }
    private var mapComparisonEnabled: Bool { comparisonEnabled && moverHorizon == .y1 && baselineHorizon == .prior }
    private var mapBasis: LedgerMapScale.MapBasis { mapComparisonEnabled ? basis : .ledger }

    private var pathKey: String {
        [selectedMake ?? "", selectedFamilyKey ?? "", selectedModel ?? "", selectedYear.map(String.init) ?? ""].joined(separator: "/")
    }

    private var identityMarksTaskKey: String {
        [selectedMake ?? "", selectedFamilyName ?? selectedFamilyKey ?? "", selectedModel ?? "", selectedYear.map(String.init) ?? "", selectedEra ?? ""].joined(separator: "|")
    }

    private var moverTaskKey: String {
        "\(comparisonEnabled)|\(moverHorizon.rawValue)|\(baselineHorizon.rawValue)|\(moverRetry)"
    }

    private var activeMovers: ShareMoversRead? {
        guard let m = movers else { return nil }
        if baselineHorizon == .prior || baselineHorizon.moverHorizon == moverHorizon {
            return m
        }
        guard let bm = baselineMovers else { return m }
        return ShareMoversRead.combine(target: m, baseline: bm, targetHorizon: moverHorizon)
    }

    private var isCustomHorizonOverlay: Bool {
        moverHorizon != .y1 || baselineHorizon != .prior
    }

    /// Overlays active `moverHorizon` / `baselineHorizon` counts onto a node (`applyMoverHorizon` in `HomePage.tsx`).
    private func applyHorizonOverlay(_ node: LedgerNode) -> LedgerNode {
        guard comparisonEnabled, isCustomHorizonOverlay, let am = activeMovers else { return node }
        var copy = node
        if level == .brands {
            if let tuple = am.brandMoves[node.name] {
                copy.sold_12m = tuple.sold12m
                copy.sold_prior_12m = tuple.soldPrior12m
                copy.usd_12m = tuple.usd12m
                copy.usd_prior_12m = tuple.usdPrior12m
            }
        } else if level == .families, let make = selectedMake, let fk = node.familyKey {
            if let tuple = am.familyMoves["\(make)::\(fk)"] ?? am.familyMoves["\(make)|\(fk)"] {
                copy.sold_12m = tuple.sold12m
                copy.sold_prior_12m = tuple.soldPrior12m
                copy.usd_12m = tuple.usd12m
                copy.usd_prior_12m = tuple.usdPrior12m
            }
        }
        return copy
    }

    private var baseline: LedgerMapScale.Baseline? {
        if isCustomHorizonOverlay, let am = activeMovers, am.marketSold > 0, am.marketPrior > 0 {
            return LedgerMapScale.Baseline(
                sold: am.marketSold,
                prior: am.marketPrior,
                move: am.marketMove
            )
        }
        return LedgerMapScale.batBaseline(brandNodesCache.isEmpty ? nodes : brandNodesCache)
    }

    @State private var showDetails = false

    var body: some View {
        // One bar: the path and its measure sit in the navigation bar's title slot, the view and refine controls
        // beside search, so the map starts right under the bar and runs to the bottom edge.
        mainContent
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 6)
            .padding(.top, 2)
            .toolbar { ledgerToolbar }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
        .offset(x: min(backSwipeTranslation, 100) * 0.3)
        .animation(.easeOut(duration: 0.15), value: backSwipeTranslation == 0)
        // Back by a swipe from the leading edge. A drag, not an overlay strip: a strip took the taps meant for the
        // leftmost cells (356 and 550 in Porsche did nothing), so only a drag that starts in the first 24 pt counts.
        .simultaneousGesture(DragGesture(minimumDistance: 14)
            .updating($backSwipeTranslation) { value, state, _ in
                guard selectedMake != nil || presentation == .chart, value.startLocation.x < 24 else { return }
                if value.translation.width > 0 && abs(value.translation.height) < value.translation.width * 0.6 {
                    state = value.translation.width
                }
            }
            .onEnded { value in
                guard selectedMake != nil || presentation == .chart, value.startLocation.x < 24 else { return }
                let width = value.translation.width
                guard width > 24, abs(value.translation.height) < width * 0.6,
                      width > 72 || value.predictedEndTranslation.width > 150 else { return }
                goBack()
            })
        .task(id: pathKey) { await load() }
        .task(id: pathKey) {
            let requestedPath = pathKey
            guard level == .brands, brandFamilyRows.isEmpty else { return }
            let rows = await LedgerMap.brandFamilyMap()
            guard requestedPath == pathKey, !Task.isCancelled else { return }
            if let rows { withAnimation(ExploreGlassMotion.curve) { brandFamilyRows = rows } }
        }
        .onChange(of: pathKey) { _, _ in
            presentation = presentation.afterDrill()
            nodes = []; vehicles = []; loading = true
        }
        .task(id: identityMarksTaskKey) {
            let requestedIdentity = identityMarksTaskKey
            guard let make = selectedMake, (selectedFamilyKey != nil || selectedModel != nil) else {
                identityMarks = []
                return
            }
            let marks = await LedgerMap.identityMarks(
                brand: make,
                family: selectedFamilyName ?? selectedFamilyKey ?? selectedModel,
                year: selectedYear,
                eraId: selectedEra
            )
            guard requestedIdentity == identityMarksTaskKey, !Task.isCancelled else { return }
            identityMarks = marks
        }
        .task {
            if receipt == nil {
                receipt = await LedgerMap.refreshReceipt()
            }
        }
        .task(id: moverTaskKey) {
            let requestedTask = moverTaskKey
            guard comparisonEnabled else { moversLoading = false; return }
            moversLoading = true
            moversFailed = false
            movers = nil
            baselineMovers = nil
            defer { if requestedTask == moverTaskKey && !Task.isCancelled { moversLoading = false } }
            let horizon = moverHorizon
            let baseH = baselineHorizon.moverHorizon
            do {
                async let targetTask = LedgerMap.shareMovers(horizon: horizon)
                async let baseTask: ShareMoversRead? = (baseH != nil && baseH != horizon)
                    ? LedgerMap.shareMovers(horizon: baseH!)
                    : nil
                let (tRes, bRes) = try await (targetTask, baseTask)
                guard requestedTask == moverTaskKey, !Task.isCancelled else { return }
                movers = tRes
                baselineMovers = bRes
            } catch {
                guard requestedTask == moverTaskKey, !Task.isCancelled else { return }
                moversFailed = true
            }
        }
        .sheet(item: $inspectedNode) { node in
            nodeSheet(node)
        }
        .sheet(item: $inspectedIdentityMark) { mark in
            IdentityMarkSheet(mark: mark)
        }
        .sheet(isPresented: $showDetails) {
            detailsSheet
        }
        #if DEBUG
        // Screenshot loop, DEBUG only: NUKE_DEBUG_LEDGER_MAKE=Chevrolet opens that make; add
        // NUKE_DEBUG_LEDGER_FAMILY=<family_key> (+ _FAMILY_NAME), NUKE_DEBUG_LEDGER_MODEL=<model> and
        // NUKE_DEBUG_LEDGER_YEAR=<yyyy> to open deeper; NUKE_DEBUG_LEDGER_DETAILS=1 opens the details sheet.
        .onAppear {
            let env = ProcessInfo.processInfo.environment
            guard let make = env["NUKE_DEBUG_LEDGER_MAKE"], !make.isEmpty, selectedMake == nil else {
                if env["NUKE_DEBUG_LEDGER_DETAILS"] == "1" { showDetails = true }
                return
            }
            applyBrowsePath(LedgerBrowsePath(make: make, familyKey: env["NUKE_DEBUG_LEDGER_FAMILY"],
                                             familyName: env["NUKE_DEBUG_LEDGER_FAMILY_NAME"] ?? env["NUKE_DEBUG_LEDGER_FAMILY"],
                                             model: env["NUKE_DEBUG_LEDGER_MODEL"], facetLabel: env["NUKE_DEBUG_LEDGER_MODEL"],
                                             year: env["NUKE_DEBUG_LEDGER_YEAR"].flatMap(Int.init)))
            if env["NUKE_DEBUG_LEDGER_DETAILS"] == "1" { showDetails = true }
        }
        #endif
    }

    /// The canvas: the glass map, or the list, chart or sale records of the same cohort.
    @ViewBuilder private var mainContent: some View {
        if presentation == .chart {
            ScrollView {
                if loading || familyExtrasPending {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 130)
                } else if let sales = familySalesData, !sales.sales.isEmpty {
                    familyChartAndIndexCard
                } else {
                    Text("The five-year family sales chart could not be read for this selection.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        } else if level == .vehicles {
            ScrollView {
                if loading {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                } else if failed {
                    NukeLoadFailed { Task { await load() } }.frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    vehicleList
                }
            }
        } else if failed {
            NukeLoadFailed { Task { await load() } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if presentation == .list && !loading && !filteredNodes.isEmpty {
            ScrollView { nodeList }
        } else if !loading && level != .brands && filteredNodes.isEmpty {
            Text("Nothing recorded under this selection.")
                .font(.footnote).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let listed = level == .brands ? rootGroups : treemapChildren
            let children = listed.isEmpty && loading && level == .families ? seedChildren : listed
            if usesZoomCanvas {
                ZoomTreemapView(groups: listed, memory: zoomMemory, roll: CGFloat(treemapRoll), target: $zoomTarget,
                                onPath: { zoomPath = $0 }, onOpen: { d, p in
                                    let before = pathKey
                                    openDatum(d, p)
                                    if pathKey != before { canvasOpenedKey = pathKey }
                                })
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("ledger.treemap")
            } else {
            GlassTreemapView(nodes: children, scope: scopeDatum, root: level == .brands,
                             loading: loading, market: level == .brands ? nil : marketDatum, onOpen: openDatum, onZoomOut: { withAnimation(ExploreGlassMotion.curve) { goBack() } })
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("ledger.treemap")
                .overlay {
                    if loading && children.isEmpty && level == .brands { ProgressView() }
                }
            }
        }
    }

    /// The market's root draws as one canvas you pinch and roll once the make × family map is in; below the root
    /// (a family's models, years) the stepped map stays until those readers are folded into the canvas too.
    private var usesZoomCanvas: Bool {
        level == .brands && presentation == .map && brandViewMode == .families && !brandFamilyRows.isEmpty
            && (!mapComparisonEnabled || basis == .ledger)
    }

    // MARK: - Header & Controls

    /// One glass row: back, where you are (each crumb jumps there), the view and the details sheet,
    /// then the measure line with its denominator and clock.
    @ToolbarContentBuilder private var ledgerToolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            let compact = verticalSizeClass == .compact
            let layout = compact ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                HStack(spacing: 0) {
                    if selectedMake != nil || presentation == .chart || (usesZoomCanvas && !zoomPath.isEmpty) {
                        Button { goBack() } label: {
                            Image(systemName: "chevron.left").font(.subheadline.weight(.semibold))
                                .frame(width: 26, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Back")
                        .accessibilityHint("Returns one step in the current market selection")
                        .accessibilityIdentifier("ledger.back")
                    }
                    breadcrumbsBar
                }
                // The longest form that fits on one line at full size; the whole line is always the spoken label.
                let forms = headerMeasureForms
                ViewThatFits(in: .horizontal) {
                    ForEach(forms, id: \.self) { Text($0).fixedSize() }
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(forms[0])
                .accessibilityIdentifier("ledger.measure")
            }
            // Never wider than the room between the bar's side items: a long path ("Market › Mercedes-Benz") slid
            // under the section menu, and taps on its back chevron went there. The path folds or truncates instead.
            .frame(maxWidth: max(140, barWidth - 242))
        }
        .sharedBackgroundVisibility(.hidden)
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Picker("Show as", selection: $presentation) {
                    Label("Map", systemImage: "square.grid.2x2").tag(LedgerBrowsePresentation.map)
                    Label("List", systemImage: "list.bullet").tag(LedgerBrowsePresentation.list)
                    if selectedFamilyKey != nil, selectedFamilyKey != "other" {
                        Label("Chart", systemImage: "chart.dots.scatter").tag(LedgerBrowsePresentation.chart)
                    }
                }
                if usesZoomCanvas {
                    Picker("Map size", selection: $treemapRoll) {
                        Label("Fit the screen", systemImage: "rectangle.compress.vertical").tag(1.0)
                        Label("Roll out taller", systemImage: "rectangle.expand.vertical").tag(1.6)
                    }
                }
                Divider()
                Button { showDetails = true } label: {
                    Label("Refine, compare and sources", systemImage: "slider.horizontal.3")
                }
            } label: {
                Image(systemName: presentation == .list ? "list.bullet" : presentation == .chart ? "chart.dots.scatter" : "square.grid.2x2")
            }
            .accessibilityLabel("Show as \(presentation.rawValue), refine and sources")
            .accessibilityIdentifier("ledger.view")
        }
    }

    /// Refine, compare, movers, venue mix and the legend: everything that is not the map.
    private var detailsSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let make = selectedMake {
                        let artwork = VehicleIdentityArtwork.catalogue(year: selectedYear, make: make, model: selectedModel)
                        VStack(alignment: .leading, spacing: 6) {
                            if let year = selectedYear { Text(String(year)).font(.subheadline).monospacedDigit() }
                            MakeIdentityView(make: make, year: selectedYear, height: 26, maxWidth: 210,
                                             artwork: artwork.make, allowsBundledFallback: artwork.allowsBundledMake)
                            if let model = selectedModel {
                                VehicleModelIdentityView(model: model, artwork: artwork.model, height: 28).font(.title2)
                            } else if let family = selectedFamilyName {
                                Text(family).font(.title2.weight(.semibold))
                            }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(headerTitle)
                        .accessibilityAddTraits(.isHeader)
                    }
                    Text(level == .families && !loading && familyNodesCache.isEmpty && !nodes.isEmpty
                         ? "Family grouping is unavailable. Choose a recorded model to explore its sales."
                         : browsePath.prompt)
                        .font(.footnote).foregroundStyle(.secondary)
                    if level == .brands || level == .families { legendFooter }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Refine selection").font(.headline)
                        if level == .brands {
                            segmentedPill(options: LedgerMapScale.BrandViewMode.allCases, selection: $brandViewMode, label: \.label)
                        }
                        quickSwitchPills
                    }
                    .disabled(loading)
                    if level == .brands || level == .families {
                        VStack(alignment: .leading, spacing: 8) {
                            Toggle("Compare sales activity", isOn: $comparisonEnabled).font(.headline)
                            if comparisonEnabled {
                                Text("Shows how the number of sales changed against the 12 months before, not whether prices went up. Based on the sales we track, not every sale.")
                                    .font(.footnote).foregroundStyle(.secondary)
                                Text(comparisonScopeText).font(.caption).foregroundStyle(.secondary)
                                segmentedPill(options: LedgerMapScale.MapBasis.allCases, selection: $basis, label: \.label)
                                    .disabled(!mapComparisonEnabled)
                                if !mapComparisonEnabled {
                                    Text("Custom date ranges are shown in the list below. The map keeps showing all sales.")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                if mapComparisonEnabled, level == .brands { mapCalloutsBar }
                                relativityMoversCard
                            }
                        }
                    }
                    if level == .brands, let houses = receipt?.populations?.by_house, !houses.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Sales by house").font(.headline)
                            venueMixBar(houses)
                        }
                    }
                }
                .padding(20)
            }
            .navigationTitle("Confirmed sales")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { showDetails = false } }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $showRelativityInfo) { relativityInfoSheet }
    }

    private var headerTitle: String {
        if let make = selectedMake, let model = selectedModel ?? selectedFamilyName, let year = selectedYear {
            return "\(year) \(make) \(model)"
        }
        if let make = selectedMake, let model = selectedModel {
            return "\(make) \(model)"
        }
        if let make = selectedMake, let fam = selectedFamilyName {
            return "\(make) \(fam)"
        }
        if let make = selectedMake {
            return make
        }
        return "Confirmed sales"
    }

    /// headerMeasureLine, then shorter: "sold" for "confirmed sales", no "updated", then no denominator or listing.
    private var headerMeasureForms: [String] {
        let full = headerMeasureLine
        let short = full.replacingOccurrences(of: " confirmed sales of ", with: " sold of ")
            .replacingOccurrences(of: " public records", with: "")
            .replacingOccurrences(of: " loaded confirmed sales", with: " sold")
            .replacingOccurrences(of: " confirmed sales", with: " sold")
            .replacingOccurrences(of: " · updated ", with: " · ")
        let least = short.components(separatedBy: " · ")
            .filter { !$0.hasSuffix(" listed") && !$0.hasPrefix("reader limit") }
            .map { p in p.range(of: " sold of ").map { String(p[..<$0.lowerBound]) + " sold" } ?? p }
            .joined(separator: " · ")
        var seen = Set<String>()
        return [full, short, least].filter { seen.insert($0).inserted }
    }

    private var headerMeasureLine: String {
        if loading { return "Reading confirmed sales…" }
        if failed { return "Confirmed sales could not be read" }
        let clock = receipt?.refreshClock() ?? ""
        if level == .vehicles {
            let cap = selectedModel != nil && vehicles.count >= 200 ? " · reader limit 200" : ""
            return "\(vehicles.count.formatted()) loaded confirmed sales\(cap)\(clock)"
        }
        let total = filteredNodes.reduce(0) { $0 + $1.count }
        guard total > 0 else { return loading ? "reading…" : "0 confirmed sales" }
        let usdTotal = filteredNodes.reduce(0.0) { $0 + ($1.usd ?? $1.value ?? 0) }
        let moneyPrefix = usdTotal > 0 ? "\(LedgerMap.money(usdTotal)) · " : ""
        if level == .brands, let pub = receipt?.populations?.public_records, pub > 0, receipt?.isConfirmedSaleMeasure == true {
            let mapped = receipt?.populations?.mapped_sales ?? total
            return "\(moneyPrefix)\(mapped.formatted()) confirmed sales of \(pub.formatted()) public records\(clock)"
        }
        if level != .brands {
            let s = scopeDatum
            let n = s.count ?? total
            return "\(LedgerMap.money(s.value)) · \(n.formatted()) confirmed sales · \(filteredNodes.count.formatted()) \(level == .years ? "years" : level == .models ? "models" : "families") listed\(clock)"
        }
        return "\(moneyPrefix)\(total.formatted()) confirmed sales\(clock)"
    }

    private func segmentedPill<T: Hashable>(options: [T], selection: Binding<T>, label: KeyPath<T, String>) -> some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { opt in
                let active = selection.wrappedValue == opt
                Button {
                    selection.wrappedValue = opt
                } label: {
                    Text(opt[keyPath: label])
                        .font(.system(.caption2, design: .monospaced).weight(active ? .semibold : .regular))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(active ? Color.primary.opacity(0.14) : Color.clear, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Color(.secondarySystemBackground), in: Capsule())
    }

    // MARK: - Breadcrumbs & Quick-Switch Pills

    private var hasMultipleBrandPickups: Bool {
        familyNodesCache.filter { VehicleFacetClassifier.isPickupFamilyLabel($0.name) }.count > 1
    }

    private var displayedFamilyNodes: [LedgerNode] {
        VehicleFacetClassifier.consolidateBrandPickupFamilies(
            make: selectedMake,
            families: familyNodesCache,
            groupPickups: groupBrandPickups
        )
    }

    private var facetedModelNodes: [LedgerNode] {
        VehicleFacetClassifier.buildFacetNodes(
            axis: facetAxis,
            make: selectedMake,
            familyLabel: selectedFamilyName,
            baseModels: modelNodesCache,
            salesData: familySalesData?.sales,
            eraId: selectedEra
        )
    }

    private struct Crumb { let label: String; let active: Bool; let action: () -> Void }

    private var crumbs: [Crumb] {
        let zoomed = selectedMake == nil && usesZoomCanvas ? zoomPath : []
        var out = [Crumb(label: "Market", active: selectedMake == nil && zoomed.isEmpty) {
            if selectedMake == nil && usesZoomCanvas { zoomTarget = "" }
            applyBrowsePath(LedgerBrowsePath()); facetAxis = .raw
        }]
        for (i, d) in zoomed.enumerated() {
            out.append(Crumb(label: d.label, active: i == zoomed.count - 1) { zoomTarget = d.id })
        }
        if let make = selectedMake {
            out.append(Crumb(label: make, active: selectedFamilyKey == nil && selectedModel == nil && selectedYear == nil) {
                applyBrowsePath(LedgerBrowsePath(make: make)); facetAxis = .raw
            })
        }
        if let fam = selectedFamilyName {
            out.append(Crumb(label: fam, active: selectedModel == nil && selectedYear == nil) {
                selectedModel = nil; selectedFacetLabel = nil; selectedYear = nil
            })
        }
        if let model = selectedFacetLabel ?? selectedModel, model.lowercased() != (selectedFamilyName ?? "").lowercased() {
            out.append(Crumb(label: model, active: selectedYear == nil) { selectedYear = nil })
        }
        if let year = selectedYear {
            out.append(Crumb(label: String(year), active: true) {})
        }
        return out
    }

    /// Where you are, in one glass capsule that hugs its text. When the whole path does not fit, the
    /// earlier steps fold into a menu at its start; every step stays one tap away.
    private var breadcrumbsBar: some View {
        let all = crumbs
        return ViewThatFits(in: .horizontal) {
            crumbRow(all, folded: [])
            crumbRow(Array(all.suffix(2)), folded: Array(all.dropLast(2)))
            crumbRow(Array(all.suffix(1)), folded: Array(all.dropLast(1)))
            // Last resort: the place you are in truncates, so the row never runs outside the bar's title slot (a
            // chevron drawn outside the slot takes no taps).
            crumbRow(Array(all.suffix(1)), folded: Array(all.dropLast(1)), truncating: true)
        }
    }

    private func crumbRow(_ shown: [Crumb], folded: [Crumb], truncating: Bool = false) -> some View {
        HStack(spacing: 2) {
            if !folded.isEmpty {
                Menu {
                    ForEach(Array(folded.enumerated()), id: \.offset) { _, c in
                        Button(c.label) { withAnimation(ExploreGlassMotion.curve) { c.action() } }
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary).frame(width: 28, height: 30)
                }
                .accessibilityLabel("Earlier steps")
                crumbSeparator
            }
            ForEach(Array(shown.enumerated()), id: \.offset) { i, c in
                if i > 0 { crumbSeparator }
                crumb(c.label, active: c.active, action: c.action)
            }
        }
        .padding(.horizontal, 8)
        .fixedSize(horizontal: !truncating, vertical: true)
    }

    private var crumbSeparator: some View {
        Image(systemName: "chevron.compact.right").font(.caption2).foregroundStyle(.tertiary)
    }

    private func crumb(_ label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(ExploreGlassMotion.curve) { action() }
        } label: {
            Text(label)
                .font(.subheadline.weight(active ? .semibold : .regular))
                .foregroundStyle(active ? .primary : .secondary)
                .lineLimit(1)
                .padding(.vertical, 6)
                .padding(.horizontal, 5)
        }
        .buttonStyle(.plain)
        .disabled(active)
    }

    @ViewBuilder
    private var quickSwitchPills: some View {
        VStack(alignment: .leading, spacing: 6) {
            // 1. Families pill bar when inside a brand
            if selectedMake != nil, familyNodesCache.count > 1 {
                pillRow(title: "FAMILIES") {
                    if hasMultipleBrandPickups {
                        pillButton(groupBrandPickups ? "TRUCKS UNIFIED" : "SPLIT TRUCKS", active: groupBrandPickups) {
                            groupBrandPickups.toggle()
                        }
                    }
                    pillButton("All \(selectedMake ?? "")", active: selectedFamilyKey == nil && selectedModel == nil) {
                        selectedFamilyKey = nil
                        selectedFamilyName = nil
                        selectedModel = nil
                        selectedFacetLabel = nil
                        selectedYear = nil
                        selectedEra = nil
                        facetAxis = .raw
                    }
                    ForEach(displayedFamilyNodes.prefix(20)) { f in
                        let fk = f.familyKey ?? f.name
                        let active = selectedFamilyKey == fk
                        pillButton("\(f.name) (\(f.count.formatted()))", active: active) {
                            selectedFamilyKey = fk
                            selectedFamilyName = f.name
                            selectedModel = nil
                            selectedFacetLabel = nil
                            selectedYear = nil
                            selectedEra = nil
                            facetAxis = .raw
                        }
                    }
                }
            }

            // 2. Vetted factory era emblems & fender badges (`public.resolve_vehicle_identity_marks`)
            if selectedMake != nil, (selectedFamilyKey != nil || selectedModel != nil), !identityMarks.isEmpty {
                pillRow(title: "ERA MARKS") {
                    ForEach(identityMarks.prefix(6)) { mark in
                        let target = mark.targetModel
                        let isActive = target != nil && selectedModel?.lowercased().contains(target!.lowercased()) == true
                        pillButton("\(mark.displayLabel) \(mark.eraShortLabel)", active: isActive) {
                            if let target {
                                if isActive {
                                    selectedModel = nil
                                    selectedFacetLabel = nil
                                } else {
                                    selectedModel = target
                                    selectedFacetLabel = target
                                    selectedYear = nil
                                }
                            } else {
                                inspectedIdentityMark = mark
                            }
                        }
                    }
                }
            }

            // 3. 4-way facet axis selector (`SUB-MODELS` | `SERIES` | `TRIM` | `BODY STYLE`) + sub-model pills
            if selectedMake != nil, selectedFamilyKey != nil, modelNodesCache.count > 1 {
                let pool = facetedModelNodes
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        HStack(spacing: 2) {
                            ForEach(FamilyFacetAxis.allCases) { axis in
                                let activeAxis = facetAxis == axis
                                Button {
                                    facetAxis = axis
                                    selectedModel = nil
                                    selectedFacetLabel = nil
                                } label: {
                                    Text(axis.label)
                                        .font(.system(.caption2, design: .monospaced, weight: .bold))
                                        .foregroundStyle(activeAxis ? Color(.systemBackground) : .secondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 3)
                                        .background(activeAxis ? Color.primary : Color.clear, in: RoundedRectangle(cornerRadius: 4))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(2)
                        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 6))

                        pillButton("All \(selectedFamilyName ?? "Family")", active: selectedModel == nil) {
                            selectedModel = nil
                            selectedFacetLabel = nil
                            selectedYear = nil
                        }
                        ForEach(pool.prefix(20)) { m in
                            let targetModel = m.facetRepresentativeModel ?? m.name
                            let active = selectedFacetLabel == m.name || selectedModel == m.name || selectedModel == targetModel
                            pillButton("\(m.name) (\(m.count.formatted()))", active: active) {
                                if active && selectedYear == nil {
                                    selectedModel = nil
                                    selectedFacetLabel = nil
                                } else {
                                    selectedFacetLabel = m.name
                                    selectedModel = targetModel
                                    selectedYear = nil
                                }
                            }
                        }
                    }
                }
            }

            // 3. Generation / Era cohort pills when inside a family or model
            let eras = availableEras
            if selectedMake != nil, (selectedFamilyName != nil || selectedModel != nil), !eras.isEmpty {
                pillRow(title: "ERAS") {
                    pillButton("All Eras", active: selectedEra == nil && selectedYear == nil) {
                        selectedEra = nil
                        selectedYear = nil
                    }
                    ForEach(eras) { cohort in
                        let active = selectedEra == cohort.id
                        let text = cohort.count > 0 ? "\(cohort.shortLabel) (\(cohort.count))" : cohort.shortLabel
                        pillButton(text, active: active) {
                            selectedEra = active ? nil : cohort.id
                            selectedYear = nil
                        }
                    }
                }
            }

            // 4. Model years pill bar when inside a family or model
            let yrs = availableYearNodes
            if selectedMake != nil, (selectedFamilyKey != nil || selectedModel != nil), !yrs.isEmpty {
                pillRow(title: "YEARS") {
                    pillButton("All Years", active: selectedYear == nil) {
                        selectedYear = nil
                    }
                    ForEach(yrs, id: \.year) { item in
                        let active = selectedYear == item.year
                        pillButton("\(item.year) (\(item.count))", active: active) {
                            selectedYear = active ? nil : item.year
                        }
                    }
                }
            }
        }
    }

    private var availableEras: [FamilyEraCohort] {
        let yrs = availableYearNodesWithoutEra.map(\.year)
        return FamilyEraCohort.cohorts(
            brand: selectedMake,
            familyName: selectedFamilyName ?? selectedModel,
            years: yrs
        )
    }

    private var availableYearNodesWithoutEra: [(year: Int, count: Int)] {
        if !yearNodesCache.isEmpty {
            return yearNodesCache.compactMap { n in
                guard let y = Int(n.name), y >= 1886, y <= 2100 else { return nil }
                return (y, n.count)
            }.sorted(by: { $0.year > $1.year })
        }
        if let sales = familySalesData?.sales, !sales.isEmpty {
            var counts: [Int: Int] = [:]
            for s in sales {
                if let y = s.year, y >= 1886, y <= 2100 {
                    counts[y, default: 0] += 1
                }
            }
            return counts.map { ($0.key, $0.value) }.sorted(by: { $0.year > $1.year })
        }
        return []
    }

    private var availableYearNodes: [(year: Int, count: Int)] {
        availableYearNodesWithoutEra.filter { FamilyEraCohort.matches(year: $0.year, eraId: selectedEra) }
    }

    private func pillRow<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(.caption2, design: .monospaced, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.trailing, 2)
                content()
            }
        }
    }

    private func pillButton(_ text: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.system(.caption2, design: .monospaced).weight(active ? .semibold : .regular))
                .foregroundStyle(active ? Color(.systemBackground) : .primary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(active ? Color.primary : Color(.secondarySystemBackground), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Callouts Bar

    @ViewBuilder
    private var mapCalloutsBar: some View {
        let items = LedgerMapScale.callouts(filteredNodes, base: baseline)
        if !items.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Text(LedgerMapScale.calloutFloorText)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.tertiary)
                    ForEach(items) { c in
                        Button {
                            selectedMake = c.name
                        } label: {
                            HStack(spacing: 6) {
                                Text(c.kind.label.uppercased())
                                    .font(.system(.caption2, design: .monospaced, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                Text(c.name)
                                    .font(.system(.caption2, design: .monospaced).weight(.semibold))
                                Text(LedgerMapScale.pct(c.rel))
                                    .font(.system(.caption2, design: .monospaced).weight(.bold))
                                    .foregroundStyle(c.rel >= 0 ? .green : .red)
                                Text("\(c.prior.formatted())→\(c.sold.formatted())")
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Family Sales Chart & Like-for-Like Index

    @ViewBuilder
    private var familyChartAndIndexCard: some View {
        if let salesData = familySalesData, !salesData.sales.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                if let ix = familyIndex {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text("SAME CAR, SAME MILES")
                                .font(.system(.caption2, design: .monospaced, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(ix.answerText)
                                .font(.system(.footnote, design: .monospaced).weight(.bold))
                                .foregroundStyle(ix.verdict == "up" ? .green : ix.verdict == "down" ? .red : .primary)
                        }
                        Text(ix.evidenceText)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                        let readableSegs = ix.segments.filter { $0.verdict != "too few to tell" && $0.change != nil }
                        if readableSegs.count >= 2 {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(ix.segments) { seg in
                                        let val = (seg.verdict == "too few to tell" || seg.change == nil)
                                            ? "too few"
                                            : (seg.verdict == "flat" ? "flat" : LedgerMapScale.pct(seg.change ?? 0))
                                        Text("\(seg.label) \(val)")
                                            .font(.system(.caption2, design: .monospaced))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3)
                                            .background(Color(.tertiarySystemFill), in: Capsule())
                                    }
                                }
                            }
                        }
                    }
                }

                let activeFilterModel = facetAxis != .raw ? (selectedFacetLabel ?? selectedModel) : selectedModel
                let scopedSales = salesData.sales.filter { s in
                    guard s.usd >= FamilySalesData.priceFloor else { return false }
                    if let m = activeFilterModel, !VehicleFacetClassifier.matchesSaleSubModel(
                        saleModel: s.model,
                        selectedModel: m,
                        brand: selectedMake,
                        family: selectedFamilyName,
                        year: s.year
                    ) {
                        return false
                    }
                    if let y = selectedYear, s.year != y { return false }
                    return FamilyEraCohort.matches(year: s.year, eraId: selectedEra)
                }

                HStack {
                    Text("\(scopedSales.count.formatted()) LOADED SALES (5Y, $500+)")
                        .font(.system(.caption2, design: .monospaced, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    HStack(spacing: 8) {
                        venueLegendDot("BaT", color: .primary)
                        venueLegendDot("Mecum", color: .orange)
                        venueLegendDot("B-J", color: .purple)
                        venueLegendDot("Houses", color: .blue)
                    }
                }

                if #available(iOS 16.0, *), !scopedSales.isEmpty {
                    Chart {
                        ForEach(scopedSales.prefix(600)) { s in
                            if let d = ProfileClock.date(s.sale_date.count <= 10 ? "\(s.sale_date)T00:00:00Z" : s.sale_date) {
                                PointMark(
                                    x: .value("Date", d),
                                    y: .value("Price", s.usd)
                                )
                                .symbolSize(18)
                                .foregroundStyle(venueColor(s.source).opacity(0.65))
                            }
                        }
                    }
                    .chartYScale(type: .log)
                    .frame(height: 130)
                    Text("Plot: \(min(scopedSales.count, 600).formatted()) of \(scopedSales.count.formatted()) matching loaded sales. Family reader loaded \(salesData.sales.count.formatted()) of \(salesData.n.formatted()) records\(salesData.truncated ? " · truncated" : ""). This five-year cohort differs from the all-time ledger.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                // Upcoming supply & live finish estimates (`FamilySalesChart.tsx` #1819)
                if let up = familyUpcomingSupply, up.counts.total > 0 {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text("UPCOMING \(up.counts.total.formatted())")
                                .font(.system(.caption2, design: .monospaced, weight: .bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 4))
                            if up.counts.batLive > 0 {
                                let mTag = (up.finishFresh && up.finishModel != nil) ? " · M\(up.finishModel!)" : ""
                                Text("\(up.counts.batLive) BaT live\(mTag)")
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            if up.counts.auctionCalendar > 0 {
                                Text("\(up.counts.auctionCalendar) calendar")
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            if up.counts.facebookMarketplace > 0 {
                                Text("\(up.counts.facebookMarketplace) FB")
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(up.liveLots.prefix(8)) { lot in
                                    let bidStr = lot.currentBid.map { "Bid \(LedgerMap.money($0))" } ?? "Live"
                                    let estStr = lot.finishEstimate.map { " → Est \(LedgerMap.money($0))" } ?? ""
                                    upcomingLotChip(
                                        badge: "LIVE",
                                        badgeColor: .green,
                                        title: lot.title,
                                        sub: "\(bidStr)\(estStr)",
                                        uuid: lot.vehicleUUID
                                    )
                                }
                                ForEach(up.calendarLots.prefix(6)) { lot in
                                    let est: String = {
                                        if let lo = lot.estimateLow, let hi = lot.estimateHigh {
                                            return "\(LedgerMap.money(lo))–\(LedgerMap.money(hi))"
                                        }
                                        return lot.runOn ?? "Scheduled"
                                    }()
                                    upcomingLotChip(
                                        badge: (lot.house ?? "CAL").uppercased(),
                                        badgeColor: .orange,
                                        title: lot.title,
                                        sub: est,
                                        uuid: lot.vehicleUUID
                                    )
                                }
                                ForEach(up.classifiedLots.prefix(6)) { lot in
                                    let pStr = lot.price.map { "Ask \(LedgerMap.money($0))" } ?? (lot.location ?? "Classified")
                                    upcomingLotChip(
                                        badge: "FB",
                                        badgeColor: .blue,
                                        title: lot.title,
                                        sub: pStr,
                                        uuid: lot.vehicleUUID
                                    )
                                }
                            }
                        }
                    }
                    .padding(.top, 2)
                }
            }
            .padding(12)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    @ViewBuilder
    private func upcomingLotChip(badge: String, badgeColor: Color, title: String, sub: String, uuid: UUID?) -> some View {
        let content = VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(badge)
                    .font(.system(.caption2, design: .monospaced, weight: .bold))
                    .foregroundStyle(badgeColor)
                Text(title)
                    .font(.system(.caption2, weight: .semibold))
                    .lineLimit(1)
            }
            Text(sub)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: 155, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 6))

        if let uuid {
            if let onSelectVehicle {
                Button { onSelectVehicle(uuid) } label: { content }.buttonStyle(.plain)
            } else {
                NavigationLink(value: VehicleHeaderRow(id: uuid, year: nil, make: selectedMake, model: selectedFamilyName, trim: nil, primary_image_url: nil, city: nil, state: nil)) {
                    content
                }
                .buttonStyle(.plain)
            }
        } else {
            content
        }
    }

    private func venueLegendDot(_ label: String, color: Color) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label).font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
        }
    }

    private func venueColor(_ source: String?) -> Color {
        switch source {
        case "Bring a Trailer": return .primary
        case "Mecum": return .orange
        case "Barrett-Jackson": return .purple
        case "RM Sotheby's", "Gooding & Co", "Bonhams", "Broad Arrow": return .blue
        case "Cars & Bids", "PCarMarket", "Collecting Cars", "SBX Cars": return .green
        default: return .gray
        }
    }

    // MARK: - Canvas

    private var filteredNodes: [LedgerNode] {
        let baseNodes: [LedgerNode] = {
            if level == .years, let era = selectedEra {
                return nodes.filter { n in
                    FamilyEraCohort.matches(year: Int(n.name), eraId: era)
                }
            }
            if level == .models, facetAxis != .raw {
                let faceted = facetedModelNodes
                if !faceted.isEmpty { return faceted }
            }
            return nodes
        }()
        if level == .brands {
            return baseNodes.map { applyHorizonOverlay($0) }
        }
        if level == .families {
            let overlaid = baseNodes.map { applyHorizonOverlay($0) }
            return VehicleFacetClassifier.consolidateBrandPickupFamilies(
                make: selectedMake,
                families: overlaid,
                groupPickups: groupBrandPickups
            )
        }
        return baseNodes
    }

    // MARK: - Map data: LedgerNode → TreemapDatum
    //
    // The map is sized by confirmed-sale dollars at every level (the 12-month measured dollars when the
    // comparison basis asks for them), never dollars at one level and counts at another. Ids carry the
    // level, so a cell and the frame it opens into share one id and the glass morphs between them.

    private func dollars(_ n: LedgerNode, brandOrFamily: Bool) -> Double {
        if mapBasis == .bat12 && brandOrFamily { return n.usd_12m ?? 0 }
        return n.usd ?? n.value ?? 0
    }

    private func nodeID(_ n: LedgerNode, at lvl: Level) -> String {
        let make = selectedMake ?? ""
        switch lvl {
        case .brands: return "b:\(n.name)"
        case .families: return n.familyKey.map { "f:\(make)|\($0)" } ?? "m:\(make)|-|\(n.name)"
        case .models: return "m:\(make)|\(selectedFamilyKey ?? "-")|\(n.name)"
        case .years: return "y:\(make)|\(selectedFamilyKey ?? "-")|\(selectedFacetLabel ?? selectedModel ?? "-")|\(n.name)"
        case .vehicles: return "v:\(n.name)"
        }
    }

    private func comparisonStyle(_ d: inout TreemapDatum, _ n: LedgerNode) {
        guard mapComparisonEnabled, n.familyKey != "other", n.familyKey != "more" else { return }
        let move = LedgerMapScale.relativeMove(n, base: baseline, allVenues: mapBasis == .ledger)
        d.tint = LedgerMapScale.tileColor(move)
        let text = LedgerMapScale.moveTextShort(move)
        if !text.isEmpty { d.note = text }
    }

    /// The cells of the current cohort, with the part of the parent they do not reach.
    private var treemapChildren: [TreemapDatum] {
        let bf = level == .brands || level == .families
        let cells: [TreemapDatum] = filteredNodes.compactMap { n in
            let v = dollars(n, brandOrFamily: bf)
            guard v > 0 else { return nil }
            var d = TreemapDatum(id: nodeID(n, at: level), label: n.name, value: v, count: n.count)
            if level == .brands { d.wordmark = n.name }
            if n.familyKey == "other" { d.label = "No family recorded" }
            if bf { comparisonStyle(&d, n) }
            return d
        }
        // Reconcile only where the cells are the parent's own rows: not under a facet regrouping, an
        // era filter or the 12-month basis.
        guard mapBasis == .ledger, facetAxis == .raw, selectedEra == nil, level != .brands,
              !loading, !cells.isEmpty else { return cells }
        let s = scopeDatum
        let label: String
        switch level {
        case .families: label = "Not in a listed family"
        case .models: label = "Beyond the \(cells.count) listed models"
        case .years: label = selectedModel != nil ? "Year not recorded" : "Outside the five-year sales reader"
        default: return cells
        }
        return TreemapLayout.reconcile(cells, parentValue: s.value, parentCount: s.count,
                                       label: label, id: "\(s.id)#unitemized")
    }

    /// The root: each make a glass group with its families inside (treemap_brand_family_map), and the
    /// makes outside that reader's top 60 in one group of their own, so the root adds up to the market.
    private var rootGroups: [TreemapDatum] {
        let brandCells = treemapChildren
        guard brandViewMode == .families, !brandFamilyRows.isEmpty, !mapComparisonEnabled || basis == .ledger else {
            return brandCells
        }
        let grouped = Dictionary(grouping: brandFamilyRows, by: \.brand)
        var groups: [TreemapDatum] = grouped.compactMap { brand, rows in
            let named = rows.filter { $0.family_key != "more" && $0.family_key != "other" }.count
            let kids: [TreemapDatum] = rows.compactMap { r in
                guard let v = r.usd, v > 0 else { return nil }
                let label: String
                switch r.family_key {
                case "more": label = "+\(max(0, r.families - named)) smaller families"
                case "other": label = "No family recorded"
                default: label = r.family ?? r.family_key
                }
                // A remainder is drawn as one (last, bottom-right, muted), never as if it were a family. Tapping it
                // opens the make, where every family is listed.
                let rest = r.family_key == "more" || r.family_key == "other"
                var d = TreemapDatum(id: "f:\(brand)|\(r.family_key)", label: label, value: v, count: r.sold,
                                     kind: rest ? .unitemized : .item)
                comparisonStyle(&d, r.toLedgerNode())
                return d
            }
            guard !kids.isEmpty else { return nil }
            let brandNode = brandNodesCache.first { $0.name == brand }
            var g = TreemapDatum(id: "b:\(brand)", label: brand,
                                 value: rows.first?.brand_usd ?? kids.reduce(0) { $0 + $1.value },
                                 count: brandNode?.count, children: kids, wordmark: brand)
            if let n = brandNode { comparisonStyle(&g, n) }
            return g
        }
        let mapped = Set(grouped.keys)
        let rest = brandCells.filter { !mapped.contains($0.label) }
        if !rest.isEmpty {
            groups.append(TreemapDatum(id: "rest", label: "Other makes",
                                       value: rest.reduce(0) { $0 + $1.value },
                                       count: rest.reduce(0) { $0 + ($1.count ?? 0) },
                                       children: rest, kind: .folded,
                                       note: "\(rest.count.formatted()) makes outside the family map"))
        }
        return groups.sorted { $0.value > $1.value }
    }

    /// What the map divides: the market, or the make, family or model that was opened. Its value comes
    /// from that row's own reader (the parent level), so the cells' shares are shares of a stated total.
    /// Every make's confirmed-sale dollars (treemap_by_brand rows), when the map has read them and the
    /// cells are measured the same way (all-sales ledger, no era filter).
    private var marketDatum: TreemapDatum? {
        guard mapBasis == .ledger, selectedEra == nil, !brandNodesCache.isEmpty else { return nil }
        let v = brandNodesCache.reduce(0) { $0 + dollars($1, brandOrFamily: true) }
        return v > 0 ? TreemapDatum(id: "market", label: "the market", value: v,
                                    count: brandNodesCache.reduce(0) { $0 + $1.count }) : nil
    }

    private var scopeDatum: TreemapDatum {
        let make = selectedMake ?? ""
        func sum() -> (Double, Int) {
            let bf = level == .brands || level == .families
            return (filteredNodes.reduce(0) { $0 + dollars($1, brandOrFamily: bf) }, filteredNodes.reduce(0) { $0 + $1.count })
        }
        func familyRow(_ fk: String) -> (Double, Int)? {
            if let f = familyNodesCache.first(where: { $0.familyKey == fk }), let u = f.usd ?? f.value { return (u, f.count) }
            if let r = brandFamilyRows.first(where: { $0.brand == make && $0.family_key == fk }), let u = r.usd { return (u, r.sold ?? 0) }
            return nil
        }
        let measured = mapBasis == .bat12
        switch level {
        case .brands:
            let (v, c) = sum()
            let all = brandNodesCache.isEmpty ? v : brandNodesCache.reduce(0) { $0 + dollars($1, brandOrFamily: true) }
            return TreemapDatum(id: "root", label: "Market", value: measured ? v : all, count: c)
        case .families:
            let b = brandNodesCache.first { $0.name == make }
            let (v, c) = sum()
            return TreemapDatum(id: "b:\(make)", label: make,
                                value: measured ? v : (b?.usd ?? b?.value ?? v), count: b?.count ?? c, wordmark: make)
        case .models:
            let fk = selectedFamilyKey ?? "-"
            let (v, c) = sum()
            let row = familyRow(fk)
            return TreemapDatum(id: "f:\(make)|\(fk)", label: selectedFamilyName ?? fk,
                                value: row?.0 ?? v, count: row?.1 ?? c)
        case .years:
            let (v, c) = sum()
            if let m = selectedFacetLabel ?? selectedModel {
                let mn = modelNodesCache.first { $0.name == m } ?? familyNodesCache.first { $0.name == m && $0.familyKey == nil }
                return TreemapDatum(id: "m:\(make)|\(selectedFamilyKey ?? "-")|\(m)", label: m,
                                    value: (mn?.usd ?? mn?.value) ?? v, count: mn?.count ?? c)
            }
            let fk = selectedFamilyKey ?? "-"
            let row = familyRow(fk)
            return TreemapDatum(id: "f:\(make)|\(fk)", label: selectedFamilyName ?? fk, value: row?.0 ?? v, count: row?.1 ?? c)
        case .vehicles:
            let (v, c) = sum()
            return TreemapDatum(id: "v", label: headerTitle, value: v, count: c)
        }
    }

    /// A cell was tapped: open it in place (the glass grows from the cell into the frame).
    private func openDatum(_ d: TreemapDatum, _ parent: TreemapDatum?) {
        let before = pathKey
        withAnimation(ExploreGlassMotion.curve) {
            seedChildren = level == .brands && d.id.hasPrefix("b:") ? d.children.filter { $0.kind == .item } : []
            if d.id.hasPrefix("b:") {
                facetAxis = .raw
                applyBrowsePath(LedgerBrowsePath(make: String(d.id.dropFirst(2))))
            } else if level == .brands, d.id.hasPrefix("f:") {
                let body = d.id.dropFirst(2)
                guard let bar = body.lastIndex(of: "|") else { return }
                let brand = String(body[..<bar]), key = String(body[body.index(after: bar)...])
                facetAxis = .raw
                if key == "more" || key == "other" {
                    applyBrowsePath(LedgerBrowsePath(make: brand))
                } else {
                    applyBrowsePath(LedgerBrowsePath(make: brand, familyKey: key, familyName: d.label))
                }
            } else if let n = filteredNodes.first(where: { nodeID($0, at: level) == d.id }) {
                drill(n)
            }
            if pathKey != before { nodes = []; vehicles = []; loading = true }
        }
        Haptics.drill(depth: [selectedMake, selectedFamilyKey, selectedModel].compactMap { $0 }.count)
    }

    private func goBack() {
        // On the rolled-out market, back is zoom out: to the place that holds where you are, then the whole market.
        if let k = canvasOpenedKey, k == pathKey, presentation != .chart {
            canvasOpenedKey = nil
            withAnimation(ExploreGlassMotion.curve) {
                seedChildren = []
                applyBrowsePath(LedgerBrowsePath()); facetAxis = .raw
                nodes = []; vehicles = []; loading = true
            }
            return
        }
        if selectedMake == nil, usesZoomCanvas, !zoomPath.isEmpty {
            zoomTarget = zoomPath.dropLast().last?.id ?? ""
            return
        }
        withAnimation(ExploreGlassMotion.curve) {
            let before = pathKey
            seedChildren = []
            stepBack()
            if pathKey != before { nodes = []; vehicles = []; loading = true }
        }
    }

    // MARK: - Leaf Vehicle List

    private var nodeList: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(filteredNodes) { node in
                Button { drill(node) } label: {
                    HStack(spacing: 12) {
                        if level == .brands { MakeIdentityView(make: node.name) }
                        else { Text(node.name).font(.body.weight(.medium)).multilineTextAlignment(.leading) }
                        Spacer(minLength: 8)
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("\(node.count.formatted()) sales")
                            if let usd = node.usd ?? node.value, usd > 0 { Text(LedgerMap.money(usd)) }
                        }
                        .font(.system(.caption, design: .monospaced))
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Divider()
            }
        }
    }

    private var vehicleList: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if selectedModel != nil, vehicles.count >= 200 {
                Text("This reader returns at most 200 confirmed sale records. The loaded list is not a complete count of this cohort.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if selectedModel == nil, let family = familySalesData {
                Text("Five-year family sale reader: \(family.sales.count.formatted()) of \(family.n.formatted()) records loaded\(family.truncated ? " · truncated" : ""). Year and era filters apply to these rows.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(vehicles) { v in
                Group {
                    if let onSelectVehicle {
                        Button { onSelectVehicle(v.id) } label: { vehicleRowContent(v) }
                            .buttonStyle(.plain)
                    } else {
                        NavigationLink(value: v.headerRow) { vehicleRowContent(v) }
                            .buttonStyle(.plain)
                    }
                }
                Divider()
            }
        }
    }

    private func vehicleRowContent(_ v: LedgerVehicle) -> some View {
        HStack(spacing: 12) {
            if let url = v.primary_image_url.flatMap(URL.init(string:)) {
                CachedAsyncImage(url: url, maxPixel: 256) { img in
                    img.resizable().scaledToFill()
                } placeholder: {
                    Color(.secondarySystemBackground)
                }
                .frame(width: 64, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            } else {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(.secondarySystemBackground))
                    .frame(width: 64, height: 48)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(v.name)
                    .font(.footnote.weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 6) {
                    if let src = v.source, !src.isEmpty {
                        Text(src)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    if let sd = v.sale_date, !sd.isEmpty {
                        Text(String(sd.prefix(10)))
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    if let mi = v.mileage, mi > 0 {
                        Text("\(Int(mi).formatted()) mi")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 8)
            Text(LedgerMap.money(v.price))
                .font(.system(.footnote, design: .monospaced).weight(.semibold))
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    // MARK: - Legend & Venue Mix

    private var legendFooter: some View {
        let baseText: String = {
            guard let b = baseline else { return "" }
            return " (the market \(LedgerMapScale.pct(b.move)), \(b.prior.formatted()) → \(b.sold.formatted()))"
        }()
        let clock = receipt?.refreshClock() ?? ""
        return VStack(alignment: .leading, spacing: 6) {
            if mapComparisonEnabled { HStack(spacing: 4) {
                ForEach(["−50%", "−33%", "−17%", "0", "+17%", "+33%", "+50%"], id: \.self) { lbl in
                    Text(lbl)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            } }
            Text(presentation == .list
                 ? "Confirmed sales grouped within this selection · all held venues and years\(clock)."
                 : mapComparisonEnabled
                 ? "Color: change in sales, last 12 months against the 12 before\(baseText), not price or appreciation. Size: \(mapBasis == .bat12 ? "measured dollars, selected comparison window" : "confirmed-sale dollars across all held venues and years")\(clock)."
                 : "Neutral color. Size: confirmed-sale dollars across all held venues and years; labels show recorded sales. \(clock)")
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }

    private var comparisonScopeText: String {
        let scope: String
        switch moverHorizon {
        case .y1: scope = "The 12-month comparison uses Bring a Trailer, Mecum and Bonhams, the houses held in full in both years. Other houses remain in the all-sales ledger."
        case .upcoming: scope = "Upcoming mixes live Bring a Trailer lots, scheduled auctions and captured classifieds against prior sales. It measures supply activity, not completed sales alone."
        case .d1: scope = "The 24-hour reader may combine completed auction outcomes and active classified captures, or fall back to dated family sale records. It is not a pure completed-sales measure."
        default: scope = "This horizon uses dated confirmed family sale records retained across sources. Capture coverage and sale-date availability differ by source."
        }
        return scope + (baselineHorizon == .prior ? "" : " A custom baseline can use a different source cohort; compare the declared windows as activity rates.")
    }

    private func venueMixBar(_ rows: [LedgerRefreshReceipt.HouseRow]) -> some View {
        let total = rows.reduce(0) { $0 + $1.sales }
        return VStack(alignment: .leading, spacing: 6) {
            if total > 0 {
                GeometryReader { geo in
                    HStack(spacing: 1) {
                        ForEach(rows) { r in
                            let share = CGFloat(r.sales) / CGFloat(total)
                            Rectangle()
                                .fill(venueColor(r.house))
                                .frame(width: max(2, geo.size.width * share))
                        }
                    }
                }
                .frame(height: 6)
                .clipShape(Capsule())

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(rows.filter { Double($0.sales) / Double(total) >= 0.02 }) { r in
                            let pct = max(1, Int((Double(r.sales) * 100.0 / Double(total)).rounded()))
                            HStack(spacing: 4) {
                                Circle().fill(venueColor(r.house)).frame(width: 6, height: 6)
                                Text("\(r.house ?? "other") \(pct)% (\(r.sales.formatted()))")
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Relativity & Horizon Movers Card

    private var relativityMoversCard: some View {
        let displayMovers = activeMovers
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Button {
                            showRelativityInfo = true
                        } label: {
                            Label("Relativity", systemImage: "info.circle").font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.glass)
                        .accessibilityIdentifier("ledger.relativity-info")
                        Text(moverHorizon == .upcoming ? "Upcoming vs recent supply" : "What moved against the market")
                            .font(.system(.footnote, design: .monospaced).weight(.semibold))
                    }
                    if let m = displayMovers {
                        let mPct = LedgerMapScale.pct(m.marketMove)
                        let vsLabel = baselineHorizon == .prior ? moverHorizon.windowText : "\(moverHorizon.label) vs \(baselineHorizon.label)"
                        Text("\(vsLabel) · \(m.marketPrior.formatted()) → \(m.marketSold.formatted()) (\(mPct))")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }

            // 8-step Horizon Dial + VS Baseline Selector (#1817)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(MoverHorizon.allCases) { h in
                        let active = moverHorizon == h
                        Button {
                            moverHorizon = h
                        } label: {
                            Text(h.label)
                                .font(.system(.caption2, design: .monospaced, weight: active ? .bold : .regular))
                                .foregroundStyle(active ? Color(.systemBackground) : .primary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(active ? Color.primary : Color(.tertiarySystemFill), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    Text("VS")
                        .font(.system(.caption2, design: .monospaced, weight: .bold))
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 2)
                    ForEach(BaselineHorizon.allCases) { bh in
                        let active = baselineHorizon == bh
                        let disabled = bh.moverHorizon == moverHorizon
                        Button {
                            guard !disabled else { return }
                            baselineHorizon = bh
                        } label: {
                            Text(bh.label)
                                .font(.system(.caption2, design: .monospaced, weight: active ? .bold : .regular))
                                .foregroundStyle(disabled ? Color.secondary.opacity(0.45) : (active ? Color(.systemBackground) : Color.secondary))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(active ? Color.primary.opacity(0.85) : Color(.tertiarySystemFill), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(disabled)
                    }
                }
            }

            if moversLoading && displayMovers == nil {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 80)
            } else if moversFailed && displayMovers == nil {
                NukeLoadFailed { moverRetry += 1 }
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else if let m = displayMovers {
                if m.gaining.isEmpty && m.losing.isEmpty {
                    Text("No family moved clearly beyond random variation in this window.")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                } else {
                    if !m.gaining.isEmpty {
                        moverColumn(
                            title: moverHorizon == .upcoming ? "COMING UP MORE" : "SELLING MORE",
                            rows: m.gaining,
                            up: true
                        )
                    }
                    if !m.losing.isEmpty {
                        moverColumn(
                            title: moverHorizon == .upcoming ? "COMING UP LESS" : "SELLING LESS",
                            rows: m.losing,
                            up: false
                        )
                    }
                }
            }
        }
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
    }

    private var relativityInfoSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    EvidenceSheetHeader(eyebrow: "Sales activity", title: "Change in market share",
                                        detail: "Relativity shows whether a make or model family gained or lost a share of recorded sales during the selected period.")
                    Text(comparisonScopeText).font(.subheadline).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Comparison period").font(.headline)
                        Text("Prior compares the selected period with the immediately preceding period of equal length. For a baseline from one day to five years, the comparison uses the daily sales rate in each period.")
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Upcoming supply").font(.headline)
                        Text("Live auctions, scheduled lots and classified listings are compared with the last 30 days of completed sales across all venues.")
                    }
                    DisclosureGroup("Calculation and confidence") {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Divide the family’s current sales rate by its baseline rate. Divide that result by the same ratio for the market, then subtract one.")
                            Text("A family appears on the board when its 95% Poisson log-ratio confidence interval falls entirely above or below the market’s rate of change (1×).")
                        }
                        .font(.subheadline)
                        .padding(.top, 6)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .navigationTitle("Relativity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showRelativityInfo = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func moverColumn(title: String, rows: [ShareMover], up: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(.caption2, design: .monospaced, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("0.5× · 1× PAR · 2×")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            ForEach(rows) { r in
                Button {
                    selectedMake = r.brand
                    selectedFamilyKey = r.familyKey
                    selectedFamilyName = r.family
                    selectedModel = nil
                    selectedYear = nil
                } label: {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(r.brand) \(r.family)")
                                .font(.system(.caption, design: .monospaced).weight(.semibold))
                                .lineLimit(1)
                            HStack(spacing: 6) {
                                Text("\(r.prior.formatted()) → \(r.sold.formatted())")
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                if let pm = r.avgPriceMove, abs(pm) >= 0.01 {
                                    Text("avg \(LedgerMapScale.pct(pm))")
                                        .font(.system(.caption2, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        Spacer(minLength: 4)
                        if let bins = r.bins, !bins.isEmpty {
                            moverMiniSparkline(bins: bins, up: up)
                                .frame(width: 40, height: 14)
                        }
                        relativityDotGauge(r: r, up: up)
                            .frame(width: 72, height: 14)
                        Text(LedgerMapScale.pct(r.move))
                            .font(.system(.caption, design: .monospaced).weight(.bold))
                            .foregroundStyle(up ? .green : .red)
                            .frame(width: 48, alignment: .trailing)
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func moverMiniSparkline(bins: [Double], up: Bool) -> some View {
        let maxV = max(bins.max() ?? 1.0, 1.0)
        let half = bins.count / 2
        return HStack(alignment: .bottom, spacing: 1) {
            ForEach(Array(bins.enumerated()), id: \.offset) { idx, v in
                let h = max(1, CGFloat(v / maxV) * 14)
                Rectangle()
                    .fill(idx >= half ? (up ? Color.green.opacity(0.75) : Color.red.opacity(0.75)) : Color.secondary.opacity(0.35))
                    .frame(width: 1, height: h)
            }
        }
    }

    private func relativityDotGauge(r: ShareMover, up: Bool) -> some View {
        GeometryReader { geo in
            let maxLog = log(2.2)
            let xOf: (Double) -> CGFloat = { ratio in
                let clamped = max(-maxLog, min(maxLog, log(max(ratio, 0.05))))
                return CGFloat((clamped + maxLog) / (2.0 * maxLog)) * geo.size.width
            }
            let xLo = xOf(r.lo)
            let xHi = xOf(r.hi)
            let xPt = xOf(r.ratio)
            let mid = geo.size.width * 0.5
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(Color.primary.opacity(0.12))
                    .frame(height: 1)
                Rectangle()
                    .fill(Color.primary.opacity(0.35))
                    .frame(width: 1, height: 10)
                    .offset(x: mid)
                Rectangle()
                    .fill((up ? Color.green : Color.red).opacity(0.45))
                    .frame(width: max(2, xHi - xLo), height: 3)
                    .offset(x: xLo)
                Circle()
                    .fill(up ? Color.green : Color.red)
                    .frame(width: 6, height: 6)
                    .offset(x: xPt - 3)
            }
        }
    }

    // MARK: - Node Inspection Sheet

    private func nodeSheet(_ node: LedgerNode) -> some View {
        let move: LedgerMapScale.Move = mapComparisonEnabled
            ? LedgerMapScale.relativeMove(node, base: baseline, allVenues: mapBasis == .ledger) : .none
        return NavigationStack {
            List {
                Section(node.name) {
                    if case .move(let rel, let raw, let sold, let prior) = move {
                        LabeledContent("Sales, \(moverHorizon.windowText)", value: "\(LedgerMapScale.pct(raw)) (\(prior.formatted()) → \(sold.formatted()))")
                        LabeledContent("vs market", value: LedgerMapScale.pct(rel))
                    }
                    if let u = node.usd, u > 0 {
                        LabeledContent("Confirmed Sales", value: "\(node.count.formatted()) · \(LedgerMap.money(u))")
                    } else {
                        LabeledContent("Confirmed Sales", value: node.count.formatted())
                    }
                    if let off = node.offered, off >= 20, let sa = node.sold_any {
                        let st = Int((Double(sa) * 100.0 / Double(off)).rounded())
                        LabeledContent("Sell-through", value: "\(st)% of \(off.formatted()) offered")
                    }
                    if let med = node.median_price, med > 0 {
                        LabeledContent("Median Price", value: LedgerMap.money(med))
                    }
                    if let m = node.models, m > 0 {
                        LabeledContent("Sub-models", value: m.formatted())
                    }
                }
            }
            .navigationTitle(node.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { inspectedNode = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Open") {
                        let target = node
                        inspectedNode = nil
                        drill(target)
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: - Drill & Data Loading

    private func drill(_ node: LedgerNode) {
        if level == .brands || level == .families {
            facetAxis = .raw
        }
        applyBrowsePath(browsePath.opening(node))
    }

    private func stepBack() {
        if presentation == .chart { presentation = .map; return }
        applyBrowsePath(browsePath.steppingBack())
        facetAxis = .raw
    }

    private func applyBrowsePath(_ path: LedgerBrowsePath) {
        selectedMake = path.make; selectedFamilyKey = path.familyKey; selectedFamilyName = path.familyName
        selectedModel = path.model; selectedFacetLabel = path.facetLabel; selectedYear = path.year; selectedEra = path.era
    }

    private func load() async {
        let requestedPath = pathKey
        loading = true
        failed = false
        familyExtrasPending = false
        defer { if requestedPath == pathKey && !Task.isCancelled { loading = false } }
        do {
            switch level {
            case .brands:
                let list = try await LedgerMap.brands()
                guard requestedPath == pathKey, !Task.isCancelled else { return }
                brandNodesCache = list
                nodes = list
                vehicles = []
                familyNodesCache = []
                modelNodesCache = []
                yearNodesCache = []
                familySalesData = nil
                familyIndex = nil
                familyUpcomingSupply = nil

            case .families:
                guard let make = selectedMake else { return }
                let (fams, isCanonical) = try await LedgerMap.families(brand: make)
                guard requestedPath == pathKey, !Task.isCancelled else { return }
                if isCanonical {
                    familyNodesCache = fams
                } else {
                    familyNodesCache = []
                }
                nodes = fams
                vehicles = []
                modelNodesCache = []
                yearNodesCache = []
                familySalesData = nil
                familyIndex = nil
                familyUpcomingSupply = nil

            case .models:
                guard let make = selectedMake, let fk = selectedFamilyKey else { return }
                async let modelsTask = LedgerMap.familyModels(brand: make, familyKey: fk)
                async let salesTask: FamilySalesData? = try? await LedgerMap.familySales(brand: make, familyKey: fk) // chart extra; the years level re-reads it and surfaces a failure there
                async let indexTask = LedgerMap.familyPriceIndex(brand: make, familyKey: fk)
                async let upcomingTask = LedgerMap.familyUpcomingSupply(brand: make, familyKey: fk)
                // The family's own row is the frame's total (and what its models reconcile to); read it when
                // the map was opened here without passing through the make.
                let needFamily = familyNodesCache.isEmpty
                async let familyRowsTask: [LedgerNode]? = needFamily ? (try? await LedgerMap.families(brand: make).nodes) : nil
                // The map needs only the models and the family total; treemap_family_sales (the chart's
                // reader) took 13.3 s cold on 2026-12-03 against 0.3 s for the models, so it fills in after.
                let subModels = try await modelsTask
                let familyRows = await familyRowsTask
                guard requestedPath == pathKey, !Task.isCancelled else { return }
                if let familyRows, !familyRows.isEmpty, familyRows.contains(where: { $0.familyKey != nil }) {
                    familyNodesCache = familyRows
                }
                modelNodesCache = subModels
                nodes = subModels
                vehicles = []
                loading = false
                familyExtrasPending = true
                let (sales, index, upcoming) = await (salesTask, indexTask, upcomingTask)
                guard requestedPath == pathKey, !Task.isCancelled else { return }
                familyExtrasPending = false
                familySalesData = sales
                familyIndex = index
                familyUpcomingSupply = upcoming

            case .years:
                guard let make = selectedMake else { return }
                if let model = selectedModel {
                    let fk = selectedFamilyKey
                    async let parentTask: [LedgerNode]? = (modelNodesCache.isEmpty && fk != nil)
                        ? (try? await LedgerMap.familyModels(brand: make, familyKey: fk!)) : nil
                    let yrs = try await LedgerMap.years(make: make, model: model, exact: facetAxis == .raw)
                    let parentRows = await parentTask
                    guard requestedPath == pathKey, !Task.isCancelled else { return }
                    if let parentRows, !parentRows.isEmpty { modelNodesCache = parentRows }
                    yearNodesCache = yrs
                    nodes = yrs
                } else if let fk = selectedFamilyKey {
                    if familySalesData == nil {
                        let sales = try await LedgerMap.familySales(brand: make, familyKey: fk)
                        guard requestedPath == pathKey, !Task.isCancelled else { return }
                        familySalesData = sales
                    }
                    if familyUpcomingSupply == nil {
                        let supply = await LedgerMap.familyUpcomingSupply(brand: make, familyKey: fk)
                        guard requestedPath == pathKey, !Task.isCancelled else { return }
                        familyUpcomingSupply = supply
                    }
                    let derived = deriveYearsFromFamilySales(familySalesData?.sales ?? [])
                    yearNodesCache = derived
                    nodes = derived
                }
                vehicles = []

            case .vehicles:
                guard let make = selectedMake, let year = selectedYear else { return }
                if let model = selectedModel {
                    let sales = try await LedgerMap.sales(make: make, model: model, year: year, exact: facetAxis == .raw)
                    guard requestedPath == pathKey, !Task.isCancelled else { return }
                    vehicles = sales
                } else if let fk = selectedFamilyKey {
                    if familySalesData == nil {
                        let sales = try await LedgerMap.familySales(brand: make, familyKey: fk)
                        guard requestedPath == pathKey, !Task.isCancelled else { return }
                        familySalesData = sales
                    }
                    let fromFamily = (familySalesData?.sales ?? []).filter { $0.year == year }
                    vehicles = fromFamily.compactMap { s in
                        guard let uuid = UUID(uuidString: s.vehicle_id) else { return nil }
                        let cleanModel = s.model?.components(separatedBy: " · ").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? s.model ?? selectedFamilyName
                        let title = [s.year.map(String.init), make, cleanModel].compactMap { $0 }.joined(separator: " ")
                        return LedgerVehicle(
                            id: uuid,
                            year: s.year,
                            make: make,
                            model: cleanModel,
                            title: title,
                            price: s.usd,
                            image: nil,
                            mileage: nil,
                            sale_date: s.sale_date,
                            source: s.source,
                            url: nil
                        )
                    }
                }
                nodes = []
            }
        } catch {
            if requestedPath == pathKey && !Task.isCancelled { failed = true }
        }
    }

    private func deriveYearsFromFamilySales(_ sales: [FamilySalesData.Sale]) -> [LedgerNode] {
        var byYear: [Int: [Double]] = [:]
        for s in sales {
            guard let y = s.year, y >= 1886, y <= 2100 else { continue }
            byYear[y, default: []].append(s.usd)
        }
        return byYear.map { year, prices in
            let sorted = prices.sorted()
            let med = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
            let total = prices.reduce(0, +)
            return LedgerNode(
                name: String(year),
                count: prices.count,
                value: total,
                median_price: med,
                min_price: sorted.first,
                max_price: sorted.last,
                sold_count: prices.count,
                auction_count: prices.count,
                avg_bids: nil,
                avg_watchers: nil,
                usd: total
            )
        }.sorted(by: { $0.count > $1.count })
    }
}
