// UniversalSearch.swift — the web's search door, called from the phone.
//
// nuke.ag's search box calls the `universal-search` edge function; that function owns the
// public-eligibility filter, the ranked full-text reader (search_vehicles_fts, repaired 2026-10-13),
// the ILIKE fallback for multi-token queries, VIN and URL detection and the cohort card. The phone
// used to run its own ILIKE over `vehicles` and so disagreed with the web about which records are
// public and in what order. Now both ask the same door; the shapes below are the door's own
// (supabase/functions/universal-search/index.ts: SearchRequest, SearchResult, SearchResponse).

import Foundation
import Supabase

struct UniversalSearchRequest: Encodable {
    let query: String
    let limit: Int
    let offset: Int
    /// The door returns organizations and people too; the Explore grid asks for vehicles only.
    let types: [String]
    /// A later page continues the reader page one selected (the door refuses a source change mid-walk).
    let vehicle_source: String?
    /// The search scope (for_sale, sold, auction); nil searches everything.
    var vehicle_scope: String? = nil
}

struct UniversalSearchHit: Decodable, Identifiable {
    struct Metadata: Decodable {
        let year: Int?
        let make: String?
        let model: String?
        let vin: String?
        let city: String?
        let state: String?
        let image_count: Int?
        let observation_count: Int?
        var sale_price: Double? = nil
        var asking_price: Double? = nil
        var current_value: Double? = nil
        var mileage: Double? = nil
        var body_style: String? = nil
        var trim: String? = nil
        /// "City, ST" (or the listing's own place text), as the door composes it.
        var location: String? = nil
        /// The listing platform as one code (bat, craigslist, mecum…), for its logo.
        var source: String? = nil
        var sale_status: String? = nil
        var auction_status: String? = nil
    }
    let id: String
    let type: String
    let title: String?
    let subtitle: String?
    let image_url: String?
    let relevance_score: Double?
    let metadata: Metadata?

    /// An organization hit as a door to its actor document.
    var actorRoute: ActorRoute? {
        if type == "organization", UUID(uuidString: id) != nil { return ActorRoute(kind: "organization", id: id.lowercased(), name: title) }
        // A market participant: the door sends "external_<uuid>" (the web routes it to /profile/external/<uuid>).
        if type == "external_identity", id.hasPrefix("external_") {
            let raw = String(id.dropFirst("external_".count))
            if UUID(uuidString: raw) != nil { return ActorRoute(kind: "identity", id: raw.lowercased(), name: title) }
        }
        return nil
    }

    /// The grid's row, from the door's vehicle hit. Trim is the recorded one when it reads as a trim (SearchRowText.trim).
    func headerRow(for query: String) -> VehicleHeaderRow? {
        guard let uuid = UUID(uuidString: id) else { return nil }
        if type != "vehicle" {
            // The VIN route also returns substring matches. Open a VIN result only when
            // the current public vehicle's recorded VIN agrees with the entered identifier.
            let entered = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard type == "vin_match", !entered.isEmpty, let vin = metadata?.vin,
                  vin.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(entered) == .orderedSame
            else { return nil }
        }
        return VehicleHeaderRow(id: uuid, year: metadata?.year, make: metadata?.make, model: metadata?.model,
                                trim: SearchRowText.trim(metadata?.trim, model: metadata?.model), primary_image_url: image_url, city: metadata?.city, state: metadata?.state)
    }
}

struct UniversalSearchMeta: Decodable {
    let total_count: Int?
    let returned_count: Int?
    let next_offset: Int?
    let vehicle_source: String?
    let offset: Int?
    let limit: Int?
    let has_more: Bool?
    let pagination_limited: Bool?
}

struct UniversalSearchResponse: Decodable {
    let success: Bool
    let results: [UniversalSearchHit]
    let query_type: String?
    let total_count: Int?
    let search_time_ms: Int?
    let meta: UniversalSearchMeta?
    /// Preserve the search service's ranking and the first occurrence of each public vehicle.
    func vehicleRows(for query: String, excluding existing: Set<UUID> = []) -> [VehicleHeaderRow] {
        var seen = existing
        return results.compactMap { hit in
            guard let row = hit.headerRow(for: query), seen.insert(row.id).inserted else { return nil }
            return row
        }
    }

}

enum UniversalSearch {
    /// The web asks for 100 (useSearchPage.ts); so does the phone.
    static let pageSize = 100

    /// One page of vehicle hits for a query, through the door the web uses. Pages after the
    /// first carry the door's `next_offset` and the `vehicle_source` it chose on page one.
    static func vehicles(query: String, limit: Int = pageSize, offset: Int = 0, source: String? = nil,
                         types: [String] = ["vehicle"], scope: VehicleSearchScope = .all) async throws -> UniversalSearchResponse {
        try await SupabaseService.client.functions.invoke(
            "universal-search",
            options: FunctionInvokeOptions(body: UniversalSearchRequest(query: query, limit: limit, offset: offset, types: types,
                                                                        vehicle_source: source, vehicle_scope: scope.requestValue))
        )
    }
    /// Page one also asks for the actors the door matches by name (organizations and people, first page only).
    static let firstPageTypes: [String] = ["vehicle", "organization", "user"]
        + (Config.enableAuctionPeople ? ["external_identity"] : [])

    /// A link or a full VIN, by the door's own test (its detectInputType). Either opens a car Nuke has;
    /// neither can add one, which takes a year, make and model.
    static func isLinkOrVIN(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return ["^[A-HJ-NPR-Z0-9]{17}$", "https?://", "^www\\.",
                "^[a-z0-9-]+\\.(com|org|net|io|co|edu|gov|uk|de|fr|ca|au|us|info|biz|me|tv)\\b"]
            .contains { text.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
    }
}

/// The search bar's scopes. The door filters its ranked page by listing state; "All" asks for everything.
enum VehicleSearchScope: String, CaseIterable, Identifiable, Hashable {
    case all, forSale, sold, auctions
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "All"
        case .forSale: return "For Sale"
        case .sold: return "Sold"
        case .auctions: return "Auctions"
        }
    }
    var requestValue: String? {
        switch self {
        case .all: return nil
        case .forSale: return "for_sale"
        case .sold: return "sold"
        case .auctions: return "auction"
        }
    }
}

/// A search-bar chip: a year, a make or a model the query is pinned to. Chips print before the typed text
/// in the query the door receives ("1975" "Chevrolet" + "k10" → "1975 Chevrolet k10"), so the door's
/// year parse and make/model ranking see them in that order.
enum VehicleSearchToken: Identifiable, Hashable {
    case year(Int)
    case make(String)
    case model(String)

    var id: String {
        switch self {
        case .year(let y): return "year:\(y)"
        case .make(let m): return "make:" + m.lowercased()
        case .model(let m): return "model:" + m.lowercased()
        }
    }
    var text: String {
        switch self {
        case .year(let y): return String(y)
        case .make(let m), .model(let m): return m
        }
    }
    var symbol: String {
        switch self {
        case .year: return "calendar"
        case .make: return "car"
        case .model: return "tag"
        }
    }
    /// Year chips first, then make, then model, whatever order they were added in.
    var order: Int {
        switch self {
        case .year: return 0
        case .make: return 1
        case .model: return 2
        }
    }

    /// The query the door receives: the chips in year/make/model order, then the typed text.
    static func query(tokens: [VehicleSearchToken], text: String) -> String {
        let chips = tokens.sorted { $0.order < $1.order }.map(\.text)
        return (chips + [text.trimmingCharacters(in: .whitespaces)])
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Chips to offer for the current text and results: a leading model year, then the makes and models
    /// that lead the ranked results (in result order), minus chips already in the bar.
    static func suggestions(text: String, tokens: [VehicleSearchToken], rows: [VehicleHeaderRow], limit: Int = 4) -> [VehicleSearchToken] {
        var out: [VehicleSearchToken] = []
        var seen = Set(tokens.map(\.id))
        func add(_ t: VehicleSearchToken) {
            guard out.count < limit, seen.insert(t.id).inserted else { return }
            out.append(t)
        }
        let first = text.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init) ?? ""
        if first.count == 4, let y = Int(first), (1886...2030).contains(y), !tokens.contains(where: { if case .year = $0 { return true } else { return false } }) {
            add(.year(y))
        }
        let hasMake = tokens.contains { if case .make = $0 { return true } else { return false } }
        let hasModel = tokens.contains { if case .model = $0 { return true } else { return false } }
        for row in rows.prefix(40) {
            if !hasMake, let make = row.make?.trimmingCharacters(in: .whitespaces), !make.isEmpty { add(.make(make)) }
            if !hasModel, let model = row.model?.trimmingCharacters(in: .whitespaces), !model.isEmpty, model.count <= 24 { add(.model(model)) }
            if out.count >= limit { break }
        }
        return out
    }
}

// MARK: A failed read, in the words a guest sees

extension ReadFailure {
    /// The phone has no connection, as opposed to a server that failed.
    nonisolated static func isOffline(_ error: Error) -> Bool {
        guard let code = (error as? URLError)?.code else { return false }
        return [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff].contains(code)
    }

    /// What went wrong and what to do about it: no codes, and none of the server's own words.
    nonisolated static func plain(_ error: Error) -> String {
        if isOffline(error) { return "No connection." }
        if (error as? URLError)?.code == .timedOut || (error as? PostgrestError)?.code == "57014" {
            return "Nuke took too long to answer. Try again."
        }
        if SupabaseService.isAuthFailure(error) { return "Nuke needs you to sign in again." }
        if error is DecodingError { return "This needs a newer version of the app." }
        return "Nuke couldn't answer. Try again."
    }
}
