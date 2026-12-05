import Foundation
import Supabase

/// One set of typed filters drives the geographic counts, their cards, and sale timing.
struct MapListingQuery: Hashable {
    var state: String?
    var county: String?
    var zip: String?
    var make: String?
    var trucks = false
    var yearMin: Int?
    var yearMax: Int?
    var postedFrom: String?
    var postedBefore: String?
    var coarseOnly = false
    var requestedViewPeriod: String?

    mutating func selectZIP(_ postal: String, inState stateCode: String? = nil) {
        state = stateCode
        county = nil
        zip = postal
        coarseOnly = false
    }

    var parameters: [String: String] {
        ["p_state": state, "p_county": county, "p_zip": zip, "p_make": make,
         "p_body": trucks ? "truck" : nil, "p_year_min": yearMin.map(String.init),
         "p_year_max": yearMax.map(String.init), "p_posted_from": postedFrom,
         "p_posted_before": postedBefore, "p_coarse_only": coarseOnly ? "true" : nil].compactMapValues { $0 }
    }

    var geographicTitle: String {
        if coarseOnly {
            if state == nil { return "State unrecorded" }
            return county == nil ? "County unrecorded" : "ZIP unrecorded"
        }
        if let zip { return "ZIP " + zip }
        if let county { return "County " + county }
        return Self.states.first { $0.code == state }?.name ?? "United States"
    }

    var filtersLabel: String {
        var fields: [String?] = [make, trucks ? "Trucks" : nil]
        if let yearMin, let yearMax {
            fields.append(yearMin == yearMax ? "\(yearMin)" : "\(yearMin)–\(yearMax)")
        }
        if let from = postedFrom, let end = postedBefore,
           let start = AuctionLocationClock.day(String(from.prefix(10))),
           let exclusive = AuctionLocationClock.day(String(end.prefix(10))) {
            fields.append("Posted \(AuctionLocationClock.label(start)) – \(AuctionLocationClock.label(exclusive.addingTimeInterval(-1))) UTC")
        }
        return fields.compactMap { $0 }.joined(separator: " · ")
    }

    // USPS and Census FIPS keys for the static, bundled Census county shapes.
    // Source: us_states (20261020200700); place resolution and membership are the server's.
    struct State: Hashable { let fips: String; let code: String; let name: String }
    static let states: [State] = [
        .init(fips: "01", code: "AL", name: "Alabama"),
        .init(fips: "02", code: "AK", name: "Alaska"),
        .init(fips: "04", code: "AZ", name: "Arizona"),
        .init(fips: "05", code: "AR", name: "Arkansas"),
        .init(fips: "06", code: "CA", name: "California"),
        .init(fips: "08", code: "CO", name: "Colorado"),
        .init(fips: "09", code: "CT", name: "Connecticut"),
        .init(fips: "10", code: "DE", name: "Delaware"),
        .init(fips: "11", code: "DC", name: "District of Columbia"),
        .init(fips: "12", code: "FL", name: "Florida"),
        .init(fips: "13", code: "GA", name: "Georgia"),
        .init(fips: "15", code: "HI", name: "Hawaii"),
        .init(fips: "16", code: "ID", name: "Idaho"),
        .init(fips: "17", code: "IL", name: "Illinois"),
        .init(fips: "18", code: "IN", name: "Indiana"),
        .init(fips: "19", code: "IA", name: "Iowa"),
        .init(fips: "20", code: "KS", name: "Kansas"),
        .init(fips: "21", code: "KY", name: "Kentucky"),
        .init(fips: "22", code: "LA", name: "Louisiana"),
        .init(fips: "23", code: "ME", name: "Maine"),
        .init(fips: "24", code: "MD", name: "Maryland"),
        .init(fips: "25", code: "MA", name: "Massachusetts"),
        .init(fips: "26", code: "MI", name: "Michigan"),
        .init(fips: "27", code: "MN", name: "Minnesota"),
        .init(fips: "28", code: "MS", name: "Mississippi"),
        .init(fips: "29", code: "MO", name: "Missouri"),
        .init(fips: "30", code: "MT", name: "Montana"),
        .init(fips: "31", code: "NE", name: "Nebraska"),
        .init(fips: "32", code: "NV", name: "Nevada"),
        .init(fips: "33", code: "NH", name: "New Hampshire"),
        .init(fips: "34", code: "NJ", name: "New Jersey"),
        .init(fips: "35", code: "NM", name: "New Mexico"),
        .init(fips: "36", code: "NY", name: "New York"),
        .init(fips: "37", code: "NC", name: "North Carolina"),
        .init(fips: "38", code: "ND", name: "North Dakota"),
        .init(fips: "39", code: "OH", name: "Ohio"),
        .init(fips: "40", code: "OK", name: "Oklahoma"),
        .init(fips: "41", code: "OR", name: "Oregon"),
        .init(fips: "42", code: "PA", name: "Pennsylvania"),
        .init(fips: "44", code: "RI", name: "Rhode Island"),
        .init(fips: "45", code: "SC", name: "South Carolina"),
        .init(fips: "46", code: "SD", name: "South Dakota"),
        .init(fips: "47", code: "TN", name: "Tennessee"),
        .init(fips: "48", code: "TX", name: "Texas"),
        .init(fips: "49", code: "UT", name: "Utah"),
        .init(fips: "50", code: "VT", name: "Vermont"),
        .init(fips: "51", code: "VA", name: "Virginia"),
        .init(fips: "53", code: "WA", name: "Washington"),
        .init(fips: "54", code: "WV", name: "West Virginia"),
        .init(fips: "55", code: "WI", name: "Wisconsin"),
        .init(fips: "56", code: "WY", name: "Wyoming"),
        .init(fips: "60", code: "AS", name: "American Samoa"),
        .init(fips: "66", code: "GU", name: "Guam"),
        .init(fips: "69", code: "MP", name: "Northern Mariana Islands"),
        .init(fips: "72", code: "PR", name: "Puerto Rico"),
        .init(fips: "78", code: "VI", name: "U.S. Virgin Islands"),
    ]
    static let codeByFIPS = Dictionary(uniqueKeysWithValues: states.map { ($0.fips, $0.code) })

    enum ParseResult {
        case filters(MapListingQuery, namesPlace: Bool), other
    }

    /// Understand complete map expressions only. Keep unsupported model/vehicle searches on Explore's normal route.
    /// Explicit national/state names replace the geography; editing make/years inside a place retains that place.
    static func parse(_ input: String, within scope: Self, now: Date = Date()) -> ParseResult {
        var text = input.lowercased().replacingOccurrences(of: ".", with: "").replacingOccurrences(of: #"[,?!]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .other }
        var result = text.hasPrefix("show me all ") ? Self() : scope
        var used = false
        var namesPlace = false
        func take(_ pattern: String) -> String? {
            guard let match = text.range(of: pattern, options: .regularExpression) else { return nil }
            let value = String(text[match])
            text.replaceSubrange(match, with: " ")
            return value
        }
        if take(#"\b(?:that\s+)?(?:i(?:'d)?\s+)?(?:saw|viewed|opened)(?:\s+it)?\b"#) != nil {
            // The vehicle can sit between “I saw” and its date. An explicitly seller-posted
            // date in the same sentence cannot supply the missing date of a personal open.
            let period = #"\b(?:last week|(?:last|past) (?:7|seven) days)\b"#
            guard text.range(of: #"\bposted\s+"# + period, options: .regularExpression) == nil,
                  let phrase = take(period) else { return .other }
            _ = take(#"\bi know\b"#)
            _ = take(#"\b(?:in|on) (?:nuke|explore)\b"#)
            _ = take(#"\b(?:it was |was )?posted(?=\s+in\b)"#)
            result.requestedViewPeriod = phrase.contains("week") ? "last week" : "last 7 days"
            result.postedFrom = nil; result.postedBefore = nil; used = true
        }
        if take(#"\b(united states(?: of america)?|usa|u s a|nationwide|us(?!\s+virgin))\b"#) != nil {
            result.state = nil; result.county = nil; result.zip = nil; result.coarseOnly = false; used = true; namesPlace = true
        }
        for region in states.sorted(by: { $0.name.count > $1.name.count }) {
            let code = region.code.lowercased()
            // IN and OR are common words. Recognize them alone, uppercase, or explicitly prefixed.
            let placeCode = code == "in" || code == "or" || code == "me" || code == "hi" || code == "id"
                ? (input.trimmingCharacters(in: .whitespaces).uppercased() == region.code || input.split(separator: " ").contains(Substring(region.code))) : true
            let name = NSRegularExpression.escapedPattern(for: region.name.lowercased().replacingOccurrences(of: ".", with: ""))
            let codeAlternative = placeCode ? "|" + code : ""
            if take(#"\b(?:"# + name + codeAlternative + #")\b"#) != nil {
                result.state = region.code; result.county = nil; result.zip = nil; result.coarseOnly = false; used = true; namesPlace = true; break
            }
        }
        if let postal = take(#"\b[0-9]{5}\b"#) {
            result.selectZIP(postal, inState: namesPlace ? result.state : nil)
            used = true; namesPlace = true
        }
        if let raw = take(#"\b(?:18|19|20)\d{2}(?:\s*[-–—]\s*(?:(?:18|19|20)\d{2}|\d{1,2}))?\b"#) {
            let years = raw.components(separatedBy: CharacterSet.decimalDigits.inverted).filter { !$0.isEmpty }
            guard let first = years.first, let low = Int(first) else { return .other }
            let end = years.count == 1 ? first : String(first.prefix(4 - years[1].count)) + years[1]
            guard let high = Int(end), high >= low else { return .other }
            result.yearMin = low; result.yearMax = high; used = true
        }
        if take(#"\b(?:gm|general motors)\b"#) != nil { result.make = "GM"; used = true }
        else {
            for alias in AlbumLabel.makes.keys.sorted(by: { $0.count > $1.count }) {
                if take(#"\b"# + NSRegularExpression.escapedPattern(for: alias) + #"\b"#) != nil {
                    result.make = AlbumLabel.makes[alias]; used = true; break
                }
            }
        }
        if take(#"\b(?:pickup(?:\s+trucks?)?s?|trucks?)\b"#) != nil { result.trucks = true; used = true }
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let today = calendar.startOfDay(for: now)
        var range: DateInterval?
        if take(#"\b(?:posted\s+)?last week\b"#) != nil,
           let current = calendar.dateInterval(of: .weekOfYear, for: today),
           let previous = calendar.date(byAdding: .day, value: -7, to: current.start) {
            range = DateInterval(start: previous, end: current.start)
        } else if take(#"\b(?:posted\s+)?(?:last|past)\s+(?:7|seven)\s+days?\b"#) != nil,
                  let start = calendar.date(byAdding: .day, value: -6, to: today),
                  let end = calendar.date(byAdding: .day, value: 1, to: today) {
            range = DateInterval(start: start, end: end)
        }
        if let range {
            result.requestedViewPeriod = nil
            result.postedFrom = range.start.ISO8601Format(); result.postedBefore = range.end.ISO8601Format(); used = true
        }
        let ignore = Set(["show", "me", "all", "the", "in", "from", "of", "and", "listings", "vehicles", "listed", "for", "a", "an", "this"])
        guard used, text.split(whereSeparator: \.isWhitespace).allSatisfy({ ignore.contains(String($0)) }) else { return .other }
        return .filters(result, namesPlace: namesPlace)
    }
}

struct MapListingPage: Decodable {
    struct Area: Codable, Identifiable {
        let key: String
        let label: String
        let count: Int
        var id: String { key }
    }
    struct Vehicle: Decodable, Identifiable {
        let id: UUID
        let year: Int?
        let make, model, city, state, zip, place_precision, place_basis, source, listing_url, primary_image_url, posted_at, observed_at: String?
        let asking_price: Double?
        var title: String {
            NukeDisplay.vehicleName(year: year, make: make, model: model) ?? "Vehicle record"
        }
        var link: URL? {
            guard let listing_url, let url = URL(string: listing_url), let host = url.host, !host.isEmpty,
                  ["https", "http"].contains(url.scheme?.lowercased() ?? "") else { return nil }
            return url
        }
        var location: String? { NukeDisplay.joined([city, state ?? "US · state unrecorded"], separator: ", ") }
    }
    let total, coarse_count: Int
    let area_level: String?
    let areas: [Area]
    let vehicles: [Vehicle]
    let next_offset: Int?
    let coverage_ready: Bool
    let as_of: String?

    enum HistoryError: Error { case unavailable, tooBroad }

    struct Opened {
        let ids: [UUID]
        let coverage: String
    }

    /// Recent Map opens on this device and Browse events attested to this account at capture.
    static func openedVehicles(_ period: String, viewer: String?) async throws -> Opened {
        guard let viewer, ExploreSignalLog.uploadEnabled(), SupabaseService.currentUserId == viewer,
              case .filters(let dates, _) = MapListingQuery.parse("posted " + period, within: .init()),
              let start = dates.postedFrom, let end = dates.postedBefore,
              let from = ProfileClock.date(start), let before = ProfileClock.date(end) else { throw HistoryError.unavailable }
        let local = MapOpenHistory.standard.opens(viewer: viewer, authenticated: SupabaseService.currentUserId,
                                                  sharing: true, from: from, before: before)
        let localIDs = Set(local?.map(\.vehicle) ?? [])
        guard localIDs.count <= 500 else { throw HistoryError.tooBroad }
        struct Open: Decodable { let id: UUID; let vehicle_id: UUID }
        var remote = Set<UUID>()
        var browseAvailable = true
        var cursor: UUID?
        while true {
            try Task.checkCancellation()
            guard SupabaseService.currentUserId == viewer, ExploreSignalLog.uploadEnabled() else { throw HistoryError.unavailable }
            var query = SupabaseService.client.from("feed_signals").select("id,vehicle_id")
                .eq("user_id", value: viewer).eq("capture_account_checked", value: true)
                .eq("surface", value: "explore_browse")
                .in("kind", values: ["open_profile", "open_listing"]).not("vehicle_id", operator: .is, value: "null")
                .gte("at", value: start).lt("at", value: end)
            if let cursor { query = query.gt("id", value: cursor.uuidString) }
            let batch: [Open]
            do {
                batch = try await query.order("id", ascending: true).limit(500).execute().value
            } catch {
                try Task.checkCancellation()
                guard local != nil else { throw HistoryError.unavailable }
                remote.removeAll(); browseAvailable = false
                break
            }
            remote.formUnion(batch.map(\.vehicle_id))
            guard remote.count <= 500 else { throw HistoryError.tooBroad }
            guard batch.count == 500, let next = batch.last?.id else { break }
            guard next != cursor else { throw URLError(.cannotParseResponse) }
            cursor = next
        }
        guard SupabaseService.currentUserId == viewer, ExploreSignalLog.uploadEnabled() else { throw HistoryError.unavailable }
        let includesLocal = local != nil && MapOpenHistory.standard.enabled(viewer: viewer, authenticated: SupabaseService.currentUserId)
        guard includesLocal || browseAvailable else { throw HistoryError.unavailable }
        let ids = includesLocal ? localIDs.union(remote) : remote
        guard ids.count <= 500 else { throw HistoryError.tooBroad }
        let coverage: String
        if includesLocal && browseAvailable { coverage = "Map opens on this iPhone and account-verified Browse opens." }
        else if includesLocal { coverage = "Map opens remembered on this iPhone. Account-wide Browse history is unavailable." }
        else { coverage = "Account-verified Browse opens." }
        return .init(ids: ids.sorted { $0.uuidString < $1.uuidString }, coverage: coverage)
    }

    static func read(_ query: MapListingQuery, offset: Int, limit: Int, opened: [UUID]? = nil) async throws -> Self {
        struct Arguments: Encodable {
            var p_state, p_county, p_zip, p_body, p_make, p_posted_from, p_posted_before: String?
            var p_year_min, p_year_max: Int?
            var p_coarse_only: Bool
            var p_vehicle_ids: [UUID]?
            var p_limit, p_offset: Int
        }
        let args = Arguments(p_state: query.state, p_county: query.county, p_zip: query.zip,
                             p_body: query.trucks ? "truck" : nil, p_make: query.make,
                             p_posted_from: query.postedFrom, p_posted_before: query.postedBefore,
                             p_year_min: query.yearMin, p_year_max: query.yearMax,
                             p_coarse_only: query.coarseOnly, p_vehicle_ids: opened, p_limit: limit, p_offset: offset)
        return try await SupabaseService.client.rpc("map_listing_cohort", params: args).execute().value
    }
}

/// Only the place widens. Personal opens keep the capture-qualified account and IDs of the exact result.
struct MapListingSuggestions {
    struct Request: Hashable {
        let query: MapListingQuery
        let viewer: String?
        let opened: [UUID]?
        let revision: Int
    }
    let label: String
    let vehicles: [MapListingPage.Vehicle]

    // Census names in nuke_frontend/public/data/us-counties-10m.json, loaded only for a positive county suggestion.
    private static let countyNames: [String: String] = {
        guard let url = Bundle.main.url(forResource: "us-listing-county-names", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let names = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return names
    }()

    // Shared Census arcs in nuke_frontend/public/data/us-states-10m.json, keyed by USPS code.
    private static let neighbors: [String: [String]] = {
        guard let url = Bundle.main.url(forResource: "us-listing-state-neighbors", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let borders = try? JSONDecoder().decode([String: [String]].self, from: data) else { return [:] }
        return borders
    }()

    static func read(_ request: Request) async throws -> Self? {
        let original = request.query
        if original.requestedViewPeriod != nil, request.opened?.isEmpty != false { return nil }
        func read(_ query: MapListingQuery) async throws -> MapListingPage {
            try Task.checkCancellation()
            if original.requestedViewPeriod != nil {
                guard let viewer = request.viewer, SupabaseService.currentUserId == viewer, ExploreSignalLog.uploadEnabled() else {
                    throw MapListingPage.HistoryError.unavailable
                }
            }
            let page = try await MapListingPage.read(query, offset: 0, limit: 6, opened: request.opened)
            try Task.checkCancellation()
            guard page.coverage_ready else { throw URLError(.resourceUnavailable) }
            return page
        }
        var place = original
        place.coarseOnly = false
        var parents: [MapListingQuery] = []
        if original.coarseOnly, place.state != nil || place.county != nil || place.zip != nil { parents.append(place) }
        if let zip = place.zip {
            var knownCounty = place.county
            if knownCounty == nil {
                struct ZCTA: Decodable { let county_fips: String? }
                let memberships: [ZCTA] = (try? await SupabaseService.client.from("us_zctas")
                    .select("county_fips").eq("zcta", value: zip).limit(1).execute().value) ?? []
                try Task.checkCancellation()
                knownCounty = memberships.first?.county_fips
            }
            if let county = knownCounty, let state = MapListingQuery.codeByFIPS[String(county.prefix(2))],
               place.state == nil || place.state == state {
                place.state = state; place.county = county
            }
            place.zip = nil
            if place.county != nil { parents.append(place) }
        }
        if let county = place.county {
            place.state = place.state ?? MapListingQuery.codeByFIPS[String(county.prefix(2))]
            place.county = nil
        }
        if (original.county != nil || original.zip != nil), place.state != nil, parents.last != place { parents.append(place) }
        for parent in parents {
            let group = try await read(parent)
            if !group.vehicles.isEmpty {
                var area = parent.geographicTitle
                if let county = parent.county {
                    area = (countyNames[county] ?? area) + (parent.state.map { ", " + $0 } ?? "") + " · county area"
                }
                return Self(label: "Suggestions in " + area, vehicles: group.vehicles)
            }
        }

        let state = place.state
        place.state = nil
        let national = try await read(place)
        if let state, let borders = neighbors[state] {
            let bordering = national.areas.filter { $0.count > 0 && borders.contains($0.key) }.sorted {
                $0.count == $1.count ? $0.key < $1.key : $0.count > $1.count
            }
            if let first = bordering.first {
                var nearby = place; nearby.state = first.key
                let group = try await read(nearby)
                if !group.vehicles.isEmpty {
                    let origin = MapListingQuery.states.first { $0.code == state }?.name ?? state
                    return Self(label: "Suggestions in " + nearby.geographicTitle + " · bordering " + origin, vehicles: group.vehicles)
                }
            }
        }
        return national.vehicles.isEmpty ? nil : Self(label: "Suggestions across the United States", vehicles: national.vehicles)
    }
}
