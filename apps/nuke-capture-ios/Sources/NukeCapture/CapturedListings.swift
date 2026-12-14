// CapturedListings.swift — the retained classified listings, read the way the web reads them.
//
// nuke.ag's Market tab "Captured listings" (nuke_frontend/src/pages/market/useCapturedListings.ts,
// #994) is a direct read of vehicle_events by source platform, newest retained first, with the
// public parent vehicle joined for identity and image. There is no RPC and no reader-level clock:
// each row carries its own capture clocks (created_at, the source's observed time when retained).
// This file is that read on the phone, with the same sources, the same page size and the same
// acceptance rule (a row needs a public parent, or an unresolved row needs a source URL that is a
// real listing path on the platform's own host). Nothing is counted that the web does not count.

import Foundation
import SwiftUI
import Supabase

struct CapturedListing: Decodable, Identifiable {
    let id: String
    let vehicle_id: String?
    let source_platform: String
    let source_listing_id: String?
    let source_url: String?
    let current_price: Double?
    let event_status: String?
    let created_at: String?
    let updated_at: String?
    let source_observed_at: String?
    var vehicle: Parent?

    struct Parent: Decodable {
        let id: String
        let year: Int?
        let make: String?
        let model: String?
        let primary_image_url: String?
    }

    /// The source's own clock when it was retained, else the capture clock.
    var clock: String? { source_observed_at ?? created_at }

    var headline: String {
        if let v = vehicle {
            let s = [v.year.map(String.init), v.make, v.model].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
            if !s.isEmpty { return s }
        }
        return "Unresolved \(CapturedListings.sourceName(source_platform)) listing"
    }

    /// The listing page on the platform's own host, or nil (web sourceLink rule).
    var sourceLink: URL? { CapturedListings.sourceLink(platform: source_platform, value: source_url) }
}

enum CapturedListings {
    static let classifiedSources = ["craigslist", "facebook_marketplace", "ksl"]
    static let pageSize = 50

    private static let names: [String: String] = [
        "craigslist": "Craigslist", "facebook_marketplace": "Facebook Marketplace", "ksl": "KSL",
        "bat": "Bring a Trailer", "bring_a_trailer": "Bring a Trailer", "cars_and_bids": "Cars & Bids",
        "mecum": "Mecum", "barrett_jackson": "Barrett-Jackson", "barrettjackson": "Barrett-Jackson",
        // The other platforms classified_ask_sources admits (20261203051500).
        "ebay_motors": "eBay Motors", "classiccars": "ClassicCars.com", "GR Auto Gallery": "GR Auto Gallery",
        "Streetside Classics": "Streetside Classics", "www.gatewayclassiccars.com": "Gateway Classic Cars",
        "gatewayclassiccars": "Gateway Classic Cars",
        // Canonical slugs, as population.by_source keys them (resolve_platform_slug).
        "facebook-marketplace": "Facebook Marketplace", "ebay": "eBay Motors", "classiccars-com": "ClassicCars.com",
        "gr-auto-gallery": "GR Auto Gallery", "streetside-classics": "Streetside Classics",
        "gateway-classic-cars": "Gateway Classic Cars",
    ]
    static func sourceName(_ platform: String) -> String { names[platform] ?? platform }

    private static let hosts: [String: String] = [
        "craigslist": "craigslist.org", "facebook_marketplace": "facebook.com", "ksl": "ksl.com",
        "bat": "bringatrailer.com", "bring_a_trailer": "bringatrailer.com", "cars_and_bids": "carsandbids.com",
        "mecum": "mecum.com", "barrettjackson": "barrett-jackson.com", "barrett_jackson": "barrett-jackson.com",
        "ebay_motors": "ebay.com", "classiccars": "classiccars.com", "GR Auto Gallery": "grautogallery.com",
        "Streetside Classics": "streetsideclassics.com", "www.gatewayclassiccars.com": "gatewayclassiccars.com",
        "gatewayclassiccars": "gatewayclassiccars.com",
    ]
    private static let paths: [String: String] = [
        "craigslist": #"^(?:/view/d/[\w-]+/[a-zA-Z0-9]+|/\w+/d/[\w-]+/\d+\.html)/?$"#,
        "facebook_marketplace": #"^/marketplace/item/\d+/?$"#,
        "ksl": #"^/listing/\d+/?$"#,
        "bat": #"^/listing/[\w-]+/?$"#, "bring_a_trailer": #"^/listing/[\w-]+/?$"#,
        "cars_and_bids": #"^/auctions/[\w-]+(?:/[\w-]+)?/?$"#,
        "mecum": #"^/lots/\d+/[\w-]+/?$"#,
        "barrettjackson": #"^/[\w-]+/docket/vehicle/[\w-]+/?$"#, "barrett_jackson": #"^/[\w-]+/docket/vehicle/[\w-]+/?$"#,
        "ebay_motors": #"^/itm/\d+/?$"#,
        "classiccars": #"^/listings/view/\d+(?:/[\w-]+)?/?$"#,
        "GR Auto Gallery": #"^/vehicles/[\w-]+/[\w-]+/?$"#,
        "Streetside Classics": #"^/vehicles/[\w-]+/[\w-]+/?$"#,
        "www.gatewayclassiccars.com": #"^/vehicles/[\w-]+/\d+/[\w-]+/?$"#,
        "gatewayclassiccars": #"^/vehicles/[\w-]+/\d+/[\w-]+/?$"#,
    ]

    /// A host alone cannot qualify an unresolved row; the path must be a listing path too.
    static func sourceLink(platform: String, value: String?) -> URL? {
        guard let value, let url = URL(string: value), let host = hosts[platform], let pattern = paths[platform],
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil,
              let hostname = url.host?.lowercased(), hostname == host || hostname.hasSuffix("." + host),
              url.path.range(of: pattern, options: .regularExpression) != nil else { return nil }
        return url
    }

    /// One page, newest retained first: the events, then their public parents.
    static func read() async throws -> [CapturedListing] {
        var rows: [CapturedListing] = try await SupabaseService.client
            .from("vehicle_events")
            .select("id,vehicle_id,source_platform,source_listing_id,source_url,current_price,event_status,created_at,updated_at,source_observed_at:metadata->>source_observed_at")
            .in("source_platform", values: classifiedSources)
            .order("created_at", ascending: false, nullsFirst: false)
            .order("id", ascending: false)
            .limit(pageSize)
            .execute().value
        // Show by when the listing was observed at its source; rows without that clock go last.
        rows.sort { EventTime.newestFirst(ProfileClock.date($0.source_observed_at), ProfileClock.date($1.source_observed_at), tie: ($0.created_at ?? "", $1.created_at ?? "")) }
        let ids = Array(Set(rows.compactMap(\.vehicle_id)))
        var parents: [String: CapturedListing.Parent] = [:]
        if !ids.isEmpty {
            let vehicles: [CapturedListing.Parent] = try await SupabaseService.client
                .from("vehicles")
                .select("id,year,make,model,primary_image_url")
                .in("id", values: ids)
                .eq("is_public", value: true)
                .is("deleted_at", value: nil)
                .or("listing_kind.is.null,listing_kind.neq.non_vehicle_item")
                .limit(pageSize)
                .execute().value
            for v in vehicles { parents[v.id] = v }
        }
        rows = rows.filter { row in
            if let vid = row.vehicle_id { return parents[vid] != nil }
            return row.sourceLink != nil
        }
        for i in rows.indices { if let vid = rows[i].vehicle_id { rows[i].vehicle = parents[vid] } }
        return rows
    }
}

// MARK: - Classified Ask Board (useAskBoard.ts + askPosition.ts + ClassifiedArrivals.tsx twin)

enum AskWindow: Int, CaseIterable, Identifiable {
    case h24 = 24
    case d3 = 72
    case d7 = 168
    var id: Int { rawValue }
    var label: String {
        switch self {
        case .h24: return "24h"
        case .d3: return "3d"
        case .d7: return "7d"
        }
    }
}

enum AskTier: String, CaseIterable, Identifiable {
    case under_5k
    case t5k_15k = "5k_15k"
    case t15k_40k = "15k_40k"
    case t40k_100k = "40k_100k"
    case t100k_plus = "100k_plus"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .under_5k: return "<$5k"
        case .t5k_15k: return "$5k–$15k"
        case .t15k_40k: return "$15k–$40k"
        case .t40k_100k: return "$40k–$100k"
        case .t100k_plus: return "$100k+"
        }
    }
}

enum AskSort: String, CaseIterable, Identifiable {
    case newest
    case position
    case price
    case band
    var id: String { rawValue }
    var label: String {
        switch self {
        case .newest: return "Newest"
        case .position: return "Lowest vs family"
        case .price: return "Price"
        case .band: return "With band"
        }
    }
}

struct AskPosition: Decodable, Equatable {
    struct Miles: Decodable, Equatable {
        let n: Int
        let p50: Double?
        let at_or_below: Int?
    }
    struct Venue: Decodable, Equatable {
        let n: Int
        let p50: Double?
    }
    struct PopulationSlice: Decodable, Equatable {
        let n: Int
        let year_from: Int?
        let year_to: Int?
        let thin: Bool?
        let p25: Double?
        let p50: Double?
        let p75: Double?
        let at_or_below: Int?
        let by_source: [String: Int]?
        let miles: Miles?
        let venues: [String: Venue]?
        let offered: Int?
        let conflicts: Int?
        /// The cohort's first and last sale day (yyyy-MM-dd) when the read carries them.
        var first_on: String? = nil
        var last_on: String? = nil
        var as_of: String? = nil

        /// The median uses the full source population. Rank can use one
        /// fewer record, without identifying which offer was subtracted.
        var askDistributionCount: Int? {
            guard let by_source, n > 0, n < Int.max else { return nil }
            var total = 0
            for count in by_source.values {
                guard count >= 0, count <= n + 1 - total else { return nil }
                total += count
            }
            return total == n || total == n + 1 ? total : nil
        }

        /// A rank for a smaller pool cannot establish exclusion of this
        /// particular offer. Keep the distribution and omit the rank.
        var supportsAskRank: Bool { askDistributionCount == n }

        var yearSpan: String? {
            guard let yf = year_from, let yt = year_to else { return nil }
            if yf == yt { return String(yf) }
            return "\(yf)–\(yt)"
        }
    }

    let family: String
    var family_id: String? = nil
    let cohort: String
    let match: String // "year" | "decade"
    /// Legacy sales projection. Nested asking prices are available only on asked.
    let sales: Int
    let p25: Double
    let p50: Double
    let p75: Double
    let ratio: Double?
    let rank: String // "below_p25" | "Below_p50" | "below_p50" | "above_p50" | "above_p75"
    let median_miles: Double?
    let share_36m: Double?
    let houses: [String: Int]?
    var share: Double? = nil
    var basis: String? = nil
    var sold: PopulationSlice? = nil
    var asked: PopulationSlice? = nil

    private enum CodingKeys: String, CodingKey {
        case family, family_id, cohort, match, sales, p25, p50, p75, ratio, rank, median_miles, share_36m, houses
        case share, basis, sold, asked
    }

    init(
        family: String,
        family_id: String? = nil,
        cohort: String,
        match: String,
        sales: Int,
        p25: Double,
        p50: Double,
        p75: Double,
        ratio: Double?,
        rank: String,
        median_miles: Double?,
        share_36m: Double?,
        houses: [String: Int]?,
        share: Double? = nil,
        basis: String? = nil,
        sold: PopulationSlice? = nil,
        asked: PopulationSlice? = nil
    ) {
        self.family = family
        self.family_id = family_id
        self.cohort = cohort
        self.match = match
        self.sales = sales
        self.p25 = p25
        self.p50 = p50
        self.p75 = p75
        self.ratio = ratio
        self.rank = rank
        self.median_miles = median_miles
        self.share_36m = share_36m
        self.houses = houses
        self.share = share
        self.basis = basis
        self.sold = sold
        self.asked = asked
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let familyVal = (try? c.decode(String.self, forKey: .family)) ?? ""
        let familyIdVal = try? c.decodeIfPresent(String.self, forKey: .family_id)
        let shareVal = try? c.decodeIfPresent(Double.self, forKey: .share)
        let basisVal = try? c.decodeIfPresent(String.self, forKey: .basis)
        let soldVal = try? c.decodeIfPresent(PopulationSlice.self, forKey: .sold)
        let askedVal = try? c.decodeIfPresent(PopulationSlice.self, forKey: .asked)

        // The flat fields were a sales-only contract. Never project asks into them, or
        // combine flat statistics with a different nested population.
        let nested = c.contains(.sold) || c.contains(.asked)
        self.family = familyVal
        self.family_id = familyIdVal
        self.share = shareVal
        self.basis = basisVal
        self.sold = soldVal
        self.asked = askedVal
        self.cohort = soldVal?.yearSpan ?? (try? c.decode(String.self, forKey: .cohort)) ?? ""
        self.match = (try? c.decode(String.self, forKey: .match))
            ?? ((soldVal?.year_from != nil && soldVal?.year_from == soldVal?.year_to) ? "year" : "decade")
        self.sales = (nested ? soldVal?.n : try? c.decode(Int.self, forKey: .sales)) ?? 0
        self.p25 = (nested ? soldVal?.p25 : try? c.decode(Double.self, forKey: .p25)) ?? 0
        self.p50 = (nested ? soldVal?.p50 : try? c.decode(Double.self, forKey: .p50)) ?? 0
        self.p75 = (nested ? soldVal?.p75 : try? c.decode(Double.self, forKey: .p75)) ?? 0
        self.ratio = try? c.decodeIfPresent(Double.self, forKey: .ratio)
        if let r = try? c.decode(String.self, forKey: .rank) {
            self.rank = r
        } else if let sh = shareVal {
            self.rank = sh <= 0.25 ? "below_p25" : (sh >= 0.75 ? "above_p75" : (sh <= 0.5 ? "below_p50" : "above_p50"))
        } else {
            self.rank = "within"
        }
        self.median_miles = nested ? soldVal?.miles?.p50 : try? c.decode(Double.self, forKey: .median_miles)
        self.share_36m = nested ? nil : try? c.decode(Double.self, forKey: .share_36m)
        self.houses = nested ? soldVal?.by_source : try? c.decode([String: Int].self, forKey: .houses)
    }
}

struct AskRow: Decodable, Equatable, Identifiable {
    let event_id: String
    let vehicle_id: String?
    let source: String
    /// The finds reader only supplies a seller claim witnessed on this exact eBay ad.
    let sellerType: String?
    let observationID: UUID?
    let url: String?
    let seen_at: String
    var low_ask_until: String? = nil
    var witnessed_at: String? = nil
    var live_until: String? = nil
    var listed_at: String? = nil
    var posted_at: String? = nil
    let year: Int?
    let make: String?
    let model: String?
    let title: String?
    let ask: Double
    let priceKind: String?
    var asking_price: Double? = nil
    let miles: Double?
    let odometer: String? // "broken" | "rolled_over" | "exempt"
    let condition: String?
    let title_status: String?
    let image: String?
    let location: String?
    var drivetrain: String? = nil
    var transmission: String? = nil
    var city: String? = nil
    var region: String? = nil
    var taste: Int? = nil
    var in_band: Bool? = nil
    /// Where the listing is, rounded to 0.01° (about a kilometre) by the read; nil when the row has none.
    var lat: Double? = nil
    var lng: Double? = nil
    let position: AskPosition?

    private enum CodingKeys: String, CodingKey {
        case event_id, vehicle_id, source, seller_type, observation_id, url, seen_at, witnessed_at, live_until, low_ask_until, first_seen_at, listed_at, posted_at
        case year, make, model, title, ask, asking_price, price_kind
        case miles, mileage, listing_mileage, read_miles
        case odometer, condition, title_status, image, location, city, region, taste, in_band, position, drivetrain, transmission
        case lat, lng
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.event_id = try c.decode(String.self, forKey: .event_id)
        self.vehicle_id = try? c.decodeIfPresent(String.self, forKey: .vehicle_id)
        self.source = (try? c.decode(String.self, forKey: .source)) ?? "classified"
        self.sellerType = try? c.decodeIfPresent(String.self, forKey: .seller_type)
        self.observationID = try? c.decodeIfPresent(UUID.self, forKey: .observation_id)
        self.url = try? c.decodeIfPresent(String.self, forKey: .url)
        self.listed_at = try? c.decodeIfPresent(String.self, forKey: .listed_at)
        self.posted_at = try? c.decodeIfPresent(String.self, forKey: .posted_at)
        let firstSeen = (try? c.decodeIfPresent(String.self, forKey: .first_seen_at))
            ?? (try? c.decodeIfPresent(String.self, forKey: .seen_at))
            ?? ""
        self.seen_at = firstSeen
        self.low_ask_until = try? c.decodeIfPresent(String.self, forKey: .low_ask_until)
        self.witnessed_at = try? c.decodeIfPresent(String.self, forKey: .witnessed_at)
        self.live_until = try? c.decodeIfPresent(String.self, forKey: .live_until)
        self.year = try? c.decodeIfPresent(Int.self, forKey: .year)
        self.make = try? c.decodeIfPresent(String.self, forKey: .make)
        self.model = try? c.decodeIfPresent(String.self, forKey: .model)
        self.title = try? c.decodeIfPresent(String.self, forKey: .title)
        let askVal = (try? c.decodeIfPresent(Double.self, forKey: .asking_price))
            ?? (try? c.decodeIfPresent(Double.self, forKey: .ask))
        self.priceKind = try? c.decodeIfPresent(String.self, forKey: .price_kind)
        self.asking_price = askVal
        self.ask = askVal ?? 0
        self.miles = (try? c.decodeIfPresent(Double.self, forKey: .listing_mileage))
            ?? (try? c.decodeIfPresent(Double.self, forKey: .read_miles))
            ?? (try? c.decodeIfPresent(Double.self, forKey: .mileage))
            ?? (try? c.decodeIfPresent(Double.self, forKey: .miles))
        self.drivetrain = try? c.decodeIfPresent(String.self, forKey: .drivetrain)
        self.transmission = try? c.decodeIfPresent(String.self, forKey: .transmission)
        self.odometer = try? c.decodeIfPresent(String.self, forKey: .odometer)
        self.condition = try? c.decodeIfPresent(String.self, forKey: .condition)
        self.title_status = try? c.decodeIfPresent(String.self, forKey: .title_status)
        self.image = try? c.decodeIfPresent(String.self, forKey: .image)
        let cityVal = try? c.decodeIfPresent(String.self, forKey: .city)
        let regionVal = try? c.decodeIfPresent(String.self, forKey: .region)
        self.city = cityVal
        self.region = regionVal
        if let loc = try? c.decodeIfPresent(String.self, forKey: .location), !loc.isEmpty {
            self.location = loc
        } else {
            let locParts = [cityVal, regionVal].compactMap { $0 }.filter { !$0.isEmpty }
            self.location = locParts.isEmpty ? nil : locParts.joined(separator: ", ")
        }
        self.taste = try? c.decodeIfPresent(Int.self, forKey: .taste)
        self.in_band = try? c.decodeIfPresent(Bool.self, forKey: .in_band)
        self.position = try? c.decodeIfPresent(AskPosition.self, forKey: .position)
        self.lat = (try? c.decodeIfPresent(Double.self, forKey: .lat)) ?? nil
        self.lng = (try? c.decodeIfPresent(Double.self, forKey: .lng)) ?? nil
    }

    var id: String { event_id }

    var vehicleUUID: UUID? { vehicle_id.flatMap(UUID.init(uuidString:)) }

    var headline: String {
        let structured = [year.map(String.init), make, model].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        if !structured.isEmpty { return structured }
        if let t = title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
        return "Classified listing"
    }

    /// The reader binds the claim to this ad and observation. Reject partial or
    /// malformed responses, including links outside the reader's eBay item grammar.
    var privateEbayAd: Bool { sellerType == "private seller" && hasEbayObservation }
    var dealerEbayAd: Bool { sellerType == "dealer" && hasEbayObservation }

    private var hasEbayObservation: Bool {
        guard source == "ebay_motors", observationID != nil,
              let url, sourceLink != nil else { return false }
        return url.wholeMatch(of: #/https://(www\.)?ebay\.com/itm/[0-9]+/#) != nil
    }

    var sourceLink: URL? {
        CapturedListings.sourceLink(platform: source, value: url)
    }

    /// A reported clock reading is not necessarily the distance travelled.
    var odometerNote: String? {
        switch odometer {
        case "broken": return "odometer broken"
        case "rolled_over":
            guard let m = miles, m.isFinite, m > 0 else { return "odometer rolled over" }
            return "\(m.formatted(.number.precision(.fractionLength(0)))) mi showing, rolled over"
        case "exempt": return "mileage exempt"
        default: return nil
        }
    }

    /// A broken odometer means the number on the clock is not the car's mileage; say so instead of showing the reading.
    var listingFacts: String {
        var parts: [String] = []
        if let note = odometerNote {
            parts.append(note)
        } else if let m = miles, m.isFinite, m > 0 {
            parts.append("\(m.formatted(.number.precision(.fractionLength(0)))) mi")
        }
        if let ts = title_status, !ts.isEmpty, ts != "clean" {
            parts.append("\(ts) title")
        }
        if let cond = condition, !cond.isEmpty {
            parts.append(cond)
        }
        return parts.joined(separator: " · ")
    }
}

struct AskPopulation: Decodable, Equatable {
    let listings: Int
    var priced: Int? = nil
    var in_band: Int? = nil
    var keyed: Int? = nil
    var positioned_sold: Int? = nil
    var positioned_asked: Int? = nil
    let filtered: Int?
    let with_position: Int
    let below_p25: Int
    let by_source: [String: Int]
    let by_tier: [String: Int]?
    let median_ask: Double?
    let newest_seen_at: String?

    private enum CodingKeys: String, CodingKey {
        case listings, asks, priced, in_band, keyed, positioned_sold, positioned_asked
        case filtered, with_position, below_p25, by_source, by_tier, median_ask, newest_seen_at
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.priced = try? c.decodeIfPresent(Int.self, forKey: .priced)
        self.in_band = try? c.decodeIfPresent(Int.self, forKey: .in_band)
        self.keyed = try? c.decodeIfPresent(Int.self, forKey: .keyed)
        self.positioned_sold = try? c.decodeIfPresent(Int.self, forKey: .positioned_sold)
        self.positioned_asked = try? c.decodeIfPresent(Int.self, forKey: .positioned_asked)
        let asksCount = (try? c.decodeIfPresent(Int.self, forKey: .listings))
            ?? (try? c.decodeIfPresent(Int.self, forKey: .asks))
            ?? 0
        self.listings = asksCount
        self.filtered = try? c.decodeIfPresent(Int.self, forKey: .filtered)
        self.with_position = (try? c.decodeIfPresent(Int.self, forKey: .with_position))
            ?? self.positioned_sold
            ?? self.positioned_asked
            ?? 0
        self.below_p25 = (try? c.decodeIfPresent(Int.self, forKey: .below_p25))
            ?? 0
        self.by_source = (try? c.decode([String: Int].self, forKey: .by_source)) ?? [:]
        self.by_tier = try? c.decodeIfPresent([String: Int].self, forKey: .by_tier)
        self.median_ask = try? c.decodeIfPresent(Double.self, forKey: .median_ask)
        self.newest_seen_at = try? c.decodeIfPresent(String.self, forKey: .newest_seen_at)
    }
}

struct AskPricePopulation: Decodable, Equatable {
    let measure: String
    let refreshed_at: String?
    let sales: Int
    let families: Int
}

struct AskBoard: Decodable, Equatable {
    let as_of: String
    var since: String? = nil
    let window_hours: Int
    var matching: Int? = nil
    var newest_at: String? = nil
    var newest_seen_at: String? = nil
    let tier: String?
    let sort: String?
    let population: AskPopulation
    let price_population: AskPricePopulation?
    let rows: [AskRow]
    /// The keyset for the following newest-first page (classified_ask_board 20261203051700); nil at the end, or from
    /// a board that pages by offset only.
    var next: AskCursor? = nil
    /// Matching asks first seen after `p_new_since`, when it was sent.
    var new_since: Int? = nil

    private enum CodingKeys: String, CodingKey {
        case as_of, since, window_hours, matching, newest_at, newest_seen_at
        case tier, sort, population, price_population, rows, asks, next, new_since
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.as_of = (try? c.decode(String.self, forKey: .as_of)) ?? ""
        self.since = try? c.decodeIfPresent(String.self, forKey: .since)
        self.window_hours = (try? c.decode(Int.self, forKey: .window_hours)) ?? 72
        self.matching = try? c.decodeIfPresent(Int.self, forKey: .matching)
        self.newest_at = try? c.decodeIfPresent(String.self, forKey: .newest_at)
        self.newest_seen_at = try? c.decodeIfPresent(String.self, forKey: .newest_seen_at)
        self.tier = try? c.decodeIfPresent(String.self, forKey: .tier)
        self.sort = try? c.decodeIfPresent(String.self, forKey: .sort)
        self.population = try c.decode(AskPopulation.self, forKey: .population)
        self.price_population = try? c.decodeIfPresent(AskPricePopulation.self, forKey: .price_population)
        self.rows = (try? c.decode([AskRow].self, forKey: .rows))
            ?? (try? c.decode([AskRow].self, forKey: .asks))
            ?? []
        self.next = try? c.decodeIfPresent(AskCursor.self, forKey: .next)
        self.new_since = try? c.decodeIfPresent(Int.self, forKey: .new_since)
    }

    enum Selection {
        case ordinary, leads, ebayPrivate
        var rpc: String { self == .ordinary ? "classified_ask_board" : "classified_ask_finds" }
    }

    /// Omit the new keys on ordinary reads. Both finds reads span cabinets.
    private struct Params: Encodable {
        let p_hours: Int
        let p_lat: Double?
        let p_lng: Double?
        let p_radius_mi: Int?
        let p_min_taste: Int?
        let p_tier: String?
        let p_sort: String
        let p_limit: Int
        let p_offset: Int
        let p_regions: [String]?
        let p_before_listed_at: String?
        let p_before_id: String?
        let p_new_since: String?
        /// card_dress_tiers.cabinet 1..5, or 0 for asks with no card_cohort row yet; nil (not sent) is every cabinet.
        let p_cabinet: Int?
        let p_low_ask: Bool?
        let p_ebay_private: Bool?
    }

    /// `lat`, `lng` and `radiusMiles` narrow the read to a place (the RPC's p_lat / p_lng / p_radius_mi); all
    /// three nil is the whole market, as before. `before` pages newest-first by keyset (offset is then 0);
    /// `regions` keeps asks listed in those region codes; `newSince` asks the board to count asks first seen after it.
    static func fetch(hours: Int = 72, tier: AskTier? = nil, band: Bool = false, sort: AskSort = .newest, limit: Int = 60, offset: Int = 0,
                      lat: Double? = nil, lng: Double? = nil, radiusMiles: Int? = nil,
                      regions: [String]? = nil, before: AskCursor? = nil, newSince: Date? = nil,
                      cabinet: Int? = nil, selection: Selection = .ordinary) async throws -> AskBoard {
        let params = Params(
            p_hours: hours,
            p_lat: lat,
            p_lng: lng,
            p_radius_mi: radiusMiles,
            p_min_taste: band ? 60 : nil,
            p_tier: tier?.rawValue,
            p_sort: sort.rawValue,
            p_limit: limit,
            p_offset: before == nil ? offset : 0,
            p_regions: regions.flatMap { $0.isEmpty ? nil : $0 },
            p_before_listed_at: before?.listed_at,
            p_before_id: before?.id,
            p_new_since: newSince.map { ISO8601DateFormatter().string(from: $0) },
            p_cabinet: selection == .ordinary ? cabinet : nil,
            p_low_ask: selection == .ordinary ? nil : selection == .leads,
            p_ebay_private: selection == .ordinary ? nil : selection == .ebayPrivate
        )
        return try await SupabaseService.client.rpc(selection.rpc, params: params).execute().value
    }
}

/// Where the next newest-first page of classified_ask_board starts: after this (listed_at, event id).
struct AskCursor: Decodable, Equatable {
    let listed_at: String
    let id: String
}

struct AskPlacement: Equatable {
    enum Tone: String, Equatable {
        case below
        case within
        case above
    }

    let headline: String
    let spreadLine: String
    let milesLine: String?
    let venuesLine: String?
    let tone: Tone
    let strip: AskPriceStrip

    static let venueNames: [String: String] = [
        "bat": "BaT",
        "bring_a_trailer": "BaT",
        "cars_and_bids": "Cars & Bids",
        "mecum": "Mecum",
        "barrett_jackson": "Barrett-Jackson",
        "barrettjackson": "Barrett-Jackson",
        "rm_sothebys": "RM Sotheby's",
        "rmsothebys": "RM Sotheby's",
        "gooding": "Gooding",
        "bonhams": "Bonhams",
        "hagerty": "Hagerty",
        "pcarmarket": "PCarMarket",
        "collecting_cars": "Collecting Cars",
        "broad_arrow": "Broad Arrow",
        "hemmings": "Hemmings"
    ]

    static func dollars(_ n: Double) -> String {
        guard n.isFinite else { return "—" }
        return "$" + Int(n.rounded()).formatted()
    }

    static func formatHouses(_ houses: [String: Int]?, limit: Int = 3) -> String? {
        guard let houses, !houses.isEmpty else { return nil }
        let entries = houses.filter { $0.value > 0 }.sorted {
            if $0.value != $1.value { return $0.value > $1.value }
            return $0.key < $1.key
        }
        guard !entries.isEmpty else { return nil }
        let top = entries.prefix(limit).map { k, n in
            "\(venueNames[k] ?? k) (\(n.formatted()))"
        }
        let rest = entries.dropFirst(limit).reduce(0) { $0 + $1.value }
        let parts = rest > 0 ? top + ["+\(rest.formatted()) more"] : top
        return parts.joined(separator: ", ")
    }

    /// Sales-only placement for Browse and archived flat cards. The live board can
    /// instead be positioned against asks, even when both distributions exist.
    static func placement(pos: AskPosition?, ask: Double) -> AskPlacement? {
        guard let pos = ExploreAnalytics.usableCohort(pos),
              pos.p25.isFinite, pos.p50.isFinite, pos.p75.isFinite,
              pos.p25 > 0, pos.p50 > 0, pos.p75 > 0,
              pos.p25 <= pos.p50, pos.p50 <= pos.p75,
              ask.isFinite, ask > 0 else { return nil }

        let cohort = "\(pos.cohort) \(pos.family)"
        let diff = (ask - pos.p50) / pos.p50
        let pct = Int((abs(diff) * 100.0).rounded())

        let headline: String
        if pct < 3 {
            headline = "At the \(cohort) median (\(dollars(pos.p50)))"
        } else if diff < 0 {
            headline = "\(pct)% below the \(cohort) median (\(dollars(pos.p50)))"
        } else {
            headline = "\(pct)% above the \(cohort) median (\(dollars(pos.p50)))"
        }

        let recentBit: String
        if let s36 = pos.share_36m, s36.isFinite, s36 > 0 {
            recentBit = " (\(Int((s36 * 100.0).rounded()))% in last 3 yrs)"
        } else {
            recentBit = ""
        }
        let spreadLine = "Typical spread \(dollars(pos.p25))–\(dollars(pos.p75)) across \(pos.sales.formatted()) sales\(recentBit)"

        let milesLine: String?
        if let mm = pos.median_miles, mm.isFinite, mm > 0 {
            milesLine = "Sold median \(Int(mm.rounded()).formatted()) mi"
        } else {
            milesLine = nil
        }

        let venuesLine = formatHouses(pos.houses).map { "Recorded on \($0)" }

        return AskPlacement(headline: headline, spreadLine: spreadLine, milesLine: milesLine, venuesLine: venuesLine,
                            tone: ask < pos.p25 ? .below : (ask > pos.p75 ? .above : .within),
                            strip: AskPriceStrip(ask: ask, low: pos.p25, median: pos.p50, high: pos.p75))
    }
}

struct AskPriceStrip: Equatable {
    let askFrac: Double
    let p25Frac: Double
    let p50Frac: Double
    let p75Frac: Double

    init(ask: Double, low: Double, median: Double, high: Double) {
        let lo = min(low, ask) * 0.85
        let hi = max(high, ask) * 1.1
        let span = max(hi - lo, 1)
        func frac(_ v: Double) -> Double {
            min(1, max(0, (v - lo) / span))
        }

        askFrac = frac(ask)
        p25Frac = frac(low)
        p50Frac = frac(median)
        p75Frac = frac(high)
    }
}

/// Each comparison travels with its own denominators and clock. The board's
/// basis selects the leading comparison, never the meaning of its sibling.
struct AskComparison: Identifiable {
    enum Basis: String { case asked, sold }
    let id: Basis
    let title: String
    let lines: [String]
    let strip: AskPriceStrip?

    static let caution = "Family and model years only. Trim, equipment and condition may differ."

    init?(_ basis: Basis, slice: AskPosition.PopulationSlice?, family: String, ask: Double?) {
        guard let s = slice, s.n > 0 else { return nil }
        id = basis
        let count = NukeDisplay.count(basis == .asked ? s.askDistributionCount ?? s.n : s.n, basis == .asked ? "ask" : "sale")
        let cohort = [s.yearSpan, family].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        title = [count, cohort].filter { !$0.isEmpty }.joined(separator: " · ")

        var facts: [String] = []
        let enough = s.thin != true && s.n >= (basis == .asked ? 10 : ExploreAnalytics.minSales)
        // The fold can subtract self from asked.n and at_or_below only. The
        // distribution, mileage and source counts still describe the full pool.
        let pool = basis == .asked ? s.askDistributionCount.flatMap {
            $0 != s.n ? "Source sample of \($0.formatted())" : nil
        } : nil
        let sources = AskPlacement.formatHouses(s.by_source, limit: .max)
        let miles = s.miles.flatMap { m -> String? in
            guard enough, m.n >= 10, let median = m.p50, median.isFinite, median > 0 else { return nil }
            return "Median \(Int(median.rounded()).formatted()) mi (\(m.n.formatted()) readings)"
        }
        if enough, let a = s.p25, let m = s.p50, let b = s.p75,
           a > 0, a <= m, m <= b, b.isFinite {
            let middle = "Median \(AskPlacement.dollars(m))"
            let spread = "Middle half \(AskPlacement.dollars(a))–\(AskPlacement.dollars(b))"
            if let ask, ask.isFinite, ask > 0 {
                if (basis == .sold || s.supportsAskRank), let k = s.at_or_below, (0...s.n).contains(k) {
                    facts.append("\(k.formatted()) of \(s.n.formatted()) at or below \(AskPlacement.dollars(ask))")
                }
                strip = AskPriceStrip(ask: ask, low: a, median: m, high: b)
            } else {
                strip = nil
            }
            if let pool { facts.append(pool) }
            facts.append(middle)
            facts.append(spread)
        } else {
            strip = nil
            facts.append(enough ? "Price range unavailable" : "Too few prices for a range")
            if let pool { facts.append(pool) }
        }
        if let sources { facts.append(sources) }
        if let miles { facts.append(miles) }
        if basis == .sold, let start = s.first_on, let end = s.last_on {
            facts.append("Sold \(start) to \(end)")
        }
        if let clock = s.as_of, ProfileClock.date(clock) != nil {
            // The asked window ends at the fold date, not the viewer’s local date.
            let day = String(clock.prefix(10))
            facts.append(basis == .asked ? "365 days before \(day)" : "Updated \(day)")
        }
        lines = facts
    }
}

extension AskPosition {
    func comparisons(ask: Double?) -> [AskComparison] {
        let asks = AskComparison(.asked, slice: asked, family: family, ask: ask)
        let sales = AskComparison(.sold, slice: sold, family: family, ask: ask)
        return (basis == "asked" ? [asks, sales] : [sales, asks]).compactMap { $0 }
    }
}

/// Visual strip for the explicitly labelled distribution immediately above it.
struct AskPriceStripView: View {
    let place: AskPriceStrip

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let bandX = w * place.p25Frac
            let bandW = max(2, w * (place.p75Frac - place.p25Frac))
            let medX = w * place.p50Frac
            let askX = w * place.askFrac
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color(.tertiarySystemFill))
                    .frame(height: 4)
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color(.secondaryLabel).opacity(0.32))
                    .frame(width: bandW, height: 6)
                    .offset(x: bandX)
                Rectangle()
                    .fill(Color(.label).opacity(0.75))
                    .frame(width: 1.5, height: 10)
                    .offset(x: medX)
                Circle()
                    .fill(.primary)
                    .frame(width: 8, height: 8)
                    .offset(x: max(0, min(w - 8, askX - 4)))
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 12)
        .accessibilityHidden(true)
    }
}

/// The captured classified listings read via `classified_ask_board` (`ClassifiedArrivals.tsx`),
/// showing the family's asking and recorded sale distributions separately,
/// with fallback to raw `CapturedListings.read()` if the RPC is unavailable.
struct CapturedListingsView: View {
    @State private var askBoard: AskBoard?
    @State private var fallbackRows: [CapturedListing]?
    @State private var window: AskWindow = .d3
    @State private var tier: AskTier? = nil
    @State private var sort: AskSort = .newest
    @State private var loadError = false
    @State private var failureText: String?

    private var fallbackCoverageSentence: String {
        let n = fallbackRows?.count ?? 0
        let names = CapturedListings.classifiedSources.map(CapturedListings.sourceName).joined(separator: ", ")
        return "\(n.formatted()) retained listings on this page · newest first · \(names) · no reader clock, each row carries its own"
    }

    var body: some View {
        Group {
            if let board = askBoard {
                List {
                    Section {
                        controlsHeader(board)
                            .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                            .listRowBackground(Color.clear)
                    }
                    Section {
                        ForEach(board.rows) { row in
                            Group {
                            if let uuid = row.vehicleUUID {
                                NavigationLink(value: VehicleHeaderRow(id: uuid, year: row.year, make: row.make, model: row.model, trim: nil,
                                                                       primary_image_url: row.image, city: row.location, state: nil)) {
                                    askRowView(row)
                                }
                            } else if let link = row.sourceLink {
                                Link(destination: link) { askRowView(row) }.buttonStyle(.plain)
                            } else {
                                askRowView(row)
                            }
                            }
                            .listRowInsets(EdgeInsets())
                            .listRowSeparator(.hidden)
                        }
                    } header: {
                        Text(askCoverageSentence(board))
                            .font(.system(.caption2, design: .monospaced))
                            .textCase(nil)
                    } footer: {
                        if let pp = board.price_population {
                            Text("Sold bands compare the asking price with \(pp.sales.formatted()) confirmed sales across \(pp.families.formatted()) families (\(pp.measure)\(pp.refreshed_at.map { " · refreshed \(ProfileClock.Absolute($0))" } ?? "")). A classified ask is the seller's listed price at capture time, not a closing price.")
                        } else {
                            Text("A classified ask is the seller's listed price at capture time, not a closing price.")
                        }
                    }
                }
                .listStyle(.plain)
                .refreshable { await load() }
            } else if let rows = fallbackRows {
                List {
                    Section {
                        ForEach(rows) { row in
                            Group {
                            if let v = row.vehicle, let uuid = UUID(uuidString: v.id) {
                                NavigationLink(value: VehicleHeaderRow(id: uuid, year: v.year, make: v.make, model: v.model, trim: nil,
                                                                       primary_image_url: v.primary_image_url, city: nil, state: nil)) {
                                    line(row)
                                }
                            } else if let link = row.sourceLink {
                                Link(destination: link) { line(row) }.buttonStyle(.plain)
                            } else {
                                line(row)
                            }
                            }
                            .listRowInsets(EdgeInsets())
                            .listRowSeparator(.hidden)
                        }
                    } header: {
                        Text(fallbackCoverageSentence).font(.system(.caption2, design: .monospaced)).textCase(nil)
                    } footer: {
                        Text("A recorded amount is the seller's assertion as retained, in a currency the reader does not record; a listing's presence is one sighting, not a sale or a current availability.")
                    }
                }
                .listStyle(.plain)
                .refreshable { await load() }
            } else if loadError {
                ContentUnavailableView {
                    Label("Couldn't read the listings", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(failureText ?? "The read failed.")
                } actions: {
                    Button("Retry") { Task { await load() } }.buttonStyle(.borderedProminent)
                }
            } else {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Reading classified arrivals…")
                        .font(.system(.footnote, design: .monospaced)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { await load() }
        .onChange(of: window) { Task { await load() } }
        .onChange(of: tier) { Task { await load() } }
        .onChange(of: sort) { Task { await load() } }
    }

    private func askCoverageSentence(_ board: AskBoard) -> String {
        let p = board.population
        var parts = ["\(NukeDisplay.count(p.listings, "listing")) (\(window.label))"]
        if let sold = p.positioned_sold {
            parts.append("\(sold.formatted()) placed vs sales")
        } else if p.positioned_asked == nil, p.with_position > 0 {
            parts.append("\(p.with_position.formatted()) placed vs cohort")
        }
        if let pa = p.positioned_asked {
            parts.append("\(pa.formatted()) placed vs asks")
        }
        if let ib = p.in_band, ib > 0 {
            parts.append("\(ib.formatted()) in band")
        } else if p.below_p25 > 0 {
            parts.append("\(p.below_p25.formatted()) below p25")
        }
        if let med = p.median_ask, med > 0 {
            parts.append("median ask \(AskPlacement.dollars(med))")
        }
        if let newest = board.newest_seen_at ?? p.newest_seen_at {
            parts.append("newest seen \(ProfileClock.Absolute(newest))")
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private func controlsHeader(_ board: AskBoard) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Picker("Window", selection: $window) {
                    ForEach(AskWindow.allCases) { w in
                        Text(w.label).tag(w)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 150)

                Spacer(minLength: 4)

                Menu {
                    ForEach(AskSort.allCases) { s in
                        Button {
                            sort = s
                        } label: {
                            HStack {
                                Text(s.label)
                                if sort == s { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(sort.label)
                        Image(systemName: "arrow.up.arrow.down")
                    }
                    .font(.caption2.monospaced().weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color(.secondarySystemFill), in: Capsule())
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    tierPill(nil, label: "All", count: board.population.listings)
                    ForEach(AskTier.allCases) { t in
                        let c = board.population.by_tier?[t.rawValue]
                        tierPill(t, label: t.label, count: c)
                    }
                }
            }
        }
    }

    private func tierPill(_ item: AskTier?, label: String, count: Int?) -> some View {
        let active = tier == item
        return Button {
            tier = item
        } label: {
            HStack(spacing: 4) {
                Text(label)
                if let count {
                    Text("\(count.formatted())")
                        .foregroundStyle(active ? Color(.systemBackground).opacity(0.8) : .secondary)
                }
            }
            .font(.system(.caption2, design: .monospaced, weight: active ? .semibold : .regular))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(active ? Color.primary : Color(.secondarySystemFill), in: Capsule())
            .foregroundStyle(active ? Color(.systemBackground) : Color.primary)
        }
        .buttonStyle(.plain)
    }

    /// Place the asking price against each population the board supplied.
    @ViewBuilder private func askRowView(_ row: AskRow) -> some View {
        let comparisons = row.position?.comparisons(ask: row.ask) ?? []
        let facts = row.listingFacts
        NukeVehicleCard(size: .board, photoURL: NukeImage.thumb(row.image, width: 1080), name: row.headline,
                        year: row.year, make: row.make, model: row.model,
                        detail: NukeDisplay.joined([CapturedListings.sourceName(row.source), row.location]),
                        price: row.ask > 0 ? NukeCardPrice(label: "Asking", amount: AskPlacement.dollars(row.ask)) : nil,
                        vehicleId: row.vehicle_id, showsClaims: true) {
            if !facts.isEmpty {
                Text(facts).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            Text(ProfileClock.day(row.seen_at).map { "Seen \($0)" } ?? "Clock missing")
                .font(.caption).foregroundStyle(.tertiary)
            if !comparisons.isEmpty {
                ForEach(comparisons) { comparison in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(comparison.title).font(.caption.weight(.semibold))
                        if let strip = comparison.strip, row.position?.basis == comparison.id.rawValue {
                            AskPriceStripView(place: strip)
                        }
                        Text(comparison.lines.joined(separator: "\n"))
                            .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
                }
                Text(AskComparison.caution).font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let place = AskPlacement.placement(pos: row.position, ask: row.ask) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(place.headline)
                        .font(.caption.weight(.semibold))
                    AskPriceStripView(place: place.strip)
                    Text(place.spreadLine).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                    if let mLine = place.milesLine {
                        Text(mLine).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                    }
                    if let vLine = place.venuesLine {
                        Text(vLine).font(.caption2).foregroundStyle(.secondary)
                    }
                    Text(AskComparison.caution).font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 2)
            }
        }
    }

    private func load() async {
        do {
            let board = try await AskBoard.fetch(hours: window.rawValue, tier: tier, sort: sort)
            askBoard = board
            loadError = false
        } catch {
            do {
                fallbackRows = try await CapturedListings.read()
                loadError = false
            } catch {
                if askBoard == nil && fallbackRows == nil {
                    loadError = true
                    failureText = ReadFailure.text(error)
                }
                NSLog("NukeCapture captured listings read failed: %@", String(describing: error))
            }
        }
    }

    @ViewBuilder private func line(_ row: CapturedListing) -> some View {
        let isUS = Self.isUSPlatform(row.source_platform)
        let amount: String? = row.current_price.flatMap { p in
            guard p.isFinite else { return nil }
            return isUS
                ? p.formatted(.currency(code: "USD").precision(.fractionLength(0)))
                : Int(p.rounded()).formatted()
        }
        NukeVehicleCard(size: .board, photoURL: NukeImage.thumb(row.vehicle?.primary_image_url, width: 1080),
                        name: row.headline, year: row.vehicle?.year, make: row.vehicle?.make, model: row.vehicle?.model,
                        detail: NukeDisplay.joined([CapturedListings.sourceName(row.source_platform),
                                                    row.current_price == nil ? "Amount unrecorded" : nil]),
                        price: amount.map { NukeCardPrice(label: isUS ? "Asking" : "Recorded amount", amount: $0) },
                        vehicleId: row.vehicle_id ?? row.vehicle?.id) {
            Text(ProfileClock.day(row.clock).map { (row.source_observed_at != nil ? "Seen " : "Captured ") + $0 } ?? "Clock missing")
                .font(.caption).foregroundStyle(.tertiary)
        }
    }

    /// True if the platform is a US-based marketplace where prices are assumed USD.
    private static func isUSPlatform(_ platform: String) -> Bool {
        ["facebook_marketplace", "craigslist", "ksl", "autotrader", "cargurus", "cars_com", "carfax"].contains(platform)
    }
}
